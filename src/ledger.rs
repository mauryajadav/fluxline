use anyhow::{Result, bail};
use chrono::{Duration, Months, NaiveDate, Utc};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::{BTreeMap, HashMap, HashSet};

pub const CATEGORIES: &[&str] = &[
    "Housing",
    "Groceries",
    "Dining",
    "Social",
    "Shopping",
    "Transport",
    "Entertainment",
    "Utilities",
    "Health",
    "Travel",
    "Subscriptions",
    "Education",
    "Fees",
    "Insurance",
    "Personal care",
    "Gifts & donations",
    "Taxes",
    "Loan payments",
    "Other",
    "Uncategorized",
];
pub const INCOME_CATEGORIES: &[&str] = &[
    "Income",
    "Paycheck",
    "Freelance",
    "Interest",
    "Dividends",
    "Benefits",
    "Retirement",
    "Gifts received",
    "Other income",
];
pub fn stamp() -> String {
    Utc::now().to_rfc3339()
}

#[derive(Clone, Serialize, Deserialize, Default)]
pub struct Account {
    pub id: String,
    pub name: String,
    pub institution: String,
    #[serde(rename = "type")]
    pub kind: String,
    pub mask: String,
    pub currency: String,
    pub balance: Option<i64>,
    pub available: Option<i64>,
    pub limit: Option<i64>,
    pub balance_at: Option<String>,
    pub liability: Option<Value>,
}

// Only per-transaction source fields may enter the native snapshot. This
// also covers legacy CSV headers and nested provider dictionaries.
pub fn safe_source_key(key: &str) -> bool {
    let normalized: String = key
        .chars()
        .filter(char::is_ascii_alphanumeric)
        .map(|c| c.to_ascii_lowercase())
        .collect();
    ![
        "routing",
        "accountnumber",
        "cardnumber",
        "checknumber",
        "secret",
        "token",
        "password",
        "clientid",
        "apikey",
        "cursor",
        "authorizationheader",
        "securitycode",
        "cvv",
        "iban",
        "privatekey",
    ]
    .iter()
    .any(|word| normalized.contains(word))
}

pub fn source_json(raw: &Value) -> Option<String> {
    fn filter(value: &mut Value) {
        match value {
            Value::Object(map) => {
                map.retain(|key, _| safe_source_key(key));
                for v in map.values_mut() {
                    filter(v);
                }
            }
            Value::Array(rows) => rows.iter_mut().for_each(filter),
            _ => {}
        }
    }
    let mut clean = raw.clone();
    filter(&mut clean);
    clean.as_object().filter(|o| !o.is_empty())?;
    serde_json::to_string(&clean).ok()
}

#[derive(Clone, Serialize, Deserialize, Default)]
#[serde(default)]
pub struct Transaction {
    pub id: String,
    pub account: String,
    pub date: String,
    pub authorized: Option<String>,
    pub merchant: String,
    pub original: String,
    pub amount: i64,
    pub currency: String,
    pub pending: bool,
    pub source: String,
    pub hint: Option<String>,
    pub raw: Value,
    pub correction: Option<Rule>,
    pub note: String,
    pub points: Option<i64>,
    pub category: String,
    pub kind: String,
    pub review: bool,
    pub decision: String,
    pub pair: Option<String>,
    pub confidence: String,
    pub suggestion: Option<String>,
    pub suggested_kind: Option<String>,
    pub counterparty: Option<String>,
    pub payment_memo: Option<String>,
    pub rule_key: String,
}
#[derive(Clone, Serialize, Deserialize, PartialEq)]
pub struct Rule {
    pub category: String,
    pub kind: String,
}

#[derive(PartialEq, Clone, Serialize, Deserialize, Default)]
pub struct Reward {
    pub account: String,
    pub program: String,
    pub points: i64,
    pub as_of: String,
}
#[derive(Clone, Serialize, Deserialize, Default)]
pub struct Item {
    pub id: String,
    pub institution: String,
    pub environment: String,
    pub access: String,
    pub cursor: String,
    pub history_status: Option<String>,
    pub last_sync: Option<String>,
    pub error: Option<String>,
}
#[derive(Clone, Serialize, Deserialize, Default)]
#[serde(default)]
pub struct Ledger {
    pub accounts: Vec<Account>,
    pub transactions: Vec<Transaction>,
    pub budgets: BTreeMap<String, BTreeMap<String, i64>>,
    pub rules: BTreeMap<String, Rule>,
    pub rewards: Vec<Reward>,
    pub items: Vec<Item>,
    pub updated: String,
    pub imported: Option<String>,
    pub phone_hash: Option<String>,
    pub native_hash: Option<String>,
    pub native_id: Option<String>,
    pub goals: Vec<Goal>,
    pub balance_history: BTreeMap<String, Vec<BalanceEntry>>,
    pub rollover: BTreeMap<String, String>,
    pub investments: BTreeMap<String, Vec<crate::investments::Observation>>,
    pub holdings: BTreeMap<String, (String, Vec<crate::investments::Holding>)>,
}

#[derive(Clone, Serialize, Deserialize, PartialEq)]
pub struct BalanceEntry {
    pub id: String,
    pub name: String,
    pub kind: String,
    pub cents: i64,
    pub observed_at: Option<String>,
    #[serde(default)]
    pub limit: Option<i64>,
}

#[derive(PartialEq, Clone, Serialize, Deserialize)]
pub struct Goal {
    pub id: String,
    pub name: String,
    pub target: i64,
    pub saved: i64,
    pub due: Option<String>,
}

