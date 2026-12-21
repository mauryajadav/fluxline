use super::*;
use crate::investments::{Holding, Observation};

#[derive(Deserialize, Serialize, PartialEq, Clone)]
pub(super) struct Manual {
    name: String,
    institution: String,
    kind: String,
    mask: String,
    currency: String,
    balance: Option<i64>,
    limit: Option<i64>,
}
#[derive(Deserialize, Serialize, PartialEq, Clone)]
pub(super) struct Imported {
    account: String,
    merchant: String,
    date: String,
    amount: i64,
    currency: String,
    hint: Option<String>,
    points: Option<i64>,
    columns: Option<std::collections::BTreeMap<String, String>>,
}

#[derive(Deserialize, Serialize, PartialEq, Clone)]
#[serde(rename_all = "lowercase")]
pub(super) enum Record {
    Goal { value: ledger::Goal },
    Reward { value: Reward },
    Rule { value: Rule },
    Rollover { value: String },
    Account { value: Manual },
    Csv { value: Imported },
    Valuation { account: String, value: Observation },
    Holdings { date: String, rows: Vec<Holding> },
    Points { value: i64 },
}

fn currency(code: &str) -> bool {
    code.len() == 3 && code.bytes().all(|b| b.is_ascii_uppercase())
}
fn valid_day(day: &str) -> bool {
    parse_date(day).is_ok_and(|d| d <= chrono::Local::now().date_naive())
}
impl Record {
    pub(super) fn kind(&self) -> &'static str {
        match self {
            Self::Goal { .. } => "goal",
            Self::Reward { .. } => "reward",
            Self::Rule { .. } => "rule",
            Self::Rollover { .. } => "rollover",
            Self::Account { .. } => "account",
            Self::Csv { .. } => "csv",
            Self::Valuation { .. } => "valuation",
            Self::Holdings { .. } => "holdings",
            Self::Points { .. } => "points",
        }
    }
    pub(super) fn valid(&self, id: &str) -> bool {
        let money = 100_000_000_000_000_i64;
        match self {
            Self::Goal { value: g } => {
                g.id == id
                    && !g.name.trim().is_empty()
                    && g.name.len() <= 100
                    && (1..=100_000_000_000).contains(&g.target)
                    && (0..=100_000_000_000).contains(&g.saved)
                    && g.due.as_ref().is_none_or(|d| parse_date(d).is_ok())
            }
            Self::Reward { value: r } => {
                r.account == id
                    && !r.program.trim().is_empty()
                    && r.program.len() <= 100
                    && (0..=1_000_000_000).contains(&r.points)
                    && parse_date(&r.as_of).is_ok()
            }
            Self::Rule { value: r } => valid_rule(r, 1) || valid_rule(r, -1),
            Self::Rollover { value: m } => {
                CATEGORIES.contains(&id) && m.len() == 7 && parse_date(&format!("{m}-01")).is_ok()
            }
            Self::Account { value: a } => {
                id.starts_with("local:")
                    && !a.name.trim().is_empty()
                    && a.name.len() <= 100
                    && a.institution.len() <= 100
                    && matches!(
                        a.kind.as_str(),
                        "checking" | "savings" | "credit" | "loan" | "investment" | "other"
                    )
                    && a.mask.len() <= 4
                    && a.mask.bytes().all(|b| b.is_ascii_digit())
                    && currency(&a.currency)
                    && a.balance.is_none_or(|v| (-money..=money).contains(&v))
                    && a.limit.is_none_or(|v| (0..=money).contains(&v))
            }
            Self::Csv { value: r } => {
                id.starts_with("csv:")
                    && id.len() == 68
                    && !r.merchant.trim().is_empty()
                    && r.merchant.len() <= 500
                    && parse_date(&r.date).is_ok()
                    && currency(&r.currency)
                    && r.amount != 0
                    && (-money..=money).contains(&r.amount)
                    && r.hint.as_ref().is_none_or(|c| {
                        CATEGORIES.contains(&c.as_str())
                            || ledger::INCOME_CATEGORIES.contains(&c.as_str())
                    })
            }
            Self::Valuation { account, value: v } => {
                id == format!("{}:{}", account, v.date)
                    && valid_day(&v.date)
                    && (0..=money).contains(&v.value)
                    && [
                        v.flow,
                        v.interest,
                        v.dividends,
                        v.unrealized.unwrap_or(0),
                        v.realized.unwrap_or(0),
                    ]
                    .iter()
                    .all(|v| (-money..=money).contains(v))
                    && v.benchmark.is_none_or(|n| n.is_finite() && n > 0.0)
            }
            Self::Holdings { date, rows } => {
                valid_day(date)
                    && (1..=10000).contains(&rows.len())
                    && rows.iter().all(|h| {
                        !h.symbol.is_empty()
                            && h.symbol.len() <= 100
                            && !h.asset_class.is_empty()
                            && h.asset_class.len() <= 100
                            && (0..=money).contains(&h.value)
                    })
            }
            Self::Points { value } => (-1_000_000_000..=1_000_000_000).contains(value),
        }
    }
    fn current(&self, l: &Ledger, id: &str) -> Option<Self> {
        Some(match self {
            Self::Goal { .. } => Self::Goal {
                value: l.goals.iter().find(|g| g.id == id)?.clone(),
            },
            Self::Reward { .. } => Self::Reward {
                value: l.rewards.iter().find(|r| r.account == id)?.clone(),
            },
            Self::Rule { .. } => Self::Rule {
                value: l.rules.get(id)?.clone(),
            },
            Self::Rollover { .. } => Self::Rollover {
                value: l.rollover.get(id)?.clone(),
            },
            Self::Account { .. } => {
                let a = l.accounts.iter().find(|a| a.id == id)?;
                Self::Account {
                    value: Manual {
                        name: a.name.clone(),
                        kind: a.kind.clone(),
                        institution: a.institution.clone(),
                        mask: a.mask.clone(),
                        currency: a.currency.clone(),
                        limit: a.limit,
                        balance: a.balance,
                    },
                }
            }
            Self::Csv { .. } => {
                let t = l.transactions.iter().find(|t| t.id == id)?;
                Self::Csv {
                    value: Imported {
                        account: t.account.clone(),
                        merchant: t.merchant.clone(),
                        amount: t.amount,
                        date: t.date.clone(),
                        currency: t.currency.clone(),
                        hint: t.hint.clone(),
                        points: t.points,
                        columns: None,
                    },
                }
            }
            Self::Valuation { account, value } => Self::Valuation {
                account: account.clone(),
                value: l
                    .investments
                    .get(account)?
                    .iter()
                    .find(|r| r.date == value.date)?
                    .clone(),
            },
            Self::Holdings { .. } => {
                let (date, rows) = l.holdings.get(id)?;
                Self::Holdings {
                    date: date.clone(),
                    rows: rows.clone(),
                }
            }
            Self::Points { .. } => Self::Points {
                value: l.transactions.iter().find(|t| t.id == id)?.points?,
            },
        })
    }
    pub(super) fn merge(
        &self,
        l: &mut Ledger,
        id: &str,
        before: Option<&Self>,
        after: Option<&Self>,
    ) -> bool {
        let mut current = self.current(l, id);
        // Extra CSV columns are display metadata, not part of import identity.
        if let (Some(Self::Csv { value: existing }), Some(Self::Csv { value: incoming })) =
            (&mut current, after)
        {
            existing.columns.clone_from(&incoming.columns);
        }
        if current.as_ref() == after {
            return true;
        }
        if current.as_ref() != before {
            return false;
        }
        match after {
            None if self.kind() == "rule" => {
                l.rules.remove(id);
            }
            None if self.kind() == "rollover" => {
                l.rollover.remove(id);
            }
            None => return false,
            Some(Self::Rule { value }) => {
                l.rules.insert(id.into(), value.clone());
            }
            Some(Self::Rollover { value }) => {
                l.rollover.insert(id.into(), value.clone());
            }
            Some(Self::Goal { value }) => {
                l.goals.retain(|g| g.id != id);
                l.goals.push(value.clone());
            }
            Some(Self::Reward { value }) => {
                if !l.accounts.iter().any(|a| a.id == id && a.kind == "credit") {
                    return false;
                }
                l.rewards.retain(|r| r.account != id);
                l.rewards.push(value.clone());
            }
            Some(Self::Account { value: a }) => {
                if l.accounts
                    .iter()
                    .any(|old| old.id == id && old.currency != a.currency)
                    && l.transactions.iter().any(|t| t.account == id)
                {
                    return false;
                }
                l.accounts.retain(|old| old.id != id);
                l.accounts.push(Account {
                    id: id.into(),
                    name: a.name.clone(),
                    kind: a.kind.clone(),
                    mask: a.mask.clone(),
                    institution: a.institution.clone(),
                    balance: a.balance,
                    limit: a.limit,
                    currency: a.currency.clone(),
                    balance_at: Some(stamp()),
                    ..Default::default()
                });
                l.capture_balances(balance_day(false));
            }
            Some(Self::Csv { value: t }) => {
                if before.is_some() || !l.accounts.iter().any(|a| a.id == t.account) {
                    return false;
                }
                l.transactions.push(ledger::Transaction {
                    id: id.into(),
                    account: t.account.clone(),
                    date: t.date.clone(),
                    merchant: t.merchant.clone(),
                    original: t.merchant.clone(),
                    currency: t.currency.clone(),
                    amount: t.amount,
                    points: t.points,
                    hint: t.hint.clone(),
                    source: "CSV".into(),
                    raw: t.columns.as_ref().map_or(Value::Null, |cols| {
                        Value::Object(
                            cols.iter()
                                .filter(|(k, _)| ledger::safe_source_key(k))
                                .map(|(k, v)| (k.clone(), Value::String(v.clone())))
                                .collect(),
                        )
                    }),
                    ..Default::default()
                });
                l.imported = Some(stamp());
            }
            Some(Self::Valuation { account, value }) => {
                if investment_account(l, account).is_err() {
                    return false;
                }
                let entries = l.investments.entry(account.clone()).or_default();
                match entries.binary_search_by_key(&&value.date, |v| &v.date) {
                    Ok(index) => entries[index] = value.clone(),
                    Err(index) => entries.insert(index, value.clone()),
                }
            }
            Some(Self::Holdings { date, rows }) => {
                if investment_account(l, id).is_err()
                    || l.holdings.get(id).is_some_and(|(old, _)| old > date)
                {
                    return false;
                }
                l.holdings.insert(id.into(), (date.clone(), rows.clone()));
            }
            Some(Self::Points { value }) => {
                let Some(row) = l.transactions.iter_mut().find(|t| t.id == id) else {
                    return false;
                };
                row.points = Some(*value);
            }
        }
        true
    }
}
