# APK 04 — The Living Journal Edition

Status: R01 approved direction and baseline recorded. R02 detailed creative system proposed for founder review; R03–R10 pending. No implementation or testing implied by this brief.

## Product promise
Your life, quietly unfolding. A personal journal that feels owned, not administered. Improve the existing experience, with a consistent editorial and tactile design. Preserve successful writing, saving, journal management and onboarding behavior. No unrelated AI companion, gamification, social or monetization expansion.

## Design guardrails (R02 approval package)
Preserve approved Still Pages and Midnight Archive palettes and Folded Page emblem geometry. Strengthen physical book craftsmanship through restrained cloth/paper texture, spine and ribbon, page margins and editorial dates. Use a consistent design system across all routes, not decorative effects isolated to a home screen. Keep accessible contrast, 48dp controls, scalable text, reduced motion and English/Telugu support. Bundle font assets only after confirming license, coverage and offline behavior. Do not use textures behind editable text that reduce readability. No UI mockup counts as implementation or physical verification.

Three signature moments to specify during R02: an opening book, a quiet writing desk, and memories presented as pages of a personal archive. Screen-level specifications and motion acceptance targets must precede changes. Use the existing flows as functional invariants.

## Requirements and acceptance
| Stage | Deliverable | Acceptance |
|---|---|---|
| R01 | Preserve APK03 and founder feedback | Exact tested SHA, artifact metadata, separate development branch, no main changes |
| R02 | Cohesive art direction and component/motion contract | Founder review; consistent typography/materials/spacing/color, distinctive signature moments; no screen behavior regression |
| R03 | Signature launch | 3.4 s normal fresh launch, smooth opening plus brand reveal; not replay on picker/auth/keyboard return; respect reduced motion; lock gate remains authoritative; no exposure of private content |
| R04 | Refine existing screens | Welcome, onboarding, setup, Today, library, writer/reader, Memories, Discover, profile and settings share the design; working navigation/edit/save flows stay intact; phone/tablet screenshots and accessibility review at QA |
| R05 | Scalable media | At least 50 MiB per attachment (52,428,800 bytes), original supported photo/audio import, bounded streaming, encrypted blob lifecycle, disk-space and failure handling, safe legacy migration, complete authenticated backup/restore; no cap-only change |
| R06 | Real Google authentication | Google identity with explicit authorization for cloud storage, existing local journal linking without reset, sign-in/out and account isolation; no password collection or fake account screen; owner config required |
| R07 | Cloud data lifecycle | Encrypted automatic sync, periodic backup, manual backup, verified restore, separate local/cloud/account deletion, conflict copies, offline queue, retry and quota behavior, two-device and wrong-account tests |
| R08 | Reliability | Durable draft recovery, interrupted-operation reconciliation, migration, unknown ACK recovery and privacy lock lifecycle; no silent data loss |
| R09 | Integrated quality review | Verify exact candidate performance, accessibility, security, migration/rollback and device behavior; record residual blockers |
| R10 | Consolidated QA and APK04 | Exact-head analysis/tests/native debug build, artifact digest, physical-device founder review; stable promotion requires explicit approval |

## Technical decisions still to review
Existing V4 snapshot limits 6 MiB encoded payload, 2 MiB/media, 25 attachments. Full snapshot validation per mutation is incompatible with large media. Propose per-blob authenticated encryption with versioned manifest, streamed IO, commit/rollback protocol, orphan cleanup and archive format version; retain V2/V3/V4 restore compatibility. Do not increase limits until migration and recovery are designed.

Proposed Google architecture: device-local encrypted storage remains authoritative while offline; Google identity is distinct from Drive authorization and recovery key custody. User-owned Drive storage is the preferred candidate, not a finalized provider implementation. Assess API terms, quotas, cost, credentials, app verification and background scheduling before external setup; obtain approval before paid service or major architecture decisions. Google sign-in alone must not unlock encrypted cloud data on an arbitrary device. No credentials or secrets in the public repository.

## Work rules
Source stage first; one consolidated QA run once founder approves build, with targeted failure investigation. No claims of test success, actual screenshots or release without evidence. New feature branch only. Existing APK03 acceptance blockers remain open, including safe upgrade, private-data clearance and physical testing. Scope changes require approval. Keep exact source and decisions auditable.

R02: see [Living Journal creative system](APK04_R02_CREATIVE_SYSTEM.md). Detailed design and implementation contract staged for review, no application code changes.

