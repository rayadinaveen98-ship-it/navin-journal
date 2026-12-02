# APK 03 — Consumer Experience V1
**Approved milestone:** founder approval in project conversation, 1 December 2026. **Status:** UX-00 source handoff complete; UX-01 design source staging in progress; UX-02 onboarding/setup/router source staged; native integration started; UX-03 partial source staged; UX-04 plain-text slice staged; UX-05 library/history source staged; UX-06 core discovery staged; UX-07 display preferences/profile statistics staged; UX-08 archive export, verification, fresh restore and conflict review staged; dedicated Android QA harness staged; all consumer features below are targets, not delivered. This is the sole active milestone on the consumer integration branch; historical roadmap remains evidence. No production/private-data clearance, release or main merge is approved.

## Outcome and scope
A first genuinely usable Android phone/tablet journal: first launch to unrestricted non-sensitive QA writing, real local persistence, reading, organization, discovery and independently verified recovery. No diagnostic controls, sample-only entry restriction, dummy account screens or fake success. Keep local-first, pure journaling. Freeze scope: no AI, social, subscriptions, advanced memory experiments, real-time sync or new platforms. Do not provision paid infrastructure. Optional real identity provider and any cost require separate approval; omit unavailable account routes, preserve full offline use. Authentication is distinct from vault encryption and recovery. Consumer name remains provisional.

## Source baseline and integration policy
- Main baseline: 2bb5029210a2610fafc24ccf1a3a5e4e1c1988de, unchanged.
- Candidate parent: PR #31 exact head 24e0881d9ccea8ce70cc609bfc433be494d7b6a5; 8 historical CI workflows passed Nov 17, not evidence for the new branch.
- Git comparisons show #25, #28, #29 and #30 are ancestors of #31. #27 diverges but codec and test blobs match exactly; restore its missing dedicated workflow. #26 diverges and contains two design RFCs; preserve their exact text and original approval caveats. Do not merge each PR independently or close them yet.
- Existing preview_app is diagnostic; keep entrypoints and test harnesses separate from a dedicated consumer entrypoint. Retain Flutter/Dart, encrypted SQLite, Android Keystore, storage worker and recovery components. Do not bypass safety restrictions in the diagnostic app or reuse its storage as a consumer vault. Review migration/format policy before enabling real data.
- Preserve A Still Pages + C Memory Atelier, B Midnight Archive, approved Folded Page and DESIGN_SYSTEM_V1 tokens. No new art direction without approval.

## Stages and acceptance
| Phase | Deliverables and exit criteria | State |
| --- | --- | --- |
| UX-00 | Reconcile ancestry, verify copied code/test blobs, preserve missing workflow/RFCs, record active roadmap, audit consumer seams and release gates. | Source handoff complete; runtime gates open |
| UX-01 | Shared theme, typography, icons, responsive components, launch mark, motion/reduced motion; real light/dark parity. | Theme, brand and navigation staged; fonts and QA open |
| UX-02 | Folded Page first-launch animation; welcome, local start, restore, skip/replay onboarding, persistent setup; actual signup/signin/reset only if separately approved and integrated. | First journal adapter staged; durable personalization and native QA pending |
| UX-03 | Consumer shell, Today, four destinations, avatar/profile, persistent setup and preferences; returning launch bypasses onboarding; no implicit vault overwrite. | Native adapter and Today/Journals staged; build and remaining UI pending |
| UX-04 | Earliest real vertical slice: blank free-text entry, optional title, durable save, close/reopen/edit, Telugu IME, error/retry, revisions, draft safety. Then supported rich formatting, tags, optional mood/date, photos/audio, focus and undo/redo; all persist and roundtrip. | Plain-text editor/read/edit staged; validation and advanced tools pending |
| UX-05 | Multiple independent journals, cover/name/reorder/default, archive/Trash, move/restore, Reader, revision history; all real storage. | Multiple journals, archive/Trash, details and history staged; move UI, covers/default and QA pending |
| UX-06 | Timeline/calendar/gallery, on-this-day, favorites, English/Telugu local search and filters; true empty states. | Timeline/calendar/anniversary/search staged; gallery/favorites and QA open |
| UX-07 | Editable local profile, actual stats, organized Settings, theme/typography/language/accessibility, optional reminder, replay tour/help/about; no false account actions. | Local display preferences, real statistics and tour replay staged; identity and remaining settings pending |
| UX-08 | App lock/protected previews; V3 backup/export/verify/restore with separate key, legacy V2 compatibility, conflict review, readable export, safe deletion; no silent overwrite. Independent security and migration review. | V3 export, isolated verification and fresh-install restore staged; conflict review staged; active replacement/lock and QA pending |
| UX-09 | Native phone/tablet portrait/landscape, split browsing, centered editor, keyboard/IME, TalkBack, 200% text, reduced motion and real visual review in both themes. | Pending |
| UX-10 | End-to-end first write/read/edit/search/restore; fault injection, Android lifecycle, privacy, accessibility, performance, migration and regressions on exact candidate. | Pending |
| UX-11 | One consolidated APK 03 QA artifact, checksum, test guide, founder phone/tablet feedback; fix defects before any stable/release approval. | Pending |

