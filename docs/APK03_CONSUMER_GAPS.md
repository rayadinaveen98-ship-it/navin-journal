# APK03 scope reconciliation — 2026-12-01
Source staged only, no consumer compilation or tests yet. Do not declare any phase runtime complete based on source counts.

## Latest conflict slice
Consumer QA editor compares newest source and local draft, stacks phone panels and uses side-by-side at sufficient width. One copy operation per existing session, existing encrypted operation-ID receipt; verifies exact copied title/body, source/version/operation ID and journal scope by readback. Unknown acknowledgement only rechecks receipt, not a new write. Freeze draft after attempted copy so snapshot cannot drift. Explicit close only after receipt/content verification; original controller does not report a saved original. If receipt absent, source unavailable, or copy changed, editor remains blocked. No process-death recovery of unsaved text. Targeted tests required for lost ACK, copy mismatch, stale source, IME and reopening. Shared autosave change additive; diagnostic UI unchanged.

## Remaining approved scope (not new features)
- UX01: bundle licensed approved fonts with Telugu coverage, launcher assets, cover art, actual light/dark screenshots and accessibility.
- UX02/03/07: durable encrypted profile name/photo, covers/default journal, setup appearance, settings for language/reminder/writing preferences; account provider decision separate. No fake account routes.
- UX04: true rich blocks/formatting, media, tags, mood and recovery of unacknowledged drafts. Plain-text lists/quotes, body undo/redo and saved-entry memory-date editing staged; test execution pending. Verify schema and archive compatibility first. Writer session cleanup and background IME safety.
- UX05: entry move UI, cover/reorder/default.
- UX06: gallery/favorites/tag filters, performance/pagination and calendar polish.
- UX08: biometric/app lock, interrupted recovery continuation, readable export and safe permanent deletion; archive scalability and migration/security review. Fresh restore is no-clobber only, not active merge/replacement.
- UX09/10/11: native build harness staged; static/compile checks, targeted storage tests, device layouts/visual QA, exact-candidate integrated checks, consolidated APK and physical founder feedback.

Build/analyze harness staged; prioritize critical storage checks before expanding schema. Do not promote or distribute private-data build without gates. Keep scope frozen; if optional features must be deferred, founder approval required.

2026-12-01: candidate V4 inner snapshot validator and legacy conversion staged; database schema 2 and existing V2/V3 recovery remain unchanged. Rich metadata storage/UI and V4 authenticated outer envelope pending.

2026-12-01: isolated V4 authenticated outer envelope source and test cases staged. Active schema 2/V2/V3 behavior unchanged. Migration and metadata-aware transactions/import remain pending.

2026-12-01: isolated schema 3 prepare/inspect staged with temporary write freeze. Metadata CRUD, full archive integration, activation and validation pending.

2026-12-01: offline fixture metadata edit/profile/cover/order transactions staged. Normal consumer still schema 2; full lifecycle mutations and V4 restore integration pending.

2026-12-01: fixture entry/journal lifecycle and conflict-copy metadata preservation staged; full V4 restore and consumer integration pending. Tests not executed.

2026-12-01: V4 fixture export and no-clobber restore source staged; consumer worker bridge, device key custody, activation and UI remain pending. Tests not executed.

2026-12-01: isolated metadata worker bridge and regression cases staged; live consumer remains schema 2. Session autosave, key-envelope activation, V4 restore UI and metadata screens still open.

2026-12-01: metadata-aware autosave session and test source staged, local-first scope retained. Consumer activation, rich editor UI, reconciliation and runtime QA pending.

2026-12-01: fresh schema-3 FirstRunPort and background bootstrap staged; no active main.dart switch, existing vault migration, V4 device restore or UI yet.

2026-12-01: advanced metadata Writing Studio screen and route source staged; main shell not yet selecting it. Formatting transforms and actual native editor interaction, reconciliation, media, V4 consumer restore and QA remain open.

2026-12-01: metadata library, cover/order/default controls, journal/page lifecycle and rich reader/history source staged. Main shell integration, worker reopen flow and QA pending.

2026-12-01: metadata Memories, Favorites and Discover worker query and screen source staged. Gallery, performance, shell activation and QA pending.

2026-12-01: metadata profile and settings source staged. V4 consumer backup/restore and shell switch pending; no new authentication scope, no profile photo/biometric/delete implementation.

2026-12-01: unified schema-3 consumer shell and explicit debug build selection staged; default main remains schema 2. No V4 device restore, lock, media, migration or runtime certification. Theme chosen in Settings rather than unsupported setup selection.

2026-12-01: targeted source audit fixed metadata autosave in-flight IME guard, verified no-op acknowledgement contract and Unicode input limits. Remaining full compiler/analyzer, device and runtime verification pending. V4 consumer recovery still disconnected.

2026-12-01: V4 manual export/authentication and fresh device-wrapped restore UI source connected. Existing-vault upgrade/merge, interrupted recovery resumption, native/device verification, cloud and deletion remain open. No CI or APK.

2026-12-01: metadata conflict review/keep-both route staged. Exact current revision, durable copy receipt and full draft metadata readback gate closure. Unknown ACK worker reopen and durable draft after process death remain unresolved. No tests run.

2026-12-01: saved-entry photo/audio import, bounded encrypted attachments, readback, photo preview and memory-only native playback source staged. Editor inline attachments, captions, recording, gallery, deletion, native playback/decoder tests and archive capacity scaling remain open. No runtime tests.

2026-12-01: eligible trashed page/journal logical permanent deletion and attachment removal staged; conflict-receipt and cross-journal historical dependencies refuse deletion. Explicit confirmation and readback. Full-vault erase, app lock/biometric and flash erasure not implemented. Tests authored, not run.

2026-12-02: native device-credential startup/manual UI gate and explicitly confirmed local-vault erase source staged. Key retirement limited to envelope aliases, not all historical/orphan keys; interrupted erase blocks new setup. No automatic background lock, biometric-bound key policy, crash-resume or physical erasure proof; native tests pending. No deletion executed.

2026-12-02: final acceptance audit recorded in APK03_FINAL_ACCEPTANCE_AUDIT.md; stale privacy copy, modal/worker guards, failure reporting and credential expiration corrected in source. No compile/test; open scope explicitly retained. Next visual source pass, then authorized consolidated QA.

2026-12-02: final visual source pass staged, contrast calculated, shared covers, toolbar, focus and large-text controls improved. Widget/physical validation and approved fonts/tablet split remain pending. No CI/APK.