impl Ledger {
    pub fn capture_balances(&mut self, date: String) {
        let mut balances: Vec<_> = self
            .accounts
            .iter()
            .filter_map(|a| {
                (a.currency == "USD").then_some(())?;
                Some(BalanceEntry {
                    id: a.id.clone(),
                    name: a.name.clone(),
                    kind: a.kind.clone(),
                    cents: a.balance?,
                    observed_at: a.balance_at.clone(),
                    limit: a.limit,
                })
            })
            .collect();
        balances.sort_by(|a, b| a.id.cmp(&b.id));
        if !balances.is_empty() {
            self.balance_history.insert(date, balances);
        }
    }

    pub fn view(&self, demo: bool, phone: bool) -> Value {
        let mut rows = self.transactions.clone();
        reconcile(&mut rows, &self.accounts, &self.rules);
        rows.sort_by(|a, b| b.date.cmp(&a.date).then_with(|| b.id.cmp(&a.id)));
        let items: Vec<_> = self.items.iter().map(|i| json!({
            "id":i.id,"institution":i.institution,"environment":i.environment,"last_sync":i.last_sync,"error":i.error,
            "history_status":i.history_status
        })).collect();
        json!({
            "accounts": self.accounts, "transactions": rows, "budgets": self.budgets, "goals": self.goals,
            "balance_history": self.balance_history,
            "rollover": self.rollover, "investments": self.investments, "holdings": self.holdings,
            "rewards": self.rewards,"items":items,"updated":self.updated,"imported":self.imported,
            "demo":demo,"phoneEnabled":self.phone_hash.is_some(), "phone":phone, "captured":stamp(),
            "rules": if phone { BTreeMap::new() } else { self.rules.clone() },
        })
    }
}

pub fn parse_date(input: &str) -> Result<NaiveDate> {
    let date = NaiveDate::parse_from_str(input, "%Y-%m-%d")?;
    if date.to_string() != input {
        bail!("Use YYYY-MM-DD dates");
    }
    Ok(date)
}
pub fn valid_rule(rule: &Rule, amount: i64) -> bool {
    match rule.kind.as_str() {
        "expense" => amount < 0 && CATEGORIES.contains(&rule.category.as_str()),
        "refund" => amount > 0 && CATEGORIES.contains(&rule.category.as_str()),
        "income" => amount > 0 && INCOME_CATEGORIES.contains(&rule.category.as_str()),
        "transfer" => rule.category == "Transfer",
        "payment" => rule.category == "Card payment",
        "reward" => rule.category == "Rewards",
        _ => false,
    }
}
pub fn merchant_key(name: &str) -> String {
    name.split(|c: char| !c.is_alphanumeric())
        .filter(|s| !s.is_empty() && !(s.len() >= 3 && s.chars().all(|c| c.is_ascii_digit())))
        .map(str::to_lowercase)
        .collect::<Vec<_>>()
        .join(" ")
}
pub fn learning_key(t: &Transaction) -> String {
    if let Some(peer) = peer_payment(t) {
        return match (peer.recipient, peer.memo) {
            (Some(who), Some(memo)) if !merchant_key(memo).is_empty() => format!(
                "peer:{}:{}:{}:{}",
                peer.channel,
                if t.amount < 0 { "out" } else { "in" },
                merchant_key(who),
                merchant_key(memo)
            ),
            _ => String::new(),
        };
    }
    if let Some(id) = t.raw["merchant_entity_id"]
        .as_str()
        .filter(|s| !s.is_empty())
    {
        return format!("entity:{id}");
    }
    let name = t.raw["merchant_name"]
        .as_str()
        .filter(|s| !s.is_empty())
        .unwrap_or(&t.merchant);
    // ACH reference fields change with each posting. The payee and purpose precede them.
    let lower = name.to_ascii_lowercase();
    let end = [" id:", " confirmation#", " co id:", " indn:"]
        .iter()
        .filter_map(|marker| lower.find(marker))
        .min()
        .unwrap_or(name.len());
    merchant_key(&name[..end])
}
fn provider_category(detail: &str, primary: &str) -> Option<&'static str> {
    match (detail, primary) {
        ("FOOD_AND_DRINK_GROCERIES", _) => Some("Groceries"),
        ("RENT_AND_UTILITIES_RENT" | "RENT_AND_UTILITIES_RENT_AND_UTILITIES", _) => Some("Housing"),
        ("GENERAL_SERVICES_INSURANCE", _) => Some("Insurance"),
        ("GENERAL_SERVICES_EDUCATION", _) => Some("Education"),
        ("GOVERNMENT_AND_NON_PROFIT_TAX_PAYMENT", _) => Some("Taxes"),
        ("GOVERNMENT_AND_NON_PROFIT_DONATIONS", _) => Some("Gifts & donations"),
        (_, "FOOD_AND_DRINK") => Some("Dining"),
        (_, "GENERAL_MERCHANDISE") => Some("Shopping"),
        (_, "TRANSPORTATION") => Some("Transport"),
        (_, "ENTERTAINMENT") => Some("Entertainment"),
        (_, "RENT_AND_UTILITIES") => Some("Utilities"),
        (_, "MEDICAL") => Some("Health"),
        (_, "TRAVEL") => Some("Travel"),
        (_, "BANK_FEES") => Some("Fees"),
        (_, "PERSONAL_CARE") => Some("Personal care"),
        (_, "HOME_IMPROVEMENT") => Some("Housing"),
        (_, "LOAN_PAYMENTS") if detail != "LOAN_PAYMENTS_CREDIT_CARD_PAYMENT" => {
            Some("Loan payments")
        }
        (_, "GENERAL_SERVICES" | "GOVERNMENT_AND_NON_PROFIT") => Some("Other"),
        _ => None,
    }
}
fn decision(
    category: &str,
    kind: &str,
    review: bool,
    reason: &str,
) -> (String, String, bool, String) {
    (category.into(), kind.into(), review, reason.into())
}
fn contains(name: &str, words: &[&str]) -> bool {
    words.iter().any(|s| name.contains(s))
}

