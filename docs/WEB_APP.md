# Fluxline web app

[Project home](../README.md) · [iPhone app](IOS_APP.md) · [Architecture](ARCHITECTURE.md)

Open [the Mac dashboard](http://127.0.0.1:4317/) in a browser on the Mac. The dashboard edits the ledger on that computer. The [Safari companion](#safari-home-screen-companion) has a separate private address and opens a read-only copy.

[Screen guide](#find-a-task) · [Report calculations](#understand-the-reports) · [CSV statements](#statement-imports) · [Investments](#investment-imports) · [Banks](#bank-connections) · [Pairing](#connect-an-iphone) · [Troubleshooting](#troubleshooting)

## First session

1. Check the status near the refresh control. **Sample data** indicates the demo ledger. Use the [isolated demo](../README.md#run-a-separate-demo) to experiment.
2. In a personal ledger, open **Accounts → Add account** to track an account manually, or **Settings → Bank connections → Connect a bank** to use Plaid.
3. [Import a statement](#statement-imports) or select **Sync now** for an existing bank connection.
4. Open **Activity** and compare a posted purchase with its statement. Check the date, account, sign and category. Then open **Review inbox** to handle uncertain entries.
5. Open **Overview** and choose a month that contains the imported records. Select a chart point to inspect what contributed to it.

**Sync now** requests available bank changes on the Mac. The native iPhone initiates exchanges between devices. If an edit is still queued on the phone, use [Sync with Mac](IOS_APP.md#choose-a-refresh-action) there.

## Find a task

| Screen | What to do |
|---|---|
| **Overview** | Compare income and spending over 3, 6 or 12 months. Switch between bars and lines. Drag over a chart or focus a point and use arrow keys. Open **Stats** for purchase statistics. |
| **Activity** | Search and filter transactions, switch between list and calendar, inspect bank details and correct a transaction. **Export CSV** exports the filtered list. **Export day** uses the selected calendar day. |
| **Trends** | Choose day, week, month, year or a custom range. Switch between **Cash flow**, **Spending**, **Income** and **Ledger** without losing the account filter. Open **Report methodology** for definitions. |
| **Accounts** | Check assets, debts, credit utilization, net worth history and account details. Update manual balances when you have new figures. |
| **Budgets** | Set a recurring plan, a one-month override, an overall limit and an income target. Track progress against limits and savings goals. |
| **Investments** | Import dated valuations and current holdings for a USD investment account. Inspect growth, contributions, drawdown and income. |
| **Recurring** | Review estimated subscription and bill dates against source transactions. Upcoming estimates and card statement amounts can have different sources. |
| **Money movement** | Inspect both sides of matched transfers and card payments. Classify unresolved entries before relying on spending totals. |
| **Review inbox** | Review grouped activity and apply a correction to the appropriate entries. Use a learned rule only when future matches should receive the same category. |
| **Settings** | Change appearance, manage bank connections, remove learned rules and manage the two iPhone pairing keys. |

Choose **System**, **Light** or **Dark** in the sidebar or **Settings → Appearance**. Each browser stores its own choice. The eye control masks amounts on screen. Exported statements still contain financial data.

## Understand the reports

Only posted USD transactions contribute to USD cash flow. Pending and foreign-currency transactions can still appear in Activity. Weeks begin on Monday. Current-period comparisons use the corresponding elapsed portion of the previous period. Net worth uses the latest available USD balances.

- **Net spending** equals purchases less refunds. A refund reduces its spending category.
- **Net cash flow** equals income plus signed cash rewards minus net spending. Reward points are tracked separately.
- **Savings rate** divides net cash flow by income. With no positive income, the rate is unavailable.
- Transfers, card payments and unresolved movements stay separate from spending. Paying a card after a purchase should count the purchase once.
- **Income distribution** shows the cash sources and destinations. A category with excess refunds contributes a credit. Negative rewards appear as reversals. A shortfall balances the chart when outflows exceed inflows.

For example, $3,200 in income, $1,200 in purchases, a $100 refund and $20 in rewards produce $1,100 in net spending and $2,120 in net cash flow. A separate $500 card payment leaves those totals unchanged.

![Sample income distribution in a narrow and a wide browser panel](../output/ios/review/web.png)

## Correct transactions and plan spending

Open an entry in **Activity**. Inspect the posted and authorized dates, category explanation, original source and any matching transfer. Choose a category, add a note if needed and select **Save correction**. An individual correction takes precedence over learned rules. Person-to-person rules also use direction, the other party and memo. Remove a learned rule under **Settings → Learned rules**.

In **Budgets**, a monthly value overrides the recurring amount. Use zero to skip that month's limit. Remove the monthly override to use the recurring amount again. Carryover tracks unused funds from the selected starting month for eligible categories. Review the selected month and scope before saving a whole plan.

## Statement imports

1. Choose the destination account under **Activity → Import CSV**. If the account is missing, create it first.
2. Choose a CSV. Negative amounts are purchases by default. Select **Positive amounts are purchases in this file** only for the opposite sign convention.
3. Select **Preview import**. Verify the account, signs, sample rows and duplicate count. Correct any row errors before proceeding.
4. Select **Import transactions**. Check the imported dates in Activity.

```csv
Date,Description,Amount,Transaction ID,Currency,Category,Points
2026-11-02,Northwind Payroll,3200.00,pay-001,USD,Paycheck,
2026-11-04,Example Market,-97.62,card-017,USD,Groceries,98
2026-11-06,Example Market,12.00,refund-018,USD,Groceries,
```

Use `YYYY-MM-DD` or `MM/DD/YYYY` dates, a description or merchant, and either an amount or separate debit and credit columns. Headers are case-insensitive. Quote amounts containing commas. Both apps read `"12,34"` as 12.34 and `"1,234.56"` as 1234.56. Each row must have the same number of fields as the header. The web form accepts up to 8 MiB and the server supports up to 50,000 statement rows per file.

**Avoid double counting.** A stable transaction ID is the best duplicate check within an account. Without one, Fluxline uses date, merchant, signed amount, currency and the occurrence number of identical rows in the file. Overlapping Plaid and CSV history can represent the same purchase with different IDs. Prefer separate date ranges.

## Investment imports

Create a USD investment account and select it in **Investments**. The following examples use dollars.

**Import history CSV** accepts one closing valuation per date, including every external flow date. Positive flow is a contribution. Negative flow is a withdrawal. A new row replaces the existing observation for the same account and date.

```csv
date,value,flow,benchmark,dividends,interest,realized,unrealized
2026-09-30,10000,0,100,0,0,0,0
2026-10-31,10750,500,102,25,0,0,225
```

Only `date,value,flow` are required. Benchmark values are positive index levels. Time-weighted return assumes end-of-day flows. Annualized XIRR requires a usable cash-flow series with a single sign change. See **Return methodology** in the app.

**Import holdings CSV** takes the as-of date separately. Each value is the entire position's market value. The account keeps the latest holdings snapshot. An older date is rejected.

```csv
symbol,asset_class,value
EXAMPLE,Equity,8750
CASH,Cash,2000
```

The web investment forms accept up to 5,000,000 bytes per file. Split histories above 20,000 valuations. A holdings snapshot supports up to 10,000 positions.

## Bank connections

If the account is already linked, use **Settings → Bank connections → Sync now**. The Mac also polls while the service runs. The timestamp indicates a completed request. Your institution may publish additional transactions later.

For a new setup, use the personal profile and configure the Mac as described in [configuration](ARCHITECTURE.md#configuration). The demo profile disables Plaid. Keep sandbox experiments in a separate data directory.

1. Select **Connect a bank**. Production opens Plaid Hosted Link in a separate tab.
2. Finish authorization there. Return to Fluxline and select **Finish connection**.
3. Check the institution, last sync and history status. Use **Reconnect** if the connection needs attention.
4. **Disconnect** removes the bank connection while retaining existing ledger history. To stop only the iPhone's direct downloads, use [Remove direct credentials](IOS_APP.md#manage-bank-access) on that phone instead.

## Connect an iPhone

Open [Settings → iPhone companion](http://127.0.0.1:4317/#settings/iphone). Connect both devices to the same Tailscale network. Select **Check connection** and, if offered, **Start private link**. Copy the displayed HTTPS URL. The same private host supports two separate keys.

| Phone experience | Create on Mac | Revoke on Mac |
|---|---|---|
| [Native SwiftUI app](IOS_APP.md#first-pairing) | **Create native sync key** under **Native iPhone app** | **Revoke native sync** |
| Safari snapshot | **Generate pairing key** | **Revoke web access** |

Each key type has one current value. Replacing one invalidates the previous key of that type. Existing local data and separately configured direct bank access remain on the device.

## Safari Home Screen companion

The browser tab and Home Screen icon use PNG versions of the native app artwork. If a saved shortcut still shows the old icon, reload the private URL in Safari and add it again. Verify the new shortcut opens the correct ledger before removing the old one. A new shortcut may require web pairing.

1. Open the private HTTPS URL in Safari. Use **Share → Add to Home Screen**, then launch the new icon.
2. Enter the web pairing key, choose a snapshot passphrase of at least 12 characters and tap **Pair and save snapshot**.
3. Under **More → Settings**, check **Saved on this device** and **Latest bank sync in snapshot**. The capture time and bank sync time can differ.
4. Use **Refresh snapshot** while the Mac is reachable. Offline, unlock the last saved copy with your passphrase.

**Lock snapshot** closes the current session. **Forget snapshot** removes the local copy and its saved web key. If you lose the passphrase, forget the saved snapshot and pair again while connected. Browser storage can be cleared, so keep the Mac ledger backed up.

## Troubleshooting

| Symptom | Check |
|---|---|
| Dashboard will not open | Run `cargo run --locked` and check [local health](http://127.0.0.1:4317/healthz). A healthy service returns `Fluxline`. |
| A phone edit is missing | Check the iPhone's queued edits and conflicts. A visible idle Mac tab checks for changes every 12 seconds. Finish editing an open form and refresh the page if needed. |
| No spending in a report | Check the account, date range, currency, pending status and classification. A card payment appears in Money movement. |
| A bank is missing on the phone | Sync the native app with the Mac first. New banks initially use the Mac feed. Configure direct access separately if desired. |
| The Safari icon only shows a snapshot | This is the browser companion. Open the [native app](IOS_APP.md) for offline editing and independent fetching. |
