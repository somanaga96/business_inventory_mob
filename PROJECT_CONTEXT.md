# Business Inventory — project handoff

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