struct PeerPayment<'a> {
    channel: &'static str,
    recipient: Option<&'a str>,
    memo: Option<&'a str>,
}

fn peer_payment(t: &Transaction) -> Option<PeerPayment<'_>> {
    let original = if t.original.is_empty() {
        &t.merchant
    } else {
        &t.original
    };
    let lower = original.to_ascii_lowercase();
    let primary = t.raw["personal_finance_category"]["primary"]
        .as_str()
        .unwrap_or("");
    let detail = t.raw["personal_finance_category"]["detailed"]
        .as_str()
        .unwrap_or("");
    if detail.ends_with("ACCOUNT_TRANSFER") {
        return None;
    }
    let channel = if lower.starts_with("zelle ") || lower == "zelle" {
        "zelle"
    } else if primary.starts_with("TRANSFER_") {
        ["venmo", "paypal", "cash app", "cashapp"]
            .into_iter()
            .find(|name| lower.starts_with(name))?
    } else {
        return None;
    };
    let tail = [
        " payment from ",
        " payment to ",
        " transfer from ",
        " transfer to ",
    ]
    .into_iter()
    .find_map(|marker| lower.find(marker).map(|i| &original[i + marker.len()..]));
    let Some(tail) = tail else {
        return Some(PeerPayment {
            channel,
            recipient: None,
            memo: None,
        });
    };
    let folded = tail.to_ascii_lowercase();
    let end = [" conf#", " confirmation", " ref:", " id:"]
        .iter()
        .filter_map(|marker| folded.find(marker))
        .min();
    let clean = &tail[..end.unwrap_or(tail.len())];
    let separator = clean.to_ascii_lowercase().find(" for ");
    let (recipient, memo) =
        match separator {
            Some(i) => (
                &clean[..i],
                Some(clean[i + 5..].trim_matches(|c: char| {
                    c.is_whitespace() || matches!(c, '"' | '“' | '”' | ';')
                })),
            ),
            None => (clean, None),
        };
    let recipient = recipient.trim();
    let name_like = recipient.chars().any(char::is_alphabetic)
        && !recipient.chars().any(char::is_numeric)
        && recipient.len() <= 100;
    Some(PeerPayment {
        channel,
        recipient: name_like.then_some(recipient),
        memo: memo.filter(|m| !m.is_empty() && m.len() <= 200),
    })
}

fn peer_suggestion(
    payment: &PeerPayment<'_>,
    outgoing: bool,
) -> Option<(&'static str, &'static str)> {
    let memo = format!(" {} ", merchant_key(payment.memo?));
    if contains(
        &memo,
        &[
            " gift ",
            " birthday present ",
            " wedding gift ",
            " donation ",
            " charity ",
        ],
    ) {
        return Some(if outgoing {
            ("Gifts & donations", "expense")
        } else {
            ("Gifts received", "income")
        });
    }
    let category = if contains(
        &memo,
        &[" dinner ", " brunch ", " lunch ", " pizza ", " restaurant "],
    ) {
        "Dining"
    } else if contains(
        &memo,
        &[
            " group outing ",
            " karaoke ",
            " party ",
            " concert tickets ",
            " birthday drinks ",
            " drinks ",
        ],
    ) {
        "Social"
    } else if contains(&memo, &[" rent ", " utilities ", " internet bill "]) {
        if memo.contains(" rent ") {
            "Housing"
        } else {
            "Utilities"
        }
    } else {
        return None;
    };
    if outgoing {
        Some((category, "expense"))
    } else if contains(
        &memo,
        &[" split ", " share ", " reimbursement ", " reimburse "],
    ) {
        Some((category, "refund"))
    } else {
        None
    }
}

#[cfg(test)]
mod categorization_tests {
    use super::*;

    fn transaction(date: &str, name: &str, amount: i64) -> Transaction {
        Transaction {
            date: date.into(),
            original: name.into(),
            merchant: name.into(),
            currency: "USD".into(),
            amount,
            ..Transaction::default()
        }
    }

    #[test]
    fn payment_learning_requires_the_same_person_direction_and_memo() {
        let row = |description| transaction("2026-11-04", description, -2_000);
        let gift = row("Zelle payment to Jane Test for \"birthday gift\" Conf# a81234");
        let next = row("Zelle payment to Jane Test for \"Birthday Gift\" Conf# b81234");
        let other = row("Zelle payment to Jane Test for \"concert tickets\" Conf# c81234");
        let unknown = row("Zelle payment to Jane Test Conf# c81234");
        let credit = transaction(
            "2026-11-05",
            "Zelle payment from Jane Test for \"birthday gift\" Conf# d81234",
            2_000,
        );
        let different_person = row("Zelle payment to John Test for \"birthday gift\" Conf# e81234");
        let rules = BTreeMap::from([(
            learning_key(&gift),
            Rule {
                kind: "expense".into(),
                category: "Gifts & donations".into(),
            },
        )]);
        assert_eq!(classify(&next, &rules, "checking").1, "expense");
        assert!(learning_key(&unknown).is_empty());
        let mut rows = [gift, other, unknown, credit, different_person];
        reconcile(&mut rows, &[], &rules);
        assert_eq!(rows[1].suggestion.as_deref(), Some("Social"));
        assert!(rows[1..].iter().all(|t| t.kind == "unresolved"));
        assert_eq!(rows[2].suggestion, None);
        assert_eq!(rows[3].suggested_kind.as_deref(), Some("income"));
        assert_eq!(rows[3].suggestion.as_deref(), Some("Gifts received"));
    }

