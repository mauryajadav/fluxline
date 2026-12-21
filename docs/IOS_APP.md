# Fluxline for iPhone

[Project home](../README.md) · [Mac dashboard](WEB_APP.md) · [Install with Xcode](../ios/README.md) · [Architecture](ARCHITECTURE.md)

**With the Mac off**, you can open the native app, view the last saved ledger, edit records and import statements. With internet access, banks marked **Direct fetch** can also download new transactions. When the Mac is available again, use **More → Sync & bank connections → Sync with Mac** to exchange changes.

If the icon asks for a *snapshot passphrase*, you opened the [Safari companion](WEB_APP.md#safari-home-screen-companion). Open the app installed through Xcode for editing and direct bank access.

[Pairing](#first-pairing) · [Tabs](#use-the-five-tabs) · [Transactions](#inspect-a-transaction) · [Income chart](#read-income-allocation) · [Refresh actions](#choose-a-refresh-action) · [Bank access](#manage-bank-access) · [Conflicts](#resolve-conflicting-edits) · [Troubleshooting](#troubleshooting)

## First pairing

Skip this section if you already see your accounts. Updating the existing app usually requires no new pairing key.

1. Start Fluxline on the Mac. Connect both devices to the same Tailscale network.
2. On the Mac, open [Settings → iPhone companion](http://127.0.0.1:4317/#settings/iphone). Use **Check connection** or **Start private link** to get the private HTTPS URL.
3. In **Native iPhone app**, choose **Create native sync key**. The separate **Generate pairing key** button belongs to the read-only browser companion.
4. Open the native app and authenticate. Enter the private URL and the native key, then tap **Pair with Mac**. Keep this key private because it permits ledger edits.
5. Check a familiar account and transaction. Under **More → Sync & bank connections**, confirm the Mac host and **Last Mac sync** time.

Pairing downloads the ledger and bank list. Direct access to a bank needs [separate enrollment](#manage-bank-access).

## Open and lock

Fluxline requests authentication automatically at launch and after returning from the background. Use Face ID, Touch ID or device passcode as offered. Cancelling leaves the app locked. Tap **Try again** or reopen the app. For an immediate lock choose **More → Lock Fluxline**.

Choose **More → Appearance** for **System**, **Light** or **Dark**. The eye on Overview hides amounts on that screen only. Lock the app before handing the phone to someone else.

## Use the five tabs

| Tab | Common tasks |
|---|---|
| **Overview** | Tap net worth to open accounts. Change the month with the arrows or tap the month to return to the current one. Inspect cash flow, spending mix, budget progress, upcoming payments and recent entries. |
| **Trends** | Select a day, week, month, year or date range and a USD account. Switch between **Flow**, **Spending**, **Income** and **Ledger**. On time-series charts, select a point and open its dated list of entries. |
| **Activity** | Search by merchant, category, note or memo. Switch between list and calendar, filter by account or status, and edit a transaction. Use the menu for the review inbox and CSV export. |
| **Budgets** | Set monthly or recurring limits and an income target. Edit the whole plan or one category. Use zero to skip a month, or remove an override to restore the recurring limit. |
| **More** | Find sync, bank connections, review, accounts and goals, money movement, recurring payments, investments, CSV import, merchant rules, appearance and manual lock. |

### Inspect a transaction

Tap an entry in **Activity**, **Overview** or a report. The summary shows the signed amount, status, account, category and any notes or payment memo. A matched transfer links to the other side.

- **Bank details & identifiers** shows the institution, original description, payment channel, location, classification and IDs where available. A provider timestamp keeps its original offset. **Date only** means the source supplied no precise time.
- **Source record** opens formatted JSON. Switch between **Source** for the filtered bank or CSV fields and **Fluxline** for the local record with signed amounts in minor units. A $12.34 purchase appears as `-1234` in the latter. **Copy JSON** uses the local clipboard with a two-minute expiry. Treat the contents as private.
- **Merchant statistics** compares posted entries with the same merchant name, activity type, direction and currency. Tap **Posted entries** to inspect the group. The total, average, median and 90th percentile use absolute amounts.
- **Monthly statistics** opens the corresponding USD report. You can also select a month in **Overview** and tap **Stats**. Tap an amount with an arrow to see the entries behind it.

After upgrading, run **More → Sync & bank connections → Sync with Mac** to load source records for existing entries. They remain available offline. If neither device retained the original, the app shows the Fluxline record alone.

| Transaction summary | Source JSON | Monthly statistics |
|---|---|---|
| ![Fictional purchase](../output/ios/transactions/detail.png) | ![Sample JSON in dark mode](../output/ios/transactions/raw.png) | ![Posted USD activity](../output/ios/transactions/stats.png) |

### Read income allocation

Open **Trends → Income**. The ring shows where available funds went. Its center shows savings, a shortfall or zero net cash flow. Tap the center to see all contributing cash-flow transactions. Tap a category to see its purchases and refunds.

| Light appearance | Dark appearance with larger text |
|---|---|
| ![Income allocation with fictional transactions](../output/ios/review/Income.png) | ![Income allocation with larger text](../output/ios/review/Income-dark.png) |

The percentages use total cash sources, including cash rewards, excess refunds and any shortfall. The savings rate on **Flow** uses income alone as its denominator. Those percentages can differ. [See a worked example](WEB_APP.md#understand-the-reports).

### Edit and import offline

- **Correct a transaction.** Open a row in Activity, check its date and account, tap **Edit**, change the note, points or category and tap **Save on iPhone**. Enable **Remember for this merchant** only for a repeatable rule. Review or remove learned rules in **More → Merchant rules**.
- **Track a goal or manual balance.** Open **More → Accounts & goals**. Choose a goal or manual account to edit. For credit-card rewards, open the relevant card. Bank-reported balances update through bank downloads.
- **Import a file.** Open **More → Import CSV**. Select **Statement**, **Valuations** or **Holdings**, then the destination account. Choose a UTF-8 CSV up to 10,000,000 bytes or paste its text. Check the sign convention or as-of date, choose **Preview import**, review the rows and duplicates and tap **Import on iPhone**. See [statement examples](WEB_APP.md#statement-imports) and [investment examples](WEB_APP.md#investment-imports).
- **Export a selection.** Filter Activity or choose a calendar day. Open the menu and choose **Export displayed entries**. This creates an unencrypted CSV of the displayed records. It does not contain the sync queue, settings or credentials.

A successful save updates local storage. Check **Queued edits** before removing the app or changing devices.

## Choose a refresh action

Open **More → Sync & bank connections** or use the sync control on Overview.

| Action | What happens | Required connection |
|---|---|---|
| **Fetch banks on iPhone** | Contacts Plaid for all directly configured banks and saves results locally. | Internet on iPhone. Mac may be off. |
| **Sync with Mac** | Sends queued edits and bank comparisons, then downloads the Mac's latest ledger. The Mac may contact Plaid to verify changes. | Mac running Fluxline and reachable over Tailscale. |
| Pull down on **Overview** or use its refresh button | Tries direct downloads first, then the Mac exchange. Each completed bank download is saved locally. | Each step uses its own connection. |
| **Fetch banks on unlock** | Enables automatic direct checks after authentication and on connectivity changes. | Internet and at least one direct bank. |
| **Auto-sync with Mac** | Checks the Mac after authentication, about 3 seconds after edits and every 90 seconds while the workspace is open. | Private link to the Mac. |

Automatic checks triggered by opening the app or changing networks share a one-minute throttle. The 90-second check contacts the Mac only. Manual controls work independently of those switches. The app has no scheduled bank fetch while closed. A successful request retrieves what Plaid currently has available.

## Manage bank access

In **Sync & bank connections**, check each institution's label.

- **Mac only** means the phone receives that bank's data during Mac sync.
- **Direct fetch** means the phone also has credentials for that specific bank connection. You can use **Fetch banks on iPhone** while the Mac sleeps.

For a prepared encrypted transfer, open the app within 15 minutes. Choose **Import and fetch on unlock** or **Import for manual fetch**. If already authenticated, tap **Import bank access from Mac**. Keep the app open while it verifies each connection. Existing direct connections are skipped. See the [setup guide](../ios/README.md#direct-bank-enrollment) for enrollment details and credential risks.

**Shared connection changes** require the Mac over Tailscale. With direct production access configured, use **Connect a bank** or **Reconnect with Plaid**, complete authorization in the browser, return to Fluxline and select **Finish connection**. A new connection starts in Mac-only mode.

| To stop… | Choose… | Effect |
|---|---|---|
| Automatic phone downloads | Turn off **Fetch banks on unlock** | Manual downloads remain available. |
| Direct access on this phone | Open the bank → **Remove direct credentials** | Removes the local credentials for this bank. Mac feed and saved history remain. |
| A shared bank link | Sync pending changes, open the bank → **Disconnect from both devices** | Disconnects the provider link. Earlier transaction history remains. |
| Mac sync for the paired key | Mac **Settings → Revoke native sync** | Rejects future exchanges with that key. Local copies and direct bank credentials remain. |

## Resolve conflicting edits

The Mac accepts independent edits automatically. For example, you can write a note on the iPhone while changing the category of the same transaction on the Mac. If you change that note to two different values, the phone puts the competing versions under **Sync & bank connections → Resolve changes**.

1. Compare **Mac** and **iPhone**. Copy any text you want to combine before choosing.
2. Choose **Keep Mac** to discard your competing phone edit, or **Queue iPhone edit** to retry your version against the current Mac value.
3. Tap **Sync with Mac**. Check the queue, the conflict list and the final record. Another change on the Mac can produce a new conflict.

The phone may offer only **Keep Mac** if the original entry disappeared or a replacement is no longer valid. Goals and manual accounts are compared as whole records. For mixed changes, keep the Mac version and reapply the desired details after reviewing it.

## Troubleshooting

| Symptom | What to do |
|---|---|
| **Mac unavailable** | Keep working locally. Check that the Mac is awake, Fluxline is running and Tailscale is connected on both devices. Retry **Sync with Mac**. |
| Bank updates are waiting for verification | The Mac could not confirm the bank feed. Phone downloads remain local and unrelated edits can sync. Check the Mac's bank connection and retry. |
| A bank was deliberately disconnected | If you are willing to replace unconfirmed phone downloads, use **Use Mac bank records…**. A successful exchange takes the Mac copy and keeps owner edits for reconciliation. |
| A pairing key is rejected | Check that you used the native key. If needed, choose **Replace native sync key** on Mac, then **Update Mac pairing** on iPhone for the same ledger. |
| A form changed while you were editing | Preserve your intended changes, reopen the record and compare it with the latest saved version before submitting. |
| A development build stops launching | Check signing in Xcode. Install an updated build using the same team and bundle ID. [See the development guide](../ios/README.md). |

**Before erasing or replacing this phone**, sync, resolve outstanding conflicts and verify important changes on the Mac. **Erase iPhone data** clears this app's local database and Keychain entry, including unsynced work. It does not disconnect the shared bank links.
