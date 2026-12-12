# Asma Afghan

React/Vite investor register with Supabase Auth and database records. NID PDF or images and images are kept in a private Cloudflare R2 bucket and served through an authenticated Worker.

## Local setup

```sh
npm install
npm run dev
```

The local `.env` has `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY`. The ignored `.env.local` has `VITE_R2_WORKER_URL` (see `.env.example`). Restart Vite after changing either file.

Apply the SQL migrations in `supabase/migrations/` in filename order. Migration 003 grants investor access to every authenticated user, and migration 004 fixes investor creation. If you already applied the first three migrations, apply only `202611070004_fix_create_investor_contacts.sql` now. Cloudflare R2 setup and deployment details are in `cloudflare/r2-worker/README.md`.

## Current R2 connection

The app's local `.env.local` points to `https://asma-afghan-investor-documents.asma-afghan-0b6224dd.workers.dev`. The Worker is bound to the private `asma-afghan-investor-nics` bucket. Its `APP_ORIGINS` setting currently allows local Vite ports 5173 and 5174 on `localhost` and `127.0.0.1`. Add the production frontend origin in `cloudflare/r2-worker/wrangler.toml` and redeploy the Worker before using it from a hosted app.

## Deploy to Vercel

Import this repository into Vercel with the Vite framework preset. The build command is `npm run build` and the output directory is `dist`. `vercel.json` enables direct loading and refreshes of app routes.

In **Project Settings → Environment Variables**, set these for Production (and Preview if you use previews):

```dotenv
VITE_SUPABASE_URL=https://YOUR_PROJECT.supabase.co
VITE_SUPABASE_PUBLISHABLE_KEY=YOUR_SUPABASE_PUBLISHABLE_KEY
VITE_R2_WORKER_URL=https://asma-afghan-investor-documents.asma-afghan-0b6224dd.workers.dev
```

Use the Supabase project URL and publishable key from your own project. Vite embeds these values at build time, so redeploy after changing them. Never put a Supabase secret/service-role key in a `VITE_` variable.

After Vercel gives you a production URL, add its exact origin (for example, `https://your-project.vercel.app`) to `APP_ORIGINS` in `cloudflare/r2-worker/wrangler.toml`, then redeploy the Worker with `npx wrangler deploy --config cloudflare/r2-worker/wrangler.toml`. Include any custom domain origin you use. Without this step, investor records work but NID PDF or image requests from production are blocked by the Worker.

## Projects

Apply `supabase/migrations/202611080003_projects.sql` to create the projects and project document tables. The Projects page records name, code number, organization, location, price, dates, status, and note. Status can be updated after creation. Project attachments use the existing private R2 Worker and bucket; deploy the updated `cloudflare/r2-worker/src/index.js` before uploading or downloading project documents. Each attachment is limited to 10 MB. Supported formats are PDF, images, Word, Excel, and plain text.

## Partners and Musharekah expense funding

Apply `supabase/migrations/202611250001_partners.sql` after the earlier migrations, then deploy the updated R2 Worker and frontend. The Partners page stores names, phone and inheritor contacts, and one NID PDF/image per partner (up to 10 MB), following the Muzarib register.

Musharekah projects require one or more registered partners. Each recorded expense can be funded by a selected project partner or the shared investors balance. The Expenses page shows totals and percentages across all project expense categories. Existing expenses default to the investor pool. Automatic tax is shown separately and excluded from the funding percentage denominator. Funding attribution does not create investment withdrawals or change investor deposit balances.

Project details and partner selections save atomically. Partners with recorded expenses cannot be removed from a project until those expenses are reassigned; partner-funded projects cannot change base until their expenses are reassigned to investors.


## Musharekah profit and loss

The Profit & loss page divides the full net result among project partners and the shared investor pool using their recorded expense contributions. Guarantees count toward funding percentages but remain recoverable and are excluded from net expenses. Calculated tax reduces net profit (or increases net loss) without changing funding shares. For example, funding shares of 50%, 20%, and 30% receive those same proportions of either profit or loss. For positive profit, charity is deducted only from the investors’ gross share, followed by remuneration on that share after charity. Partners receive their full gross profit shares. Losses have no charity or remuneration deductions.

