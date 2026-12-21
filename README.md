# Fluxline

Fluxline is a local-first personal finance tracker for Mac and iPhone. See what you earned, where it went and what is due next. Import statements, set budgets and track net worth without running a hosted database. Plaid bank downloads are optional.

[Mac dashboard](#mac-dashboard) · [iPhone app](#iphone-app) · [Architecture](#architecture) · [Install on Mac](#install-on-mac) · [Install on iPhone](#install-on-iphone)

## Mac dashboard

![Fluxline overview showing sample cash flow, spending and upcoming payments](docs/images/overview.png)

### Follow a month of spending

Start with the overview to compare income and expenses, see what is due next and track net worth. Open Activity to find a purchase, correct its category or review an import. Set category budgets and use Trends to see how spending changes over time. You can start with CSV files and add Plaid later.

![Activity showing fictional purchases and category filters](docs/images/transactions.png)

## iPhone app

Check cash flow in **Overview**, edit purchases in **Activity** and compare monthly limits in **Budgets**. Once paired, the native app saves edits on the phone even when the Mac is off.

<p align="center">
  <img src="docs/images/iphone-Home.jpg" width="31%" alt="iPhone Overview with sample net worth and cash flow">
  <img src="docs/images/iphone-Activity.jpg" width="31%" alt="iPhone Activity with sample purchases">
  <img src="docs/images/iphone-Budgets.jpg" width="31%" alt="iPhone Budgets with six months of sample spending">
</p>

All Mac and iPhone screenshots use the built-in sample ledger.

## Architecture

After pairing, you can edit on either device while the other is offline. The iPhone starts sync when it can reach the Mac. Plaid is optional and each device manages its own bank downloads.

![Mac and iPhone maintain separate ledgers and exchange queued edits and reconciled state over Tailscale](docs/images/architecture.svg)

### Inside a sync

If you change a transaction note on the train, the iPhone saves it locally. At the next exchange, the Mac compares the original and proposed values with its current copy. If both devices changed the same note differently, you can review it under **Resolve changes**.

![Four stages of sync from encrypted local storage through authentication and bank verification to conflict handling](docs/images/sync.svg)

[Explore storage, API routes and conflict rules](docs/ARCHITECTURE.md)

## Install on Mac

Install [Rust and Cargo](https://rustup.rs/) and Git. In Terminal, run

```sh
git clone https://github.com/mauryajadav/fluxline.git
cd fluxline
cargo run --locked
```

Open [the dashboard](http://127.0.0.1:4317/). A fresh checkout starts with sample data and disables Plaid. Keep Terminal running while you use the dashboard. Press Control-C to stop. If another installation is running, use the [isolated demo](#run-a-separate-demo).

For a blank ledger, stop the server, run `cp -n .env.example .env` in the checkout, set `LEDGER_PROFILE=personal` in `.env` and run `cargo run --locked` again. Choose your profile before pairing. Keep the database, credentials and exports private. Never expose the Mac editor to the internet.

## Install on iPhone

The native app builds from source. You need Xcode 26 or later with the iOS platform, an Apple developer account and an iPhone running iOS 17 or later with a passcode.

1. On the Mac, open `ios/Fluxline.xcodeproj` in Xcode. Sign in under Xcode settings. Set a unique bundle identifier in `ios/Fluxline.xcconfig` and select your team under **Signing & Capabilities**.
2. Connect and trust the iPhone. Enable Developer Mode if prompted. Choose the phone as the run destination and press **⌘R**.
3. Run Fluxline on the Mac and connect both devices to the same [Tailscale](https://tailscale.com/download) network. In the dashboard, open **Settings → iPhone companion → Start private link**.
4. Under **Native iPhone app**, choose **Create native sync key**. Authenticate on the phone, enter the private HTTPS URL and native key, then tap **Pair with Mac**. Keep the key private.
5. Verify the ledger and check **More → Sync & bank connections → Last Mac sync**. For updates, keep the same signing team and bundle ID.

See the [Xcode guide](ios/README.md) for device setup and the [iPhone guide](docs/IOS_APP.md) for offline use and conflict resolution.

## Package the source

Run `make package` from a Git checkout to create `dist/Fluxline.zip` from the current commit. Review tracked files before distributing. Extract the ZIP and run the quick start from the Fluxline folder. For a Mac release build, run `cargo build --release --locked` and launch `./target/release/fluxline` from the project root so it can find `public/`. Build the iPhone app separately in Xcode with your own team and unique bundle identifier.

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
