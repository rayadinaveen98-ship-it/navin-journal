# APK 03 consumer acceptance audit — 2026-12-02

Decision: stop expanding scope. The next candidate is a fictional-data QA APK, not a stable or production release. All feature source status below is uncompiled/unverified until exact-head checks run. No user data migration or destructive test against a real vault.

## P0: must pass before a test APK is handed off
- Clean Android build; Dart analysis; all engine and widget tests from the explicit QA workflow. Preserve exact source SHA, APK checksum and failed job evidence.
- Fresh install: welcome once, skippable tour, name/cover setup, durable encrypted first journal, Today. Returning start must bypass first-run setup; no loop or reset. Existing schema-2 install must fail closed, not overwrite.
- Write from Today and Journals: optional title, English/Telugu typing, keyboard composition, selection, formatting, undo/redo, manual save, background flush, safe close, reopen exact content and metadata. Save indicators must distinguish pending/conflict/error from committed. Test empty entry and capacity refusal.
- Journal create/rename/order/default/archive/trash/restore and entry move/history; no stale version overwrite. Unknown acknowledgements do not auto-retry. Known conflict keep-both verified by receipt and exact payload.
- Actual V4 export/authentication, incorrect key/tamper refusal, restore to fresh independent installation, compare rich data and attachments; existing vault rejected. Interrupted restore/erase must remain blocked, no automatic reset.
- Startup lock optional, wrong/cancelled device confirmation remains locked; manual lock closes idle worker; erase requires deliberate confirmation plus Android credential. Erase only disposable fixture records, verify restart and backup unaffected. Native screen capture protection checked.
- No crashes, empty unresponsive routes, fake success or irreversible loss of acknowledged content in the tested cases.

## P1: user experience and device acceptance
- Phone portrait, tablet portrait/landscape, light/dark/system, large text, TalkBack focus/labels, reduced motion, keyboard inset and back navigation. Capture actual device screenshots, not generated mockups.
- Today/Journals/Memories/Discover/Profile/Settings use real records; calendar, search in English/Telugu, favorite and tag/mood filters, date selection and empty/error states.
- Verify photo/audio import, rejection of oversized/unsupported files, preview/play/stop, attachment deletion, archive round-trip. Test media only on disposable fixtures.
- Measure time to first entry, editor open, settled autosave and responsiveness; original targets are goals, not measured results.

## Open scope / release blockers (founder decision required before deferral)
- Durable unacknowledged draft recovery across process death, poisoned worker reopening, interrupted restore/erase resume, existing vault migration, archive scalability and performance. These are data integrity blockers for private-data/public release.
- Automatic background lock, biometric-bound key policy, native security review, orphan key retirement and complete deletion of receipt-linked records. Logical deletion is not physical erasure.
- Inline media, captions, voice recording, photo gallery, profile photo, reminder/language/font/spacing preferences, readable export, approved licensed typefaces and finished tablet split reading/writing layouts. Do not claim these are delivered.
- Optional Google authentication/cloud sync remains deferred by prior decision; no account UI pretending to work.
- Current limits: 2 MiB per attachment, 25 attachments, 6 MiB encoded snapshot; no large-library certification.
- No promotion until exact-candidate tests and founder device review pass. Public/private-data clearance separate.

## Source review completed in this pass
- Re-read integrated privacy, recovery, storage, navigation and settings contracts.
- Ten selected Dart source files passed a simple balanced-delimiter scan (not a language parser/compiler).
- Corrected stale lock/erase settings copy; serialized root privacy dialog, made failure visible, fail-closed preference readback, two-minute single-use native erase authorization, mutual exclusion between credential and document picker, journal action busy guards.
- No Flutter/Dart compile, test run, native build or APK here. Full build is the next useful evidence; avoid speculative repeated feature cycles.

## Execution order
1. Review outstanding scope explicitly; QA-only candidate can expose implemented portions with clear limits, not public release.
2. After visual source pass and founder build authorization, write a unique qa-request.json in debug_apk mode on the development branch once.
3. Check authorize/analysis/engine-regression/widget jobs. Fix exact failures; rerun failed jobs for transient errors on same SHA; changed source requires fresh exact-head gates. Build only after prerequisites pass.
4. Provide APK checksum/source commit and phone/tablet test sequence. No main merge until founder feedback and release gates.

## Visual source pass — 2026-12-02
Kept approved palette and platform font fallback. Calculated ink/paper contrast 14.33 light, 13.73 dark; secondary/canvas 6.57 light, 9.52 dark; stronger control outline/paper 3.57 light and 4.37 dark. Decorative strokes unchanged. Added shared selectable cover miniatures with explicit selected semantics, large text labels, input focus outline, wrapped writing toolbar with explicit tool names, scrollable editor status/error controls, 48 dp icon targets and narrow navigation handling. Two test cases authored, not run. No screenshots or device validation. Licensed typefaces and tablet split layout remain pending. Source stage ends here; request exact-head consolidated QA only on explicit founder build approval.

## QA run 1 triage — 2026-12-02
Run 46810689594 / c49fd9e: authorization, autosave and journal_editor passed; consumer widget ran 55 passing tests then failed loading cover test; consumer-analysis reported two syntax defects, redundant null assertions and SDK infos; core and archive analyzers stopped before tests on unused imports / unawaited return. APK skipped. Corrected exact logged defects. Consumer analyze keeps all warnings/errors fatal, prints informational deprecations without failing (Flutter 3.50.1 Material API migration separate). Engine analysis remains strict. Source changes require new exact-head gates; do not rerun stale SHA. No feature changes or private data.