R03 (2026-12-02): founder continuation after R02 review; dedicated 3400ms Flutter root launch gate, projected cloth cover and curved turning page, approved emblem crossfade and delayed wordmark reveal connected in metadata consumer host. Privacy preferences may read concurrently but destination is not built until launch completes; FirstRunGate still controls access and setup; old one-time welcome mark animation disabled only on metadata path. Reduced motion skips delay, root state prevents replay on ordinary resume/theme/child navigation. Four widget cases authored, not run; physical motion/launch timing and cold/warm Android lifecycle verification pending. R04 next. No APK03/main changes, no CI.

R04-A (2026-12-02): first-run editorial refinement staged. Shared EditorialHeading, BoundPaper and deterministic tour vector art; half-title welcome, three distinct illustrations, reusable tactile cloth cover painter and live name preview. Existing local start/restore, tour skip/back, setup validation and request unchanged. Two widget cases authored, not run. Next R04-B Today and Journals; no QA trigger.

R04-B (2026-12-02): Today editorial date/greeting, one WritingDeskPage and real recent page index staged. Library uses shared tactile covers, actual volume counts, cover/title tap area, live name preview on cover change and responsive shelf rows; detail uses bound-paper volume header and shared JournalIndexRow. Original data, ordering, filters, callbacks, CAS, worker ownership and destructive controls retained. Two widget tests authored, not run. R04-C next; no QA trigger.

R04-C (2026-12-02): writer and reader editorial presentation staged. Shared date/page imprint and authoritative save seal, quieter wrapped toolbar, margins, notes section, reader date/heading and version history paper surfaces; conflict review uses same editorial heading and paper. Existing editing controllers, IME, autosave, version CAS, conflict actions, attachments and history logic unchanged. No new media limit or save animation claim. Two widget tests authored, not run. R04-D next; no QA trigger.

R04-D (2026-12-02): Memories and Discover editorial mastheads, grouped date marks, shared page index with actual tags/mood/favorites, search filter paper surface and wrap-safe pagination; profile author plate and real counts; settings section hierarchy and reading preview. Existing query/filters/debounce/read routes, preferences readback, profile CAS and recovery routes preserved; no simulated cloud or memory media. About identifies 0.4.0 QA candidate (not a built package). Two widget cases authored, not run. R04 primary screen source staging complete; R05 media architecture next. Font licensing/physical rendering/QA and backup/privacy visual final audit pending.

R05-A (2026-12-02): verified attachment bottlenecks and staged isolated 50 MiB chunked AES-GCM codec + five authored test cases, not executed. See [media architecture](APK04_R05_MEDIA_ARCHITECTURE.md). Current app media limits and V4 archive unchanged. Next R05-B key/manifest and durable publication; no CI or user data migration.

R05-B (2026-12-02): isolated HKDF key separation, HMAC-authenticated file manifest with ciphertext digest, streamed encrypted stage/readback, native no-replace durable publication, read-only orphan inventory. Five test cases authored including exact 50 MiB filesystem fixture; none run. No active schema, DB CAS, media UI or archive changes; 2 MiB cap retained. Next R05-C. No CI or live migration.

R05-C1 (2026-12-02): schema4 disposable migration and manifest catalog CAS staged; independently verifies original media plaintext digest, retains legacy rows on precommit failure, blocks old readers, preserves uncertain encrypted files. Four tests authored, not run. R05-C2 must integrate schema4 metadata transactions/worker, deletion/reconciliation and backup guard before activation. No live migration/QA; app still 2 MiB.

R05-C2 (2026-12-02): schema4 fixture worker, text CAS, manifest projection, transactional retirement/no-reuse tombstones and legacy API guards staged. Three tests authored, not run. Physical cleanup, active migration/host wiring, streaming import/playback and V5 recovery pending. Next R05-D. App still 2 MiB; no CI or live migration.

R05-D1 (2026-12-02): Android SAF bounded session bridge and Dart stream port staged; four mock tests authored, not run. Known-size-only, 50 MiB cap/256 KiB pull, image bounds preflight, exact EOF and close. No active UI or worker connection, no playback update; next D2. Existing 2 MiB path unchanged. No CI.

R05-D2a (2026-12-02): fixture worker bounded stream import/read handshake, live CAS import and authenticated sequential read, Flutter adapter staged; two tests authored, not run. D2b image preview and seekable audio playback pending; existing 2 MiB UI remains. No CI or activation.

R05-D2b-1 (2026-12-02): verified seekable media reader, pinned encrypted record digests, single worker session and range RPC staged; two tests authored, not run. Next D2b-2 Android decoder and player adapter. No active app change/CI.

R05-D2b-2 (2026-12-02): isolated Android range decoder/player and Flutter fixture adapter staged; downsampled image preview, seekable foreground audio, lifecycle close, no plaintext file. Actual native compilation/device tests pending; no active UI or 50 MiB activation. Next R05-E streaming backup/restore. No CI.

