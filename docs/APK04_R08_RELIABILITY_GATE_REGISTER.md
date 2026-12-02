# R08 — reliability and integration gate register

Verified starting source: 4c012565c39fec572723eeb08e435923b466a771. APK03 and main preserved. Source-stage only; no build or test dispatch.

## Active host versus fixture

| Capability | Actual entry point | Remaining gate |
| --- | --- | --- |
| Welcome/book and refined screens | MetadataConsumerApp -> LivingBookLaunchGate -> FirstRunGate | Timing, phone/tablet, reduced motion |
| Media | NAVIN_MEDIA_QA=true in planned build; MetadataConsumerVault mediaQa, MediaQaBackupService and restoreSpool | Compile, old vault upgrade/rollback, 50 MiB real device tests |
| Google identity | NAVIN_AUTH_QA=true and configured signing preflight | Verify real identity and certificate; wrong-account testing |
| Cloud sync | Schema-5 fixtures and gateway client; no native lease attachment | Active writer and migration, exact account/consent/root checks; real two-device QA |
| Automatic backup | Schedule/execution fixtures; BackupScreen cloud port absent | Lifecycle binding, safe repeat cleanup, recovery enrollment, scheduler; no background claim |
| Deletion | Retirement/purge drafts, local intent fixture | Explicit native reauth and service receipt delivery, provider quiescence, actual deletion UI |
| Privacy | StartupPrivacy manual gate and suspend/local erase | Durable drafts across lock/kill, lifecycle leakage, uncertain erase recovery |

## R08 execution order (scope frozen)
1. Source contract reconciliation and compile/QA gate completeness. Native queued-request close and Dart post-await revocation corrected; backend contract job added to explicit QA workflow. This is not compilation proof.
2. Actual local host reliability: durable editor draft ownership and resume, interrupted media/import/restore/erase and schema migration without unsafe fallback. Keep current working data path and do not migrate active production data.
3. Cloud activation integration: prove exact host/native generation, lifecycle markers, recovery-key and schema-5 writer/backup contracts. Untracked/partial spool reconciliation, quota/retention, verified restore, retirement and transfer settlement. Keep disabled until evidence supports activation. No unattended background access by default.
4. R09 integration evidence register: security, performance, accessibility, wrong-account, device compatibility, update signing, provider-free quotas/terms and rollback. Real provider SQL and storage verification remain separate from mock tests.
5. R10 one explicit exact-head consolidated QA dispatch once founder authorizes. Targeted reruns on failures; no promotion or sensitive data until verified.

## Remaining blockers
- No local Dart/Flutter or native compilation evidence yet; authored test cases may have undiscovered defects.
- Backend contract CI does not validate PostgreSQL RPC or Supabase Storage semantics. Need disposable database fixture + real authorized QA project before enabling any cloud routes.
- Live host is not allowed to issue native cloud leases or schedule uploads yet; no successful cloud sync/backup/deletion claim.
- External manual archives and old offline-device copies cannot be remotely guaranteed erased.
- Whole-history rollback and unresolved physical transfer settlement remain security gates.
- R07 close was source foundation only, not feature completion. Preserve precise status in the release checklist.

R08-B1 (2026-12-02): active metadata editor commit path now stages one device-DEK-derived encrypted pending save with native no-clobber fsync before DB mutation, exact saved content/version readback before durable unlink. Worker startup exposes pending checkpoint; app home gates normal navigation behind explicit interrupted-save review/replay, stable ID, no competing version overwrite or automatic discard. Schema3 fresh/restored and schema4 layout allow exact checkpoint filenames only; local erase blocked when pending. Three fictional tests authored, unrun. Limitations: unsent debounce/IME text, preflight conflict and conflict-copy operations are not durably captured; incomplete stage, corrupted record or competing revision requires separate resolution; no background lock changes, migration or CI yet. No cloud activation, billing or APK03/main changes. R08-B2 next local recovery and migration.

R08-B2 (2026-12-02): corrected active vault inspect to close poisoned idle worker and reopen same encrypted DB (no reset), durable parent-directory fsync of exact creation/restore/erase and ready markers, root absence verification before dropping erase marker. Fully authenticated interrupted editor stage now reviewable and explicitly promoted no-clobber before reconciliation; partial/double/corrupt records remain blocked. Startup privacy generation invalidates late unlock and suppresses notification after disposal. Six fictional regressions authored, not run. Existing schema3 continues supported at legacy 2 MiB; no forced schema4 migration. Interrupted V5 activation, incomplete key retirement, conflicting/partial editor records and unsent typing remain release gates, no automatic deletion/retry. Native fsync support requires physical validation. No background lock promise, live cloud deployment, CI, billing or baseline change. Next R08-C integration scope review and activation gates.

R08-C (2026-12-02): connected active backup route to read-only local account/storage readiness, with duplicate route guard and post-await privacy/worker recheck; no key generation, scope allocation, cloud lease or remote calls. Account access now blocks pending editor recovery. Corrected backup gateway finalize to independently stream both whole-file SHA-256 hashes over exact immutable stored parts before RPC publication (node:crypto in Deno; bounded 26 parts/100 MiB, additional internal reads require quota/performance review). Four fictional tests authored, unrun. R08-C is partially staged, not cloud activation: current schema3/4 worker rejects schema5, no safe full CRUD cloud writer/migration, remote enrollment, recovery custody UI, provider deployment, native lease issuer, scheduler, retention and verified restore/deletion integration. These are explicit blockers, not completed features. Do not enable cloud or promote production. R09 next audit exact source and prepare local QA candidate while recording unmet cloud acceptance criteria; founder must approve any reduced APK scope. No CI, billing, deployment or baseline change.

R09 (2026-12-02): candidate source acceptance review staged; corrected package version to 0.4.0+2 and exact-source QA approval gate (single-parent request-only commit, explicit local QA/cloud-disabled scope, source parent recorded in artifact). Added [R09 candidate acceptance](APK04_R09_CANDIDATE_ACCEPTANCE.md) device checklist and blocking feature/quality evidence. No actual QA marker, CI dispatch, APK, tests, provider deployment or paid service. R09 physical quality review remains pending; R08 cloud integration is incomplete. Proposed interim local/identity/media/manual backup QA is not full APK04 acceptance or scope waiver. R10 requires founder's explicit authorization to run consolidated QA. No main or APK03 change.
