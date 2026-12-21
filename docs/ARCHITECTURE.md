# Fluxline architecture

[Project home](../README.md) · [Web app guide](WEB_APP.md) · [iPhone guide](IOS_APP.md) · [iOS development](../ios/README.md)

Fluxline serves one owner's ledger. The Mac coordinates merges, holds the shared bank connections and runs the browser editor. The native app is a second working copy with local storage, its own optional Plaid client and an edit queue. The iPhone initiates each exchange. The Mac never needs an inbound connection to the phone.

[Storage](#storage-and-ownership) · [Bank ingestion](#bank-ingestion) · [Sync sequence](#two-way-synchronization) · [API routes](#interfaces-and-access) · [Configuration](#configuration) · [Recovery](#release-and-recovery) · [Code map](#code-map-and-verification)

## System overview

```mermaid
flowchart LR
  subgraph Mac
    Browser["Mac browser"] -->|"HTTP 127.0.0.1:4317"| Editor["Editor router"]
    Serve["Tailscale Serve"] -->|"HTTP 127.0.0.1:4318"| Private["Companion router"]
    Editor --> Rust["Rust service"]
    Private --> Rust
    Rust <--> DB[("Mac SQLite")]
  end
  subgraph iPhone
    App["SwiftUI app"] <--> Local[("Encrypted SQLite")]
    App <--> Vault["Device Keychain"]
    Safari["Safari companion"] <--> Cache[("Encrypted IndexedDB snapshot")]
  end
  App -->|"Private HTTPS · sync and bank management"| Serve
  Safari -->|"Private HTTPS · read snapshot"| Serve
  App -->|"Optional direct requests"| Plaid["Plaid"]
  Rust -->|"Scheduled or manual requests"| Plaid
```

Both routers run in the same Axum process under Tokio. They share one ledger and expose different APIs. Both bind to IPv4 loopback. Only the companion listener belongs behind Tailscale Serve. The private URL uses HTTPS on port 443. Fluxline requires no AWS instance, Cloudflare Worker or hosted database.

### Responsibility boundaries

| Component | Responsibility | Important limitation |
|---|---|---|
| Mac browser | Renders the ledger, sends edits, imports files and operates shared connections | Requires the local Rust process. Closing the tab leaves an installed service running. |
| Rust service | Serializes ledger writes, reconciles transactions, polls Plaid and merges iPhone edits | Must be reachable for device exchange and shared connection changes. |
| Native iPhone | Authenticates the owner, stores local changes and optionally downloads bank data | Automatic checks run while the app is open and unlocked. Initial pairing requires the Mac. |
| Safari companion | Displays a passphrase-protected snapshot and fetches replacements | No edit queue, independent Plaid calls or native Keychain access. |
| Plaid | Supplies account information and transaction changes | A completed fetch can return no new transactions. |

## Storage and ownership

| Location | Contents | Persistence and protection |
|---|---|---|
| `<LEDGER_DATA_DIR>/<profile>/ledger.sqlite` on Mac | `ledger(id=1, body TEXT)` stores serialized JSON including accounts, transactions, rules, budgets, goals, investments, bank access tokens, cursors and pairing hashes. | Bundled SQLite, WAL and `synchronous=FULL`. Directory mode 0700 and database mode 0600. Fluxline leaves the Mac database unencrypted at the application layer. |
| Mac environment or `.env` | Service settings and optional Plaid application credentials | Keep private. The installed service uses its own working directory. |
| iOS app container, `Library/Application Support/FluxlineNative/ledger.sqlite` | `ledger(id=1, sealed BLOB)` contains the encrypted `Notebook`, including its base ledger, queued edits, conflicts, phone cursors, pending bank IDs and last exchange time. | CryptoKit AES-GCM with a 256-bit key. SQLite saves the encrypted payload together. The directory requests complete file protection and is excluded from backup. |
| iOS Keychain | Ledger key, native pairing, direct bank credentials, sync preferences and any pending Hosted Link session | A device-only, non-synchronizing item uses `WhenPasscodeSetThisDeviceOnly`. Losing the key can make pending work unrecoverable. |
| Browser storage | The Safari companion keeps its web key and snapshot in IndexedDB. A service worker caches the static shell. | The passphrase derives an AES-GCM key via PBKDF2-HMAC-SHA256 with a random salt and 600,000 iterations. The web key is inside the encrypted payload. |

The Mac wraps each ledger change in a SQLite transaction. It reads the latest JSON, applies the change, updates the revision and commits the new body. A mutex protects the connection. A separate asynchronous lock serializes Mac bank refreshes and disconnects. Whole-ledger reads and snapshots simplify recovery for a small personal dataset. Serialization time, memory use and response size grow with ledger history.

The phone derives its visible ledger by applying queued edits to the stored base, then applying eligible learned rules. A successful save persists the notebook before showing the new state. Backgrounding invalidates the authentication context, clears the unlocked session and advances a session identifier. Replies from a prior session cannot restore its data after locking.

## Data and reporting rules

- Transaction amounts, balances and budget limits use integer minor units. Outflows are negative. Plaid amounts are normalized at ingestion. Some provider fields, including liability amounts, retain their provider units.
- Reports use posted USD activity. Net cash flow equals income minus net spending plus signed rewards. A refund reduces the corresponding spending category. Payments, transfers and unresolved movements are excluded from that calculation.
- The Mac reconciles transaction copies when building views. A payment or transfer match needs opposite signed amounts across accounts, a matching clue, a date difference of at most four days and an unambiguous counterpart. A bank's pending-to-posted reference can carry notes, points and eligible corrections forward.
- The phone uses provisional classifications for new direct downloads. The next successful exchange brings back the Mac's reconciled view. Browser and Swift implementations compute their own reports. Keep shared examples and fixtures aligned when changing formulas.
- Statement imports derive an account-scoped SHA-256 identity from a supplied transaction ID or a normalized row and occurrence number. A bank-provided transaction and a CSV row have different identity schemes. Valuations are keyed by account and date. Holdings represent the latest snapshot for an account.

### Transaction source records

The Mac keeps a transaction’s source object in `Transaction.raw`. [Native snapshots](../src/native.rs) include an optional `sourceJSON` string per entry. [Direct downloads](../ios/Fluxline/Core/BankFeed.swift) retain the individual added or modified transaction, excluding the response envelope. New iPhone statement imports carry filtered CSV columns through the edit queue. These display fields do not participate in duplicate detection.

[The Mac filter](../src/ledger.rs) and [the Swift filter](../ios/Fluxline/Core/TransactionSource.swift) discard sensitive keys recursively, including token, secret, routing number and card number fields. They preserve transaction and provider IDs. Filtering by field name cannot remove sensitive content in a memo or arbitrary CSV column. Keep JSON exports private.

The encrypted notebook holds the source alongside the normalized entry. [Transaction detail](../ios/Fluxline/Views/TransactionDetail.swift) formats it on demand and falls back to the normalized entry for older rows. The normalized JSON omits `sourceJSON` to avoid nesting another copy. Reports use typed ledger fields.

## Bank ingestion

**Mac path.** In a configured personal profile, the polling task checks at startup and on an interval. Manual sync uses the same bank ingestion code. The Mac paginates `/transactions/sync`, retrieves `/accounts/get` and can request `/liabilities/get`. Applying a completed change set updates rows, removes deleted entries, captures balances and advances the Mac cursor. Errors are recorded per bank.

**Phone path.** Direct access is configured per linked bank. The phone requests `/accounts/get`, verifies the Plaid Item ID against the paired bank, then paginates `/transactions/sync` with its own cursor. A pagination mutation can restart the download. A completed result updates the local notebook, remaps edits to posted IDs when provided and marks the bank for comparison. One failed bank does not roll back previously completed banks. Liability details come from the Mac.

**Credentials.** Native pairing transfers ledger data. It does not deliver Plaid secrets, bank access tokens or provider cursors. Direct enrollment is a separate choice. The [Mac transfer helper](../ios/Tools/SealBanks.swift) can seal credentials for the paired device using P-256 key agreement, HKDF-SHA256 and AES-GCM. The package is bound to the ledger and pairing and expires after 15 minutes. No HTTP endpoint exports these credentials. See [direct bank enrollment](../ios/README.md#direct-bank-enrollment) for the operational steps and trade-offs.

## Two-way synchronization

```mermaid
sequenceDiagram
    participant I as iPhone
    participant L as iPhone SQLite
    participant M as Mac service
    participant P as Plaid
    participant D as Mac SQLite
    I->>L: Save edit with original and desired values
    opt Direct bank access and internet
        I->>P: Download accounts and transaction pages
        P-->>I: Bank changes and phone cursor
        I->>L: Save completed download and mark bank pending
    end
    I->>M: POST /api/native/sync over Tailscale
    M->>D: Read ledger and validate pairing
    opt Bank checkpoint differs or is absent
        M->>P: Verify using Mac credentials and cursor
        P-->>M: Changes or failure
        M->>D: Save bank result
    end
    M->>D: Recheck authorization and merge eligible edits
    M-->>I: State, conflict indices and deferred bank IDs
    I->>L: Persist base, remaining edits and conflicts
```

### Exchange contract

The first authenticated request omits the ledger ID and sends empty lists. The response establishes the ledger identity. Subsequent writes must belong to that ledger. This example uses fictional IDs and contains no credentials.

```json
{
  "ledger": "11111111-1111-4111-8111-111111111111",
  "edits": [
    { "note": { "id": "example-transaction", "before": "", "after": "Train fare" } }
  ],
  "refresh": [],
  "checkpoints": {}
}
```

1. The iPhone coalesces repeated changes to the same target. Its outgoing request carries the original and desired values, bank IDs needing verification and their checkpoints.
2. The server validates the native bearer key, ledger identity, request limits, target uniqueness and permitted operations. A malformed request can fail as a whole.
3. The server compares each requested bank's checkpoint. The SHA-256 digest covers sorted account IDs, currencies and balances, plus transaction IDs, account IDs, dates, currencies, amounts and pending flags. Matching checkpoints skip a provider call. They do not establish that every piece of metadata matches.
4. A mismatch triggers an independent Mac fetch. The phone never supplies replacement Plaid amounts, balances or a Mac provider cursor. If the Mac fetch fails, current clients can receive a deferred bank ID and continue exchanging unrelated edits.
5. The server processes account records first, then other typed records, then transaction and budget edits. It rechecks authorization before returning data or committing edits. It returns the reconciled `state`, zero-based `conflicts` indices into the submitted edit list and `deferred` bank IDs.
6. The phone checks the response ledger and indices. It accepts the new base, preserves unverified bank rows for deferred banks and retries applicable edits for rows the Mac could not yet see. Other rejected edits appear under **Resolve changes**. The phone saves the result locally.

### Conflict rules

| Mac value at merge | Outcome |
|---|---|
| Equals the phone's original value | Apply the requested valid change. |
| Already equals the desired value | Accept the replay without duplicating it. This covers a lost response after a successful commit. |
| Differs from both | Preserve the Mac value and return the edit for owner review. |
| Target missing or change no longer applicable | Report a conflict or defer a dependent edit when bank verification is pending. |

Notes, category corrections, points and budget scopes are separate targets. A goal, account, reward balance, merchant rule, rollover setting, valuation or holdings snapshot is compared as its own record. Deleting a rule or rollover is supported. Removing a budget override uses an empty desired limit. The protocol does not expose arbitrary ledger deletion.

**Example.** Changing a note on one device and its category on the other normally merges. Changing the same note differently creates a conflict. **Keep Mac** discards the competing edit. **Queue iPhone edit** uses the latest known Mac value as the next precondition. A second concurrent change can conflict again. There is no clock-based winner. [Resolve changes on iPhone](IOS_APP.md#resolve-conflicting-edits).

## Interfaces and access

### Mac editor on port 4317

The desktop guard checks the Host header, cross-site API requests and supplied POST origins. The editor trusts local access and has no separate user login. Keep this listener on loopback. Never point Tailscale Serve or a public proxy at the editor.

| Method | Routes | Purpose |
|---|---|---|
| GET | `/healthz`, `/api/state`, `/api/revision` | Health, dashboard state and latest revision |
| POST | `/api/account`, `/api/reward`, `/api/goal`, `/api/budget`, `/api/budgets` | Account, reward, goal and budget writes |
| POST | `/api/correct`, `/api/review/batch`, `/api/rules/remove` | Corrections, review and rule removal |
| POST | `/api/import/preview`, `/api/import`, `/api/investments/import`, `/api/investments/holdings` | Statement and investment ingestion |
| POST | `/api/plaid/link`, `/api/plaid/exchange`, `/api/plaid/hosted`, `/api/plaid/sync`, `/api/plaid/disconnect` | Mac bank lifecycle |
| GET, POST | `/api/iphone-link` | Inspect or start the private route |
| POST | `/api/pair`, `/api/unpair`, `/api/native/pair`, `/api/native/revoke` | Issue or revoke separate web and native keys |

### Companion listener on port 4318

The private root redirects to `/phone.html`. The app checks for a private Serve route and rejects a configuration advertising public Funnel on that endpoint. The native client accepts a private HTTPS `.ts.net` host, uses an ephemeral URL session for exchanges and refuses HTTP redirects.

| Method and route | Authorization | Purpose |
|---|---|---|
| `GET /api/phone/state` | Web bearer key | Read a browser snapshot. |
| `POST /api/native/sync` | Native bearer key | Bootstrap, exchange edits and request bank verification. |
| `POST /api/native/bank` | Native bearer key and signed request proof | Start or finish shared Hosted Link sessions and disconnect banks. |

The Mac keeps a SHA-256 hash for each key type. Rotation replaces the previous key of that type. For bank management, the Mac verifies an HMAC-SHA256 proof over the request body using the shared Plaid secret. It also checks the ledger ID, a timestamp within 120 seconds of the Mac clock and a UUID nonce. The replay cache is process-local. The phone checks the returned Hosted Link URL before opening it. New banks need separate phone enrollment for direct fetching.

**Limits.** The desktop request body limit is 10 MiB. Native sync accepts up to 32 MiB, 50,000 edits and 100 requested bank IDs. The bank management route accepts 4 KiB. The Swift exchange timeout is 12 seconds without bank verification requests and 120 seconds with them.

## Timing and failure handling

| Trigger | Behavior |
|---|---|
| Mac service with Plaid configured | Polls every 30 minutes by default, independently of browser tabs. |
| Active Mac browser | Checks the revision every 12 seconds and on focus or visibility changes. Skips hidden tabs, open dialogs and active input controls. |
| iPhone unlock or restored connectivity | Attempts enabled direct and Mac checks, with a shared one-minute throttle. |
| Queued iPhone edits | With automatic Mac sync enabled, attempts a Mac exchange about 3 seconds after the last edit. |
| Open iPhone workspace | Every 90 seconds, checks the Mac if automatic sync is enabled. No scheduled polling while closed. |
| Mac unreachable or reply lost | Local edits stay queued until a successful exchange. Replays compare original and desired values. |
| Provider unavailable | Current clients can retain deferred downloads while other changes merge. Older requests without checkpoints can receive HTTP 502. |
| HTTP 400, 401 or 413 | Check ledger and edit validity, pairing or signed bank authorization, and request size respectively. Preserve local work while diagnosing. |

## Configuration

The server loads the environment and reads `.env` with dotenvy. Start with [the template](../.env.example) in a fresh installation. Use the [isolated launch instructions](../README.md#run-a-separate-demo).

| Variable | Default | Effect |
|---|---|---|
| `LEDGER_PROFILE` | `demo` | `demo` uses fictional data with Plaid disabled. `personal` opens a separate ledger. |
| `LEDGER_DATA_DIR` | `data` | Parent directory. The server appends the profile and `ledger.sqlite`. |
| `PORT`, `PHONE_PORT` | `4317`, `4318` | Loopback editor and companion ports. Update the private proxy target when changing the companion port. |
| `TAILSCALE_SERVE` | Off | `true` checks or starts the private Serve route at startup in personal mode. |
| `PLAID_CLIENT_ID`, `PLAID_SECRET` | Unset | Supply both to enable bank feeds in personal mode. Leave both unset for manual records and CSV. |
| `PLAID_ENV` | `sandbox` | `sandbox` or `production`. Keep test and real Items in separate ledgers. |
| `PLAID_COUNTRY_CODES` | `US` | Comma-separated countries for Link. |
| `PLAID_REDIRECT_URI` | Unset | Optional redirect for configured Link flows. |
| `PLAID_LIABILITIES` | Off | `true` requests supported credit liability fields on the Mac. |
| `PLAID_SYNC_MINUTES` | `30` | Mac polling interval, clamped to 5–1,440 minutes. |

## Release and recovery

- **Mac.** Back up the ledger and deploy the release binary and matching public directory together. Restart the server and check [health](http://127.0.0.1:4317/healthz).
- **iPhone.** Install the [signed target](../ios/README.md) over the existing app with the same identity. Keep saved notebooks readable when adding fields. Check unlock, offline access, a round trip and conflict resolution before relying on a release.
- **Backup.** Verify outstanding phone edits on the Mac first. Stop writes and make a consistent SQLite backup of the chosen Mac profile. With the service stopped, preserve the entire profile directory including any WAL files. Protect configuration and backups as sensitive data. A browser snapshot or transaction CSV cannot restore the complete ledger.
- **Recovery.** Preserve the current files before restoring a backup. Verify the restored profile, ledger identity and bank status before resuming device sync. A restore can bring back old key hashes or cursors. Check pairing and rotate keys when necessary. Revoke native and web access separately for a lost device. Handle any direct Plaid credentials separately.
- **Rollback.** Restore the prior matching executable and web files. Verify data-format compatibility before opening a newer ledger with older code. Preserve pending phone edits and avoid replacing the ledger merely to undo a UI change.

## Code map and verification

| Concern | Implementation |
|---|---|
| Mac process, storage, routing | [main.rs](../src/main.rs), [tailnet.rs](../src/tailnet.rs) |
| Classification, bank ingestion and imports | [ledger.rs](../src/ledger.rs), [plaid.rs](../src/plaid.rs), [import.rs](../src/import.rs), [investments.rs](../src/investments.rs) |
| Native protocol | [native.rs](../src/native.rs), [records.rs](../src/native/records.rs), [Ledger.swift](../ios/Fluxline/Core/Ledger.swift), [Records.swift](../ios/Fluxline/Core/Records.swift), [Transport.swift](../ios/Fluxline/Core/Transport.swift) |
| Web interface and snapshot | [app.js](../public/app.js), [model.js](../public/model.js), [analytics.js](../public/analytics.js), [reports.js](../public/reports.js), [phone.js](../public/phone.js), [offline.js](../public/offline.js) |
| Native lifecycle and local persistence | [FluxlineApp.swift](../ios/Fluxline/FluxlineApp.swift), [Session.swift](../ios/Fluxline/Session.swift), [Storage.swift](../ios/Fluxline/Core/Storage.swift) |
| Native reports and bank access | [Reports.swift](../ios/Fluxline/Core/Reports.swift), [BankFeed.swift](../ios/Fluxline/Core/BankFeed.swift), [BankLink.swift](../ios/Fluxline/Core/BankLink.swift), [BankTransfer.swift](../ios/Fluxline/Core/BankTransfer.swift) |

Run the [project checks](../README.md#development-and-releases). For protocol changes, update both codecs and exercise [Swift and Rust integration fixtures](../ios/Tests/Integration.swift). Test report semantics with [dashboard fixtures](../tests/dashboard.test.mjs). The [authentication suite](../ios/Tests/Authentication.swift) simulates prompts. Real Face ID and device Keychain behavior still need a physical device.
