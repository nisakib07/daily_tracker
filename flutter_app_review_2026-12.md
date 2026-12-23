# Money Master Flutter app — review, December 2026

## How this was reviewed

Nine independent reviewers each read the code for one area: money logic, analytics and budgets, sync and offline, security and platform, forms, architecture and performance, design and accessibility, features, and tests and tooling. For each area, a second agent tried to disprove every finding against the code. A final critic looked for anything the nine missed, and its findings were checked the same way. Nothing was run: this machine has no Flutter SDK, so every finding comes from reading code.

- 133 findings: **123 confirmed**, 8 plausible, 2 refuted.
- The 17 flaws fixed in September (see `flutter_app_progress.txt`) were excluded unless their fix was incomplete.
- Finding IDs (ML-, AB-, SY-, SE-, FM-, AP-, UX-, FT-, TT-, CR-) refer to the full agent reports. Where several reviewers found the same thing on their own, all their IDs are listed together: that agreement is the strongest signal.

Severity: **critical** = wrong money totals or lost data; **high** = wrong behaviour users will hit; **medium** = edge case, notable UX, performance or maintainability problem; **low** = polish.

---

## 1. Sync and data integrity: highest priority

These can make balances and totals wrong without any visible error. Several were found independently by three or four reviewers.

| # | Problem | IDs | Sev | Effort |
|---|---|---|---|---|
| 1.1 | **Full-history download pages by offset.** A save that lands mid-download shifts the pages, so a row is duplicated or dropped, and that bad snapshot is cached. The app syncs its queue and refreshes at the same moment on launch, so this is likely once a user has more than 1,000 transactions. | AP-1, SY-2, ML-6, TT-7 | critical | S |
| 1.2 | **A save can be counted twice.** A refresh requested after a save joins a download that started *before* the save. The "just saved" overlay is then drawn on top of a snapshot that already contains the row. Transactions get server-made ids, so the copy can't be recognised. | ML-1, AP-2, SY-3, TT-2 | high | M (+DB) |
| 1.3 | **New saves skip ahead of the offline queue.** An online save goes straight to the server while older offline changes still wait. The older edit lands later and overwrites the newer one, and a loan for a person created offline fails. | SY-1, ML-5, TT-1 | high | M |
| 1.4 | **Encrypted store deletes the offline queue when the key can't be read**, for example after a Keystore failure or a device-to-device transfer. A failed key load also breaks every later write until restart. | SE-1, SY-4 | high | M |
| 1.5 | **No request timeouts.** On a stalled connection, saves hang for minutes, the offline queue never takes over, and a delete freezes the dashboard. | AP-3 | high | S |
| 1.6 | Signing out doesn't stop a sync in progress. The rest of the queue can be marked "failed", or run on the shared client under the next user. | AP-11, SY-13, SE-6 | medium | S |
| 1.7 | Pull-to-refresh and the Refresh menu never sync pending changes. | SY-5 | medium | S |
| 1.8 | Saving budgets replaces the whole month from the phone's possibly stale copy, deleting budgets set on the website. | CR-2 | medium | M (+DB) |
| 1.9 | Preferences sync is last-write-wins over the whole document: categories and shortcuts added on one phone are erased by an edit on another. | SY-7 | medium | M |
| 1.10 | Category rename is several separate requests, so a retry after a partial failure inflates budgets. It also ignores changes still waiting to sync, which then bring the old name back. | SY-8, ML-10, CR-1 | medium | M |
| 1.11 | Without migration 003, writes fall back to a path that isn't idempotent and can create duplicates. The optional summary call failing fails the whole refresh. | SY-9, ML-13, CR-9 | low–med | S |

## 2. Money logic

| # | Problem | IDs | Sev | Effort |
|---|---|---|---|---|
| 2.1 | **Balance adjustments count as real income or spending** everywhere: Money in/out, monthly snapshot, budgets, analytics, health score and forecast. Entering starting balances makes the first month show ৳33,000 of "income". | ML-2, AB-1, FM-3, FT-5, AB-5 | high | M |
| 2.2 | **Every active investment shows a −100% loss.** P/L counts money still invested as lost, and the investment insight always reports it. | ML-4, AB-9, UX-7, FT-7 | high | S–M |
| 2.3 | Offline balance adjustments get the *sync* time as their date on the server. | ML-11, SY-12 | low | S (+DB) |
| 2.4 | Deleting an investment silently moves account balances by its net flow, and the dialog doesn't say how much. | ML-8 | medium | S |
| 2.5 | The return that closed an investment can't be undone. A closed investment can't be reopened or renamed, and "Close after return" has no confirmation. | ML-7, FM-10 | medium | M |
| 2.6 | Editing a transaction that was deleted elsewhere reports success and the edit disappears. | ML-12 | low | S |
| 2.7 | Negative amounts are formatted two ways (`৳-250` and `-৳250`). | ML-14, UX-14 | low | S |
| 2.8 | A person's loan history uses the opposite sign and colour to Activity for the same transaction. | CR-8 | low | S |

