// Native sync is separate from the read-only browser pairing. Only the desktop
// router can mint or revoke its key. Never serialize Ledger or Item to a peer.
use super::*;
use serde::Serialize;
mod records;
use records::Record;

pub async fn pair(State(app): State<App>) -> ApiResult {
    let key = format!("{}{}", Uuid::new_v4().simple(), Uuid::new_v4().simple());
    app.change(|l| {
        l.native_hash = Some(digest(&key));
        l.native_id
            .get_or_insert_with(|| Uuid::new_v4().to_string());
        Ok(())
    })
    .map_err(internal)?;
    ok(json!({"key": key}))
}

pub async fn revoke(State(app): State<App>) -> ApiResult {
    app.change(|l| {
        l.native_hash = None;
        Ok(())
    })
    .map_err(internal)?;
    ok(json!({"saved":true}))
}

#[derive(Deserialize, Default)]
pub struct Exchange {
    ledger: Option<String>,
    edits: Vec<Edit>,
    refresh: Vec<String>,
    checkpoints: Option<HashMap<String, String>>,
}

// Swift's synthesized Codable for enums uses these same external tags.
#[derive(Deserialize, Serialize)]
#[serde(rename_all = "lowercase", deny_unknown_fields)]
enum Edit {
    Record {
        id: String,
        before: Option<Box<Record>>,
        after: Option<Box<Record>>,
    },
    Note {
        id: String,
        before: String,
        after: String,
    },
    Category {
        id: String,
        before: Option<Rule>,
        after: Rule,
    },
    Budget {
        id: String,
        month: String,
        before: Option<i64>,
        after: Option<i64>,
    },
}

fn authorized(l: &Ledger, hash: &str) -> bool {
    l.native_hash.as_ref().is_some_and(|stored| {
        stored.len() == hash.len()
            && stored
                .bytes()
                .zip(hash.bytes())
                .fold(0u8, |d, (a, b)| d | (a ^ b))
                == 0
    })
}

fn validate(request: &Exchange, ledger: &Ledger) -> Result<()> {
    if request.ledger != ledger.native_id
        && (request.ledger.is_some() || !request.edits.is_empty() || !request.refresh.is_empty())
    {
        bail!("Pair this device with the matching ledger first");
    }
    if request.edits.len() > 50000
        || request.refresh.len() > 100
        || request
            .refresh
            .iter()
            .any(|id| !ledger.items.iter().any(|item| item.id == *id))
    {
        bail!("Unknown bank or too many changes");
    }
    let mut keys = HashSet::new();
    for edit in &request.edits {
        let key = match edit {
            Edit::Record { id, before, after } => {
                if id.is_empty() || id.len() > 1000 || before.is_none() && after.is_none() {
                    bail!("Invalid record");
                }
                let kind = before.as_ref().or(after.as_ref()).unwrap().kind();
                if let Some(record) = after {
                    if kind != record.kind() || !record.valid(id) {
                        bail!("Invalid record update");
                    }
                } else if !matches!(kind, "rule" | "rollover") {
                    bail!("Unsupported deletion");
                }
                (kind, id, "")
            }
            Edit::Note { id, after, .. } => {
                if after.len() > 2000 {
                    bail!("Note is too long");
                }
                ("note", id, "")
            }
            Edit::Category { id, after, .. } => {
                if !valid_rule(after, -1) && !valid_rule(after, 1) {
                    bail!("Invalid category");
                }
                ("category", id, "")
            }
            Edit::Budget {
                id, month, after, ..
            } => {
                if !budget_category(id)
                    || (month != "*"
                        && (month.len() != 7 || parse_date(&format!("{month}-01")).is_err()))
                    || after.is_some_and(|n| !(0..=100_000_000_000).contains(&n))
                {
                    bail!("Invalid budget");
                }
                ("budget", id, month.as_str())
            }
        };
        if !keys.insert(key) {
            bail!("Duplicate change");
        }
    }
    Ok(())
}

