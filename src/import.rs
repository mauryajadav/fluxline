use crate::ledger::{
    Account, CATEGORIES, INCOME_CATEGORIES, Ledger, Transaction, parse_date, stamp,
};
use anyhow::{Result, anyhow, bail};
use serde::Deserialize;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::collections::HashMap;

#[derive(Deserialize)]
pub struct Import {
    pub csv: String,
    pub account: String,
    pub outflows_positive: Option<bool>,
}

pub fn cents(input: &str) -> Result<i64> {
    let input = input.trim();
    let cleaned = input.strip_prefix('$').unwrap_or(input);
    let (negative, value) = if cleaned.starts_with('(') && cleaned.ends_with(')') {
        (true, &cleaned[1..cleaned.len() - 1])
    } else if let Some(v) = cleaned.strip_prefix('-') {
        (true, v)
    } else {
        (false, cleaned.strip_prefix('+').unwrap_or(cleaned))
    };
    let value = if input.starts_with('$') {
        value
    } else {
        value.strip_prefix('$').unwrap_or(value)
    };
    // A single comma followed by one or two digits is a decimal separator.
    let normalized;
    if let Some((left, right)) = value.split_once(',') {
        if !left.is_empty()
            && (1..=2).contains(&right.len())
            && right.bytes().all(|b| b.is_ascii_digit())
        {
            if !left.bytes().all(|b| b.is_ascii_digit()) {
                bail!("Invalid decimal amount");
            }
            normalized = format!("{left}.{right}");
        } else {
            let whole = value.split('.').next().unwrap_or_default();
            let mut groups = whole.split(',');
            if !(1..=3).contains(&groups.next().unwrap_or_default().len())
                || groups.any(|group| group.len() != 3)
                || value
                    .split_once('.')
                    .is_some_and(|(_, fraction)| fraction.contains(','))
            {
                bail!("Invalid thousands grouping");
            }
            normalized = value.replace(',', "");
        }
    } else {
        normalized = value.to_owned();
    }
    let value = normalized.as_str();
    let (whole, fraction) = value.split_once('.').unwrap_or((value, ""));
    if whole.is_empty()
        || !whole
            .bytes()
            .chain(fraction.bytes())
            .all(|b| b.is_ascii_digit())
        || value.ends_with('.')
        || fraction.len() > 2
    {
        bail!("Invalid dollar amount");
    }
    let total = whole
        .parse::<i64>()?
        .checked_mul(100)
        .and_then(|w| {
            let f = fraction.parse::<i64>().unwrap_or(0) * if fraction.len() == 1 { 10 } else { 1 };
            w.checked_add(f)
        })
        .filter(|v| *v <= 100_000_000_000_000)
        .ok_or_else(|| anyhow!("Amount is out of range"))?;
    Ok(if negative { -total } else { total })
}