    #[test]
    fn history_suggests_a_prior_correction_after_two_distinct_dates() {
        let purchase = |date| transaction(date, "Community Venue", -2_000);
        let correct = |date| Transaction {
            correction: Some(Rule {
                category: "Social".into(),
                kind: "expense".into(),
            }),
            ..purchase(date)
        };
        let check = |second| {
            let mut rows = [
                purchase("2026-11-12"),
                correct("2026-11-05"),
                correct(second),
            ];
            reconcile(&mut rows, &[], &BTreeMap::new());
            assert_eq!(rows[0].category, "Uncategorized");
            rows[0].suggestion.clone()
        };
        assert_eq!(check("2026-11-05"), None);
        assert_eq!(check("2026-11-06").as_deref(), Some("Social"));
    }

    #[test]
    fn social_and_gifts_are_budget_categories_without_affecting_movement() {
        let row = |name| transaction("2026-11-04", name, -2_000);
        let rules = BTreeMap::new();
        assert_eq!(
            classify(&row("Sample Karaoke"), &rules, "credit").0,
            "Social"
        );
        assert_eq!(
            classify(&row("Sample Gift Shop"), &rules, "credit").0,
            "Gifts & donations"
        );
        assert_eq!(
            classify(&row("Internal transfer to savings"), &rules, "checking").1,
            "transfer"
        );
        assert_eq!(
            classify(&row("Credit card payment"), &rules, "checking").1,
            "payment"
        );
    }
}

#[cfg(test)]
#[test]
fn balance_history_keeps_one_observation_per_day_and_excludes_unknown_amounts() {
    let accounts = vec![
        Account {
            id: "checking".into(),
            kind: "checking".into(),
            currency: "USD".into(),
            balance: Some(200),
            ..Account::default()
        },
        Account {
            id: "foreign".into(),
            currency: "EUR".into(),
            balance: Some(100),
            ..Account::default()
        },
        Account {
            id: "unknown".into(),
            currency: "USD".into(),
            ..Account::default()
        },
    ];
    let mut ledger = Ledger {
        accounts,
        ..Ledger::default()
    };
    ledger.capture_balances("2026-11-14".into());
    ledger.accounts[0].balance = Some(300);
    ledger.capture_balances("2026-11-14".into());
    ledger.accounts[0].balance = Some(400);
    ledger.capture_balances("2026-11-15".into());
    assert_eq!(ledger.balance_history["2026-11-14"].len(), 1);
    assert_eq!(ledger.balance_history["2026-11-14"][0].cents, 300);
    assert_eq!(ledger.balance_history["2026-11-15"][0].cents, 400);
    let old: Ledger = serde_json::from_str("{}").unwrap();
    assert!(old.balance_history.is_empty());
}

fn income_category<'a>(
    name: &str,
    primary: &str,
    detail: &str,
    hint: Option<&'a str>,
) -> Option<&'a str> {
    match detail {
        "INCOME_WAGES" => return Some("Paycheck"),
        "INCOME_INTEREST_EARNED" => return Some("Interest"),
        "INCOME_DIVIDENDS" => return Some("Dividends"),
        "INCOME_UNEMPLOYMENT" => return Some("Benefits"),
        "INCOME_RETIREMENT_PENSION" => return Some("Retirement"),
        _ => {}
    }
    if let Some(category) = hint.filter(|k| *k != "Income" && INCOME_CATEGORIES.contains(k)) {
        return Some(category);
    }
    if contains(name, &["payroll", "salary", "paycheck"]) {
        return Some("Paycheck");
    }
    if contains(
        name,
        &["interest paid", "interest earned", "interest credit"],
    ) {
        return Some("Interest");
    }
    if primary == "INCOME" {
        return Some("Other income");
    }
    (hint == Some("Income") || name.contains("direct deposit")).then_some("Income")
}

#[cfg(test)]
#[test]
fn income_categories_preserve_confirmed_rules_and_skip_movement() {
    let rules = BTreeMap::new();
    let mut row = Transaction {
        amount: 20_000,
        merchant: "Employer Direct Deposit".into(),
        raw: json!({"personal_finance_category": {"primary": "INCOME", "detailed": "INCOME_WAGES"}}),
        ..Transaction::default()
    };
    assert_eq!(classify(&row, &rules, "checking").0, "Paycheck");
    let old_rule = Rule {
        kind: "income".into(),
        category: "Income".into(),
    };
    assert!(valid_rule(&old_rule, row.amount));
    let freelance = Rule {
        kind: "income".into(),
        category: "Freelance".into(),
    };
    assert!(valid_rule(&freelance, row.amount));
    assert!(!valid_rule(&freelance, -row.amount));
    assert_eq!(
        classify(
            &row,
            &BTreeMap::from([(learning_key(&row), freelance)]),
            "checking"
        )
        .0,
        "Freelance"
    );
    row.correction = Some(old_rule);
    assert_eq!(classify(&row, &rules, "checking").0, "Income");
    row.correction = None;
    row.raw["personal_finance_category"]["primary"] = json!("TRANSFER_IN");
    row.raw["personal_finance_category"]["detailed"] = json!("TRANSFER_IN_ACCOUNT_TRANSFER");
    assert_ne!(classify(&row, &rules, "checking").1, "income");
}