## 3. Categories: one owner needed

The September category management didn't reach every place that uses categories.

| # | Problem | IDs | Sev | Effort |
|---|---|---|---|---|
| 3.1 | **Add Expense/Income keeps a removed or renamed built-in as its default** and saves new entries under the old name. It can also assert in debug builds. | FM-1, AP-4, ML-3 | high | S |
| 3.2 | **Quick-add shortcuts aren't updated on rename/remove**, so tapping one files the expense under whatever category is selected. | FM-2, AP-10 | medium | S |
| 3.3 | **Set Budgets uses a hard-coded category list**: Mimi and custom categories are missing, and renamed or removed ones come back. | FM-8, AB-7, FT-10 | medium | S |

## 4. Analytics and insights

| # | Problem | IDs | Sev | Effort |
|---|---|---|---|---|
| 4.1 | **Smart Insights compare a partial month with all of last month.** On the 1st, rent alone shows "Spending down 50%" next to "Projected to exceed last month". | AB-2 | high | S |
| 4.2 | Analytics only shows the current calendar month: empty on the 1st, with no month picker or trends. | AB-11, UX-8, FT-4 | medium | L |
| 4.3 | Clamped percentages hide overspending: a budget at 250% shows "100%", and a negative savings rate shows a green "0%". | UX-6, AB-8 | medium | S |
| 4.4 | Rolling 30-day windows go out of step with monthly salary and rent, so the health score jumps around month end. Spending with no income scores "Fair". | AB-3, AB-4 | medium | M |
| 4.5 | Budget suggestions are inflated when there's under a month of history, and they cut fixed costs like rent. | AB-6 | medium | M |
| 4.6 | Health score treats "No budgets" as 12/20 and one transaction as enough data. Spend-cut tips can't see Mimi spending. | AB-10, AB-13 | low | S–M |

## 5. Everyday entry and forms

| # | Problem | IDs | Sev | Effort |
|---|---|---|---|---|
| 5.1 | Logging an expense takes 5–8 taps: no amount autofocus, always the first account and category, ignores the day being viewed, no "save and add another". | FM-7, UX-4, FT-11 | medium | M |
| 5.2 | No unsaved-changes guard on any form. Close stays enabled during a save, so a "cancelled" entry is still saved. | FM-4, UX-9 | medium | M |
| 5.3 | The dashboard's "today" and "this month" freeze when the screen is created. After an overnight resume, new entries don't appear in the list. | AP-12 | medium | S |
| 5.4 | Activity search only covers the selected day or month, and the default is today, so there's no way to search all history. | FT-1 | high | S |
| 5.5 | Lend/Borrow from the Ledger preselects the alphabetically first person. Duplicate person names look identical. | FM-5, FM-13 | medium | S |
| 5.6 | No warning when spending more than the source account holds. | FM-6 | low | S |
| 5.7 | Browsing Activity months silently changes the month in Monthly snapshot and Budget. | CR-10 | low | S |

## 6. Design and accessibility

| # | Problem | IDs | Sev | Effort |
|---|---|---|---|---|
| 6.1 | **Save button on every form is white on a neon fill** (1.4–3.2:1 contrast); WCAG needs 4.5:1. | UX-1 | high | S |
| 6.2 | **Light theme is unreadable**: hard-coded dark surfaces with dark-theme text, and neon colours used as text on white. | UX-2 | high | L |
| 6.3 | The dashboard buries Activity about 2.4 screens down, repeats income/expense three times with unclear periods, and the bottom nav doesn't really navigate. | UX-3 | medium | L |
| 6.4 | Money figures are cut off with an ellipsis instead of scaled; fixed-height cards don't adapt to large text. | UX-5 | medium | M |
| 6.5 | App lock and Daily reminder switches have no accessible label. | UX-11 | medium | S |
| 6.6 | The FAB covers the last row's actions; there's no reduce-motion support; the heatmap uses colour alone. | UX-12, UX-13, UX-15 | low | S |
| 6.7 | Sign-in dead-ends for unconfirmed accounts. No password visibility toggle. Auth screens show raw network errors offline. | UX-10, CR-6 | medium | S |

## 7. Security and privacy

| # | Problem | IDs | Sev | Effort |
|---|---|---|---|---|
| 7.1 | The Supabase refresh token is in plaintext SharedPreferences, and device-to-device transfer isn't excluded. | SE-3 | medium | M |
| 7.2 | The recent-apps thumbnail shows balances on Android 7–12 and iOS, even with app lock on. | SE-4 | medium | S |
| 7.3 | The release job exposes the signing keystore to third-party actions pinned by mutable tags. Every push to main updates every phone, with no crash reporting. | SE-5, TT-9, TT-10, CR-4 | medium | S–M |
| 7.4 | App lock re-locks on every trip to the background, with no grace period, and can loop on PIN fallback. "Sign out instead" plus any sign-in undoes it. | SE-7, SE-2 | low–med | S |
| 7.5 | Sign-out leaves the previous user's data on the device. Export files stay in temp. iOS lacks NSFaceIDUsageDescription; app IDs are `com.example`. | SE-8, SE-9, SE-11 | low | S |
| 7.6 | Schema: foreign keys aren't scoped to the user and `user_id` is nullable. (The progress log's note about the budgets index is wrong per the scripts.) | SE-10 | low | M (+DB) |