pub fn apply(ledger: &mut Ledger, input: Import, write: bool) -> Result<Value> {
    let account: &Account = ledger
        .accounts
        .iter()
        .find(|a| a.id == input.account)
        .ok_or_else(|| anyhow!("Choose an account"))?;
    let mut reader = csv::ReaderBuilder::new()
        .trim(csv::Trim::All)
        .from_reader(input.csv.as_bytes());
    let headers = reader.headers()?.clone();
    let normalized: Vec<_> = headers
        .iter()
        .map(|s| {
            s.trim_start_matches('\u{feff}')
                .to_lowercase()
                .replace([' ', '-'], "_")
        })
        .collect();
    let column = |aliases: &[&str]| {
        aliases
            .iter()
            .find_map(|name| normalized.iter().position(|s| s == name))
    };
    let date_i = column(&["date", "transaction_date", "posting_date", "post_date"])
        .ok_or_else(|| anyhow!("CSV needs a Date column"))?;
    let name_i = column(&["description", "merchant", "name", "payee"])
        .ok_or_else(|| anyhow!("CSV needs a Description or Merchant column"))?;
    let amount_i = column(&["amount", "transaction_amount"]);
    let debit_i = column(&["debit", "withdrawal"]);
    let credit_i = column(&["credit", "deposit"]);
    if amount_i.is_none() && debit_i.is_none() && credit_i.is_none() {
        bail!("CSV needs Amount or Debit/Credit columns");
    }
    let id_i = column(&["transaction_id", "id", "reference"]);
    let cat_i = column(&["category"]);
    let points_i = column(&["points", "reward_points"]);
    let currency_i = column(&["currency"]);
    let mut occurrences: HashMap<String, u32> = HashMap::new();
    let mut transactions = Vec::new();
    let mut errors = Vec::new();
    let mut duplicates = 0;
    let existing: std::collections::HashSet<_> =
        ledger.transactions.iter().map(|t| t.id.as_str()).collect();
    let mut batch = std::collections::HashSet::new();
    for (n, record) in reader.records().enumerate() {
        if n >= 50_000 {
            bail!("A CSV can contain up to 50,000 transactions");
        }
        let row = (|| -> Result<Transaction> {
            let record = record?;
            let at = |i: Option<usize>| i.and_then(|i| record.get(i)).filter(|s| !s.is_empty());
            let raw_date = at(Some(date_i)).ok_or_else(|| anyhow!("Missing date"))?;
            let date = parse_date(raw_date)
                .or_else(|_| {
                    chrono::NaiveDate::parse_from_str(raw_date, "%m/%d/%Y")
                        .map_err(anyhow::Error::from)
                })
                .map_err(|_| anyhow!("Use YYYY-MM-DD or MM/DD/YYYY dates"))?
                .to_string();
            let merchant = at(Some(name_i))
                .ok_or_else(|| anyhow!("Missing description"))?
                .to_string();
            if merchant.len() > 500 {
                bail!("Description is too long");
            }
            let amount = if let Some(i) = amount_i {
                cents(at(Some(i)).ok_or_else(|| anyhow!("Missing amount"))?)?
                    * if input.outflows_positive.unwrap_or(false) {
                        -1
                    } else {
                        1
                    }
            } else {
                at(credit_i).map(cents).transpose()?.unwrap_or(0).abs()
                    - at(debit_i).map(cents).transpose()?.unwrap_or(0).abs()
            };
            if amount == 0 {
                bail!("Amount must be nonzero");
            }
            let currency = at(currency_i).unwrap_or(&account.currency).to_uppercase();
            if currency.len() != 3 || !currency.bytes().all(|c| c.is_ascii_uppercase()) {
                bail!("Use a three-letter currency code");
            }
            let hint = at(cat_i)
                .and_then(|s| {
                    let income = INCOME_CATEGORIES.iter().filter(|_| amount > 0);
                    CATEGORIES
                        .iter()
                        .chain(income)
                        .find(|k| s.eq_ignore_ascii_case(k))
                })
                .map(|s| s.to_string());
            let points = at(points_i)
                .map(str::parse::<i64>)
                .transpose()
                .map_err(|_| anyhow!("Points must be an integer"))?;
            let key = if let Some(id) = at(id_i) {
                format!("id:{id}")
            } else {
                let signature = serde_json::to_string(&(&date, &merchant, amount, &currency))?;
                let count = occurrences.entry(signature.clone()).or_default();
                *count += 1;
                format!("entry:{signature}:{count}")
            };
            let id = format!(
                "csv:{:x}",
                Sha256::digest(format!("{}\0{key}", input.account))
            );
            let raw = Value::Object(
                headers
                    .iter()
                    .zip(record.iter())
                    .filter(|(k, _)| crate::ledger::safe_source_key(k))
                    .map(|(k, v)| (k.to_string(), json!(v)))
                    .collect(),
            );
            Ok(Transaction {
                id,
                account: input.account.clone(),
                date,
                merchant: merchant.clone(),
                original: merchant,
                amount,
                currency,
                source: "CSV".into(),
                hint,
                raw,
                points,
                ..Transaction::default()
            })
        })();
        match row {
            Ok(t) if !existing.contains(t.id.as_str()) && batch.insert(t.id.clone()) => {
                transactions.push(t)
            }
            Ok(_) => duplicates += 1,
            Err(e) if errors.len() < 20 => errors.push(format!("Row {} · {e}", n + 2)),
            Err(_) => (),
        }
    }
    let preview: Vec<_> = transactions.iter().take(5).map(|t| json!({"date":t.date,"merchant":t.merchant,"amount":t.amount,"currency":t.currency})).collect();
    let inserted = transactions.len();
    let saved = write && errors.is_empty() && inserted > 0;
    if saved {
        ledger.transactions.extend(transactions);
        ledger.imported = Some(stamp());
    }
    Ok(
        json!({"inserted":inserted,"duplicates":duplicates,"errors":errors,"preview":preview,"saved":saved}),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn parses_signed_cents() {
        assert_eq!(cents("($1,222.30)").unwrap(), -122230);
        assert_eq!(cents("4.2").unwrap(), 420);
        assert_eq!(cents("12,34").unwrap(), 1234);
        assert_eq!(cents("-$1,234,567.89").unwrap(), -123456789);
        assert_eq!(cents("(12,3)").unwrap(), -1230);
        for bad in ["11.999", "1,23,456", "1,2.34", "12.3,4", "1$2", "1.", "1,"] {
            assert!(cents(bad).is_err(), "{bad}");
        }
    }
    #[test]
    fn quoted_decimal_comma_is_exact_and_invalid_rows_prevent_partial_import() {
        let mut ledger = Ledger {
            accounts: vec![Account {
                id: "a".into(),
                currency: "USD".into(),
                ..Account::default()
            }],
            ..Ledger::default()
        };
        let input = |suffix: &str| Import {
            account: "a".into(),
            outflows_positive: None,
            csv: format!("Date,Description,Amount\n2026-11-02,Cafe,\"-12,34\"{suffix}"),
        };
        let result = apply(&mut ledger, input("\n2026-11-03,Store,12,34"), true).unwrap();
        assert_eq!(result["saved"], false);
        assert!(ledger.transactions.is_empty());
        apply(&mut ledger, input(""), true).unwrap();
        assert_eq!(ledger.transactions[0].amount, -1234);
    }

    #[test]
    fn reimport_is_idempotent_and_keeps_legit_identical_rows() {
        let mut l = Ledger {
            accounts: vec![Account {
                id: "a".into(),
                currency: "USD".into(),
                ..Account::default()
            }],
            ..Ledger::default()
        };
        let input = || Import {
            account: "a".into(),
            outflows_positive: Some(false),
            csv: "Date,Description,Amount\n2026-11-02,Cafe,-1.50\n2026-11-02,Cafe,-1.50".into(),
        };
        assert_eq!(apply(&mut l, input(), true).unwrap()["inserted"], 2);
        assert_eq!(apply(&mut l, input(), true).unwrap()["duplicates"], 2);
        assert_eq!(l.transactions.len(), 2);
    }
}
