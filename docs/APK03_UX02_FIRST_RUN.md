# UX-02 first-run source handoff
2026-12-01. Staged source, tests unexecuted. Not an installable app.

Welcome -> three-page tour (skip permitted) -> one concise setup form -> explicit creation -> independently inspected ready/locked state. Existing ready vault bypasses all onboarding. Locked, pending recovery and inconsistent states never route to creation. Unknown creation acknowledgement blocks until a new authoritative inspection. Duplicate submissions suppressed. Back during creation blocked. Tour replay is presentation-only and supplied an independent completion callback.

Setup collects optional local name, default journal name, cover and appearance in memory. No profile image or lock setting is exposed before its corresponding secure service exists. No account/restore actions unless the caller actually provides them. No plaintext preference storage implemented. The port contract requires durable encrypted profile/journal creation under exclusive absence check and verified reopening; current source contains no production implementation of that port. FirstRunGate is not wired to main.dart or a native consumer app yet. This is not evidence of durable setup or actual journal creation.

Next: UX-03 shell and real consumer storage/Keystore adapter for first launch, followed immediately by free-writing vertical slice. Keep all diagnostic guards. Final art/fonts, native launcher, actual onboarding illustrations, full UI test matrix, physical-device and privacy review remain pending.
