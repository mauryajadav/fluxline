mod import;
mod investments;
mod ledger;
mod native;
mod plaid;
mod tailnet;

use anyhow::{Result, anyhow, bail};
use axum::{
    Json, Router,
    extract::{DefaultBodyLimit, State},
    http::{HeaderMap, HeaderValue, Request, StatusCode, header},
    middleware::{self, Next},
    response::{IntoResponse, Redirect, Response},
    routing::{get, post},
};
use ledger::{
    Account, CATEGORIES, Ledger, Reward, Rule, demo, learning_key, parse_date, stamp, valid_rule,
};
use plaid::{Delta, Plaid};
use rusqlite::{Connection, params};
use serde::Deserialize;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::{
    collections::{HashMap, HashSet},
    env, fs,
    net::Ipv4Addr,
    os::unix::fs::{DirBuilderExt, PermissionsExt},
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    time::Duration,
};
use tokio::net::TcpListener;
use tower_http::{services::ServeDir, set_header::SetResponseHeaderLayer};
use uuid::Uuid;

#[derive(Clone)]
struct App(Arc<Inner>);
struct Inner {
    db: Mutex<Connection>,
    bank_requests: Mutex<HashMap<String, i64>>,
    plaid: Option<Plaid>,
    sync: tokio::sync::Mutex<()>,
    demo: bool,
}
#[derive(Debug)]
struct ApiError(StatusCode, String);
type ApiResult = Result<Json<Value>, ApiError>;
impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (self.0, Json(json!({"error":self.1}))).into_response()
    }
}
fn bad(e: impl ToString) -> ApiError {
    ApiError(StatusCode::BAD_REQUEST, e.to_string())
}
fn internal(e: impl ToString) -> ApiError {
    eprintln!("Ledger storage operation failed: {}", e.to_string());
    ApiError(
        StatusCode::INTERNAL_SERVER_ERROR,
        "Could not save or read the ledger.".into(),
    )
}
fn unauthorized() -> ApiError {
    ApiError(
        StatusCode::UNAUTHORIZED,
        "Enter a valid pairing key from your Mac.".into(),
    )
}
fn provider(e: impl ToString) -> ApiError {
    ApiError(StatusCode::BAD_GATEWAY, e.to_string())
}
fn ok(value: Value) -> ApiResult {
    Ok(Json(value))
}

