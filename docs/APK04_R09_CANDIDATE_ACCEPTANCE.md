# APK04 R09 — candidate acceptance and outstanding blockers

Reviewed source parent: 65641d36fcbc7a95cb6afec21953ce6ad0dc3272. This review covers repository source and workflow only, not compilation, screenshots, performance measurements, actual provider behavior or device testing. No feature scope reduction or stable promotion authorized.

## Candidate boundary
- Proposed incremental debug QA candidate: Living Journal local experience, media QA, Google identity, manual encrypted archives. Cloud transport and destructive cloud actions remain disabled. This is an interim validation checkpoint, NOT satisfaction of the full approved APK04 scope.
- Package 0.4.0+2, same Android application ID; persistent QA certificate must match configured fingerprints. APK03 may have a different signing certificate. Do not uninstall an existing journal to bypass a signature mismatch. Preserve separately verified backup and use a spare device or disposable test profile with fictional data only.
- Exact source authorization: a new single-parent commit containing only consumer_app/ci/apk04-qa-request.json with request_id, mode (checks or debug_apk), source_commit (its parent), and scope local-qa-cloud-disabled. No marker created during R09. Founder must approve QA scope and dispatch. Artifact includes authorization commit, scope/parent, certificate report and APK SHA-256. No credentials in artifact or logs.
- Existing CI uses stable Flutter channel, not pinned SDK; record actual tool versions from logs and do not claim reproducible bit-identical builds. Deno contract job does not test live SQL/storage. If a job fails, inspect it first, rerun failed job where same source and GitHub rules permit. A source fix creates a different candidate and may require revalidating affected and dependent gates; do not claim stale tests validate changed code.

## QA gate sequence
1. Authorize exact head. Consumer analysis, core/editor/autosave/archive regression matrix, widget tests, credential-free backend contracts. All required before APK job. Capture actual failure diagnostics and test counts.
2. Verify Firebase app/project config and QA signing preflight. Build Android debug only; verify signature and SHA-256; retain exact run/artifact ID and scope metadata. No APK is generated if prerequisite checks fail.
3. Founder physical review (phone and tablet, fictional data only). Do not certify merely from green CI.

| Device check | Acceptance |
| --- | --- |
| Fresh launch | 3.4 s designed book opening and readable wordmark; observe actual frame smoothness and timing; reduced motion skips; do not replay after keyboard/picker/auth returns |
| First journal | Welcome, sign-in or local setup, onboarding, personalization, cover, reopen same journal |
| Existing installation | Inspect signature compatibility first; existing schema3 opens unchanged (2 MiB legacy cap); no silent recreation, reset or forced upgrade |
| Writing | Telugu/English IME, rich formatting, mood/tags/date, autosave, revision history, conflict and interrupted checkpoint review; document typing not captured before checkpoint |
| Library & discovery | Create/rename/archive/restore, recent entries, search, memories, favorite and tag filters, accessibility of destructive controls |
| Media QA | On fresh schema4, import supported photos/audio up to 50 MiB, reject oversize, seek/play, preview, cancel, background, low disk, restart; check actual memory/time on phone/tablet |
| Manual backup | Write/readback, correct and wrong key, truncated/corrupt archive, fresh destination only, exact restored content/metadata/media, preserve existing journal |
| Identity | Correct Google account, cancellation, sign-out, existing binding, wrong account blocked, offline/revoked session behavior; no cloud upload |
| Privacy | Startup lock, canceled auth, late unlock, explicit lock, interrupted erase, device credentials; do not imply key-level biometric binding or complete screen-lock auto protection |
| Presentation | Still Pages/Midnight Archive, portrait/landscape, large text, contrast, screen reader, reduced motion, no clipping, 48dp target checks; collect screenshots on devices |
| Resource use | Record launch timing, long-text responsiveness, scrolling, memory during media operations, disk growth and battery behavior; no invented benchmark |

## Release blockers (not waived by a local QA APK)
- Full schema5 writer and safe active migration, account/scope provisioning, recovery-key enrollment and native transport authorization.
- Actual two-device sync, daily/weekly scheduling, backup retention/quotas, restore activation and deletion controls; no live service configured.
- Provider SQL and storage validation, no unresolved transfer settlement, account lifecycle receipt channel, bounded provider usage and current terms.
- Incomplete local restore/erase reconciliation, unsent debounce/IME text, damaged and competing draft recovery, old schema3 to schema4 upgrade and rollback.
- Physical QA, security/privacy/accessibility/performance acceptance, explicit founder approval. No sensitive content or stable release until gates met.

No extra paid service, backend deployment, scope removal, or CI run authorized in this source review.

## R10 attempt 01 — 2026-12-02
Run 46879672697 at 97995c5: authorization, autosave and recovery archive jobs passed. Core analysis had nonconstant conditional list, numeric test-reader types and warnings; dependent editor/widget tests could not compile. Consumer analysis had seven warnings. Two launch tests failed at the exact 3400ms tick; allow one rendering frame after strict 3399ms assertion, preserve actual animation duration. Backend TypeScript literal narrowing test fixed separately at 06aa268. Batch correct logged source findings before next exact-head request; no test suppression or feature removal. Full new exact-source run required by current gate after source changes; do not rerun old failing commit or claim pass transfer.

## R10 attempt 02 — 2026-12-02
Run 46880398942 at e841ee5: six prerequisites passed (authorize, analysis, backend, editor, autosave, recovery archive). Core analysis still reported four num/int errors in two test readers; replace ambiguous min expressions with explicit integer bounds. Widget suite 95 passed, two failed (cloud backup and settings ListTile ink hidden by paper decoration); correct shared JournalSurface with transparent Material, preserve design and assertions. APK skipped. Changes require exact-head revalidation; no feature removal or weakening of QA gates.