R05-E1 (2026-12-02): isolated V5 encrypted streaming archive codec staged; authenticated metadata, per-file streaming media, footer/EOF completeness, retained retired identities and bounded catalog. Three tests authored, not run. Next E2 real catalog export/restore staging and large-file tests, then SAF/host integration. V2/V3/V4 unchanged; active app still 2 MiB. No CI.

R05-E2 (2026-12-02): real catalog V5 export, bounded writes, destination-key encrypted candidate restore, retired identity preservation, independent reopen and explicit legacy restore/migrate path staged; three regression cases authored, not run. Next E3 worker/SAF readback, candidate durability/reservations and host integration. Active app still 2 MiB; no CI.

R05-E3a (2026-12-02): verified encrypted private spool export, fixture worker export RPC, additive Android SAF bounded file copy and provider digest readback, Dart transport and four mock cases staged. No compilation/tests. E3b candidate/restore activation remains; existing 2 MiB application and V4 backup unchanged.

R05-E3b-1 (2026-12-02): independent exact-byte V5 restore comparison and reserved non-active candidate publication staged, one fault-injection test authored, not run. Off-isolate orchestration and host envelope/activation still pending. Existing 2 MiB app unchanged.

R05-E3b-2 (2026-12-02): off-isolate V5 preflight, receipt-bound restore, reserved publication and separate verification worker staged; one integration test authored, not executed. Host wrapped-envelope ownership, legacy dispatch, active activation and large-media UI wiring remain next. APK03/main unchanged; no CI.

R05-E3b-3 (2026-12-02): host lifetime lease, pre-authentication, durable recovery reservation and wrapped-key envelope, independent device-key reopen/compare and interrupted V5 recovery startup guard staged. One regression test authored, not run. Active publication, UI wiring and migration remain pending. Existing APK03/main unchanged.

R05 active QA wiring (2026-12-02): opt-in fresh schema4 bootstrap/reopen, existing schema3 preserved, attachment import/preview/play/seek UI, V5 backup export/verify selected for schema4. Two host tests authored, not run. Fresh V5 activation, legacy dispatch, in-place migration/reconciliation and QA remain pending. No CI or release.

R05 fresh QA recovery integration (2026-12-02): V5 fresh restore activation, independent active-key comparison, worker reopen, legacy picker dispatch and backup verification wired; no overwrite, reservation last. One additional test authored, not run. R05 fresh QA scope source-staged; existing schema3 stays on original path, in-place migration/recovery reconciliation and physical cleanup remain R08 blockers; integrated compilation/device tests R09/R10. Next R06 authentication foundation. No live migration/CI.

R06-A (2026-12-02): proposed no-billing Firebase Authentication adapter via Android Credential Manager, explicit owner-configured QA build and default disabled stub, independent session-only Dart controller; four tests authored, not run. No external project, credentials, account link, UI activation, cloud access or billing. Next R06-B durable vault binding and welcome/profile flow; provider approval and configuration required before real device auth.

R06-B (2026-12-02): Firebase identity provider approved, no billing. Optional account UI and encrypted device-local explicit account binding source-staged; three tests authored, not run. No auto-link, no automatic replacement, no cloud scopes; R06-C owner project/certificate configuration pending. Existing journal access remains local-first.

R06-C (2026-12-02): owner Firebase setup complete as reported, mobile config matches package/OAuth certificate; APK04 secret-backed persistent QA signing and identity preflight source-staged. Actual secrets access and configured build/device authentication pending consolidated QA. No CI triggered. R07 next: separate Drive authorization, encrypted sync and lifecycle architecture; no paid service.

R07-A (2026-12-02): verified Drive API backup use requires prior express written Google consent; original Drive backend proposal blocked, no scopes/API enabled. Firebase Storage requires Blaze; Firebase Auth remains Spark. Proposed dedicated limited Supabase Free QA backend or local-only defer, provider-neutral protocol and lifecycle documented in APK04_R07_CLOUD_ARCHITECTURE.md. Founder provider/budget decision pending; no cloud integration, service creation or tests. Next R07-B only within approved scope.

R07-B1 (2026-12-02): founder approved Firebase Auth + dedicated limited Supabase Free direction; provider-neutral encrypted object codec, bounded part and encrypted manifest protocol source-staged; five tests authored, not run. R07-B2 durable encrypted outbox/operation protocol next. No provider project created or cloud traffic. No billing.

R07-B2 (2026-12-02): authenticated immutable cloud operation and encrypted append-only offline outbox source-staged, six regression tests authored, not run. Exact receipt and epoch/base reconciliation guards, bounded retries and preserved conflicts; actual remote CAS, atomic local capture, scheduling and backend integration pending. No cloud traffic/CI. Next R07-C backend design and Firebase identity handoff.