## 8. Performance and architecture

| # | Problem | IDs | Sev | Effort |
|---|---|---|---|---|
| 8.1 | Totals and balances are recomputed from the full history inside `build()`, several times per frame (ledger entries ×6, balances ×3). | AP-6, ML-9 | medium | M |
| 8.2 | The dashboard is one non-lazy ListView: every Activity row is rebuilt on every keystroke. | AP-7 | medium | M |
| 8.3 | The whole history is cached as one AES-GCM blob in SharedPreferences, encrypted on the UI isolate after every refresh. | AP-5, SY-10 | medium | M |
| 8.4 | `dashboard_screen.dart` is 5,660 lines: one State holds every tab, threaded through 38-parameter widgets. Riverpod and go_router are declared but bypassed. | AP-8, AP-9, AP-13, AP-14 | medium | L |
| 8.5 | The dashboard's "parallel" reads actually run one after another. | SY-11, ML-9 | low | S |
| 8.6 | The cursor-paging RPC and client code are never called by either app. | CR-11 | low | S |

## 9. Feature gaps, ranked by value to this app's user

| # | Feature | IDs | Effort |
|---|---|---|---|
| 9.1 | **Add, rename and archive accounts** (Nagad, Rocket, bank). Today you're stuck with Cash/bKash/Card, and the "No accounts" notice points to a flow that doesn't exist. | FT-6, FM-11 | M (+DB kind) |
| 9.2 | **Search all history**, with match count and total. | FT-1 | S |
| 9.3 | **Analytics for any month** plus month-over-month trends (fl_chart is already a dependency). | FT-4, AB-11, UX-8 | M–L |
| 9.4 | **Reconcile balance**: enter what bKash says and the app records the difference as an adjustment (see 2.1). | FT-5 | M |
| 9.5 | **Recurring transactions and bill reminders** (rent, bills, DPS, salary). | FT-3 | L (+DB) |
| 9.6 | **Restore from backup**; today the full backup can't be restored anywhere. | FT-2 | M |
| 9.7 | Budgets: copy last month, and warn when a category goes over. | FM-9, FT-9, AB-12 | S |
| 9.8 | An investment detail screen: history, edit, rename, reopen, current value. | CR-5, FT-7, FM-10 | M |
| 9.9 | Ledger: due dates, reminders, call/SMS a person. | FT-8 | M (+DB) |
| 9.10 | bKash cash-out fee on transfers, and split expenses. | FT-12 | M |
| 9.11 | A home-screen widget or app shortcut for quick add, and a reminder that opens the form. | FT-11 | M |

## 10. Tests and tooling

- The data layer that talks to Supabase (`MoneyRepository`, 1,281 lines) has no tests and no seam, and CI doesn't measure coverage. (TT-7)
- Nothing checks that mutation payloads, the pending overlay, the fallback path and the SQL function agree. (TT-4)
- Form tests record only amount and name, never which account, person, category or date was submitted. (TT-6)
- Time-zone tests check nothing in CI (runners are UTC), and some assertions only run on certain dates. (TT-3, TT-11)
- The CI Flutter version floats on `stable`. Lints are the defaults only, with no `unawaited_futures`. Four declared dependencies are unused. (TT-9, TT-12, TT-13)
- `CLAUDE.md` points at a Flutter path on the old machine. (TT-14)

---

## What gets fixed first

**Batch 1: data integrity and money correctness** (this branch):

- 1.1 keyset paging plus de-duplication by id.
- 1.2 a refresh after a save always starts a new download; the overlay skips rows already on the server. This needs migration `004`: server rows reuse the client's mutation id.
- 1.3 saves keep order behind the offline queue.
- 1.4 key failures no longer delete data.
- 1.5 timeouts, so a stalled save falls back to the queue.
- 1.6 sign-out stops the sync.
- 1.7 pull-to-refresh syncs.
- 1.11 the summary call becomes optional.
- 2.1 adjustments are excluded from income and expense.
- 2.2 active investments no longer show as losses.
- 2.3 an offline adjustment keeps its own date.
- 2.7 one negative format.
- 3.1–3.3 categories.
- 4.1 like-for-like insights.
- 4.3 no hidden overspending.
- 5.3 today follows the clock.
- 5.4 search all history.
- 6.1 Save button contrast.
- 6.5 switch labels.

**Later, each its own piece of work:** 9.1 accounts, 9.3 analytics by month, 9.4 reconcile, 9.5 recurring, 9.6 restore, 6.2 light theme, 6.3 dashboard layout, 8.1–8.4 performance and architecture split, 7.x security hardening, 1.8–1.10 budget, preferences and rename sync.
