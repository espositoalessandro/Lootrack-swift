# Lootrack roadmap

## v1.0 First personal-use release

- [x] **Record transactions in multiple currencies.** Choose a currency for each expense or income, preselected from the default transaction currency setting. Preserve the recorded amount and currency through edits and Google Sheets v5 sync. Treat pre-release records without a currency as EUR and use the dashboard picker to view totals and charts by currency.
- [x] **Polish the Add Transaction flow.** Make everyday manual entry quick, with useful defaults, a clear path from amount to Save, and easy access to date, category, and currency when they need changing.
- [x] **Complete custom widget creation.** Replace the numeric and chart placeholders with a setup flow. Let users choose what the widget shows, preview it, save it, and add it to the dashboard.

**Suggested pre-release check.** Start with a fresh install connected to a Google Sheets v5 workbook. Create, edit, delete, and find transactions offline, including at least one non-EUR transaction. Reconnect and verify that sync preserves amounts and currencies without losing or duplicating entries.

## v1.1 Background refresh and Home Screen widgets

- [ ] **Refresh in the background.** Refresh the configured sync provider when iOS grants background time. Catch up when the app reopens, including after a force quit. [Apple’s background refresh guidance](https://developer.apple.com/forums/thread/721584)

- [ ] **Expose dashboard widgets on the iOS Home Screen.** Let users add any built-in or custom dashboard widget through WidgetKit and select the desired widget in the native configuration UI. Support numeric values, bar charts, and line charts with layouts appropriate to the widget size. Reuse calculated dashboard results through a shared App Group cache, refresh after local changes and synchronization, and handle deleted widgets and date-range changes. Verify App Group entitlements and extension signing with the free Personal Team on a physical device before implementation, and ensure automatic deployment renews both provisioning profiles as needed.

- [ ] **Open Add Transaction directly via deep links.** Register a custom URL scheme and route `lootrack://transactions/add` to the existing Add Transaction sheet, both on cold launch and while the app is running. Reuse the same route for a dedicated quick-entry Home Screen widget. Keep routing extensible for future destinations.

## v1.2 Shortcuts integration

- [ ] **Expose Add Transaction as an App Shortcut.** Provide a native App Intent that opens the existing Add Transaction sheet, reusing the v1.1 routing infrastructure. Support quick access through Shortcuts and compatible system entry points such as Siri and the Action Button. Leave prefilled transaction parameters and AI-assisted entry for the later utilities release.

## v2.0 Sync and data portability

- [ ] **Open widget details on tap.** Let users tap built-in and custom dashboard widgets to see a larger view, the date range, and the transactions or breakdown behind the numbers.

- [ ] **Add iCloud as a sync provider.** Offer iCloud alongside Google Sheets and support switching providers while preserving local records.
- [ ] **Import and export all app data.** Export a restorable backup of transactions, categories, subcategories, tags, dashboard widgets and layout, and preferences. Verify that it restores into a fresh install and keeps transaction currencies intact.
- [ ] **Display amounts in a chosen currency.** Prepare converted transaction amounts and dashboard totals on demand using historical reference rates. Cache prepared amounts on the device, label converted figures as estimates, and indicate when a total is partial because historical rates are missing.
- [ ] **Account for multiple currencies in custom widgets.** Revisit how custom widget calculations interact with the dashboard currency picker and historical currency conversion. Consider adding an optional currency filter during widget creation, and decide whether it belongs to each value or to the widget as a whole. Define how values in different currencies can be combined without adding unconverted amounts.

**Other features to consider**

- Recurring transactions for rent, subscriptions, and salary.

## v3.0 Utilities and Apple Foundation Models

- [ ] **Ship the Apple Foundation Models integration.** Decide which utilities to ship, starting with the category and subcategory suggestions already in development.
- [ ] **Add AI-assisted transaction dictation.** Let users say “€28 for dinner yesterday” and use AFM to prefill the Add Transaction form from the transcript. Let users review and edit the fields before saving.

**Ideas to explore before picking the first utility**

- Find transactions with a query such as “restaurants in October.”
- Add a Shortcuts action that opens a prefilled transaction form.

## v4.0 and later Nice-to-haves

- [ ] **Suggest the local currency when traveling.** With location access enabled, detect that the user has entered another country and ask whether to use its currency as the default for new transactions.

**Other feature to consider**

- An optional travel summary that groups spending during a trip by category and currency.