R07-C1 (2026-12-02): source draft of Supabase QA schema/RLS, service-only reservation and atomic CAS, fixture SQL and manual Firebase role claim plan staged. No live database/Storage operations or migration, SQL tests not run. Next R07-C2 trusted gateway, complete quota and identity handoff. No billing.

R07-C2a (2026-12-02): gateway validation core and mock checks staged, SQL atomic lookup and combined logical quota draft. Actual hosted adapter, verified Firebase revocation, per-part receipt SQL, persistent rate limits, isolated DB/transport validation next C2b. No service created or CI triggered.

R07-C2b (2026-12-02): provider adapter source and SQL persistent per-part receipts, finalize and rate limits staged; two mock tests and transactional SQL fixture authored, not run. No live auth, HTTP host, database or Storage deployed. Remaining provider readiness and download boundary before R07-D; no billing.

R07-C3 (2026-12-02): HTTP/download/feed contract and deployment gate staged, SQL direct client reads revoked to route through request budget; one HTTP mock test authored, not run. R07-C draft source scope staged, live backend blocked on runtime/identity/isolated database and transport verification. Next R07-D provider-neutral sync/merge engine; no service creation or CI.

R07-D1 (2026-12-02): isolated outbound dispatcher over durable encrypted outbox staged. One explicit step, exact lookup after commit/unknown ACK, verified object-ref gate, no retry on wrong epoch/lower revision/transport error, bounded retry on authoritative unchanged base, durable conflict preservation. Five regression tests authored, not run. No live transport, account wiring, atomic local capture, inbound feed/merge, conflict-copy UX, scheduler or deployment. Next R07-D2 inbound ordered feed and atomic apply/cursor contract. No CI or APK03/main changes.

R07-D2 (2026-12-02): provider-neutral one-item inbound feed coordinator and atomic compare/apply/checkpoint port staged. Enforce ordered sequence, namespace/epoch, remembered head, operation AEAD before apply, exact independent durable receipt readback; dirty target blocks cursor, exact own echo must not rewrite, uncertain ACK reconciles without immediate second write. Six tests authored with in-memory port, not run. Store implementation, durable conflict preservation/resolution, typed mutation schema, full replay-ID index, authenticated object staging, atomic local capture and live transport remain pending. Server sequence/head not AEAD-bound; no complete rollback protection. Next R07-D3 durable transactional inbox and typed apply/merge foundation. No app activation, CI, APK03/main changes, cloud resources or billing.

R07-D3a (2026-12-02): isolated encrypted SQLite3MultipleCiphers inbox fixture staged, fresh-only independent DB with strict schema/namespace, text-only typed payload, atomic target update + replay ledger + checkpoint, exact encrypted blocked operation retained with local draft untouched. Independent reopen checks and six regression tests authored (wrong key, rollback, lost ACK, conflict, replay, unsupported payload); not run. No actual journal writes, schema migration, media, own echo, conflict resolution, live account or transport. Separate fixture DB cannot provide atomicity with the real journal; D3b must integrate typed real metadata and capture/receipt transactions in the same authoritative vault, preserving existing migration/backup gates. No CI, billing or APK03/main changes.

R07-D3b1 (2026-12-02): actual encrypted journal schema-4 disposable fixture preparation to schema 5 staged: same-database frozen cloud identity, checkpoint, opaque target/local entry version mapping, receipt and blocked-operation tables. Explicit zero-remote-revision fixture bootstrap only; rejects local IDs as routing IDs; transaction verifies complete metadata and live/retired media before and after, exact schema and independent reopen. Old app/backup readers reject schema 5. Four regression tests authored, not run. No live migration, cloud activation or journal mutation. D3b2 next: typed inbound rich-entry transaction with replay ledger/checkpoint, then atomic local capture and conflict resolution. Schema-5 backup/restore, durable drafts, account/remote bootstrap, media and host activation still blocked. No CI, APK03/main changes or billing.

R07-D3b2 (2026-12-02): isolated schema-5 rich-entry inbound fixture staged. Exact mapped local/remote version and encrypted base-content digest required; title/body/date/mood/tags/favorite/spans applied with prior revision, receipt, mapping and cursor in one transaction. Full V4 metadata validation and unchanged verified media inventory before commit, exact last receipt reopen, historical operation ID replay rejection. Unsupported shape/base/target/media changes retained as blocked ciphertext; invalid full metadata rolls back and remains unacknowledged. Six tests authored, not run. Frozen fixture only, no concurrent local writer/draft/outbox or real remote bootstrap, no echo, create/move/delete/media sync or conflict resolution. Next D3b3 atomic local capture and exact own-echo contract; backup compatibility, identity/host activation and live backend still pending. No CI, APK03/main changes or billing.