Allocations update when expenses change. Cent rounding preserves the full net result; projects without funded expenses display an unallocated state. Run the allocation tests with `node --test src/lib/musharekah.test.js`. Apply `supabase/migrations/20261212165026_musharekah_investor_only_deductions.sql` before deploying the updated frontend. Preview, completion cash, investor postings, and the remuneration ledger use the same investor-only deduction base. Previously completed projects retain their saved calculation. Run `supabase/tests/musharekah_investor_deductions.sql` and `supabase/tests/project_investor_settlements.sql` on a disposable database after all migrations.

## Investor shares and submission snapshots

Apply `supabase/migrations/20261202074558_project_investor_shares.sql` before deploying this frontend. Projects show each investor’s share of total company balances and average daily share from the project start date through today. Deposits and withdrawals take effect on `investment_date`; both boundary dates count, and future transactions are excluded. Negative historical balances must be corrected before shares can be calculated. Zero-balance days remain explicitly unallocated.

Submit now changes the project status and atomically saves investor names, submission balances, submission-day percentages, time-weighted percentages, and the underlying investment records. The database trigger covers the Submit button, status selector, project edits, and projects created directly as submitted or completed. Later investment inserts, edits, withdrawals, deletion, investor renaming, or deletion cannot change the saved shares. Submitted projects can be completed but cannot reopen or change their start date. Existing submitted/completed projects have no reliable submission snapshot and display an explanation rather than reconstructing one using today's balances.

Profit & loss allocates the investor pool using these average daily percentages. Murabeha and Muzarebah use the investor amount after existing charity/remuneration deductions, or the investor portion of a loss. Musharekah first splits the result by expense funding, then divides only the shared investor pool among investors. The shares freeze on submission. Expense records and financial settings determine the pool amount and become read-only on submission after applying the submitted-expense-lock migration. Shares refresh on page focus, once per minute, and using Refresh shares.

Run JavaScript tests with `node --test src/lib/*.test.js`. Run `supabase/tests/project_investor_shares.sql` with `psql -v ON_ERROR_STOP=1` against a disposable database with all migrations applied; fixtures roll back.


## Completion and investor balances

Apply `supabase/migrations/20261203111428_project_investor_settlements.sql` after the investor-shares migration, then deploy the frontend. Submit and Complete open a preview showing the investor pool, each time-weighted share, signed profit/loss, and balances before/after completion. Submit freezes ownership only. Confirming Complete atomically saves the final settlement and adds permanent, project-linked profit credits or loss debits to `investments`, effective on the Kabul completion date. These entries participate in company balances and future project shares. Investment history and reports distinguish them from manual deposits and withdrawals.

The server calculates amounts from persisted expenses and settings; unsaved Profit & loss edits do not affect settlement. Murabeha, Muzarebah, and Musharekah follow the existing formulas. Rounding allocates every cent, including any explicitly unfunded portion (shown as unallocated and never posted to an investor). A server preview token rejects stale confirmations. Project row locks and a unique project/investor ledger index prevent duplicate or partial settlement, including simultaneous completion requests. Missing investors or losses exceeding available balances block the entire completion.

Completed settlements, their ledger entries, and the underlying project financial inputs cannot be edited or deleted. Projects must be submitted before completion. The project form retains the existing status; use Submit or Complete to review investor amounts. Legacy completed projects are never posted retroactively. No migration credits or debits existing investor accounts automatically.

Run `supabase/tests/project_investor_settlements.sql` on a clean disposable database after all migrations. It checks profit credits, loss debits, default and custom tax/allocation math, stale previews, insufficient-balance rollback, rounding, repeat completion, financial locks, and API permissions. JavaScript balance/report helpers are covered by `node --test src/lib/*.test.js`.

### Available cash

Apply `supabase/migrations/20261209082551_available_cash.sql` before deploying the frontend. Existing cash is manual investor deposits minus manual withdrawals and recorded investor-funded non-tax project expenses, across all projects. Partner-funded expenses are excluded after the partner-funding cash migration. Project settlement profit/loss entries update investor balances; the completion cash return described below restores cash once. Calculated tax never deducts cash. Existing records initialize the balance, including any historical deficit, without rewriting history.

The database serializes cash changes and rejects expenses, withdrawals, deposit reductions, and deletions that would spend unavailable cash. Editing or deleting an expense restores the appropriate cash. The Investors overview shows cash beside the investment balance, and the dashboard warns below 5,000 (including zero or a historical deficit). Balances refresh after local financial changes, on window focus, and every 30 seconds. Run `supabase/tests/available_cash.sql` against a clean disposable database with all migrations applied.