fn classify(
    t: &Transaction,
    rules: &BTreeMap<String, Rule>,
    account_kind: &str,
) -> (String, String, bool, String) {
    if let Some(r) = &t.correction {
        return decision(&r.category, &r.kind, false, "Corrected by you");
    }
    let positive = t.amount > 0;
    let purchase = if positive { "refund" } else { "expense" };
    let peer = peer_payment(t);
    let key = learning_key(t);
    if let Some(r) = rules.get(&key).filter(|_| !key.is_empty()).or_else(|| {
        peer.is_none()
            .then(|| rules.get(&merchant_key(&t.merchant)))
            .flatten()
    }) {
        let kind = if peer.is_none() && matches!(r.kind.as_str(), "expense" | "refund") {
            purchase
        } else {
            &r.kind
        };
        if valid_rule(
            &Rule {
                category: r.category.clone(),
                kind: kind.into(),
            },
            t.amount,
        ) {
            return decision(
                &r.category,
                kind,
                false,
                if peer.is_some() {
                    "Matching payment rule"
                } else {
                    "Merchant rule"
                },
            );
        }
    }
    let name = format!("{} {}", t.merchant, t.original).to_lowercase();
    let pfc = &t.raw["personal_finance_category"];
    let primary = pfc["primary"].as_str().unwrap_or("");
    let detail = pfc["detailed"].as_str().unwrap_or("");
    if positive
        && contains(
            &name,
            &[
                "cashback",
                "cash back",
                "rewards credit",
                "rewards redemption",
                "points redemption",
            ],
        )
    {
        return decision("Rewards", "reward", false, "Recognized reward credit");
    }
    if detail == "LOAN_PAYMENTS_CREDIT_CARD_PAYMENT"
        || contains(
            &name,
            &[
                "credit card payment",
                "credit card autopay",
                "card autopay",
                "chase credit crd",
                "amex epayment",
                "discover e-payment",
                "capital one payment",
            ],
        )
        || (account_kind == "credit"
            && positive
            && contains(
                &name,
                &[
                    "payment thank you",
                    "payment - thank you",
                    "payment received",
                    "autopay payment",
                ],
            ))
    {
        return decision("Card payment", "payment", false, "Recognized card payment");
    }
    if contains(
        &name,
        &[
            "internal transfer",
            "own account transfer",
            "transfer to checking",
            "transfer from checking",
            "transfer to savings",
            "transfer from savings",
        ],
    ) {
        return decision("Transfer", "transfer", false, "Recognized account transfer");
    }
    if let Some(payment) = &peer {
        let reason = if peer_suggestion(payment, !positive).is_some() {
            "Payment memo suggests a purpose"
        } else {
            "Payment purpose unclear"
        };
        return decision("Uncategorized", "unresolved", true, reason);
    }
    if positive
        && !primary.starts_with("TRANSFER_")
        && account_kind != "credit"
        && let Some(category) = income_category(&name, primary, detail, t.hint.as_deref())
    {
        return decision(category, "income", false, "Recognized income");
    }
    if let Some(hint) = t
        .hint
        .as_deref()
        .filter(|hint| *hint != "Uncategorized" && CATEGORIES.contains(hint))
    {
        return decision(hint, purchase, false, "Statement category");
    }
    let merchants: &[(&str, &[&str])] = &[
        (
            "Housing",
            &["rent payment", "property mgmt", "biltrent", "bilt rent"],
        ),
        (
            "Groceries",
            &[
                "whole foods",
                "trader joe",
                "grocery",
                "grocer",
                "aldi",
                "kroger",
                "wegmans",
                "safeway",
            ],
        ),
        (
            "Dining",
            &[
                "coffee",
                "cafe",
                "café",
                "restaurant",
                "pizza",
                "bakery",
                "ramen",
                "bistro",
                "doordash",
            ],
        ),
        (
            "Subscriptions",
            &["netflix", "spotify", "github", "icloud", "dropbox", "adobe"],
        ),
        (
            "Transport",
            &["uber ", "lyft", "parking", "transit", "chevron"],
        ),
        (
            "Shopping",
            &[
                "amazon",
                "target",
                "etsy",
                "uniqlo",
                "best buy",
                "apple store",
            ],
        ),
        ("Entertainment", &["cinema", "theater", "steam games"]),
        (
            "Utilities",
            &["electric", "verizon", "comcast", "water bill", "internet"],
        ),
        (
            "Health",
            &["pharmacy", "walgreens", "dental", "hospital", "cvs"],
        ),
        ("Travel", &["airlines", "hotel", "airbnb", "amtrak"]),
        ("Education", &["udemy", "coursera", "tuition"]),
    ];
    if contains(
        &name,
        &[
            "netflix",
            "spotify",
            "github",
            "icloud",
            "dropbox",
            "adobe",
            "youtube premium",
            "apple.com/bill",
        ],
    ) {
        return decision(
            "Subscriptions",
            purchase,
            false,
            "Recognized subscription merchant",
        );
    }
    if !primary.starts_with("TRANSFER_") {
        let words = format!(" {} ", merchant_key(&name));
        if contains(
            &words,
            &[
                " karaoke ",
                " bowling alley ",
                " billiards ",
                " nightclub ",
                " comedy club ",
            ],
        ) {
            return decision("Social", purchase, false, "Recognized social venue");
        }
        if contains(
            &words,
            &[
                " donation to ",
                " charitable donation ",
                " gift shop ",
                " charity donation ",
            ],
        ) {
            return decision(
                "Gifts & donations",
                purchase,
                false,
                "Recognized gift or donation",
            );
        }
    }
    let provider = provider_category(detail, primary);
    if matches!(pfc["confidence_level"].as_str(), Some("HIGH" | "VERY_HIGH"))
        && let Some(category) = provider
    {
        return decision(category, purchase, false, "Bank category");
    }
    if let Some((category, _)) = merchants.iter().find(|(_, words)| contains(&name, words)) {
        return decision(category, purchase, false, "Recognized merchant");
    }
    if matches!(
        detail,
        "TRANSFER_IN_ACCOUNT_TRANSFER" | "TRANSFER_OUT_ACCOUNT_TRANSFER"
    ) || contains(
        &name,
        &[
            "online transfer",
            "external transfer",
            "transfer to acct",
            "transfer from acct",
            "payment to acct",
        ],
    ) {
        return decision("Uncategorized", "unresolved", true, "Possible transfer");
    }
    if primary.starts_with("TRANSFER_")
        || contains(
            &name,
            &[
                "zelle",
                "venmo",
                "cash app",
                "paypal transfer",
                "p2p transfer",
            ],
        )
    {
        return decision(
            "Uncategorized",
            "unresolved",
            true,
            "Purpose of movement unclear",
        );
    }
    if pfc["confidence_level"] == "MEDIUM"
        && let Some(category) = provider
    {
        return decision(category, purchase, false, "Bank category");
    }
    let kind = if positive
        && (account_kind == "credit"
            || contains(&name, &["refund", "return credit", "purchase reversal"]))
    {
        "refund"
    } else if positive {
        "unresolved"
    } else {
        "expense"
    };
    decision("Uncategorized", kind, true, "Needs review")
}

