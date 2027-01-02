# InventoryPro — Business Inventory knowledge base

> Confluence-style onboarding and operational reference. Start with the [system overview](#1-system-overview-and-onboarding), [role access](#2-role-based-access), [daily workflow](#5-daily-operating-workflow), [cash accounting](#6-cash-accounting-reference) or [release runbook](#8-development-and-release-runbook). The original handoff and pending queue are retained below.

Last updated: 2026-12-27. This document records approved requirements and prior-chat reports, not a certification that every feature is deployed. Verify current source, CI and tests before making claims.

## Start every new development session
- Repository: somanaga96/business_inventory_mob; default branch main.
- Read this file, inspect latest source and relevant GitHub Actions workflows and commits. Preserve existing behavior and avoid reverting unrelated changes.
- Flutter/Dart Android APK only; Firebase Cloud Firestore; secure local storage. Verified pubspec Dart constraint ^3.13.1. Read actual dependency and CI versions rather than assuming them.
- Run flutter analyze --fatal-infos --fatal-warnings for code changes; run relevant tests and verify APK workflow/artifact when requested. Report commit, CI result and device testing separately. Never claim a queued build passed.
- Do not modify production data, credentials, security rules or deployment targets without explicit authorization. No web hosting unless requested. Never put secrets, real customer records or financial figures in this file.
- Update this handoff after each completed change; distinguish pending, committed, analyzed and device-tested work.

## Approved business rules
- Admin has full management access, historical order edit/delete, export and print. Sales roles and driver must retain existing access restrictions; verify exact role mapping in code. Sales2 defaults to English, opens Orders directly, sees only today's history and nonzero stock, and can edit/delete only the latest order. Admin can revoke access. Driver daily reconciliation is a separate reported record, once per day, with admin approval/rejection; it must not change actual balances. Preserve historical reports.
- Product language preference persists per account on the device across navigation, restarts and logout/login; defaults only when no preference exists.
- Egg first in inventory; then own category and remaining products. Tray sizes: egg 30, Sting 30, Sprite 28, Mirinda 30, ThumsUp 28, Jeera 24, Mango 30, Slice 30. Use actual unit quantities for price calculations.
- Purchases support partial payments and supplier debt, supplier name/city, cumulative and historical repayments. Distinguish purchase value from actual payment. Keep credit records linked; do not double count repayments.
- Admin and Driver Order History must share the same driver cash calculation and summary. Admin-only payments never appear in either Order History; driver-paid amounts appear in both. Admin Cash Flow includes all actual business cash movements.
- Driver closing cash = opening driver cash + driver sales collections + old credit collected by driver + cash given to driver - driver-paid purchases/debt/expenses - withdrawals from driver - cash returned to admin. Include other legitimate driver cash adjustments according to source. Use actual collected cash, not unpaid sales.
- Overall business cash includes admin and driver custody. Internal handovers change custody only, not overall cash or income/expense. Own withdrawals reduce overall cash; only driver-sourced withdrawals reduce driver cash. Stock loss is distinct from expense and is not automatically a cash outflow. Split payments attribute only driver share to driver history.
- Record repayments on actual payment date. Do not infer unknown historical payer attribution or duplicate ledger records. Preserve existing data and flag legacy records requiring review.
- Old Credit tab alongside All/Paid/Credit in both Order History screens; show dated driver collections, customer/village, original bill/date, collection time/amount and remaining credit where supported. Admin historical date selection; driver today only.
- Admin Cash Flow navigation: Overview, Cumulative, More (Transactions, History, Analytics, Expenses, Withdrawals). Date range controls; cash adjustment history with Add/Withdraw filters, date selection, notes/source and admin edit/delete. Cash transfer history separate.
- Admin main History is a reference view, not a second cash ledger. Compact date range/search, multi-select transaction types with removable chips, dynamic summaries, expandable dates and categories, filtered export/print. Include stock purchases/orders/loss/damage/stolen/adjustments/returns, expenses, additions, withdrawals, customer credit collections, supplier repayments, transfers and verification where supported. Keep separate totals and payment source. No floating purchase button covering records. Responsive mobile UI, Indian number formatting.

## Pending and verification queue
1. Admin Cash Flow Overview: prominently show opening balance, cash in, cash out, net movement and closing balance without expanding. Expandable details remain. Selected date/range determines opening and closing; today's closing is provisional. Prior attempt blocked by unmatched source section; no confirmed commit.
2. Sales Order Cumulative: add Avg. price column, weighted average = total selling amount / actual units sold, not trays; two decimals, guard zero quantity, retain tray and amount totals. Prior attempt blocked by source file lookup; no confirmed commit.
3. Audit combined History for missing old customer credit collections, supplier repayments, cash verification, payment-source details and legacy settlement approvals. Check date filtering, older records without transactionDate, and expenses incorrectly included in stock loss. Do not assume these are fixed.
4. Prior chat reported commits for old credit tab, cash flow navigation, language persistence, cash adjustment history, combined History/multi-select and cash transfer filters. Verify current main and strict analyzer results; APK/device testing was not confirmed. Do not redo working features blindly.

## Acceptance checks
- Admin-paid supplier repayment appears only in Admin Cash Flow and main reference History, not either Order History. Driver-paid repayment appears in both Order History views and Cash Flow once.
- Internal driver-to-admin handover reduces driver cash, increases admin custody, leaves overall balance unchanged, and appears under cash received from driver, not stock returns or own withdrawal.
- Historical dates and multiple selected filters return matching records and exports; no duplicate cash movements.
- Verify small Android screens, role restrictions, language persistence, and opening/closing continuity across days.

## New chat starter
Connect GitHub, read PROJECT_CONTEXT.md from main, inspect latest code and CI, then continue the requested task. Preserve approved rules, report blockers honestly, and update this file when work is verified.

## 1. System overview and onboarding

InventoryPro supports a wholesale distribution business: purchase stock, sell to customers, collect credit, manage supplier balances, track cash custody and reconcile driver reports. The Android application is the operational interface; Firestore holds business records. The diagrams below describe logical responsibilities, not an exhaustive runtime call graph.

```mermaid
flowchart TD
  A[Admin] --> UI[Flutter Android app]
  S[Sales1] --> UI
  D[Sales2 / Driver] --> UI
  UI --> C[Inventory controller and feature services]
  C --> F[(Cloud Firestore)]
  UI --> L[Secure local preferences and session]
  G[GitHub main] --> CI[GitHub Actions]
  CI --> APK[Android APK artifact]
```

### Reading guide
- Business owner: start with role access, daily operations, cash and reconciliation.
- Developer: read repository map, data ownership, invariants and release process.
- QA: use acceptance checks and the pending queue; compare actual APK behavior with requirements.

## 2. Role-based access

Source inspection on 2026-12-27 confirms three enum roles in lib/main.dart: admin, sales1 and sales2. Driver accounts map to sales2, not a fourth independent enum. Sales1 has an Orders-only shell; Sales2 has Orders, Inventory, History and Credit destinations plus daily reconciliation. The table combines observed navigation with approved policy; granular write authorization must be checked in code and Firestore rules.

| Capability | Admin | Sales1 | Sales2 / Driver |
|---|---|---|---|
| Dashboard and product management | Full | No navigation | No navigation |
| Create sales orders | Yes | Yes | Yes |
| Order history | All dates | Last completed order shown; no separate history navigation | Today only |
| Edit/delete orders | Historical orders | Verify exact last-order controls | Latest order only (approved) |
| Inventory | Manage | No separate screen | View nonzero stock (approved) |
| Purchases and supplier debt | Manage | No navigation | No dedicated navigation |
| Customer credit | Manage | No dedicated navigation | Credit screen; driver collections |
| Cash Flow / BI / main History | Full | No navigation | No navigation |
| Daily reconciliation | Review and approve/reject | No navigation | Submit own daily report |
| Driver management | Create/edit/delete/revoke | No | No |
| PDF export / print | Admin only policy | Restricted | Restricted |
| Initial product language | Tamil | Marathi | English |
| Language preference | Per account/device | Per account/device | Per account/device |

```mermaid
flowchart TD
  L[Login] --> R{Resolved role}
  R -->|Admin| A[Management dashboard and reports]
  R -->|Sales1| S[Orders only]
  R -->|Sales2| V{Driver access valid?}
  V -->|Yes| D[Orders / Inventory / History / Credit]
  V -->|No| X[Block access]
  D --> W[Watch access changes]
  W -->|Revoked| X
```

Driver management uses the drivers collection; source contains password hashing, session verification and access watching. Minimum password length in the management UI is five characters; stronger credentials are recommended. Do not document actual credentials. UI restrictions alone are not proof of backend security. Audit authentication and Firestore rules before claiming production-grade access isolation.

## 3. Repository map (paths verified on main)

| Module | Source path under lib/ |
|---|---|
| Login, role routing, driver management | main.dart |
| Session | core/services/app_session.dart |
| Theme and responsive widgets | core/theme/, core/widgets/ |
| Inventory state | features/inventory/application/controllers/inventory_controller.dart |
| Firestore inventory access | features/inventory/data/datasources/firebase_inventory_data_source.dart |
| Product model | features/inventory/domain/models/product.dart |
| Stock and stock history | features/inventory/presentation/ |
| Product catalog | features/products/presentation/products_page.dart |
| Orders and customer debt | features/bills/presentation/ |
| Driver navigation | features/sales/presentation/sales2_home_page.dart |
| Purchases, bulk entry, purchase history | features/purchases/presentation/ |
| Combined History | features/history/presentation/history_page.dart |
| Sales cumulative | features/history/presentation/cumulative_history_page.dart |
| Cash Flow | features/reports/presentation/cash_flow_page.dart |
| Driver ledger | features/reports/presentation/driver_ledger_page.dart |
| Daily reconciliation | features/reports/presentation/daily_reconciliation_page.dart |
| Cash settlement | features/reports/presentation/cash_settlement_page.dart |
| Supplier debt | features/reports/presentation/supplier_debt_page.dart |
| BI and business summary | features/reports/presentation/business_intelligence_page.dart, business_summary_page.dart |
| Alerts | features/alerts/presentation/alerts_page.dart |

## 4. Data ownership and relationships

Observed collection references in inspected source (not a complete schema or live data audit):

| Collection/path | Purpose |
|---|---|
| inventory | Product and stock records |
| transactions | Stock movements, sales, purchases, expenses and linked payment information |
| metadata/productNumberCounter | Product number allocation |
| bulkPurchaseBills | Bulk purchase duplicate-prevention marker |
| drivers | Driver access and credential verification |
| cashBook / entries | Cash book and cash adjustment records |
| cashSettlements | Settlement records |
| driverDailyReports / events | Daily reports and associated event references; inspect exact nesting before querying |

```mermaid
flowchart LR
  P[Inventory product] --> T[Transaction records]
  T --> B[Sales bill]
  T --> U[Purchase]
  B --> C[Customer credit payments]
  U --> S[Supplier payments]
  T --> H[History and reports]
  C --> H
  S --> H
  K[Cash book entries] --> H
  D[Driver daily report] --> R[Admin review]
  H --> R
```

Relationships are logical; not all nodes are separate collections. Customer creditPayments entries include amount, date and driverCollected in inspected data-source code. Purchase driverPaidPaise is validated against the actual payment. Preserve integer paise where used; do not mix rupees and paise. Use atomic stock/transaction writes and existing duplicate protection. Never migrate or repair live records without approval.

## 5. Daily operating workflow

```mermaid
flowchart TD
  O[Opening cash and stock] --> P[Purchase stock]
  P --> I[Inventory updated]
  I --> S[Create sales order]
  S --> Q{Payment status}
  Q -->|Paid| C[Record cash collection]
  Q -->|Partial or credit| D[Record collected amount and outstanding]
  D --> E[Collect old credit later]
  C --> F[Cash ledger]
  E --> F
  F --> R[Driver submits daily report]
  R --> A[Admin compares actual and reported]
  A --> V{Approve?}
  V -->|Yes| H[Retain approved report]
  V -->|No| J[Retain rejection / correction workflow]
```

### Inventory and sales
Purchase increases stock; sale decreases stock. Loss, damage, stolen stock, returns and adjustments are distinct movement types; inspect exact sign conventions before changing logic. Egg comes first in product lists. Zero-stock products are hidden for Sales2. Bulk purchase supports matched/unmatched products and duplicate protection; image matching behavior needs device verification. Sales cumulative groups products across selected dates. Average selling price must use actual units, not tray count.

| Product | Units per tray |
|---|---:|
| Egg | 30 |
| Sting | 30 |
| Sprite | 28 |
| Mirinda | 30 |
| ThumsUp | 28 |
| Jeera | 24 |
| Mango | 30 |
| Slice | 30 |

Example: 2 egg trays = 60 eggs. If sold for 420 rupees, average unit price is 7.00. For mixed prices, sum selling amounts and divide by sum actual units; never average row averages.

### Customer credit
```mermaid
flowchart LR
  A[Order total] --> B{Fully paid?}
  B -->|Yes| C[Paid order]
  B -->|No| D[Outstanding credit]
  D --> E[Later payment]
  E --> F[Reduce outstanding]
  E --> G[Cash on payment date]
  G --> H{Collected by driver?}
  H -->|Yes| I[Driver ledger and Old Credit tab]
  H -->|No| J[Admin cash flow]
```
Example: bill 1,000, paid 600, credit 400. A later payment of 150 leaves 250 outstanding; cash increases by 150 on the later date, not by 400 or 1,000 again.

### Supplier debt
```mermaid
flowchart TD
  A[Purchase value] --> B[Record actual initial payment]
  B --> C{Balance due?}
  C -->|Yes| D[Supplier debt]
  C -->|No| E[Fully paid]
  D --> F[Later repayment]
  F --> G[Reduce supplier debt]
  F --> H[Cash out on payment date]
  H --> I[Attribute Admin / Driver share]
```
Example: purchase 20,000; initial payment 8,000; debt 12,000. Later repayment 3,000 leaves 9,000. Stock purchase value is 20,000; actual cash out is 8,000 then 3,000, not 20,000 plus repayments. Keep supplier name/city and historical payment references.

## 6. Cash accounting reference

Overall business cash = Admin custody + Driver custody (within tracked scope). Opening balance is the previous period closing balance. Closing = opening + external cash in - external cash out. Internal transfers are excluded from external movement. Today's closing is provisional.

```mermaid
flowchart LR
  X[External investment / collections] --> A[Admin custody]
  Y[Driver collections] --> D[Driver custody]
  A -->|Give cash| D
  D -->|Return cash| A
  A --> E[External payments / withdrawals]
  D --> E
  A --- T[Overall business cash]
  D --- T
```

| Event | Overall cash | Driver cash |
|---|---|---|
| Driver collects sale or old credit | Increase | Increase |
| Admin collects customer credit | Increase | Unchanged |
| Admin adds external cash | Increase | Unchanged unless allocated to driver |
| Admin pays supplier | Decrease | Unchanged |
| Driver pays supplier or expense | Decrease | Decrease |
| Admin gives cash to driver | Unchanged | Increase |
| Driver returns cash to Admin | Unchanged | Decrease |
| Own withdrawal from Admin | Decrease | Unchanged |
| Own withdrawal from Driver | Decrease | Decrease |
| Unpaid sale / unpaid purchase balance | Unchanged | Unchanged |
| Stock loss without cash payment | Unchanged | Unchanged |

Illustrative day: opening 10,000; collections 4,000; actual payments 2,500; external withdrawal 500; closing 11,000. A 150 driver-to-admin transfer changes custody only; closing stays 11,000. Never count reconciliation submission or approval as a new cash movement unless a separately authorized settlement actually occurs.

## 7. Screens and reporting behavior

| Screen | Purpose / key behavior |
|---|---|
| Admin dashboard | Sales, collection, stock alerts, cash and navigation |
| Order History | Paid/Credit/Old Credit filters; driver-attributed cash summary shared across Admin and Driver |
| Purchase History | Actual payments, supplier balance, authorized edits/deletes |
| Cash Flow Overview | Opening, in, out, net and closing for selected dates; prominent balance UI pending |
| Cash Flow Cumulative | Aggregated cash movement; immediately after Overview |
| Cash Flow More | Transactions, History, Analytics, Expenses, Withdrawals |
| Cash adjustment history | Expandable additions/withdrawals, independent date and type filters |
| Cash transfer history | Separate custody movements |
| Main History | Reference across stock and finance, not a new ledger |
| Sales cumulative | Product quantity/trays and amount; weighted average column pending |
| BI | Date range, city/customer drilldown, charts and exports; verify expense/loss filters |
| Alerts | Inventory/category filters |
| Driver reconciliation | Reported versus actual values, one report per day, historical review |

Main History interaction: date range + search + multi-select types -> dynamic totals -> date groups -> category groups -> individual records. Export/print should use the same filters. Include actual payment date, source, reason and party where recorded. Missing legacy attribution must remain unknown, not guessed. Approved UI is not evidence of deployed functionality.

## 8. Development and release runbook

```mermaid
flowchart TD
  A[Read handoff and latest main] --> B[Inspect affected files and tests]
  B --> C[Implement minimal change]
  C --> D[Strict Flutter analysis and relevant tests]
  D --> E{Pass?}
  E -->|No| C
  E -->|Yes| F[Commit / push authorized branch]
  F --> G[Verify GitHub Actions]
  G --> H[Build APK when requested]
  H --> I[Check artifact and install on test device]
  I --> J[Update handoff with evidence]
```

Verified workflow paths: .github/workflows/flutter-analysis.yml, build-apk.yml and deploy-web.yml. The web workflow file exists; its enabled state was not checked. Android-only is the approved deployment scope. Inspect workflow triggers before running; do not enable web deployment. Use repository-pinned Flutter/JDK versions. Typical local commands: flutter pub get; flutter analyze --fatal-infos --fatal-warnings; flutter test (where tests exist); flutter build apk --split-per-abi (if consistent with workflow). Report analyzer, APK build, installation and device acceptance separately. A successful commit is not a successful build.

### QA checklist
| Scenario | Expected |
|---|---|
| Change language and relogin | Saved account preference restored on same device |
| Revoke driver | Session blocked/ended according to access watcher |
| Sales2 historical date | No unauthorized historical access |
| Partial customer payment | Outstanding and actual collection correct |
| Partial supplier payment | Debt and cash out correct |
| Driver returns 150 | Driver decreases, Admin increases, overall unchanged |
| Select multiple History filters | Union of types, intersected with date/search |
| Select historical day | Correct opening and closing, including prior movements |
| Driver report submission | No duplicate actual ledger entry |
| Egg tray average | Actual unit denominator |
| Narrow Android display | No clipped filters or inaccessible actions |

### Maintenance and evidence
Keep the original pending queue above current. For every change record date, feature, commit SHA, analysis run/result, APK run/artifact, device test and remaining limitation. Never paste secrets, actual customer data or real balances into documentation. All numerical examples in this expanded guide are illustrative. This documentation update inspected selected source files and the repository tree, not every implementation, security rule, live Firestore record or device behavior.

## 9. Important Products (2026-12-27)
- Admin Alerts now includes Stock alerts and Important products. Existing stock alerts retained. Code commits eea1ce2ca6104c704427511e623bc165d540d55e and 665ef18b6d50ac3350e82cebbd38a8e3c6a626b4.
- Default last seven days, top ten, high sales plus high gross profit. Top 25% of selling products per category; volume in trays where configured, otherwise units. Profit uses saved sale-time mrp and saleValue; unknown costs excluded from profit ranking. Only sales linked to current catalog IDs included. Date presets/custom range, category, stock status, priority, search, sorting and configurable global target days (default three). Suggested purchase rounds up to full trays where applicable. Read-only, no schema changes.
- Strict analyzer workflow configured; result not yet confirmed, APK/device tests pending. Verify ranking, missing costs, dates, narrow screen and stock suggestions. Per-category target persistence and legacy name-only matching are not implemented.

## Firestore optimization phase 1 (2026-12-27)
- Stable inventory stream in main; stable full-history and cash streams in Daily Collection (historical credit payments preserved).
- Bill sequence listener scoped to current date, refreshed at day rollover; existing initial sequence logic retained. Important Products and Sales Cumulative use existing transactionDate range queries, with stable streams for local filters. Important Products sale type comparison now case-insensitive.
- Purchase History stable range stream, edit re-entry guard and resource-exhausted message. No production data or schema changes.
- Date queries exclude legacy documents without transactionDate; verify coverage before release. Queries still include all transaction types within date range to avoid new composite indexes. Bill concurrency and midnight behavior need regression tests. Strict analysis and APK verification pending; actual read reduction not measured. Phases 2–4 pending.

## Phase 1B — shared session query cache
- InventoryController shares identical controller queries and replays latest snapshots to new subscribers. Idle listeners expire after two minutes; logout disposes all session listeners. Existing SDK disk persistence and product catalogue cache retained; no new persistent financial store or schema changes.
- Direct Firestore queries in cash/credit/driver screens are not yet centralized; later phases must address them. Server verification and mutation transactions unchanged. Reconnect reads remain possible. Strict analysis and device validation pending.

## Phase 2 — report query optimization
- Product Report queries only selected productId, retaining all its movements for historical opening stock. Inventory History queries transactionDate from selected day onward (no upper bound, preserving reversal of future-dated movements). Legacy documents missing transactionDate require verification before release.
- Combined History cash entries and driver transfers query selected date range on at, retaining stable streams for local filters. No new composite indexes or production writes.
- BI retains shared full-history stream because all-time dues, historical payments, follow-up statistics and first record depend on it. Server pagination and BI aggregates deferred pending safe financial design; existing UI pagination retained. Phase 1B analysis #132 passed; Phase 2 strict analysis/device validation pending.

## Phase 3 — financial query optimization
- Session controller shares financial document and collection listeners with metadata updates, disposes them at logout. Cash Flow, CashBalanceBanner, Daily Collection and embedded admin Driver Ledger reuse matching cash streams. Driver Ledger keeps stable listeners even without a controller.
- Customer Debt queries isCredit == true (existing client filter already requires this); supplier debt retains all purchases and shares admin session query. No payment or balance formulas changed.
- Daily Reconciliation report/event streams stable per selected date, with edit busy guard. Explicit server reads for actual comparison retained because historical payments and opening balances require complete fresh data; not replaced with potentially stale cache.
- No schema or production data changes. Standalone driver/supplier screens without controller still use their own stable streams. Full historical financial queries remain where required. Strict analysis and financial regression tests pending.

## Phase 4 — validation and monitoring
- Phase 3 strict analyzer #145 passed. Old credit history uses shared unordered transaction listener; cash settlement stream stable by role/date. SessionReplay exposed for isolated tests of replay, sharing, update, idle expiry and logout. APK workflow now runs strict analyzer and cache tests, and triggers on changes to its own YAML (not ordinary PRs or Dart pushes); existing signed split APK verification retained.
- Monitoring runbook: Firebase Console > Firestore Database > Usage, record daily reads/writes/deletes and active listeners before and after rollout for seven comparable business days; investigate >30k reads and >40k urgently. Console counts, not client event counts, are billing evidence. No extra cloud monitoring service or production writes added.
- Acceptance: compare opening/closing cash, full-to-partial purchase and reverse, supplier repayments, old credit collections, driver transfers and reconciliation, concurrent sales, cache reconnect/delete and role logout on two devices. Do not use live financial mutations as automated tests. Deployed Firestore rules unavailable in repository at firestore.rules; UI restrictions alone do not prove authorization. Legacy missing transactionDate coverage, exhaustive listener inventory, live usage, financial regression and device APK install remain unverified. CI build/test pending.

## Phase 4B — local Firestore diagnostics
- Admin drawer > Firestore Diagnostics shows local last-24-hour estimated reads, query starts, active tracked listeners, cache reuse, errors, module totals and recent events. Sales2 drawer can share sanitized JSON diagnostic report; no financial values or query identifiers in exports. Logs separated by role on each device, retained up to seven days / 5,000 events, persisted locally in application support directory. No new Firestore calls for monitoring.
- Instrumented controller shared queries/documents, inventory SDK and disk cache, initial bill sequence get, reconciliation report/events and explicit comparison gets. Module attribution is screen at listener start, not every downstream consumer. Direct calls outside these paths (including mutation transaction reads, login/access and some standalone queries) remain untracked. Estimates may over/under-count due to reconnects, pending writes, removals, metadata events, index reads and SDK caching; Google Cloud billing is authoritative. No automatic cross-device upload or combined dashboard. Local persistence best effort, batched every three seconds; abrupt process termination may lose recent events.
- Phase 4 analysis #149 and signed APK #178 passed including cache tests. Phase 4B strict analyzer triggered; APK/device verification pending. No financial logic, schema, or production data changes.

## Supplier repayment allocation
- Supplier Debt payment dialog requires Admin or Driver cash source and allows overall oldest-first allocation or a selected outstanding purchase. Existing payment ID/date/paise preserved; new entries include paidFrom. Driver Ledger deducts driver-funded later repayments on actual payment date. Combined cash flow and reconciliation continue counting all supplier repayments once; legacy payments without source remain unchanged. Purchase History links to shared supplier query and shows payment source. No production migration. Strict analysis and financial device regression pending.

- Supplier payment UI completion: Pay full uses selected debt limit; live overall and selected remaining balances; explicit payer and valid amount required before confirmation. Purchase History defaults to linked outstanding purchase, Supplier Debt defaults to overall oldest-first. Fixed analyzer avoid_types_as_parameter_names warning from #161. Strict CI and device financial regression pending.

### Sales cumulative UI (30 Dec 2026)
Admin cumulative sales uses historical sale `mrp` for weighted average buying cost, gross profit and margin; missing cost is Unknown. Daily Design 1 uses compact numbered cards, one expanded product per day, signed profit colors, Indian amount grouping, singular tray labels and percentage margins. Purchase FAB hidden on cumulative tab. Monthly compact table and exports retained; no new Firestore queries. Strict analyzer and device verification pending.

- Daily cumulative date cards now show buying cost, sales, gross profit and margin in the collapsed header (Design 2 without progress line). Expanded product details retain Design 1. Monthly progress indicator unchanged. No new queries or financial formula changes. CI/device verification pending.

- Sales cumulative Admin daily/monthly net profitability: reuse monthly transaction range, deduct Expense and Damage/Stolen values using Cash Flow quantity/price convention rounded to paise; exclude manual withdrawals and payments. Include deduction-only dates, unknown cost warnings, independent collapsed expense and product sections, existing product gross profit retained. No new queries. Existing product export unchanged. Strict analyzer and financial/device regression pending.

## Phase 5A — local database foundation (2026-12-31)
Development branch phase-5a-local-database only. Direct sqlite3 with Android native library dependency (Drift deferred until typed queries are needed). LocalBusinessDatabase stores opaque JSON documents by collection and ID, with per-collection cursor and atomic page upserts/deletions. Separate files keyed by project/account/role hash, verified against stored scope; schema version 1. No live screen integration, Firestore calls, production data migration or financial formula changes. Tests cover persistence, scope isolation, replay/deletion, rollback and closed handles. Scope is not authentication; future integration must enforce permissions, purge expired/revoked data, protect at-rest data (currently unencrypted), preserve Firestore types with a lossless codec, and handle cursor ordering, full resync, tombstones and offline conflicts. No actual read reduction until later phases. Strict analyzer and database tests triggered in CI; results pending. Do not merge or release until validated.

## Phase 5B — transaction change journal foundation
Phase 5A CI #178 passed. Development branch only. Added undeployed Firebase Functions v2 transaction onDocumentWritten trigger for all transaction creates, updates (including supplier/customer repayments), and physical deletes, including legacy clients. Deterministic event hash and create-only journal write make retries idempotent; server commit timestamp is journal insertion time, not original mutation time. Journal entries are invalidations: future sync must fetch current document state even for tombstones, use stable timestamp + ID pagination with overlap/reconciliation, and not assume delivery order. No deployment, Firebase configuration changes, rules or production backfill. Journal covers transactions only; inventory, cashbook, transfers, reconciliation and access changes need explicit path inventory and coverage before 5B completion. Admin-only journal authorization must be verified before deployment; never expose full journal to Sales2/Driver. Backend trigger eventual consistency, bootstrap race, retention, missed event reconciliation, function cost and emulator integration tests remain release gates. Node unit tests and strict Flutter CI configured; results pending. No read reduction yet.

## Isolated Android test environment
Development branch only: applicationId com.inventorypro.test, launcher label InventoryPro Test, native google-services.json and Dart FirebaseOptions point to inventorypro-test. Other platforms unsupported. Do not merge these branch-specific settings into main. No production data or backend deployment. Test database rules, dummy data, runtime validation and Cloud Functions deployment pending.

## Test connection diagnostics
Test branch fails closed on Firebase initialization or unexpected default project. Admin drawer connection page performs explicit server inventory read and disposable testConnectionProbes write/delete only after project verification. Product and sale errors surfaced and recorded; purchase errors surfaced; listener errors include codes. Probe timeout does not cancel pending SDK writes. Full CRUD coverage and device verification pending. No production changes.

## Test authentication and baseline fixtures
Test branch only: Firebase email/password gate requires authorized UID before existing app login. Firebase session persists independently of legacy role login. Admin drawer generator requires test project and authorized UID, empty inventory/transactions, and a create-once marker; generates 20 products, 20 opening purchases, 200 orders / 1200 sale lines including 25 credit orders. No expenses, supplier partial payments, reconciliation or automatic cleanup yet. Multi-batch failure leaves partial fixture and blocks retry; manual test-only recovery required. UID-only Firestore rules must be published by project owner; no rules deployment or data generation performed. Dependency resolver and APK validation pending.

## Phase 5C — incremental engine foundation
Test branch only. IncrementalSync shares in-flight work per collection, atomically applies document pages and checkpoints, resumes after failures, rejects nonadvancing cursors and supports stopping before account teardown. Added fake-source regression test. No live Firestore adapter or screen integration yet: authorized complete bootstrap, journal deployment/coverage, stable cursor, retention recovery and lossless Firestore codec remain required. No production changes or measured read reduction. Strict CI pending.

## Phase 5C — experimental Firestore adapter
Added server-only transaction bootstrap by document ID and journal pagination by commit timestamp plus ID, deduplicated current-document fetches, deletion handling and tagged Firestore encoding. Requires explicit independently verified journal coverage callback; no runtime wiring, no deployment, no automatic sync, no screen changes. Journal must be retained from before bootstrap; composite index, retention recovery, cursor tie/late delivery validation, decoder, diagnostics, role lifecycle and emulator tests remain pending. Spark test project cannot deploy Cloud Functions without Blaze. CI now includes incremental engine test. No production changes.

## Phase 5C deployment preparation
Test branch Firebase CLI configuration and journal composite index added; removed inherited production FlutterFire metadata from test branch firebase.json. Manual GitHub Actions workflow restricted to test branch and explicit inventorypro-test project, using environment-scoped WIF provider and deployment service account variables. No deployment executed; IAM setup, trigger region/database location verification, journal coverage and runtime integration remain pending. Existing rules not deployed or changed. No production changes.

## Phase 5C shadow integration
Admin-only test drawer SQLite Shadow Sync opens an account-scoped persistent cache. Operator explicitly confirms journal deployment and manually synchronizes transactions; optional full server comparison checks IDs and canonical payloads. No financial screen migration or automatic background sync. Read estimates shown separately for sync and comparison; failed requests and index reads not counted. Operator confirmation is not trusted journal coverage; late events, retention, rules, runtime role enforcement and financial validation remain gates. No production deployment.

## Automatic shadow sync (test only)
Admin session owns one latest-journal-event listener, automatic startup catch-up, coalesced refresh, 15-second error retry, persistent SQLite checkpoint and disposal on session exit. Shadow screen displays session read estimates and optional full comparison. Existing financial screens remain unchanged. No trusted coverage guarantee, offline/background delivery guarantee or production role authorization yet. APK workflow manual only; push analyzer strict. Final manual comparison and edit payload confirmation pending.

## Phase 5D — automatic shadow sync hardening
Phase 5C device comparison: 1223 local/server transactions, zero missing/extra/different; unchanged sync 1 estimated read, create/edit 2 each. Existing Admin-only live service verified in branch; added lifecycle resume catch-up, five-minute foreground safety catch-up, server/cache status, latest-event deduplication, retry cancellation on success and orderly shutdown. Uses existing account-scoped checkpoint and no financial screen migration. Periodic catch-up is a deliberate extra query even when unchanged; it cannot recover missing journal entries or cursor ties, so trusted coverage, overlap/reconciliation, rules and financial validation remain release gates. No production or cloud deployment changes. Push strict analyzer only; APK manual. Device validation pending.

## Phase 5D — local read migration foundation
Existing automatic shadow service retained. Added versioned tagged payload decoder, round-trip and version rejection tests, and Admin local-only transaction type count preview. Preview reads SQLite only; reference resolution constructs references without fetching. No financial calculations or production screen data sources changed. Trusted journal coverage, financial parity, role authorization and device validation remain release gates. Push strict analyzer only; APK manual.

## Phase 5D.2A — Admin history migration (experimental)
Admin test Order History and Purchase History use reactive SQLite date ranges through HistoryRecord. Date filtering matches transactionDate server bounds; sort preserves timestamp and ID order. Existing calculations and Firestore mutations retained; non-admin history remains on original queries. Old credit collections and linked driver/supplier screens remain Firestore-backed. History blocks when local sync or listener is not ready. Full shadow comparison remains available in Admin diagnostics; financial parity, date boundary tests, edit/delete and security validation pending. No production changes; manual APK only.

## Admin Home SQLite migration (test only)
Order summary uses local transactionDate range; cash balance banner uses local full history matching createdAt field presence, preserving historical credit and supplier repayment events. Shared cash ledger formula unchanged; Cash Flow page retains Firestore input via adapter. Cashbook settings/manual entries and inventory remain Firestore-backed. Overview diagnostics record sqlite:dashboard:day/all, sqliteCache, zero estimated reads and document count. Existing manual full payload shadow comparison remains available; no automatic full server reads. Financial output parity and strict analyzer results require verification; local journal coverage remains experimental. No APK trigger or production changes.

## Phase 5D.2B — Sales Cumulative (test)
Admin cumulative monthly transaction ranges now use the existing reactive SQLite service; other callers retain Firestore. Existing aggregation, historical costs, expenses, losses, tray quantities, export and filters unchanged. Diagnostics: sqlite:cumulative:range / sqliteCache, zero estimated query reads. Manual payload shadow comparison retained; financial output parity and analyzer pending. BI not migrated. No APK trigger or production changes.

## Expanded migration — BI and Cash Flow (test)
Admin BI and Cash Flow transaction history use local read models; existing aggregation and cash ledger logic retained. Cashbook settings and manual entries remain Firestore-backed. Debt payment screens, inventory and access management retain server queries pending collection coverage and mutation safety. Manual shadow comparison retained; no APK trigger. Analyzer and financial parity pending.

## Multi-collection shadow foundation
Test backend adds trackInventory, trackCashBook and trackCashBookEntries alongside trackTransactions. Explicit allowlist includes inventory, cashBook and cashBook/main/entries; each uses independent durable cursor. Admin shadow page offers manual sync and payload comparison for each additional path. Deploy test backend manually before use; do not bootstrap before journal coverage is verified. No automatic listeners or UI source switch for additional collections yet. Existing transaction listener unchanged. Coverage certification, security rules, concurrent-write tests, strict analyzer and financial parity remain pending. No production deployment or APK trigger.

## Automatic multi-collection shadow synchronization
Inventory, cashBook and cashBook/main/entries now have independent latest-journal listeners, queued incremental pulls, local counts and last-success timestamps. Reconnect triggers catch-up; foreground resume and five-minute foreground timer retry missing listeners and drain all additional paths. Existing transaction sync remains intact. Additional collections remain shadow-only; no UI source switch. Manual comparisons consume full server reads. Strict analyzer, deployment coverage, automatic CRUD and financial parity remain unverified. APK manual only, production unchanged.

## Admin inventory and cashbook local read migration
Admin product stream uses synchronized inventory payloads via shared Product.fromData decoder; non-admin streams unchanged. Admin Home and Cash Flow use local cashBook/main settings and manual entries, with existing ledger formulas and server writes retained. Local readiness errors block display rather than using sample inventory. Diagnostics sqlite:inventory, sqlite:cashBook, sqlite:cashBook/main/entries. Cross-collection atomic consistency, stale stock window, automatic CRUD validation and strict analyzer remain pending; test only, no APK trigger.

## Sales2 test projection and debt migration
Admin credit and supplier debt read models use local history; payment writes retain server transactions. Sales2 retains existing application credentials and shared test Firebase gate. Today-only history uses a session-only in-memory SQLite projection of existing date-query server snapshots, filtering Sale records and removing mrp. No Admin database or journal access by this projection. No persistent staff cache or incremental read savings claimed; inventory, order entry and credit retain existing sources. Driver reconciliation unchanged. Shared Firebase identity is not role authorization; production rollout blocked pending server rules and regression validation. Strict analyzer required; APK manual only.