## Delivery gates
- Source-first staging; targeted tests for risky storage/security changes; consolidated CI after staged scope, no APK per minor change. Retry only failed jobs when safe. Historical checks are not fresh checks.
- No visible inert controls or fake sample data. Offline first write target <60 s, editor open <500 ms and settled autosave <1 s under normal conditions (targets, not measurements). All acknowledged data survives tested lifecycle; no promise that uncommitted typing survives arbitrary kill.
- Validate rich text/media schema, secure attachment staging, encrypted indexes/caches/temporary files, no content in telemetry; lossless archive roundtrip and clean reinstall; distinguish local save from backup. Retained recovery keys and conflict receipts must be handled safely.
- Phone/tablet physical acceptance and independent security review are open. QA build may accept user-entered non-sensitive test text after core safety checks; no real private diaries or consumer beta until clearance. Never describe diagnostic APK as finished consumer product.
- No signed production release, merge to main, provider purchase or irreversible data operation without separate decision.

## Change log
2026-12-01: Founder approved Consumer Experience V1 after reporting APK 02 cannot accept free writing and feels diagnostic. Established candidate branch from exact E5 parent; reconciled historical PR ancestry and copied missing RFCs and codec workflow without editing executable app code. Next: inspect consumer seams and explicit acceptance matrix; then shared design system and early first-write vertical slice.

2026-12-01: UX-00 architecture handoff completed at source-planning level. See [consumer architecture](APK03_CONSUMER_ARCHITECTURE.md). UX-01 reusable Flutter design package and test source staged; fonts/branding/navigation/visual QA pending. No application runtime or APK delivered, tests not executed.

2026-12-01: staged approved Folded Page light/dark artwork and motion, responsive navigation, welcome presentation and callback tests. See [UX01/02 handoff](APK03_UX01_UX02_HANDOFF.md). No tests executed or APK built; font assets and startup integration remain open.

2026-12-01: staged first-run controller, onboarding, setup, gate and controller tests. See [UX-02 handoff](APK03_UX02_FIRST_RUN.md). No native first-run service, persistent setup, tests or APK yet.

2026-12-01: UX-03 consumer entrypoint, separate native host, encrypted first-journal adapter and real catalog reads staged. See [UX-03 native shell](APK03_UX03_NATIVE_SHELL.md). No build or tests executed. Next: actual free-writing and reader slice.

2026-12-01: UX-04 plain-text writer, save/close guards, reader and real home entry actions staged; test source authored. See [writing slice](APK03_UX04_WRITING_SLICE.md). No execution/build, no private-data clearance.

2026-12-01: UX-05 consumer library/detail, journal CRUD, reversible Trash, journal picker and version history/restore staged with serialized worker checks. No native compilation or tests yet. Move worker command staged; UI, advanced writer features, settings, privacy and final validation remain open.

2026-12-01: UX-06 real Memories and Discover destinations, local query/filter functions and test source staged. See [discovery handoff](APK03_UX06_DISCOVERY.md). No tests or APK executed; media/favorites, large-library performance and final visual QA pending.

2026-12-01: UX-07 profile statistics, native display preferences with readback, theme/text-size/motion settings, Trash and tour/about routes staged. See [UX-07 settings](APK03_UX07_SETTINGS.md). Tests authored, not executed; native integration unverified. Identity and journal metadata persistence remain open.

2026-12-01: UX-08 backup screen, native SAF provider readback, V3 isolated recovery verification and legacy V2 authentication staged. See [UX-08 backup](APK03_UX08_BACKUP.md). No tests or APK executed; active restore/activation, key custody and other privacy controls remain open.