Apply the follow-up `supabase/migrations/20261209083721_completion_cash_return.sql` after the available-cash migration. Completing a project returns its recorded non-tax expenses plus the sum of profit/loss actually posted to investors to available cash. Investor principal stays in investment balances throughout, so only profit/loss is posted there. Tax and unallocated profit do not create a cash return. Submission returns no cash. Completion saves `cash_return` on the settlement, and repeat completion returns no additional cash. Existing completed projects are not backfilled.


### Project installments

Apply `supabase/migrations/20261209090252_project_installments.sql` after the cash-return migration, then deploy the frontend. Submitted projects have an **Installments / receive money** action. Record multiple receipts with amount, receipt date, and optional note. Each receipt adds its full amount to cash immediately and reduces the displayed remaining project amount. The original project price and investor balances stay unchanged until completion. Received installments are permanent records; projects with receipts cannot be deleted, and their price cannot be reduced below receipts already recorded. Receipt dates cannot be in the future. The server caps receipts at the project price and serializes receipts with completion. Reusing a receipt ID safely retries the same payment without crediting cash twice.

Completion uses the original price for profit/loss and subtracts all installments already credited from its cash return. The preview shows the signed cash adjustment. If gross receipts exceed the final investor cash return, the difference is deducted for the project's non-investor allocations; completion requires sufficient cash for that deduction. Investor postings, final cash adjustment, and project completion commit together or all roll back. Completion continues to settle the outstanding project automatically under the existing workflow. Completed projects retain their receipt history and show the outstanding amount before final completion separately. No existing projects or receipts are backfilled. Test with `supabase/tests/project_installments.sql` on a clean disposable database.

### Remuneration and facilitators

Apply `supabase/migrations/20261209092143_facilitators_remuneration.sql` after the installment migration, then deploy the frontend. Deploy the updated Cloudflare R2 Worker for facilitator NID uploads and previews. The **Remuneration** page stores the same personal, phone, inheritor, and optional NID document fields as Muzaribs. Select a saved facilitator when adding or editing an investor. Existing free-text names are preserved as an unlinked option; explicitly select the corresponding saved record to include that investor in facilitator totals. Facilitators with linked investors cannot be deleted.

Each facilitator shows linked investor count, gross manual deposits introduced, manual withdrawals, and current investment balance (including completed project profit/loss). These figures follow the investor's currently selected facilitator; reassigning an investor reattributes their history to the new facilitator. Project profit entries never count as newly introduced investment.

The page shows investor-side remuneration, company-side remuneration, their combined balance, and a per-project breakdown. Completion records these amounts once in the same transaction as cash and investor settlement. It uses the existing Profit & loss formulas and saved percentages; loss projects earn zero and Musharekah remuneration is deducted only from the investor-funded profit share. Existing completed projects with an investor settlement are included using their locked financial inputs. Legacy projects without a settlement are excluded. Remuneration records are read-only to clients, and this migration does not change cash or investor balances. Facilitator allocation and payouts use the distribution settings described below.

Run `supabase/tests/facilitators_remuneration.sql` on a clean disposable database after all migrations. The facilitator NID route test runs with `node --test cloudflare/r2-worker/src/facilitators.test.js`; financial JavaScript tests remain `node --test src/lib/*.test.js`.

### Remuneration percentages and payments

Apply `supabase/migrations/20261209094412_remuneration_distribution_withdrawals.sql`, followed by `supabase/migrations/20261209095956_partner_funding_cash.sql`, the submitted-expense-lock migration, and `supabase/migrations/20261210101146_separate_remuneration_payments.sql` before deploying the updated frontend. The earlier remuneration-withdrawal migration is retained as history; the separation migration replaces its cash-linked behavior.

Completion records the investor-side and company-side remuneration exactly once in a separate remuneration ledger. Completion cash includes only investor-funded principal and the posted investor result, less previously received installments. Remuneration never adds to available cash or investor balances. Existing completed project audit snapshots are preserved. The separation migration removes previously recognized unpaid remuneration from cash once: gross recorded earnings minus existing payments. Previously paid amounts are not deducted twice. If that money was already spent, the actual cash deficit is retained rather than clamped away.

