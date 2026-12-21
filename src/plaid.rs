use crate::ledger::{Account, Item, Transaction, stamp};
use anyhow::{Result, anyhow, bail};
use reqwest::Client;
use serde_json::{Value, json};
use std::{
    collections::{HashMap, HashSet},
    env,
    time::Duration,
};

#[derive(Clone)]
pub struct Plaid {
    client: Client,
    pub environment: String,
    id: String,
    secret: String,
    countries: Vec<String>,
    redirect: Option<String>,
    liabilities: bool,
}
pub struct Delta {
    pub cursor: String,
    pub status: Option<String>,
    pub accounts: Vec<Account>,
    pub upsert: Vec<Transaction>,
    pub removed: HashSet<String>,
    pub pending: HashMap<String, String>,
}
fn string(v: &Value, key: &str) -> String {
    v[key].as_str().unwrap_or_default().into()
}
fn values(value: &Value) -> impl Iterator<Item = &Value> {
    value.as_array().into_iter().flatten()
}
fn cents(value: &Value) -> Option<i64> {
    value
        .as_f64()
        .filter(|f| f.is_finite() && f.abs() <= 1e12)
        .map(|f| (f * 100.0).round() as i64)
}
fn hosted_result(reply: &Value, update: bool) -> Value {
    let mut finished = false;
    for session in values(&reply["link_sessions"]) {
        let legacy = &session["on_success"];
        if update
            && (!legacy.is_null()
                || values(&session["events"]).any(|e| e["event_name"] == "HANDOFF"))
        {
            return json!({"status":"ready"});
        }
        if let Some(result) = values(&session["results"]["item_add_results"])
            .find(|item| item["public_token"].is_string())
        {
            return json!({"status":"ready", "public_token":result["public_token"], "institution":result["institution"]["name"]});
        }
        if legacy["public_token"].is_string() {
            return json!({"status":"ready", "public_token":legacy["public_token"], "institution":legacy["metadata"]["institution"]["name"]});
        }
        finished |= session["finished_at"].is_string();
    }
    json!({"status":if finished {"closed"} else {"waiting"}})
}
fn key(item: &str, id: &str) -> String {
    format!("plaid:{item}:{id}")
}
impl Plaid {
    // The native pairing key alone must never authorize bank management.
    pub fn verifies_bank_request(&self, body: &[u8], proof: &[u8]) -> bool {
        let key = ring::hmac::Key::new(ring::hmac::HMAC_SHA256, self.secret.as_bytes());
        ring::hmac::verify(&key, body, proof).is_ok()
    }
    pub fn load() -> Result<Option<Self>> {
        let id = env::var("PLAID_CLIENT_ID").unwrap_or_default();
        let secret = env::var("PLAID_SECRET").unwrap_or_default();
        if id.is_empty() && secret.is_empty() {
            return Ok(None);
        }
        if id.is_empty() || secret.is_empty() {
            bail!("Set both PLAID_CLIENT_ID and PLAID_SECRET");
        }
        let environment = env::var("PLAID_ENV").unwrap_or_else(|_| "sandbox".into());
        if !["sandbox", "production"].contains(&environment.as_str()) {
            bail!("PLAID_ENV must be sandbox or production");
        }
        let countries = env::var("PLAID_COUNTRY_CODES")
            .unwrap_or_else(|_| "US".into())
            .split(',')
            .map(|s| s.trim().to_uppercase())
            .collect();
        let redirect = env::var("PLAID_REDIRECT_URI")
            .ok()
            .filter(|s| !s.is_empty());
        let liabilities = env::var("PLAID_LIABILITIES").is_ok_and(|v| v == "true");
        let client = Client::builder()
            .connect_timeout(Duration::from_secs(10))
            .timeout(Duration::from_secs(40))
            .build()?;
        Ok(Some(Self {
            client,
            environment,
            id,
            secret,
            countries,
            redirect,
            liabilities,
        }))
    }
    async fn call(&self, route: &str, mut payload: Value) -> Result<Value> {
        payload["client_id"] = json!(self.id);
        payload["secret"] = json!(self.secret);
        let response = self
            .client
            .post(format!("https://{}.plaid.com{route}", self.environment))
            .json(&payload)
            .send()
            .await?;
        let status = response.status();
        let data: Value = response.json().await?;
        if !status.is_success() {
            bail!(
                "{} · {}",
                data["error_code"].as_str().unwrap_or("PLAID_ERROR"),
                data["display_message"]
                    .as_str()
                    .or(data["error_message"].as_str())
                    .unwrap_or("Provider request failed")
            );
        }
        Ok(data)
    }
    pub async fn link(&self, update: Option<&Item>) -> Result<Value> {
        let mut payload = json!({"client_name":"Fluxline","user":{"client_user_id":"fluxline-owner"},
            "country_codes":self.countries,"language":"en"});
        if let Some(item) = update {
            self.check_environment(item)?;
            payload["access_token"] = json!(item.access);
        } else {
            payload["products"] = json!(["transactions"]);
            payload["transactions"] = json!({"days_requested":730});
            if self.liabilities {
                payload["optional_products"] = json!(["liabilities"]);
            }
        }
        if self.environment == "production" {
            payload["hosted_link"] = json!({});
        }
        if let Some(uri) = &self.redirect {
            payload["redirect_uri"] = json!(uri);
        }
        let reply = self.call("/link/token/create", payload).await?;
        Ok(json!({"token": reply["link_token"], "hosted_url": reply["hosted_link_url"]}))
    }
    pub async fn hosted_status(&self, token: &str, update: bool) -> Result<Value> {
        let reply = self
            .call("/link/token/get", json!({"link_token":token}))
            .await?;
        Ok(hosted_result(&reply, update))
    }
    pub async fn exchange(&self, token: &str, institution: String) -> Result<Item> {
        let result = self
            .call("/item/public_token/exchange", json!({"public_token":token}))
            .await?;
        let id = string(&result, "item_id");
        let access = string(&result, "access_token");
        if id.is_empty() || access.is_empty() {
            bail!("Plaid omitted the Item credentials");
        }
        Ok(Item {
            id,
            access,
            institution,
            environment: self.environment.clone(),
            ..Item::default()
        })
    }
    pub async fn disconnect(&self, item: &Item) -> Result<()> {
        self.check_environment(item)?;
        self.call("/item/remove", json!({"access_token":item.access}))
            .await?;
        Ok(())
    }
    fn check_environment(&self, item: &Item) -> Result<()> {
        if item.environment != self.environment {
            bail!("This connection belongs to Plaid {}", item.environment);
        }
        Ok(())
    }
    pub async fn sync(&self, item: &Item) -> Result<Delta> {
        self.check_environment(item)?;
        let mut attempts = 0;
        let mut delta = loop {
            match self.pages(item).await {
                Err(e)
                    if e.to_string()
                        .contains("TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION")
                        && attempts < 2 =>
                {
                    attempts += 1
                }
                result => break result?,
            }
        };
        let accounts = self
            .call("/accounts/get", json!({"access_token":item.access}))
            .await
            .ok();
        let liabilities = if self.liabilities {
            self.call("/liabilities/get", json!({"access_token":item.access}))
                .await
                .ok()
        } else {
            None
        };
        let records = liabilities.as_ref().map_or_else(HashMap::new, |v| {
            values(&v["liabilities"]["credit"])
                .map(|a| (string(a, "account_id"), a.clone()))
                .collect()
        });
        if let Some(v) = accounts {
            delta.accounts = values(&v["accounts"])
                .map(|v| self.account(item, v))
                .collect();
        }
        for account in &mut delta.accounts {
            account.liability = records
                .get(account.id.rsplit(':').next().unwrap_or(""))
                .cloned();
        }
        Ok(delta)
    }
    async fn pages(&self, item: &Item) -> Result<Delta> {
        let mut delta = Delta {
            cursor: item.cursor.clone(),
            status: None,
            accounts: vec![],
            upsert: vec![],
            removed: HashSet::new(),
            pending: HashMap::new(),
        };
        let mut accounts = HashMap::new();
        for _ in 0..1000 {
            let value = self.call("/transactions/sync", json!({"access_token":item.access,"cursor":delta.cursor,"count":500,"options":{"include_original_description":true}})).await?;
            for v in values(&value["accounts"]) {
                let account = self.account(item, v);
                accounts.insert(account.id.clone(), account);
            }
            delta.status = value["transactions_update_status"]
                .as_str()
                .map(str::to_string)
                .or(delta.status);
            for v in values(&value["added"]).chain(values(&value["modified"])) {
                let id = key(&item.id, &string(v, "transaction_id"));
                if let Some(pending) = v["pending_transaction_id"].as_str() {
                    delta.pending.insert(id.clone(), key(&item.id, pending));
                }
                let mut raw = v.clone();
                if let Some(obj) = raw.as_object_mut() {
                    obj.remove("check_number");
                }
                let transaction = Transaction {
                    id,
                    account: key(&item.id, &string(v, "account_id")),
                    date: string(v, "date"),
                    authorized: v["authorized_date"].as_str().map(str::to_string),
                    merchant: v["merchant_name"]
                        .as_str()
                        .or(v["name"].as_str())
                        .unwrap_or("Unknown merchant")
                        .into(),
                    original: v["original_description"]
                        .as_str()
                        .or(v["name"].as_str())
                        .unwrap_or("")
                        .into(),
                    amount: -cents(&v["amount"])
                        .ok_or_else(|| anyhow!("Plaid supplied an invalid transaction amount"))?,
                    currency: v["iso_currency_code"]
                        .as_str()
                        .or(v["unofficial_currency_code"].as_str())
                        .unwrap_or("UNKNOWN")
                        .into(),
                    pending: v["pending"].as_bool().unwrap_or(false),
                    source: "Plaid".into(),
                    raw,
                    ..Transaction::default()
                };
                delta.upsert.push(transaction);
            }
            for v in values(&value["removed"]) {
                delta
                    .removed
                    .insert(key(&item.id, &string(v, "transaction_id")));
            }
            let next = value["next_cursor"]
                .as_str()
                .unwrap_or(&delta.cursor)
                .to_string();
            if value["has_more"] != true {
                delta.cursor = next;
                delta.accounts = accounts.into_values().collect();
                return Ok(delta);
            }
            if next == delta.cursor {
                bail!("Plaid pagination did not advance");
            }
            delta.cursor = next;
        }
        bail!("Plaid pagination exceeded the supported page limit")
    }
    fn account(&self, item: &Item, v: &Value) -> Account {
        let b = &v["balances"];
        let kind = match (v["type"].as_str(), v["subtype"].as_str()) {
            (Some("credit"), _) => "credit",
            (Some("loan"), _) => "loan",
            (Some("investment" | "brokerage"), _) => "investment",
            (_, Some("checking")) => "checking",
            (_, Some("savings" | "money market" | "cd")) => "savings",
            _ => "other",
        };
        Account {
            id: key(&item.id, &string(v, "account_id")),
            name: string(v, "name"),
            institution: item.institution.clone(),
            kind: kind.into(),
            mask: string(v, "mask"),
            currency: b["iso_currency_code"].as_str().unwrap_or("UNKNOWN").into(),
            balance: cents(&b["current"]),
            available: cents(&b["available"]),
            limit: cents(&b["limit"]),
            balance_at: b["last_updated_datetime"]
                .as_str()
                .map(str::to_string)
                .or_else(|| Some(stamp())),
            liability: None,
        }
    }
}
