# Fluxline iOS development guide

[iPhone user guide](../docs/IOS_APP.md) · [Web app guide](../docs/WEB_APP.md) · [Architecture](../docs/ARCHITECTURE.md) · [Project home](../README.md)

Use this guide to install or update the SwiftUI app. For everyday tasks, including manual refresh and conflict resolution, start with the [iPhone user guide](../docs/IOS_APP.md).

## Build and install

The [target configuration](Fluxline.xcconfig) supports iPhone on iOS 17 and later. The project uses SwiftUI, Swift Charts, SQLite, CryptoKit, Keychain and LocalAuthentication. Glass controls and tab bar minimization are guarded by iOS 26 availability checks. Earlier supported versions use standard controls and materials.

1. Install [Xcode](https://apps.apple.com/us/app/xcode/id497799835) 26 or later with the iOS platform. Sign in to your developer account under Xcode settings.
2. Open [Fluxline.xcodeproj](Fluxline.xcodeproj). Select the Fluxline target and choose **Signing & Capabilities → Team**. Keep automatic signing enabled. A new installation may need a unique bundle identifier in [Fluxline.xcconfig](Fluxline.xcconfig).
3. Connect and trust your iPhone, set a device passcode and follow [Apple’s Developer Mode instructions](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) if prompted. Select the physical iPhone as the run destination and press **⌘R**.
4. Authenticate when the app opens. Follow [first pairing](../docs/IOS_APP.md#first-pairing) for a new installation. Use a matching Mac server and dashboard. The private link points to the companion listener.

**For an existing installation**, keep the same signing team and bundle ID. Install over the current app. Check the development profile in Xcode if the app stops launching. Sync and verify the Mac copy before uninstalling, resetting the device passcode or changing the app identity. The local database is excluded from backups and its encryption key belongs to the device.

## Direct bank enrollment

Basic pairing supports offline work and two-way edits without storing Plaid credentials on the phone. Direct fetching is optional. It lets the iPhone contact Plaid while the Mac is off.

**Credential trade-off.** The app handles the Plaid application secret and access tokens while unlocked. Device-only Keychain protects the stored copy. A Plaid secret can have broader scope than one bank, and [Plaid advises keeping long-lived tokens off clients](https://plaid.com/docs/api/). Prefer Mac-only access when direct credentials on the device are inappropriate. Never put credentials into source files, build settings, command arguments, chat or logs.

### Encrypted transfer from the installed Mac

Use this process only for a paired physical device with a matching personal ledger. The [sealing helper](Tools/SealBanks.swift) reads the installed `~/Library/Application Support/Fluxline/.env` and `data/personal/ledger.sqlite` under that directory. It expects an explicit Plaid environment matching the linked Items. A custom data directory needs separate handling.

1. Sync the native app with the Mac so its bank list is current. Launch the development app once with the Xcode launch argument `prepare-bank-import`. Remove the argument for subsequent normal launches.
2. The phone creates a Secure Enclave key and writes `tmp/bank-import.public` in its application container. Transfer that public file through the paired Xcode device tooling to a private temporary Mac directory. Leave the wrapped key on the phone.
3. The Mac helper takes that directory as its only argument. It writes `bank-import.sealed` there. Use the same paired device tooling to put that sealed file into the app's `tmp/` directory. Keep temporary files out of the project and shared folders.
4. Within 15 minutes, open Fluxline and choose **Import and fetch on unlock** or **Import for manual fetch**. If the app is already open, use **More → Sync & bank connections → Import bank access from Mac**. Leave the app open during verification.
5. Check each bank for **Direct fetch**. The phone verifies the bank identity and downloads transactions before storing access. Previously configured connections are skipped. The app attempts to clear the temporary key and package files on completion or cancellation and writes a status receipt without credentials. Remove the Mac staging copies after verification.

The helper runs independently of the Mac HTTP server. See [BankTransfer.swift](Fluxline/Core/BankTransfer.swift) for the package format. If a transfer expires, dismiss it and prepare a new package.

### Individual setup

Under **More → Sync & bank connections**, open a linked institution. Verify the environment and Item ID. In **Private device setup**, supply the client ID, environment secret and token for that Item. Review the device risk and select **Verify and fetch**. Test with a sandbox ledger first. For normal use and removal, see [manage bank access](../docs/IOS_APP.md#manage-bank-access).

## Verification

Run from the repository root on macOS with full Xcode. The environment variable applies to the current shell.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./ios/check.sh
xcodebuild -project ios/Fluxline.xcodeproj -scheme Fluxline \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$PWD/ios/build/Simulator" CODE_SIGNING_ALLOWED=NO build
```

[check.sh](check.sh) type-checks Swift using the Mac SDK, runs [authentication simulations](Tests/Authentication.swift), builds the Rust release executable and runs [integration tests](Tests/Integration.swift) against a temporary demo server. Tests cover local encryption, failed decryption, imports, reports, stale forms, conflict resolution, replay, bank outages and mocked Plaid pages. The simulator build also compiles iOS-only code.

### Physical device checks

- Open the app, cancel Face ID, retry and return from the background. Confirm the ledger stays hidden until authentication succeeds.
- With a test ledger, edit a note offline, reopen the app and check that the edit is still queued. Reconnect and verify the note on the Mac. Change the category on the Mac and check the next iPhone exchange.
- Change the same test note differently on both devices. Compare the versions under **Resolve changes** and verify the chosen result after another sync.
- For an enrolled test bank, leave internet on and the Mac unavailable. Use **Fetch banks on iPhone**, confirm the local result, then bring the Mac back and sync.
- Check light and dark appearance, large text and an empty reporting period. Use fictional data for screenshots.

For implementation details see [storage and ownership](../docs/ARCHITECTURE.md#storage-and-ownership) and the [exchange contract](../docs/ARCHITECTURE.md#exchange-contract).