impl App {
    fn open(path: &Path, demo_profile: bool) -> Result<Self> {
        let mut dir = fs::DirBuilder::new();
        dir.recursive(true).mode(0o700).create(path)?;
        fs::set_permissions(path, fs::Permissions::from_mode(0o700))?;
        let file = path.join("ledger.sqlite");
        let db = Connection::open(&file)?;
        fs::set_permissions(&file, fs::Permissions::from_mode(0o600))?;
        db.execute_batch("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL;
            CREATE TABLE IF NOT EXISTS ledger (id INTEGER PRIMARY KEY CHECK(id=1), body TEXT NOT NULL);")?;
        let ledger = if demo_profile {
            demo()
        } else {
            Ledger {
                updated: stamp(),
                ..Ledger::default()
            }
        };
        db.execute(
            "INSERT OR IGNORE INTO ledger VALUES (1, ?1)",
            [serde_json::to_string(&ledger)?],
        )?;
        let app = Self(Arc::new(Inner {
            db: Mutex::new(db),
            bank_requests: Mutex::new(HashMap::new()),
            plaid: if demo_profile { None } else { Plaid::load()? },
            sync: tokio::sync::Mutex::new(()),
            demo: demo_profile,
        }));
        if app.read()?.balance_history.is_empty() {
            app.change(|ledger| {
                ledger.capture_balances(balance_day(demo_profile));
                Ok(())
            })?;
        }
        Ok(app)
    }
    fn read(&self) -> Result<Ledger> {
        let db = self
            .0
            .db
            .lock()
            .map_err(|_| anyhow!("The database lock is poisoned"))?;
        let body: String = db.query_row("SELECT body FROM ledger WHERE id=1", [], |r| r.get(0))?;
        Ok(serde_json::from_str(&body)?)
    }
    fn change<T>(&self, op: impl FnOnce(&mut Ledger) -> Result<T>) -> Result<T> {
        let mut db = self
            .0
            .db
            .lock()
            .map_err(|_| anyhow!("The database lock is poisoned"))?;
        let tx = db.transaction()?;
        let body: String = tx.query_row("SELECT body FROM ledger WHERE id=1", [], |r| r.get(0))?;
        let mut ledger: Ledger = serde_json::from_str(&body)?;
        let result = op(&mut ledger)?;
        ledger.updated = stamp();
        tx.execute(
            "UPDATE ledger SET body=?1 WHERE id=1",
            params![serde_json::to_string(&ledger)?],
        )?;
        tx.commit()?;
        Ok(result)
    }
    fn plaid(&self) -> Result<&Plaid, ApiError> {
        self.0
            .plaid
            .as_ref()
            .ok_or_else(|| bad("Set up Plaid in the personal ledger first. See README.md."))
    }
}

fn balance_day(demo: bool) -> String {
    if demo {
        "2026-11-13".into()
    } else {
        chrono::Local::now().date_naive().to_string()
    }
}

async fn desktop_guard(
    headers: HeaderMap,
    request: Request<axum::body::Body>,
    next: Next,
) -> Response {
    let host = headers
        .get(header::HOST)
        .and_then(|s| s.to_str().ok())
        .unwrap_or("");
    if !["localhost", "127.0.0.1"].contains(&host.split(':').next().unwrap_or("")) {
        return StatusCode::FORBIDDEN.into_response();
    }
    if headers
        .get("sec-fetch-site")
        .is_some_and(|h| h == "cross-site")
        && request.uri().path().starts_with("/api/")
    {
        return StatusCode::FORBIDDEN.into_response();
    }
    if request.method() == axum::http::Method::POST {
        let origin = headers.get(header::ORIGIN).and_then(|s| s.to_str().ok());
        if origin.is_some_and(|s| s != format!("http://{host}")) {
            return StatusCode::FORBIDDEN.into_response();
        }
    }
    next.run(request).await
}
fn companion_port() -> u16 {
    env::var("PHONE_PORT")
        .ok()
        .and_then(|port| port.parse().ok())
        .unwrap_or(4318)
}
static SERVE_LOCK: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
async fn companion_link() -> ApiResult {
    ok(serde_json::to_value(tailnet::link(companion_port(), false).await).map_err(internal)?)
}
async fn start_private_link() -> ApiResult {
    let _guard = SERVE_LOCK.lock().await;
    ok(serde_json::to_value(tailnet::link(companion_port(), true).await).map_err(internal)?)
}
async fn revision(State(app): State<App>) -> ApiResult {
    let db = app.0.db.lock().map_err(|_| bad("Ledger unavailable"))?;
    let updated: String = db
        .query_row(
            "SELECT json_extract(body,'$.updated') FROM ledger WHERE id=1",
            [],
            |r| r.get(0),
        )
        .map_err(internal)?;
    ok(json!({"updated":updated}))
}
async fn dashboard(State(app): State<App>) -> ApiResult {
    let ledger = app.read().map_err(internal)?;
    let mut view = ledger.view(app.0.demo, false);
    view["plaid"] = json!(app.0.plaid.as_ref().map(|p| &p.environment));
    view["phoneUrl"] = json!(format!("http://127.0.0.1:{}/phone.html", companion_port()));
    view["nativeEnabled"] = json!(ledger.native_hash.is_some());
    ok(view)
}
fn digest(text: &str) -> String {
    format!("{:x}", Sha256::digest(text.as_bytes()))
}
async fn phone(State(app): State<App>, headers: HeaderMap) -> ApiResult {
    let token = headers
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "))
        .filter(|t| t.len() == 64)
        .ok_or_else(unauthorized)?;
    let ledger = app.read().map_err(internal)?;
    let expected = ledger.phone_hash.as_deref().ok_or_else(unauthorized)?;
    let same = expected
        .bytes()
        .zip(digest(token).bytes())
        .fold(0, |sum, (a, b)| sum | (a ^ b));
    if same != 0 || expected.len() != 64 {
        return Err(unauthorized());
    }
    ok(ledger.view(app.0.demo, true))
}
async fn pair(State(app): State<App>) -> ApiResult {
    let token = format!("{}{}", Uuid::new_v4().simple(), Uuid::new_v4().simple());
    app.change(|l| {
        l.phone_hash = Some(digest(&token));
        Ok(())
    })
    .map_err(internal)?;
    ok(json!({"key":token}))
}
async fn unpair(State(app): State<App>) -> ApiResult {
    app.change(|l| {
        l.phone_hash = None;
        Ok(())
    })
    .map_err(internal)?;
    ok(json!({"revoked":true}))
}
#[derive(Deserialize)]
struct BudgetInput {
    month: String,
    category: String,
    amount: Option<i64>,
    rollover: Option<bool>,
}
async fn budget(State(app): State<App>, Json(b): Json<BudgetInput>) -> ApiResult {
    if !budget_category(&b.category)
        || (b.month != "*" && parse_date(&format!("{}-01", b.month)).is_err())
        || b.amount
            .is_some_and(|a| !(0..=100_000_000_000).contains(&a))
        || b.rollover == Some(true)
            && (!CATEGORIES.contains(&b.category.as_str())
                || b.month == "*"
                || b.amount.unwrap_or(0) <= 0)
    {
        return Err(bad("Enter a valid category, month, and budget amount"));
    }
    app.change(|l| {
        if let Some(enabled) = b.rollover {
            if enabled {
                l.rollover.insert(b.category.clone(), b.month.clone());
            } else {
                l.rollover.remove(&b.category);
            }
        }
        let month = l.budgets.entry(b.month).or_default();
        if let Some(amount) = b.amount {
            month.insert(b.category, amount);
        } else {
            month.remove(&b.category);
        }
        Ok(())
    })
    .map_err(internal)?;
    ok(json!({"saved":true}))
}

#[derive(Deserialize)]
struct InvestmentImport {
    account: String,
    csv: String,
}
#[derive(Deserialize)]
struct HoldingsImport {
    account: String,
    date: String,
    csv: String,
}
fn investment_account(ledger: &Ledger, id: &str) -> Result<()> {
    if !ledger
        .accounts
        .iter()
        .any(|a| a.id == id && a.kind == "investment" && a.currency == "USD")
    {
        bail!("Choose a USD investment account");
    }
    Ok(())
}
async fn holdings_import(State(app): State<App>, Json(input): Json<HoldingsImport>) -> ApiResult {
    let date = parse_date(&input.date).map_err(bad)?;
    if date > chrono::Local::now().date_naive() {
        return Err(bad("Choose a holdings date through today"));
    }
    let rows = investments::parse_holdings(&input.csv).map_err(bad)?;
    app.change(|ledger| {
        investment_account(ledger, &input.account)?;
        if ledger
            .holdings
            .get(&input.account)
            .is_some_and(|(date, _)| date > &input.date)
        {
            bail!("This account already has a more recent holdings snapshot");
        }
        ledger.holdings.insert(input.account, (input.date, rows));
        Ok(())
    })
    .map_err(bad)?;
    ok(json!({"saved":true}))
}
async fn investment_import(
    State(app): State<App>,
    Json(input): Json<InvestmentImport>,
) -> ApiResult {
    let rows = investments::parse(&input.csv).map_err(bad)?;
    let count = rows.len();
    app.change(|ledger| {
        investment_account(ledger, &input.account)?;
        let entries = ledger.investments.entry(input.account).or_default();
        let mut by_date: std::collections::BTreeMap<_, _> =
            entries.drain(..).map(|r| (r.date.clone(), r)).collect();
        by_date.extend(rows.into_iter().map(|r| (r.date.clone(), r)));
        *entries = by_date.into_values().collect();
        Ok(())
    })
    .map_err(bad)?;
    ok(json!({"saved":count}))
}
fn budget_category(category: &str) -> bool {
    CATEGORIES.contains(&category) || matches!(category, "__overall" | "__income")
}
#[derive(Deserialize)]
struct BudgetPlan {
    month: String,
    limits: std::collections::BTreeMap<String, Option<i64>>,
}
async fn budget_plan(State(app): State<App>, Json(plan): Json<BudgetPlan>) -> ApiResult {
    if (plan.month != "*" && parse_date(&format!("{}-01", plan.month)).is_err())
        || plan.limits.iter().any(|(k, v)| {
            !budget_category(k) || v.is_some_and(|n| !(0..=100_000_000_000).contains(&n))
        })
    {
        return Err(bad("Enter valid monthly budget amounts"));
    }
    app.change(|l| {
        let scope = l.budgets.entry(plan.month).or_default();
        for (key, value) in plan.limits {
            if let Some(amount) = value {
                scope.insert(key, amount);
            } else {
                scope.remove(&key);
            }
        }
        Ok(())
    })
    .map_err(internal)?;
    ok(json!({"saved":true}))
}
#[derive(Deserialize)]
struct ReviewBatch {
    ids: Vec<String>,
    rule: Rule,
    learn: bool,
}
async fn review_batch(State(app): State<App>, Json(batch): Json<ReviewBatch>) -> ApiResult {
    if batch.ids.is_empty() || batch.ids.len() > 5000 {
        return Err(bad("Choose between 1 and 5,000 transactions"));
    }
    let count = app
        .change(|l| {
            let ids: HashSet<_> = batch.ids.into_iter().collect();
            let rows: Vec<_> = l
                .transactions
                .iter()
                .filter(|t| ids.contains(&t.id))
                .collect();
            if rows.len() != ids.len() || rows.iter().any(|t| !valid_rule(&batch.rule, t.amount)) {
                bail!("The selected activity types are incompatible with this correction");
            }
            if batch.learn {
                for t in &rows {
                    let key = learning_key(t);
                    if !key.is_empty() {
                        l.rules.insert(key, batch.rule.clone());
                    }
                }
            }
            let count = rows.len();
            for t in l.transactions.iter_mut().filter(|t| ids.contains(&t.id)) {
                t.correction = Some(batch.rule.clone());
            }
            Ok(count)
        })
        .map_err(bad)?;
    ok(json!({"saved":count}))
}
async fn goal(State(app): State<App>, Json(mut goal): Json<ledger::Goal>) -> ApiResult {
    if goal.name.trim().is_empty()
        || goal.name.len() > 100
        || !(1..=100_000_000_000).contains(&goal.target)
        || !(0..=100_000_000_000).contains(&goal.saved)
        || goal.due.as_ref().is_some_and(|d| parse_date(d).is_err())
    {
        return Err(bad(
            "Enter a goal name, valid target, saved amount, and date",
        ));
    }
    app.change(|l| {
        if goal.id.is_empty() {
            goal.id = Uuid::new_v4().to_string();
        }
        if let Some(existing) = l.goals.iter_mut().find(|g| g.id == goal.id) {
            *existing = goal;
        } else {
            l.goals.push(goal);
        }
        Ok(())
    })
    .map_err(internal)?;
    ok(json!({"saved":true}))
}
#[derive(Deserialize)]
struct Correction {
    id: String,
    rule: Rule,
    learn: bool,
    note: Option<String>,
    points: Option<i64>,
}
async fn correction(State(app): State<App>, Json(c): Json<Correction>) -> ApiResult {
    app.change(|l| {
        let t = l
            .transactions
            .iter_mut()
            .find(|t| t.id == c.id)
            .ok_or_else(|| anyhow!("Transaction is no longer available"))?;
        if !valid_rule(&c.rule, t.amount)
            || c.note.as_ref().is_some_and(|s| s.len() > 2000)
            || c.points
                .is_some_and(|p| !(-1_000_000_000..=1_000_000_000).contains(&p))
        {
            bail!("Choose a valid category, transaction type, or points value");
        }
        if c.learn {
            let key = learning_key(t);
            if !key.is_empty() {
                l.rules.insert(key, c.rule.clone());
            }
        }
        t.correction = Some(c.rule);
        t.note = c.note.unwrap_or_default();
        if let Some(points) = c.points {
            t.points = Some(points);
        }
        Ok(())
    })
    .map_err(bad)?;
    ok(json!({"saved":true}))
}
#[derive(Deserialize)]
struct RuleInput {
    key: String,
}
async fn remove_rule(State(app): State<App>, Json(input): Json<RuleInput>) -> ApiResult {
    app.change(|l| {
        l.rules.remove(&input.key);
        Ok(())
    })
    .map_err(internal)?;
    ok(json!({"saved":true}))
}
#[derive(Deserialize)]
struct AccountInput {
    id: Option<String>,
    name: String,
    institution: String,
    kind: String,
    mask: String,
    currency: String,
    balance: Option<i64>,
    limit: Option<i64>,
}
async fn account(State(app): State<App>, Json(input): Json<AccountInput>) -> ApiResult {
    if input.name.trim().is_empty()
        || input.name.len() > 100
        || input.institution.len() > 100
        || !matches!(
            input.kind.as_str(),
            "checking" | "savings" | "credit" | "loan" | "investment" | "other"
        )
        || input.mask.len() > 4
        || !input.mask.bytes().all(|b| b.is_ascii_digit())
        || input.currency.len() != 3
        || !input.currency.bytes().all(|b| b.is_ascii_uppercase())
        || input
            .balance
            .is_some_and(|a| !(-100_000_000_000_000..=100_000_000_000_000).contains(&a))
        || input
            .limit
            .is_some_and(|a| !(0..=100_000_000_000_000).contains(&a))
    {
        return Err(bad(
            "Enter a valid account name, type, currency, and balance",
        ));
    }
    let id = app
        .change(|l| {
            let id = input
                .id
                .unwrap_or_else(|| format!("local:{}", Uuid::new_v4()));
            let row = Account {
                id: id.clone(),
                name: input.name.trim().into(),
                institution: input.institution.trim().into(),
                kind: input.kind,
                mask: input.mask,
                currency: input.currency,
                balance: input.balance,
                limit: input.limit,
                balance_at: Some(stamp()),
                ..Account::default()
            };
            if let Some(a) = l.accounts.iter_mut().find(|a| a.id == id) {
                if !id.starts_with("local:") && !app.0.demo {
                    bail!("Linked accounts are managed by Plaid");
                }
                if a.currency != row.currency && l.transactions.iter().any(|t| t.account == id) {
                    bail!("Currency cannot change after importing transactions");
                }
                *a = row;
            } else {
                l.accounts.push(row);
            }
            l.capture_balances(balance_day(app.0.demo));
            Ok(id)
        })
        .map_err(bad)?;
    ok(json!({"id":id}))
}
async fn reward(State(app): State<App>, Json(input): Json<Reward>) -> ApiResult {
    if input.program.trim().is_empty()
        || input.program.len() > 100
        || !(0..=1_000_000_000).contains(&input.points)
        || parse_date(&input.as_of).is_err()
    {
        return Err(bad("Enter a valid program, points balance, and date"));
    }
    app.change(|l| {
        if !l
            .accounts
            .iter()
            .any(|a| a.id == input.account && a.kind == "credit")
        {
            bail!("Choose a credit card");
        }
        l.rewards.retain(|r| r.account != input.account);
        l.rewards.push(input);
        Ok(())
    })
    .map_err(bad)?;
    ok(json!({"saved":true}))
}
async fn preview_csv(State(app): State<App>, Json(input): Json<import::Import>) -> ApiResult {
    ok(import::apply(&mut app.read().map_err(internal)?, input, false).map_err(bad)?)
}
async fn import_csv(State(app): State<App>, Json(input): Json<import::Import>) -> ApiResult {
    ok(app.change(|l| import::apply(l, input, true)).map_err(bad)?)
}
#[derive(Deserialize)]
struct ItemId {
    id: Option<String>,
}
#[derive(Deserialize)]
struct Exchange {
    token: String,
    institution: String,
}
async fn link(State(app): State<App>, Json(input): Json<ItemId>) -> ApiResult {
    let item = match input.id {
        Some(id) => Some(
            app.read()
                .map_err(internal)?
                .items
                .into_iter()
                .find(|i| i.id == id)
                .ok_or_else(|| bad("Unknown bank connection"))?,
        ),
        None => None,
    };
    ok(app.plaid()?.link(item.as_ref()).await.map_err(provider)?)
}
async fn exchange(State(app): State<App>, Json(input): Json<Exchange>) -> ApiResult {
    if input.token.is_empty() || input.token.len() > 500 || input.institution.len() > 150 {
        return Err(bad("Invalid Plaid account information"));
    }
    let item = app
        .plaid()?
        .exchange(&input.token, input.institution)
        .await
        .map_err(provider)?;
    let id = item.id.clone();
    app.change(|l| {
        if !l.items.iter().any(|i| i.id == id) {
            l.items.push(item);
        }
        Ok(())
    })
    .map_err(internal)?;
    ok(json!({"id":id}))
}
#[derive(Deserialize)]
struct Hosted {
    token: String,
    id: Option<String>,
}
async fn hosted(State(app): State<App>, Json(input): Json<Hosted>) -> ApiResult {
    if !input.token.starts_with("link-") || input.token.len() > 500 {
        return Err(bad("Invalid Plaid session"));
    }
    let plaid = app.plaid()?;
    let result = plaid
        .hosted_status(&input.token, input.id.is_some())
        .await
        .map_err(provider)?;
    if result["status"] != "ready" {
        return ok(result);
    }
    if let Some(id) = input.id {
        if !app
            .read()
            .map_err(internal)?
            .items
            .iter()
            .any(|i| i.id == id)
        {
            return Err(bad("Unknown bank connection"));
        }
        return ok(json!({"status":"ready","id":id}));
    }
    let public_token = result["public_token"]
        .as_str()
        .ok_or_else(|| bad("Plaid has not returned the bank connection"))?;
    let institution = result["institution"].as_str().unwrap_or("Bank connection");
    let item = plaid
        .exchange(public_token, institution.into())
        .await
        .map_err(provider)?;
    let id = item.id.clone();
    app.change(|l| {
        if !l.items.iter().any(|i| i.id == id) {
            l.items.push(item);
        }
        Ok(())
    })
    .map_err(internal)?;
    ok(json!({"status":"ready","id":id}))
}
async fn disconnect(State(app): State<App>, Json(input): Json<ItemId>) -> ApiResult {
    let _guard = app.0.sync.lock().await;
    let item = app
        .read()
        .map_err(internal)?
        .items
        .into_iter()
        .find(|i| Some(&i.id) == input.id.as_ref())
        .ok_or_else(|| bad("Unknown bank connection"))?;
    app.plaid()?.disconnect(&item).await.map_err(provider)?;
    app.change(|l| {
        l.items.retain(|i| i.id != item.id);
        Ok(())
    })
    .map_err(internal)?;
    ok(json!({"saved":true}))
}
fn apply_delta(l: &mut Ledger, item_id: &str, delta: Delta) -> Result<()> {
    let item = l
        .items
        .iter_mut()
        .find(|i| i.id == item_id)
        .ok_or_else(|| anyhow!("Bank was disconnected"))?;
    item.cursor = delta.cursor;
    item.history_status = delta.status.or_else(|| item.history_status.clone());
    item.last_sync = Some(stamp());
    item.error = None;
    let mut accounts: HashMap<_, _> = l.accounts.drain(..).map(|a| (a.id.clone(), a)).collect();
    for mut a in delta.accounts {
        if a.liability.is_none() {
            a.liability = accounts.get(&a.id).and_then(|old| old.liability.clone());
        }
        accounts.insert(a.id.clone(), a);
    }
    l.accounts = accounts.into_values().collect();
    l.accounts.sort_by(|a, b| a.name.cmp(&b.name));
    let mut rows: HashMap<_, _> = l
        .transactions
        .drain(..)
        .map(|t| (t.id.clone(), t))
        .collect();
    for mut t in delta.upsert {
        if let Some(old) = rows
            .get(&t.id)
            .or_else(|| delta.pending.get(&t.id).and_then(|id| rows.get(id)))
        {
            t.correction = old.correction.clone().filter(|r| valid_rule(r, t.amount));
            t.note = old.note.clone();
            t.points = old.points;
        }
        rows.insert(t.id.clone(), t);
    }
    for id in delta.removed {
        rows.remove(&id);
    }
    l.transactions = rows.into_values().collect();
    l.capture_balances(chrono::Local::now().date_naive().to_string());
    Ok(())
}
async fn sync_items(app: &App, only: Option<String>) -> Result<Vec<Value>> {
    let _guard = app.0.sync.lock().await;
    let plaid = app
        .0
        .plaid
        .as_ref()
        .ok_or_else(|| anyhow!("Plaid is not configured"))?;
    let mut result = vec![];
    let mut seen = HashSet::new();
    for item in app.read()?.items {
        if only.as_ref().is_some_and(|id| id != &item.id) || !seen.insert(item.id.clone()) {
            continue;
        }
        match plaid.sync(&item).await {
            Ok(delta) => {
                let changes = delta.upsert.len() + delta.removed.len();
                app.change(|l| apply_delta(l, &item.id, delta))?;
                result.push(json!({"id":item.id,"changes":changes}));
            }
            Err(e) => {
                let message = e.to_string();
                app.change(|l| {
                    if let Some(i) = l.items.iter_mut().find(|i| i.id == item.id) {
                        i.error = Some(message.clone());
                    }
                    Ok(())
                })?;
                result.push(json!({"id":item.id,"error":message}));
            }
        }
    }
    Ok(result)
}
async fn sync(State(app): State<App>, Json(input): Json<ItemId>) -> ApiResult {
    app.plaid()?;
    ok(json!({"items":sync_items(&app,input.id).await.map_err(internal)?}))
}
fn protected(router: Router) -> Router {
    router
        .layer(SetResponseHeaderLayer::overriding(header::CACHE_CONTROL, HeaderValue::from_static("no-store")))
        .layer(SetResponseHeaderLayer::overriding(header::X_CONTENT_TYPE_OPTIONS, HeaderValue::from_static("nosniff")))
        .layer(SetResponseHeaderLayer::overriding(header::REFERRER_POLICY, HeaderValue::from_static("no-referrer")))
        .layer(SetResponseHeaderLayer::overriding(header::CONTENT_SECURITY_POLICY, HeaderValue::from_static(
            "default-src 'self'; script-src 'self' https://cdn.plaid.com; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self' https://*.plaid.com; frame-src https://*.plaid.com; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'")))
}
#[tokio::main]
async fn main() -> Result<()> {
    let _ = dotenvy::dotenv();
    let demo = match env::var("LEDGER_PROFILE").as_deref().unwrap_or("demo") {
        "demo" => true,
        "personal" => false,
        _ => bail!("LEDGER_PROFILE must be demo or personal"),
    };
    let data = PathBuf::from(env::var("LEDGER_DATA_DIR").unwrap_or_else(|_| "data".into()));
    let app = App::open(&data.join(if demo { "demo" } else { "personal" }), demo)?;
    let desktop_port = env::var("PORT")
        .unwrap_or_else(|_| "4317".into())
        .parse::<u16>()?;
    let phone_port = env::var("PHONE_PORT")
        .unwrap_or_else(|_| "4318".into())
        .parse::<u16>()?;
    let local = TcpListener::bind((Ipv4Addr::LOCALHOST, desktop_port)).await?;
    let companion = TcpListener::bind((Ipv4Addr::LOCALHOST, phone_port)).await?;
    let desktop = protected(
        Router::new()
            .route("/healthz", get(|| async { "Fluxline\n" }))
            .route("/api/state", get(dashboard))
            .route("/api/revision", get(revision))
            .route("/api/budget", post(budget))
            .route("/api/investments/import", post(investment_import))
            .route("/api/investments/holdings", post(holdings_import))
            .route("/api/budgets", post(budget_plan))
            .route("/api/review/batch", post(review_batch))
            .route("/api/goal", post(goal))
            .route("/api/correct", post(correction))
            .route("/api/rules/remove", post(remove_rule))
            .route("/api/account", post(account))
            .route("/api/reward", post(reward))
            .route("/api/import/preview", post(preview_csv))
            .route("/api/import", post(import_csv))
            .route("/api/pair", post(pair))
            .route(
                "/api/iphone-link",
                get(companion_link).post(start_private_link),
            )
            .route("/api/unpair", post(unpair))
            .route("/api/native/pair", post(native::pair))
            .route("/api/native/revoke", post(native::revoke))
            .route("/api/plaid/link", post(link))
            .route("/api/plaid/exchange", post(exchange))
            .route("/api/plaid/hosted", post(hosted))
            .route("/api/plaid/sync", post(sync))
            .route("/api/plaid/disconnect", post(disconnect))
            .layer(DefaultBodyLimit::max(10 * 1024 * 1024))
            .fallback_service(ServeDir::new("public"))
            .layer(middleware::from_fn(desktop_guard))
            .with_state(app.clone()),
    );
    let companion_router = protected(
        Router::new()
            .route("/", get(|| async { Redirect::temporary("/phone.html") }))
            .route(
                "/phone",
                get(|| async { Redirect::temporary("/phone.html") }),
            )
            .route(
                "/phone/",
                get(|| async { Redirect::temporary("/phone.html") }),
            )
            .route("/api/phone/state", get(phone))
            .route(
                "/api/native/bank",
                post(native::bank).layer(DefaultBodyLimit::max(4096)),
            )
            .route(
                "/api/native/sync",
                post(native::sync).layer(DefaultBodyLimit::max(32 * 1024 * 1024)),
            )
            .fallback_service(ServeDir::new("public"))
            .with_state(app.clone()),
    );
    if !demo && env::var("TAILSCALE_SERVE").as_deref() == Ok("true") {
        tokio::spawn(async move {
            let _guard = SERVE_LOCK.lock().await;
            let link = tailnet::link(phone_port, true).await;
            if let Some(url) = link.url {
                println!("iPhone  {url}");
            } else {
                eprintln!("iPhone companion: {}", link.message);
            }
        });
    }
    if app.0.plaid.is_some() {
        let app = app.clone();
        let minutes = env::var("PLAID_SYNC_MINUTES")
            .ok()
            .and_then(|n| n.parse::<u64>().ok())
            .unwrap_or(30)
            .clamp(5, 1440);
        tokio::spawn(async move {
            let mut interval = tokio::time::interval(Duration::from_secs(minutes * 60));
            interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
            loop {
                interval.tick().await;
                if sync_items(&app, None).await.is_err() {
                    eprintln!("Scheduled transaction sync could not access the ledger.");
                }
            }
        });
    }
    println!(
        "Fluxline · {} profile",
        if demo { "sample" } else { "personal" }
    );
    println!("Mac     http://127.0.0.1:{desktop_port}");
    println!("iPhone  private HTTPS proxy to 127.0.0.1:{phone_port}");
    if env::args().any(|arg| arg == "--open") {
        let _ = std::process::Command::new("open")
            .arg(format!("http://127.0.0.1:{desktop_port}"))
            .spawn();
    }
    tokio::try_join!(
        axum::serve(local, desktop),
        axum::serve(companion, companion_router)
    )?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ledger::Transaction;
    #[test]
    fn pending_update_inherits_owner_fields_before_removal() {
        let old = Transaction {
            id: "pending".into(),
            note: "Trip meal".into(),
            points: Some(100),
            correction: Some(Rule {
                category: "Travel".into(),
                kind: "expense".into(),
            }),
            ..Transaction::default()
        };
        let mut l = Ledger {
            items: vec![ledger::Item {
                id: "item".into(),
                ..Default::default()
            }],
            transactions: vec![old],
            ..Default::default()
        };
        let posted = Transaction {
            id: "posted".into(),
            amount: -4567,
            ..Default::default()
        };
        apply_delta(
            &mut l,
            "item",
            Delta {
                cursor: "next".into(),
                status: None,
                accounts: vec![],
                upsert: vec![posted],
                removed: HashSet::from(["pending".into()]),
                pending: HashMap::from([("posted".into(), "pending".into())]),
            },
        )
        .unwrap();
        assert_eq!(l.items[0].cursor, "next");
        assert_eq!(l.transactions.len(), 1);
        assert_eq!(l.transactions[0].note, "Trip meal");
        assert_eq!(l.transactions[0].points, Some(100));
        assert_eq!(
            l.transactions[0].correction.as_ref().unwrap().category,
            "Travel"
        );
    }
    #[test]
    fn payment_reconciles_both_sides_and_keeps_purchases() {
        let l = demo();
        let mut t = l.transactions.clone();
        ledger::reconcile(&mut t, &l.accounts, &l.rules);
        let debits: Vec<_> = t
            .iter()
            .filter(|t| t.kind == "payment" && t.amount < 0)
            .collect();
        assert_eq!(debits.len(), 12);
        assert!(debits.iter().all(|d| d.pair.as_ref().is_some_and(|id| {
            t.iter()
                .any(|c| &c.id == id && c.kind == "payment" && c.amount == -d.amount)
        })));
        assert!(
            t.iter()
                .any(|t| t.kind == "expense" && t.category == "Groceries")
        );
        assert!(t.iter().any(|t| t.review && t.merchant.starts_with("SQ *")));
    }
}
