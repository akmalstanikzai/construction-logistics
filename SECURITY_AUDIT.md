# Security audit

Date: 2026-12-07 (Asia/Kabul) | Commit: `43d751ff139d0e0d798c821f20087126f6f5b405`

Scope: read-only investigation of this repository, with audit documents as the only writes. No application execution, database mutations, deployment changes, account creation, remote application requests, or active scans. Findings describe repository behavior; deployed exploitability is not established.

## 1. Executive summary

Three findings warrant follow-up: one High risk requiring deployment verification, and two Medium issues confirmed by source inspection. Every authenticated account receives company-wide access, with no current staff approval check. Whether outsiders can obtain such an account depends on unavailable Auth configuration. Client-writable storage pointers undermine the Worker's object binding. Nullable financial fields can silently alter balances and settlement calculations.

No Critical finding was identified within the inspected scope. This is not assurance that the deployment is secure. No fixes were applied.

## 2. Detected technology stack

- React/Vite browser app; npm lockfile v3 with 109 package entries; Tailwind CSS. Evidence: `package.json`, `package-lock.json`, `vite.config.js`.
- Supabase Auth password login and browser Data API/RPC access. Evidence: `src/supabase.js:1`, `src/pages/LoginPage.jsx:16`.
- PostgreSQL schema, RLS, grants, functions and triggers defined in 20 migrations. These are not proof of deployed state.
- Cloudflare Worker with an R2 bucket binding; Vercel SPA hosting configuration. Evidence: `cloudflare/r2-worker/src/index.js`, `cloudflare/r2-worker/wrangler.toml`, `vercel.json`.
- Environment names: `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY`, `VITE_R2_WORKER_URL`; Worker names: `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `APP_ORIGINS`, `NIC_DOCUMENTS`. Values omitted.

Trust boundaries: browser → Supabase Auth → Data API/RPC → PostgreSQL; browser bearer token → Worker → Auth user validation → caller-scoped Data API authorization → privileged R2 binding. The Worker authenticates through `/auth/v1/user`, rather than merely decoding a JWT. Its object authorization depends on database rows whose pointers remain client-writable.

### Role/action matrix inferred from migrations

| Actor | Registers, projects, finance | Documents | Settlement/withdrawal |
| --- | --- | --- | --- |
| Unauthenticated `anon` | RLS/grants intend denial | Worker requires validated user | Public execution revoked on relevant RPCs |
| Any authenticated user | Company-wide reads and extensive CRUD | Access follows globally visible parent rows | Can withdraw and change project status; no separate approver |
| Approved staff | Same access as any authenticated user | Same | Same |
| Account removed from former staff list | No effective revocation via that list | Same while Auth identity remains valid | Same |
| Anonymous Auth identity | Would assume authenticated role if enabled; deployed setting unknown | Subject to user verification, no staff check | No explicit anonymous-identity exclusion |
| Other tenant | No tenant model exists in repository | No tenant model | No tenant model |

Company-wide collaboration is explicitly intentional. Lack of per-user ownership is therefore not independently reported as a tenant-isolation vulnerability. The concern is admission and revocation of company authorization.

## 3. Overall security assessment

Useful controls include parameterized Supabase queries, RLS enablement on application tables, restricted RPC execution, fixed SQL search paths, caller-scoped Worker database requests, server-generated upload keys, attachment download headers, no-store document responses, and byte-size checks. Settlement entries have a unique per-project/investor index and trigger protections against editing/deleting posted entries; completion and withdrawal use database locks. Their runtime effectiveness was not tested.

No raw HTML execution sink was found in application JS/JSX. React renders record text, and image previews use image elements. The unsandboxed PDF/text blob iframe merits hardening, but an executable stored-XSS path was not established; arbitrary image MIME acceptance alone does not establish script execution in an image element.

## 4. Critical findings

None identified within inspected scope.

## 5. High findings

### SEC-001 — Company authorization is equivalent to possession of any Auth account

- Severity: **High**. Confidence: **Needs Verification** for unauthorized production access; removal of the staff check is confirmed in source.
- Affected locations: `supabase/migrations/202611070003_authenticated_investor_access.sql:14` and `:21`; `supabase/migrations/202611230002_edit_delete_records.sql:2` and `:15`; `supabase/migrations/20261203111428_project_investor_settlements.sql:228`; `cloudflare/r2-worker/src/index.js:50`; `cloudflare/r2-worker/README.md` section 1.
- Evidence: migration 003 drops staff-only policies and restores unconditional authenticated access. Later migrations grant update/delete across financial and personal records. `withdraw_investment` requires a non-null Auth user, with no company membership lookup. Worker access derives from the same broad RLS. Documentation acknowledges the staff list is no longer checked and recommends disabling signup for invite-only use.
- Realistic attack: if public signup, anonymous sign-in, or another unapproved account-admission path is enabled, an outsider obtains an Auth session and calls the Data API and Worker directly. Hiding signup from the login UI does not prevent this. An existing user removed only from the former staff list also retains application access.
- Business impact: disclosure of identity documents, contact information and investment history; modification/deletion of eligible records and manipulation of project finances. Completed settlement guards constrain some destructive actions.
- Priority rationale: potentially broad sensitive-data compromise from an ordinary account. Exploitation by outsiders depends on deployed account-admission settings, which were not available. If every account is deliberately a trusted operator and admission/revocation is tightly controlled, this becomes a documented architecture risk rather than a demonstrated unauthorized-access incident.
- Recommended remediation: verify signup/anonymous-sign-in settings and account provisioning immediately. Define approved active company membership and action permissions; enforce them in RLS, elevated financial functions and the Worker. Preserve intentional company-wide staff collaboration. Changing policies or Auth settings requires explicit approval; no changes applied.
- Suggested verification: in an isolated environment, approved staff retains intended actions; newly registered, anonymous Auth, unapproved and revoked users cannot read records, obtain files, withdraw, or complete projects. Assert unchanged database/object state after rejection. Verify actual grants, policies and admission settings.
- Status: **Proposed**.

## 6. Medium findings

### SEC-002 — Client-controlled object pointers are trusted by the privileged R2 Worker

- Severity: **Medium**. Confidence: **Confirmed** in repository code; not exercised against deployment.
- Affected locations: `supabase/migrations/202611080003_projects.sql:31`; `supabase/migrations/202611230002_edit_delete_records.sql:6`; `supabase/migrations/202611240001_muzaribs.sql:15`; `supabase/migrations/202611250001_partners.sql:16`; `cloudflare/r2-worker/src/index.js:91`, `:98`, `:101`, `:133`, `:177`.
- Evidence: authenticated clients may insert arbitrary `project_documents.r2_key` and content metadata, and update `nic_r2_key` in the person registers. The Worker reads/deletes whatever key these rows contain. It does not verify the expected collection/record prefix or the stored object's `customMetadata` binding before using its bucket authority. UUID generation during the normal upload path does not protect alternate direct database writes. The document-key unique constraint applies only within `project_documents`, not across person registers.
- Realistic attack: a signed-in user copies a visible project document key into a person's NID pointer, then invokes that person's DELETE endpoint. The Worker deletes the project object while the original project metadata continues to reference it. Other cross-record aliases can similarly substitute files or destroy originals through misleading record associations. A caller can provide the allowed Origin header outside a browser.
- Business impact: corrupted document associations and loss of private identity/supporting files; object operations escape the record indicated by the request. This is not reported as a cross-tenant confidentiality bypass because the repository intentionally shares all records.
- Priority rationale: requires an authenticated actor and a known key, but keys are readable through the same Data API. No bucket-secret theft is needed.
- Recommended remediation: make object pointers and authoritative content metadata writable only through a narrowly authorized backend operation. Bind object keys to collection/record IDs and verify object metadata before read/delete. Plan upload registration and compensating cleanup together; removing column grants alone would also break current Worker writes, which use the caller's token. Policy/grant changes require explicit approval.
- Suggested verification: isolated fixtures for two records and two object classes; direct pointer writes must fail, forged aliases must not permit reading/deleting the other object, and both original links/bytes must remain intact. Normal upload/read/delete and upload-failure cleanup must still work.
- Status: **Proposed**.

### SEC-003 — Incomplete financial rows participate in authoritative calculations

- Severity: **Medium**. Confidence: **Confirmed** in source; deployed constraints not verified.
- Affected locations: `supabase/migrations/202611210001_optional_testing_fields.sql:16`; `src/pages/InvestorsPage.jsx:226` and `:372`; `src/pages/ExpensesPage.jsx:131`; `supabase/migrations/20261202074558_project_investor_shares.sql:21`; `supabase/migrations/20261203111428_project_investor_settlements.sql:33` and `:237`; `src/lib/investmentBalance.js:3`.
- Evidence: the testing-fields migration drops NOT NULL for investment amount/date and expense amount/date, with no draft/posting distinction. Forms submit these nulls. The withdrawal balance sums investment amounts without a date filter, while historical shares restrict records by investment date. Expense settlement aggregates ignore null amounts. The completion code rejects null project price but does not reject incomplete investment/expense records.
- Realistic attack/error: an operator records a positive deposit without a date. Its amount increases current balance and is eligible to fund a withdrawal, while it is absent from dated share calculations. Alternatively, an expense row with a missing amount is silently omitted from the expense sum, allowing an overstated project result to be posted. A malicious operator can exploit these inconsistencies; accidental incomplete entry also triggers them.
- Business impact: inconsistent available balances, distributions based on incomplete inputs, inaccurate receipts/reports, and permanent settlement entries computed from understated expenses.
- Priority rationale: affects financial integrity, but requires authorized write access and does not transfer external bank funds by itself. Optional draft data may be intentional; treating it as posted financial data is the defect.
- Recommended remediation: keep drafts separate or introduce explicit posting state. Require valid amount/date before a row affects balances, withdrawal eligibility or settlement. Reject completion with incomplete contributing records. Review existing incomplete rows without silently filling values or deleting them; schema/data changes need approval.
- Suggested verification: incomplete drafts contribute nothing and cannot fund withdrawals; incomplete expenses block posting or remain explicitly excluded drafts; valid dated entries still calculate/post correctly. Cover direct Data API inserts/updates and RPC paths, plus consistent UI/server totals.
- Status: **Proposed**.

## 7. Low findings

No independently confirmed Low vulnerability recorded. Hardening and coverage gaps follow.

## 8. Informational observations

- Uploads: image/Office MIME types are caller claims; PDF validation checks only the first five bytes (`cloudflare/r2-worker/src/index.js:73` and `:151`). No structural validation, quarantine, malware check or aggregate quota is present in source. Attachments, nosniff and private no-store responses reduce browser exposure. Actual malicious-document execution and account-level storage abuse were not tested.
- Multipart parsing occurs before actual file-size validation; optional Content-Length checking is not an aggregate streaming limit. Cloudflare limits/rate controls were unavailable. No application-level rate/tenant-storage quotas appear in Worker source.
- `vercel.json` has no explicit CSP, frame-ancestors, nosniff or referrer policy for the frontend. Deployed CDN headers were not checked, so missing production headers are not asserted.
- The tracked `.env` contains public client configuration names, not a confirmed privileged secret. Limited current-tree/history/bundle checks found no privileged token-pattern candidates; heuristic coverage is incomplete.
- Ordinary financial rows are editable/deletable, and no append-only actor/action audit log appears in migrations. Settlement entries are separately protected. Confirm retention and approval requirements before changing this intentional editing workflow.
- The direct `projects.status` UPDATE grant permits bypassing the preview-token RPC. Database triggers still enforce posting invariants, but an operator can skip stale-preview confirmation. Decide whether that confirmation is a required server invariant before treating this as an additional finding. Evidence: `202611080003_projects.sql:32`, `20261203111428_project_investor_settlements.sql:201`.
- Document cleanup spans database and R2 without a transaction; direct database/cascade deletes can leave orphaned objects. Some UI deletion flows remove files before a parent delete that may later fail. Retention/reconciliation requirements need review.

## 9. Areas not tested

The connected Supabase inventory returned no project matching the repository's configured endpoint. No SQL was sent to unrelated projects. Consequently deployed RLS, default/table/column/function grants, schema exposure, migration drift, Auth settings, session revocation, MFA, backups and live advisories remain unverified. R2 public access, actual Worker configuration, CDN headers, WAF and quotas were not available. No production customer rows were queried.

No authorized disposable database/test accounts were provided; SQL fixtures mutate auth/application tables even though they roll back, so they were inspected but not run. No browser exploitation, concurrent database testing, signup/login attempts, object uploads/deletes, malware tests, active endpoint scans or external dependency-advisory scans were performed. No compliance claim or versioned OWASP control certification is made.

## 10. Recommended remediation plan

1. SEC-001: verify actual account admission and permissions; agree on the company authorization policy before implementation.
2. SEC-002: design backend-owned object registration and binding checks together, preserving caller authorization and cleanup.
3. SEC-003: define draft versus posted financial data, inventory incomplete rows and enforce posting validity.
4. Validate changes in isolated fixtures, then review approved deployment/configuration changes and residual risks. All fixes remain proposed.

## 11. Security testing results

| Check | Method and result | Limits |
| --- | --- | --- |
| Repository inventory | Reviewed skill's offline inventory helper, then ran it: 65 tracked/untracked nonignored files | Generated/vendor assets excluded from detailed source review |
| Current-tree secrets | Reviewed and ran location-only secret helper: 0 candidates, 1 skipped file | Limited heuristics; no clean-bill-of-health claim |
| Ignored/local env | Inspected variable names and checked privileged-token/connection-string patterns without printing values | Not a full credential-format validator |
| History secrets | Custom offline Python + read-only Git: 23 commits, 153 unique blobs, 1 binary/large blob skipped; 0 candidates | Narrow private-key/AWS/GitHub/live-key/Supabase-secret patterns; no entropy or all-format scan |
| Existing bundle | Privileged token-pattern check: 0 candidates | Not a full generated-JS audit or fresh build |
| Authorization/storage/business logic | Static tracing of migrations, frontend calls and Worker routes | Confirmed source behavior only; no live exploit executed |
| Dependencies | Inspected manifest/lock metadata; registry sources, fsevents install-script flag | No advisory database/network audit; no packages installed |
| Test suites | Read SQL fixtures and test configuration; not executed | Read-only scope; no disposable DB; project code not executed |
| Tools | Git/Python/shell used; rg unavailable, used find/grep/Python; Semgrep/Gitleaks/Trivy/ZAP unavailable | No tools installed |

Detailed coverage: all application table definitions/policies/grants across migrations; investor/contact/investment create/update/delete and withdrawal RPCs; project/partner save; share calculation/freeze; settlement calculation/post/status protections; expense/settings mutations; login/session gate/logout; receipt/report generation; all Worker GET/POST/DELETE document and NID route families and OPTIONS/CORS. Styling and static illustrations were inventoried rather than reviewed line by line. Dependency internals and binary content were excluded.

## 12. Remaining risks

High-risk admission behavior remains conditional on deployed settings. The two source-confirmed integrity defects require runtime confirmation against a disposable replica of actual deployed grants. No production vulnerability was exploited and no incident is claimed. Current dependency vulnerabilities, leaked credentials outside inspected formats, deployment drift and external controls remain unknown.

Documentation consulted: [Supabase changelog](https://supabase.com/changelog.md) and [Anonymous Sign-Ins](https://supabase.com/docs/guides/auth/auth-anonymous). The latter confirms anonymous Auth users also use the authenticated database role; whether that feature is enabled here is unknown.