// Compare individual fields. Replaying an acknowledged write is harmless.
// Unmatched changes stay on the phone for explicit resolution.
fn merge(l: &mut Ledger, edits: &[Edit]) -> Vec<usize> {
    let mut conflicts = Vec::new();
    // Account creation precedes imports. Imports precede transaction edits.
    for phase in 0..2 {
        for (index, edit) in edits.iter().enumerate() {
            if let Edit::Record { id, before, after } = edit {
                let Some(template) = after.as_ref().or(before.as_ref()) else {
                    continue;
                };
                if usize::from(template.kind() != "account") != phase {
                    continue;
                }
                if !template.merge(l, id, before.as_deref(), after.as_deref()) {
                    conflicts.push(index);
                }
            }
        }
    }
    let mut rows: HashMap<_, _> = l
        .transactions
        .iter_mut()
        .map(|t| (t.id.clone(), t))
        .collect();
    for (index, edit) in edits.iter().enumerate() {
        let accepted = match edit {
            Edit::Record { .. } => continue,
            Edit::Note { id, before, after } => rows.get_mut(id).is_some_and(|row| {
                if row.note == *before {
                    row.note.clone_from(after);
                }
                row.note == *after
            }),
            Edit::Category { id, before, after } => rows.get_mut(id).is_some_and(|row| {
                if row.correction == *before && valid_rule(after, row.amount) {
                    row.correction = Some(after.clone());
                }
                row.correction.as_ref() == Some(after)
            }),
            Edit::Budget {
                id,
                month,
                before,
                after,
            } => {
                let current = l.budgets.get(month).and_then(|m| m.get(id)).copied();
                if current == *before {
                    if let Some(n) = after {
                        l.budgets
                            .entry(month.clone())
                            .or_default()
                            .insert(id.clone(), *n);
                    } else if let Some(m) = l.budgets.get_mut(month) {
                        m.remove(id);
                    }
                    true
                } else {
                    current == *after
                }
            }
        };
        if !accepted {
            conflicts.push(index);
        }
    }
    conflicts.sort_unstable();
    conflicts
}

fn snapshot(l: &Ledger, demo: bool, conflicts: Vec<usize>) -> Value {
    let mut rows = l.transactions.clone();
    ledger::reconcile(&mut rows, &l.accounts, &l.rules);
    let transactions: Vec<_> = rows
        .iter()
        .map(|t| {
            json!({
                "id":t.id,"account":t.account,"date":t.date,"merchant":t.merchant,
                "amount":t.amount,"currency":t.currency,"pending":t.pending,
                "kind":t.kind,"category":t.category,"correction":t.correction,
                "note":t.note,"review":t.review,"original":t.original,"authorized":t.authorized,
                "decision":t.decision,"confidence":t.confidence,"pair":t.pair,"suggestion":t.suggestion,
                "suggestedKind":t.suggested_kind,"ruleKey":t.rule_key,"counterparty":t.counterparty,
                "memo":t.payment_memo,"source":t.source,"points":t.points,
                "sourceJSON":ledger::source_json(&t.raw)
            })
        })
        .collect();
    let accounts: Vec<_> = l
        .accounts
        .iter()
        .map(|a| {
            json!({
                "id":a.id,"name":a.name,"institution":a.institution,"type":a.kind,
                "mask":a.mask,"currency":a.currency,"balance":a.balance,"limit":a.limit,
                "available":a.available,"balanceAt":a.balance_at,
                "liability":a.liability.as_ref().map(|v| json!({
                    "due":v["next_payment_due_date"], "minimum":v["minimum_payment_amount"],
                    "statement":v["last_statement_balance"], "paid":v["last_payment_amount"],
                    "paymentDate":v["last_payment_date"]
                }))
            })
        })
        .collect();
    let banks: Vec<_> = l.items.iter().map(|i| json!({
        "id":i.id,"institution":i.institution,"environment":i.environment,"lastSync":i.last_sync,"needsAttention":i.error.is_some()
    })).collect();
    json!({"conflicts":conflicts,"state":{
        "ledger":l.native_id,"demo":demo,"accounts":accounts,"transactions":transactions,
        "banks":banks,"budgets":l.budgets,"rollover":l.rollover,"goals":l.goals,
        "history":l.balance_history,"rules":l.rules,"rewards":l.rewards,"investments":l.investments,
        "holdings":l.holdings.iter().map(|(id,(date,rows))| (id,json!({"date":date,"rows":rows}))).collect::<std::collections::BTreeMap<_,_>>()
    }})
}

fn bearer(headers: &HeaderMap) -> Result<String, ApiError> {
    headers
        .get(header::AUTHORIZATION)
        .and_then(|s| s.to_str().ok())
        .and_then(|s| s.strip_prefix("Bearer "))
        .filter(|s| s.len() == 64)
        .map(digest)
        .ok_or_else(unauthorized)
}

