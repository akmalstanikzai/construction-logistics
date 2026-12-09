# Prioritized security remediation checklist

Scope: read-only repository audit, 2026-12-07 (Asia/Kabul), commit `43d751ff139d0e0d798c821f20087126f6f5b405`. No fixes applied. See SECURITY_AUDIT.md for evidence and confidence distinctions.

| Priority | Finding ID | Action | Acceptance test | Dependencies / approval | Status |
| --- | --- | --- | --- | --- | --- |
| P1 | SEC-001 | Verify signup/anonymous sign-in and current Auth-account admission; define approved active staff/action authorization | Approved staff succeeds; unapproved, anonymous Auth and revoked users cannot read personal/financial data, access objects or post money | Matching project read access; explicit approval before Auth/policy/function changes | Proposed; deployed exposure needs verification |
| P2 | SEC-002 | Move object-pointer registration behind an authorized backend; validate object prefix and stored record binding before read/delete | Forged aliases/direct pointer writes fail; unrelated original rows and bytes remain; valid upload/read/delete works | Design replacement for current caller-token Worker writes; explicit grant/policy approval | Proposed |
| P2 | SEC-003 | Separate draft financial records from posted ledger/expense data; enforce amount/date completeness before calculation/posting | Undated deposits cannot fund withdrawals; incomplete expenses cannot silently inflate settled profit; valid records preserve expected calculations | Agree draft semantics; inspect existing incomplete data; approve schema/data changes | Proposed |
| P3 | Follow-up | Review quotas, content validation, preview sandboxing, retention, audit logs and frontend headers | Safe isolated upload/preview/cleanup tests; approved header and operational checks | Confirm deployment configuration and business requirements first | Proposed hardening |
| P2 | Validation gap | Obtain matching deployed catalog/config evidence and isolated test environment | Compare effective grants/RLS/functions with migrations; run positive/negative authorization and concurrency tests | Authorized matching project and disposable fixtures; no production mutations | Not tested |
| P3 | Dependency gap | Run approved advisory and comprehensive secret-history scans using reviewed tooling | Redacted results with versions, reachability assessment and exclusions | Approval for installs/network scanners; no source/secret uploads | Not tested |

## Audit coverage

- [x] Applicable — Architecture, trust boundaries and exposed entry points mapped from repository.
- [x] Applicable — Login/session handling and authorization inspected; deployed admission, recovery, MFA and revocation settings not tested.
- [x] Applicable — Server/database authorization inspected. Shared company data model; no tenant boundary exists in source. Admission risk is SEC-001.
- [x] Applicable — RLS CRUD, grants, RPCs, triggers and migrations inspected. Actual deployed catalog/default privileges not tested; no views found in migrations.
- [x] Applicable — Browser data rendering, blob previews, receipt generation and hosting configuration inspected. Live headers/browser exploit testing not performed.
- [x] Applicable — Worker routes, input validation, methods, auth verification and limits inspected. No application webhook, arbitrary outbound URL fetcher or payment-provider integration found.
- [x] Applicable — R2 upload/read/delete and metadata boundary inspected. No presigned URLs found. Actual bucket exposure/configuration not tested.
- [x] Applicable — Financial invariants, locks, settlement protections and test fixtures inspected. Runtime and concurrent tests not run.
- [x] Applicable — Environment names, current-tree limited secret scan, limited local Git-history/bundle token scan, lockfile and deployment configuration inspected. Advisory scans not run.
- [x] Applicable — Positive/negative acceptance tests proposed; runtime coverage gaps and residual risks documented. No application tests executed and no fixes verified.

## Approval boundary

Audit documents are the only files added. Application fixes require explicit authorization. Policy, grant and infrastructure changes require explicit approval of the affected authorization/configuration behavior. No proposed item is marked applied or verified.