Save Manager and facilitator percentages totaling 100% on the Remuneration page. Apply `supabase/migrations/20261212162536_current_facilitator_remuneration_weights.sql` for current-balance allocation and Manager labels. The initial save allocates existing earnings once; later percentage changes apply only to future completed projects. Each new project captures current linked investor balances at completion, including withdrawals and posted profit/loss. The initial split captures current balances when percentages are first saved. Already allocated shares and payments remain unchanged. Existing allocated projects keep their recorded weights. Legacy unallocated earnings have no historical weight snapshot, so the migration captures current weights once for those projects. A facilitator whose saved share is awaiting the initial split cannot be deleted. Unfunded facilitator shares remain explicitly unallocated.

Use **Pay facilitator** or **Pay Manager** to record an amount, payment date, and optional note. Payments reduce only the recipient’s unpaid remuneration and the separate remuneration balance. They are limited by the recipient’s unpaid share, work even when company cash is zero, and never change cash, investments, expenses, or saved project earnings. Payments and allocations remain read-only to clients; stable payment IDs make retries safe. The former `withdraw_remuneration` endpoint delegates to the same payment behavior for older clients. The existing `remuneration_withdrawals` table and its date column are kept to preserve all historical records; the page presents them as payments.

Run `supabase/tests/remuneration_current_balances.sql` for partial/full withdrawals and preservation of paid shares. Run `supabase/tests/remuneration_distribution_withdrawals.sql` after all migrations for payment, allocation, retry, zero-cash, and frozen-weight checks. On a disposable database with only prerequisite migrations applied, run `supabase/tests/migrations/separate_remuneration.sql` to test historical paid/unpaid reconciliation and pre-existing cash deficits; this applies and rolls back the new migration within its transaction. All SQL fixtures roll back.

### Musharekah partner-funded cash

Apply `supabase/migrations/20261209095956_partner_funding_cash.sql` after the remuneration-withdrawal migration. In Musharekah expenses, **Paid from → Investors balance** deducts company cash and enforces its cash limit; selecting a partner records an external partner payment without changing company cash, even if company cash is zero. Partner expenses still count toward project expenses, funding percentages, and profit/loss calculations.

Changing an expense from investor funding to partner funding refunds its investor cash cost. Changing from partner funding to investor funding requires cash for the full new amount. Editing or deleting a partner-funded expense does not affect cash. After the remuneration-separation migration, completion returns only investor-funded principal and the investor result, with previously received installments reconciled as before; partner-funded principal is not credited to company cash.

The migration restores earlier partner expense deductions where no completion cash return was recorded. Completed projects that already returned their partner principal are not credited again, and existing settlement snapshots are preserved. Verify with `supabase/tests/partner_funding_cash.sql` and `node --test src/lib/expenseCash.test.js`.

### Submitted project expense locks

Apply `supabase/migrations/20261210094058_lock_submitted_project_expenses.sql` before deploying the updated frontend. Expenses, expense types, tax and other financial settings, and expense attachments can be changed only while a project is In progress. Submitted and completed projects retain readable expense records, attachment previews, and Profit & loss calculations. Submitted projects cannot be deleted, preventing cascade deletion from removing their locked expenses. General project documents keep their existing rules. Installment receipts and completion remain available.

The database guards lock the project row, serializing expense and setting writes with Submit/Complete. They check both old and new project references to prevent moving records out of a locked project. The R2 Worker deletes document metadata before its object, so a rejected attachment deletion preserves the stored file. No Worker deployment or data backfill is needed. Test with `supabase/tests/submitted_expense_lock.sql` on a disposable database; fixtures roll back.


## Settings: reset development data

Apply `supabase/migrations/20261212172839_development_data_reset.sql` to enable **Settings → Erase all system data**. The button asks for confirmation, then calls one atomic `reset_development_data` RPC. It clears all application tables, including submitted/completed projects, investor ledgers, document metadata, contact records, remuneration allocations and payments. Cash resets to zero and remuneration percentages return to their initial unset state. Login accounts, staff access, database schema, policies, grants, triggers, and financial functions are preserved. Files in Cloudflare R2 are outside this database reset and remain stored.

This is a development feature available to signed-in staff under the app's existing shared access model. The migration enables a private server-side switch; browser users cannot modify it. Before using real data, disable resets with `update private.development_reset_control set enabled=false where id;` through an administrative database connection. Re-enable only for a development database. There is no reset-on-deployment behavior: applying the migration creates the operation without deleting application records.

Run `supabase/tests/development_data_reset.sql` only on a disposable database after all migrations. It verifies unauthorized/disabled/unconfirmed requests, atomic rollback on failure, clearing completed financial data, preserving schema and login access, resetting balances, and creating/completing fresh projects after reset. Test fixtures and resets roll back.