// Only a digest crosses from the phone for bank comparisons. Never trust
// submitted amounts to overwrite the provider's records or its sync cursor.
fn checkpoint(l: &Ledger, bank: &str) -> String {
    let prefix = format!("plaid:{bank}:");
    let mut lines = Vec::new();
    for a in l.accounts.iter().filter(|a| a.id.starts_with(&prefix)) {
        lines.push(format!(
            "a|{}|{}|{}",
            a.id,
            a.currency,
            a.balance.map(|v| v.to_string()).unwrap_or_default()
        ));
    }
    for t in l.transactions.iter().filter(|t| t.id.starts_with(&prefix)) {
        lines.push(format!(
            "t|{}|{}|{}|{}|{}|{}",
            t.id,
            t.account,
            t.date,
            t.currency,
            t.amount,
            u8::from(t.pending)
        ));
    }
    lines.sort_unstable();
    digest(&lines.join("\n"))
}

pub async fn sync(
    State(app): State<App>,
    headers: HeaderMap,
    Json(request): Json<Exchange>,
) -> ApiResult {
    let hash = bearer(&headers)?;
    let initial = app.read().map_err(internal)?;
    if !authorized(&initial, &hash) {
        return Err(unauthorized());
    }
    validate(&request, &initial).map_err(bad)?;
    let mut deferred = Vec::new();
    for id in request.refresh.into_iter().collect::<HashSet<_>>() {
        if request
            .checkpoints
            .as_ref()
            .and_then(|c| c.get(&id))
            .is_some_and(|h| *h == checkpoint(&initial, &id))
        {
            continue;
        }
        let updated = sync_items(&app, Some(id.clone())).await;
        if !updated.is_ok_and(|v| v.len() == 1 && !v[0]["error"].is_string()) {
            // Older clients cannot preserve provisional records on a partial exchange.
            if request.checkpoints.is_none() {
                return Err(ApiError(
                    StatusCode::BAD_GATEWAY,
                    "Mac bank refresh failed. Phone changes are retained.".into(),
                ));
            }
            deferred.push(id);
        }
    }
    let reply = |l: &Ledger, conflicts: Vec<usize>| {
        let mut data = snapshot(l, app.0.demo, conflicts);
        data["deferred"] = json!(deferred);
        data
    };
    if request.edits.is_empty() {
        let l = app.read().map_err(internal)?;
        if !authorized(&l, &hash) {
            return Err(unauthorized());
        }
        return ok(reply(&l, vec![]));
    }
    let result = app
        .change(|l| {
            if !authorized(l, &hash) {
                return Ok(None);
            }
            let conflicts = merge(l, &request.edits);
            Ok(Some(reply(l, conflicts)))
        })
        .map_err(internal)?;
    ok(result.ok_or_else(unauthorized)?)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct BankRequest {
    action: String,
    ledger: String,
    nonce: String,
    time: i64,
    id: Option<String>,
    token: Option<String>,
}

// Shared bank setup is explicit. The paired phone proves it already has the
// Plaid credential without transmitting it. Reject stale and repeated requests.
pub async fn bank(
    State(app): State<App>,
    headers: HeaderMap,
    body: axum::body::Bytes,
) -> ApiResult {
    let hash = bearer(&headers)?;
    let l = app.read().map_err(internal)?;
    if !authorized(&l, &hash) {
        return Err(unauthorized());
    }
    let plaid = app.plaid()?;
    let signature = headers
        .get("X-Fluxline-Proof")
        .and_then(|v| v.to_str().ok())
        .ok_or_else(unauthorized)?;
    if signature.len() != 64 || !signature.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(unauthorized());
    }
    let proof = (0..64)
        .step_by(2)
        .map(|i| u8::from_str_radix(&signature[i..i + 2], 16))
        .collect::<Result<Vec<_>, _>>()
        .map_err(|_| unauthorized())?;
    if !plaid.verifies_bank_request(&body, &proof) {
        return Err(unauthorized());
    }
    let req: BankRequest =
        serde_json::from_slice(&body).map_err(|_| bad("Invalid bank request"))?;
    let now = chrono::Utc::now().timestamp();
    if l.native_id.as_ref() != Some(&req.ledger)
        || req.time.abs_diff(now) > 120
        || Uuid::parse_str(&req.nonce).is_err()
    {
        return Err(unauthorized());
    }
    {
        let mut used = app
            .0
            .bank_requests
            .lock()
            .map_err(|_| bad("Please retry"))?;
        used.retain(|_, time| *time >= now - 120);
        if used.insert(req.nonce, req.time).is_some() {
            return Err(unauthorized());
        }
    }
    let id = req.id;
    if let Some(id) = &id
        && !l.items.iter().any(|i| &i.id == id)
    {
        return Err(bad("Unknown bank connection"));
    }
    match req.action.as_str() {
        "link" if plaid.environment == "production" => link(State(app), Json(ItemId { id })).await,
        "finish" => {
            let token = req.token.ok_or_else(|| bad("Missing link session"))?;
            let Json(response) = hosted(State(app.clone()), Json(Hosted { token, id })).await?;
            if let Some(id) = response["id"].as_str() {
                let _ = sync_items(&app, Some(id.to_owned())).await;
            }
            ok(response)
        }
        "disconnect" if id.is_some() => disconnect(State(app), Json(ItemId { id })).await,
        _ => Err(bad("Use Mac settings for this bank operation")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pairing_and_snapshot_exclude_secrets() {
        let mut l = demo();
        l.phone_hash = Some(digest("read"));
        l.native_hash = Some(digest("write"));
        l.native_id = Some("test".into());
        l.items.push(ledger::Item {
            id: "id".into(),
            access: "NO_SECRET".into(),
            cursor: "NO_CURSOR".into(),
            ..Default::default()
        });
        l.transactions[0].raw = json!({
            "secret":"NO_RAW", "routing number":"NO_ROUTING", "payment_channel":"online",
            "location":{"city":"New York","account_number":"NO_ACCOUNT"},
            "counterparties":[{"name":"Shop","accessToken":"NO_TOKEN","card-number":"NO_CARD"}]
        });
        assert!(!authorized(&l, &digest("read")));
        assert!(authorized(&l, &digest("write")));
        let result = snapshot(&l, true, vec![]);
        let source: Value = serde_json::from_str(
            result["state"]["transactions"][0]["sourceJSON"]
                .as_str()
                .unwrap(),
        )
        .unwrap();
        assert_eq!(
            source,
            json!({"payment_channel":"online","location":{"city":"New York"},"counterparties":[{"name":"Shop"}]})
        );
        let data = result.to_string();
        for key in [
            "NO_SECRET",
            "NO_CURSOR",
            "NO_RAW",
            "NO_ROUTING",
            "NO_ACCOUNT",
            "NO_TOKEN",
            "NO_CARD",
            &digest("read"),
            &digest("write"),
        ] {
            assert!(!data.contains(key));
        }
    }

    #[test]
    fn concurrent_edits_conflict_by_field_and_replays_are_safe() {
        let mut l = demo();
        let row = &mut l.transactions[0];
        row.note = "Mac".into();
        let id = row.id.clone();
        let edits = vec![
            Edit::Note {
                id: id.clone(),
                before: "".into(),
                after: "Phone".into(),
            },
            Edit::Category {
                id: id.clone(),
                before: row.correction.clone(),
                after: Rule {
                    category: "Transfer".into(),
                    kind: "transfer".into(),
                },
            },
            Edit::Budget {
                id: "Groceries".into(),
                month: "2030-01".into(),
                before: None,
                after: Some(7999),
            },
            Edit::Note {
                id: "gone".into(),
                before: "".into(),
                after: "Never recreate".into(),
            },
        ];
        assert_eq!(merge(&mut l, &edits), vec![0, 3]);
        assert_eq!(merge(&mut l, &edits), vec![0, 3]);
        assert_eq!(l.transactions[0].note, "Mac");
        assert_eq!(
            l.transactions[0].correction.as_ref().unwrap().kind,
            "transfer"
        );
        assert_eq!(l.budgets["2030-01"]["Groceries"], 7999);
    }

    #[test]
    fn write_scope_rejects_malformed_and_cross_ledger_changes() {
        let mut l = demo();
        l.native_id = Some("a".into());
        for change in [
            json!({"budget":{"id":"Housing","month":"2030-02","after":-20}}),
            json!({"budget":{"id":"Housing","month":"2030-99","after":20}}),
            json!({"budget":{"id":"Invalid","month":"*","after":20}}),
            json!({"category":{"id":"a","after":{"kind":"free","category":"Groceries"}}}),
            json!({"note":{"id":"b","before":"","after":"x".repeat(2001)}}),
        ] {
            let request: Exchange =
                serde_json::from_value(json!({"ledger":"a","refresh":[],"edits":[change]}))
                    .unwrap();
            assert!(validate(&request, &l).is_err());
        }
        let mut request = Exchange {
            ledger: Some("b".into()),
            ..Default::default()
        };
        assert!(validate(&request, &l).is_err());
        request.ledger = None;
        assert!(validate(&request, &l).is_ok());
        request.edits.push(Edit::Note {
            id: "any".into(),
            before: "".into(),
            after: "note".into(),
        });
        assert!(validate(&request, &l).is_err());
    }
}
