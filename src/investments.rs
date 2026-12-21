use crate::{import::cents, ledger::parse_date};
use anyhow::{Result, bail};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;

#[derive(PartialEq, Clone, Serialize, Deserialize)]
pub struct Observation {
    pub date: String,
    pub value: i64,
    pub flow: i64,
    pub benchmark: Option<f64>,
    pub dividends: i64,
    pub interest: i64,
    pub realized: Option<i64>,
    pub unrealized: Option<i64>,
}

#[derive(PartialEq, Clone, Serialize, Deserialize)]
pub struct Holding {
    pub symbol: String,
    pub asset_class: String,
    pub value: i64,
}

pub fn parse_holdings(input: &str) -> Result<Vec<Holding>> {
    #[derive(Deserialize)]
    struct Row {
        symbol: String,
        asset_class: String,
        value: String,
    }
    let mut csv = csv::ReaderBuilder::new()
        .trim(csv::Trim::All)
        .from_reader(input.as_bytes());
    let mut holdings = Vec::new();
    for row in csv.deserialize::<Row>() {
        let row = row?;
        let value = cents(&row.value)?;
        if row.symbol.is_empty()
            || row.symbol.len() > 100
            || row.asset_class.is_empty()
            || row.asset_class.len() > 100
            || value < 0
            || holdings.len() >= 10000
        {
            bail!("Provide a symbol, asset class and nonnegative USD value. Limit 10,000 holdings");
        }
        holdings.push(Holding {
            symbol: row.symbol,
            asset_class: row.asset_class,
            value,
        });
    }
    if holdings.is_empty() {
        bail!("CSV requires symbol, asset_class and value columns with at least one holding");
    }
    Ok(holdings)
}

pub fn parse(csv: &str) -> Result<Vec<Observation>> {
    let mut reader = csv::ReaderBuilder::new()
        .trim(csv::Trim::All)
        .flexible(true)
        .from_reader(csv.as_bytes());
    let headers = reader.headers()?.clone();
    if !["date", "value", "flow"]
        .iter()
        .all(|name| headers.iter().any(|h| h == *name))
    {
        bail!("CSV requires date, value, and flow columns");
    }
    let mut dates = HashSet::new();
    let mut rows = Vec::new();
    for row in reader.records() {
        let row = row?;
        let get = |name| {
            headers
                .iter()
                .position(|h| h == name)
                .and_then(|i| row.get(i))
                .filter(|s| !s.is_empty())
        };
        let amount = |name| get(name).map(cents).transpose();
        let date = get("date").unwrap_or_default().to_owned();
        parse_date(&date)?;
        if !dates.insert(date.clone())
            || date > chrono::Local::now().date_naive().to_string()
            || dates.len() > 20000
        {
            bail!("Each row needs a unique date through today. Limit 20,000 rows per import");
        }
        let value = amount("value")?
            .filter(|v| *v >= 0)
            .ok_or_else(|| anyhow::anyhow!("Value must be nonnegative"))?;
        let flow = amount("flow")?.ok_or_else(|| {
            anyhow::anyhow!("Set flow to 0 on dates without deposits or withdrawals")
        })?;
        let benchmark = get("benchmark").map(|s| s.parse::<f64>()).transpose()?;
        if benchmark.is_some_and(|n| !n.is_finite() || n <= 0.0) {
            bail!("Benchmark must be a positive index value");
        }
        rows.push(Observation {
            date,
            value,
            flow,
            benchmark,
            dividends: amount("dividends")?.unwrap_or(0),
            interest: amount("interest")?.unwrap_or(0),
            realized: amount("realized")?,
            unrealized: amount("unrealized")?,
        });
    }
    if rows.is_empty() {
        bail!("No investment observations found");
    }
    Ok(rows)
}
