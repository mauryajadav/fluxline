# Fluxline

Fluxline is a personal finance tracker for one owner. The Mac runs a Rust server and a browser dashboard. The native iPhone app keeps its own encrypted ledger. Both can fetch transactions from Plaid and work independently after setup. They exchange changes through a private Tailscale connection. No hosted Fluxline server is required.

![Fluxline overview showing sample cash flow, spending and upcoming payments](docs/images/overview.png)

## Follow a month of spending

Start with the overview to compare income and expenses, see what is due next and track net worth. Open Activity to find a purchase, correct its category or review an import. Set category budgets and use Trends to see how spending changes over time. You can start with CSV files and add Plaid later.

![Activity showing fictional purchases and category filters](docs/images/transactions.png)

Both screenshots use the built-in sample ledger. No bank connection is needed to try it.

## Quick start

In a fresh checkout on macOS with current stable Rust installed, run `cargo run --locked` and open [the dashboard](http://127.0.0.1:4317/). Stop it with Control-C. If another installation is running, use the isolated demo below.

For a blank ledger, copy [.env.example](.env.example) to `.env` in the fresh checkout and set `LEDGER_PROFILE=personal`. Restart the server. Keep the local SQLite files, credentials and bank exports private. The dashboard is intended for a trusted local machine. Never expose it to the public internet.

## Package the source

Run `make package` from a Git checkout to create `dist/Fluxline.zip` from the current commit. Review tracked files before distributing. Extract the ZIP and run the quick start from the Fluxline folder. For a Mac release build, run `cargo build --release --locked` and launch `./target/release/fluxline` from the project root so it can find `public/`. Build the iPhone app separately in Xcode with your own team and unique bundle identifier.

## Architecture

After pairing, you can edit on either device while the other is offline. The iPhone starts sync when it can reach the Mac. Plaid is optional and each device manages its own bank downloads.

![Mac and iPhone maintain separate ledgers and exchange queued edits and reconciled state over Tailscale](docs/images/architecture.svg)

### Inside a sync

If you change a transaction note on the train, the iPhone saves it locally. At the next exchange, the Mac compares the original and proposed values with its current copy. If both devices changed the same note differently, you can review it under **Resolve changes**.

![Four stages of sync from encrypted local storage through authentication and bank verification to conflict handling](docs/images/sync.svg)

[Explore storage, API routes and conflict rules](docs/ARCHITECTURE.md)

## Documentation

| Start here | What you’ll find |
|---|---|
| [Web app guide](docs/WEB_APP.md) | Mac dashboard, bank setup, CSV examples, reports, budgets and the read-only Safari companion |
| [iPhone app guide](docs/IOS_APP.md) | Face ID, direct bank downloads, working offline, sync controls and conflict resolution |
| [Architecture](docs/ARCHITECTURE.md) | System and sequence diagrams, local storage, trust boundaries, API routes, merge rules and failure modes |
| [iOS development guide](ios/README.md) | Xcode, signing, device installation, encrypted bank import and test commands |

## Which app should I use?

| Capability | Mac dashboard | Native iPhone app | Safari Home Screen companion |
|---|---|---|---|
| View saved data without internet | Yes, with the local server running | Yes, after pairing | Yes, after saving a snapshot |
| Edit while the other device is off | Yes | Yes | Read-only |
| Fetch from Plaid | With Mac credentials | With direct access configured per bank | Refreshes from Mac only |
| Exchange with the Mac | Writes to its local database | Two-way over Tailscale | Downloads a snapshot over Tailscale |
| Where data lives | Mac SQLite | Encrypted iPhone SQLite | Encrypted browser storage |

## Run a separate demo

From the repository root on macOS with Rust and Cargo installed, run the following in Terminal. The shell creates a temporary directory and uses separate ports. The demo profile disables Plaid. The sample calendar is fixed at November 13, 2026.

```sh
(
  set -e
  cargo build --locked
  demo_dir="$(mktemp -d)"
  project="$PWD"
  ln -s "$project/public" "$demo_dir/public"
  cd "$demo_dir"
  LEDGER_PROFILE=demo LEDGER_DATA_DIR="$demo_dir/data" \
    PORT=14317 PHONE_PORT=14318 TAILSCALE_SERVE=false \
    "$project/target/debug/fluxline"
)
```

Open [the demo](http://127.0.0.1:14317/). Press **Control-C** in Terminal when finished. The temporary ledger stays separate from the personal ledger.

## Development and releases

- [Rust server](src/main.rs) owns the Mac ledger, bank polling and both HTTP listeners.
- [Web interface](public/app.js) uses browser JavaScript modules and bundled fonts. Rust serves `public/` directly.
- [Native app](ios/Fluxline/FluxlineApp.swift) uses SwiftUI and Swift Charts. Open the [Xcode project](ios/Fluxline.xcodeproj) for device work.

Run the checks from the repository root. The Swift checks need macOS with Xcode, and the dashboard tests use Node.js 22.7 or later.

```sh
cargo fmt --check
cargo clippy --locked --tests -- -D warnings
cargo test --locked
node --test tests/dashboard.test.mjs
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./ios/check.sh
```


## License

Fluxline is available under the [MIT License](LICENSE). Bundled fonts retain their [own licenses](public/fonts).