2026-12-01: staged explicit fresh-install archive restore, wrapped key reopen and atomic no-replace activation. See [fresh restore handoff](APK03_UX08_FRESH_RESTORE.md). Source only; interrupted recovery resume, native validation and remaining privacy controls open.

2026-12-01: consumer conflict review with durable receipt readback and explicit separate-page close staged. See [UX-08 gap register](APK03_CONSUMER_GAPS.md). No tests executed; unknown receipt remains blocked, session lifecycle and actual IME/device QA pending.

2026-12-01: dedicated Android consumer generation and opt-in QA workflow staged. See [Android QA infrastructure](APK03_ANDROID_QA_INFRASTRUCTURE.md). No request marker, CI execution or APK produced; build/analyze and release gates remain open.

2026-12-01: staged body undo/redo, literal text lists/quotes and version-checked memory date changes on saved entries. Tests authored, not executed. See [advanced writing contract](APK03_ADVANCED_WRITING_CONTRACT.md). No archive schema change or build.

2026-12-01: isolated proposed V4 metadata snapshot contract, strict validation and authenticated legacy conversion staged. See [metadata contract](APK03_METADATA_V4_CONTRACT.md). No migration, integration, tests or build executed.

2026-12-01: V4 authenticated archive codec source and compatibility/tamper test source staged. No live migration, consumer integration, CI or APK execution.

2026-12-01: schema-3 fixture migration source staged; normal consumer paths remain schema 2. No live migration, tests or APK executed.

2026-12-01: staged versioned annotation and personalization fixture storage operations and tests. No live activation, CI or APK.

2026-12-01: metadata-aware fixture lifecycle transactions and regression cases staged. No active schema migration, CI or APK.

2026-12-01: metadata fixture V4 archive export/import and independent readback publication source staged. No actual archive transfer, live migration, CI or APK.

2026-12-01: separate schema-3 QA storage isolate and UI-facing operations staged; no consumer activation, tests or APK.

2026-12-01: staged complete text+metadata autosave adapter. No Google cloud expansion, consumer migration, CI or APK.

2026-12-01: fresh-only schema-3 consumer activation boundary, device-envelope reopen and first-run personalization persistence source staged. Main consumer entrypoint still schema 2; no live migration, CI or APK.

2026-12-01: actual metadata editor UI and formatting controller staged with unit test source; no active shell switch, CI, APK or runtime verification.

2026-12-01: journal customization and reader source staged with catalog projection tests. No main switch, runtime tests or APK.

2026-12-01: real metadata discovery and memory browsing source staged with bounded query response and tests; no active main switch, CI or APK.

2026-12-01: encrypted profile/default journal and existing display preference integration source staged, tests authored. Main entrypoint unchanged; no CI or APK.

2026-12-01: connected metadata consumer first-run and Today/Library/Memories/Discover/Profile source via explicit QA define, workflow debug build target updated, two projection tests authored. No QA request marker, CI or APK run. Existing vault unchanged.

2026-12-01: pre-QA save safety and Unicode validation source corrections staged, three regression tests authored. No CI request or APK.

2026-12-01: V4 manual backup, verification, and fresh restore routes connected in metadata QA shell; source only, no runtime verification or APK.

2026-12-01: advanced editor known-conflict review and preserve-both route integrated; unknown-ACK reopen, durable draft recovery and runtime tests pending.

2026-12-01: saved-page photo/audio picker, encrypted attachment persistence and preview/playback source connected. Limits retained. No CI or APK; native runtime and remaining media/QA gates open.

2026-12-01: eligible permanent deletion from Trash and saved attachment removal staged, with explicit confirmation, dependency guards and readback. Full-vault erase and app lock remain open; no runtime QA or APK.

2026-12-02: optional device credential startup/manual gate and local-vault erase source staged. Explicit confirmation, idle worker/key retirement, blocked interrupted state. Not biometric-bound; native compile, power-loss/resume and physical device verification pending. No CI or APK.

2026-12-02: final functional gap audit and acceptance gate checklist staged. Critical and optional gaps separated without claiming completion. Privacy consistency fixes staged; no runtime tests or APK.

2026-12-02: visual/accessibility source pass staged. Next exact-head consolidated QA request, after explicit build approval. No feature expansion.