pub fn reconcile(rows: &mut [Transaction], accounts: &[Account], rules: &BTreeMap<String, Rule>) {
    let types: HashMap<_, _> = accounts
        .iter()
        .map(|a| (a.id.as_str(), a.kind.as_str()))
        .collect();
    let account_type = |id: &str| types.get(id).copied().unwrap_or("");
    let mut amounts: HashMap<i64, (Vec<usize>, Vec<usize>)> = HashMap::new();
    for (i, t) in rows.iter_mut().enumerate() {
        (t.category, t.kind, t.review, t.decision) = classify(t, rules, account_type(&t.account));
        t.rule_key = learning_key(t);
        let peer = peer_payment(t);
        let proposed = peer.as_ref().and_then(|p| peer_suggestion(p, t.amount < 0));
        let counterparty = peer.as_ref().and_then(|p| p.recipient).map(str::to_owned);
        t.payment_memo = peer.and_then(|p| p.memo).map(str::to_owned);
        t.counterparty = counterparty;
        t.confidence = if t.correction.is_some()
            || matches!(
                t.decision.as_str(),
                "Merchant rule" | "Matching payment rule"
            ) {
            "Confirmed"
        } else if t.review {
            "Needs review"
        } else {
            "High"
        }
        .into();
        t.suggested_kind = if t.review {
            proposed.map(|(_, kind)| kind.to_owned())
        } else {
            None
        };
        t.suggestion = if t.review {
            proposed
                .map(|(category, _)| category)
                .or_else(|| {
                    provider_category(
                        t.raw["personal_finance_category"]["detailed"]
                            .as_str()
                            .unwrap_or(""),
                        t.raw["personal_finance_category"]["primary"]
                            .as_str()
                            .unwrap_or(""),
                    )
                })
                .map(str::to_string)
        } else {
            None
        };
        t.pair = None;
        if t.pending || t.currency != "USD" || t.amount == 0 {
            continue;
        }
        let pair = amounts.entry(t.amount.abs()).or_default();
        if t.amount < 0 {
            pair.0.push(i);
        } else {
            pair.1.push(i);
        }
    }
    let matches = |debit: &Transaction, credit: &Transaction| -> Option<&'static str> {
        let (d, c) = (
            parse_date(&debit.date).ok()?,
            parse_date(&credit.date).ok()?,
        );
        if debit
            .correction
            .as_ref()
            .is_some_and(|r| !matches!(r.kind.as_str(), "payment" | "transfer"))
            || credit
                .correction
                .as_ref()
                .is_some_and(|r| !matches!(r.kind.as_str(), "payment" | "transfer"))
            || debit.account == credit.account
            || (d - c).num_days().abs() > 4
            || account_type(&debit.account) == "credit"
        {
            return None;
        }
        if account_type(&credit.account) == "credit"
            && (debit.kind == "payment" || credit.kind == "payment")
            && [debit, credit]
                .iter()
                .all(|t| t.kind == "payment" || t.review && peer_payment(t).is_none())
        {
            return Some("payment");
        }
        let clue = |t: &Transaction| t.kind == "transfer" || t.decision == "Possible transfer";
        if account_type(&credit.account) != "credit"
            && clue(debit)
            && clue(credit)
            && (debit.kind == "transfer"
                || credit.kind == "transfer"
                || debit.original.to_lowercase().contains("transfer")
                || credit.original.to_lowercase().contains("transfer"))
        {
            return Some("transfer");
        }
        None
    };
    let mut pairs = Vec::new();
    for (debits, credits) in amounts.values() {
        for &d in debits {
            let candidates: Vec<_> = credits
                .iter()
                .filter_map(|&c| matches(&rows[d], &rows[c]).map(|kind| (c, kind)))
                .collect();
            if let [(c, kind)] = candidates.as_slice()
                && debits
                    .iter()
                    .filter(|&&other| matches(&rows[other], &rows[*c]).is_some())
                    .take(2)
                    .count()
                    == 1
            {
                pairs.push((d, *c, *kind));
            }
        }
    }
    for (debit, credit, kind) in pairs {
        for (current, other) in [(debit, credit), (credit, debit)] {
            rows[current].pair = Some(rows[other].id.clone());
            let category = if kind == "payment" {
                "Card payment"
            } else {
                "Transfer"
            };
            (
                rows[current].category,
                rows[current].kind,
                rows[current].review,
                rows[current].decision,
            ) = decision(category, kind, false, "Matched across accounts");
        }
    }
    // Count posted purchases once per merchant and date so duplicate swipes do not look like independent evidence.
    type CategoryHistory = HashMap<(String, String), HashMap<String, HashSet<String>>>;
    let mut history = CategoryHistory::new();
    let mut owner_history = CategoryHistory::new();
    for t in rows.iter().filter(|t| {
        !t.review && !t.pending && t.kind == "expense" && !t.rule_key.starts_with("peer:")
    }) {
        if t.rule_key.is_empty() || t.category == "Uncategorized" {
            continue;
        }
        let key = (t.rule_key.clone(), t.currency.clone());
        history
            .entry(key.clone())
            .or_default()
            .entry(t.category.clone())
            .or_default()
            .insert(t.date.clone());
        if t.correction.is_some() {
            owner_history
                .entry(key)
                .or_default()
                .entry(t.category.clone())
                .or_default()
                .insert(t.date.clone());
        }
    }
    for t in rows.iter_mut() {
        if t.pair.is_some() {
            t.confidence = "High".into();
            t.suggestion = None;
            t.suggested_kind = None;
        }
        if t.pending
            || !matches!(t.kind.as_str(), "expense" | "refund")
            || t.correction.is_some()
            || t.decision == "Merchant rule"
            || t.rule_key.starts_with("peer:")
        {
            continue;
        }
        let primary = t.raw["personal_finance_category"]["primary"]
            .as_str()
            .unwrap_or("");
        if primary.starts_with("TRANSFER_") || primary == "LOAN_PAYMENTS" {
            continue;
        }
        let key = (t.rule_key.clone(), t.currency.clone());
        if let Some(corrected) = owner_history.get(&key)
            && corrected.len() == 1
            && let Some((category, dates)) = corrected.iter().next()
            && dates.len() >= 2
            && *category != t.category
        {
            t.review = true;
            t.suggestion = Some(category.clone());
            t.suggested_kind = Some(t.kind.clone());
            t.confidence = "Needs review".into();
            t.decision = "Matches your prior corrections".into();
        } else if t.review
            && let Some(previous) = history.get(&key)
            && previous.len() == 1
            && let Some((category, dates)) = previous.iter().next()
            && dates.len() >= 2
            && t.suggestion.as_ref().is_none_or(|c| c == category)
        {
            t.category = category.clone();
            t.review = false;
            t.confidence = "Medium".into();
            t.decision = "Consistent merchant history".into();
            t.suggestion = None;
            t.suggested_kind = None;
        }
    }
}

pub fn demo() -> Ledger {
    let mut ledger = Ledger {
        updated: stamp(),
        ..Ledger::default()
    };
    for (id, name, institution, kind, mask, balance, limit) in [
        (
            "checking",
            "Everyday Checking",
            "Capital Bank",
            "checking",
            "4829",
            824_067,
            None,
        ),
        (
            "savings",
            "High-Yield Savings",
            "Capital Bank",
            "savings",
            "6501",
            2_486_000,
            None,
        ),
        (
            "credit",
            "Sapphire Preferred",
            "Summit Card",
            "credit",
            "9037",
            184_261,
            Some(1_450_000),
        ),
        (
            "cash",
            "Everyday Cash Card",
            "Harbor Card",
            "credit",
            "0472",
            36_809,
            Some(500_000),
        ),
    ] {
        ledger.accounts.push(Account {
            id: id.into(),
            name: name.into(),
            institution: institution.into(),
            kind: kind.into(),
            mask: mask.into(),
            currency: "USD".into(),
            balance: Some(balance),
            limit,
            balance_at: Some("2026-11-13".into()),
            ..Account::default()
        });
    }
    ledger.accounts[2].liability = Some(
        json!({"next_payment_due_date":"2026-12-03","last_statement_balance":1375.42,
        "minimum_payment_amount":40,"last_payment_date":"2026-11-05","last_payment_amount":920}),
    );
    ledger.rewards = vec![
        Reward {
            account: "credit".into(),
            program: "Summit Rewards".into(),
            points: 28_460,
            as_of: "2026-11-13".into(),
        },
        Reward {
            account: "cash".into(),
            program: "Harbor Points".into(),
            points: 7_850,
            as_of: "2026-11-13".into(),
        },
    ];
    ledger.budgets.insert(
        "*".into(),
        [
            ("Groceries", 65_000),
            ("Dining", 35_000),
            ("Shopping", 45_000),
            ("Transport", 25_000),
            ("Entertainment", 18_000),
            ("Subscriptions", 10_000),
        ]
        .into_iter()
        .map(|(k, v)| (k.into(), v))
        .collect(),
    );
    let base = NaiveDate::from_ymd_opt(2026, 11, 1).unwrap();
    let mut add = |date: NaiveDate,
                   account: &str,
                   merchant: &str,
                   category: &str,
                   amount: i64,
                   points: Option<i64>,
                   pending: bool| {
        let id = format!("sample-{:04}", ledger.transactions.len());
        ledger.transactions.push(Transaction { id, account:account.into(), date:date.to_string(), merchant:merchant.into(),
            original:merchant.to_uppercase(), amount, currency:"USD".into(), source:"Sample".into(), hint:Some(category.into()),
            points, pending, raw:json!({"payment_channel": if account == "checking" || account == "savings" { "online" } else { "in store" }, "location":{"city":"New York","region":"NY","country":"US"}}), ..Transaction::default() });
    };
    let groc = [
        ("Whole Foods Market", 12846),
        ("Trader Joe’s", 8678),
        ("Whole Foods Market", 14319),
        ("City Grocer", 13840),
        ("Whole Foods Market", 10985),
    ];
    let dining = [
        ("Maman Café", 1875),
        ("Emmy Squared Pizza", 6630),
        ("Lilia Restaurant", 12400),
        ("Oslo Coffee", 850),
        ("Ramen Bar", 6184),
        ("Little Ruby’s Café", 7038),
        ("Sunday Bistro", 8726),
    ];
    let retail = [
        ("Amazon Marketplace", 8492),
        ("Uniqlo", 12990),
        ("Target", 7265),
        ("Etsy", 6100),
    ];
    for index in 0..12 {
        let m = base.checked_sub_months(Months::new(11 - index)).unwrap();
        let fa = [89, 106, 81, 112, 92, 124, 100, 114, 85, 117, 94, 100][index as usize] as i64;
        let i1 = [
            315000, 327000, 297500, 337000, 306000, 354000, 327000, 368000, 315000, 342000, 309900,
            326000,
        ][index as usize];
        let i2 = if index == 11 { 358250 } else { i1 + 12000 };
        let day = |d| m + Duration::days(d);
        add(
            day(1),
            "checking",
            "Northwind Payroll",
            "Income",
            i1,
            None,
            false,
        );
        add(
            day(if index == 11 { 12 } else { 15 }),
            "checking",
            "Northwind Payroll",
            "Income",
            i2,
            None,
            false,
        );
        add(
            day(0),
            "checking",
            "Bergen Property Mgmt",
            "Housing",
            -185000,
            None,
            false,
        );
        add(
            day(0),
            "checking",
            "Internal Transfer to Savings",
            "Transfer",
            -40000,
            None,
            false,
        );
        add(
            day(1),
            "savings",
            "Internal Transfer from Checking",
            "Transfer",
            40000,
            None,
            false,
        );
        add(
            day(3),
            "checking",
            "Credit Card Autopay",
            "Card payment",
            -92000,
            None,
            false,
        );
        add(
            day(4),
            "credit",
            "Payment Thank You",
            "Card payment",
            92000,
            None,
            false,
        );
        add(
            day(2),
            "checking",
            "Con Edison Electric",
            "Utilities",
            -13840 * fa / 100,
            None,
            false,
        );
        add(
            day(2),
            "cash",
            "Transit OMNY",
            "Transport",
            -4400 * fa / 100,
            Some(44),
            false,
        );
        add(
            day(11),
            "credit",
            "Uber Trip",
            "Transport",
            -7106 * fa / 100,
            Some(142),
            false,
        );
        add(
            day(7),
            "credit",
            "Spotify",
            "Subscriptions",
            -1299,
            Some(13),
            false,
        );
        add(
            day(8),
            "credit",
            "Netflix",
            "Subscriptions",
            -1799,
            Some(18),
            false,
        );
        add(
            day(9),
            "cash",
            "Metrograph Cinema",
            "Entertainment",
            -7200,
            Some(72),
            false,
        );
        add(
            day(8),
            "cash",
            "Warren Street Pharmacy",
            "Health",
            -6050,
            Some(60),
            false,
        );
        for (series, category) in [
            (&groc[..], "Groceries"),
            (&dining[..], "Dining"),
            (&retail[..], "Shopping"),
        ] {
            for (n, (name, value)) in series.iter().enumerate() {
                let offset = 2 + (n * 3 % 10) as i64;
                add(
                    day(offset),
                    "credit",
                    name,
                    category,
                    -value * fa / 100,
                    Some(value * fa / 10000 * if category == "Dining" { 3 } else { 1 }),
                    false,
                );
            }
        }
        if index < 11 {
            add(
                day(20),
                "credit",
                "Amtrak",
                "Travel",
                -((index as i64 % 5 + 1) * 13620),
                Some(250),
                false,
            );
            add(
                day(25),
                "credit",
                "Trader Joe’s",
                "Groceries",
                -(index as i64 % 3 + 2) * 3412,
                Some(80),
                false,
            );
        } else {
            add(
                day(12),
                "credit",
                "Whole Foods Market",
                "Groceries",
                -9642,
                Some(96),
                false,
            );
            add(
                day(12),
                "credit",
                "Maman Café",
                "Dining",
                -2350,
                Some(70),
                false,
            );
            add(day(11), "cash", "SQ * NORTH 0421", "", -4850, None, false);
            add(day(10), "cash", "ACH ENTRY 95480", "", 4200, None, false);
            add(
                day(9),
                "credit",
                "Amazon Marketplace refund",
                "Shopping",
                2965,
                Some(-29),
                false,
            );
            add(
                day(12),
                "cash",
                "Harbor Cash Back",
                "Rewards",
                1865,
                None,
                false,
            );
            add(day(12), "credit", "RideCo", "", -2200, None, true);
        }
    }
    ledger
}
