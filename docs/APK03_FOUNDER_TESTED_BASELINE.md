# APK 03 — founder-tested baseline

Recorded 2026-12-02. This is an accepted refinement baseline, not a production release or sensitive-data certification.

- Exact source: 1bda841de1e9e693b94c271fc9b2deabfa99eaab
- Existing branch: feature/navin-apk03-consumer-experience-v1 (leave unchanged)
- Main at baseline: 2bb5029210a2610fafc24ccf1a3a5e4e1c1988de (leave unchanged)
- GitHub Actions run: 46811118117, all 8 jobs passed.
- Test counts: autosave 52; journal core 75; journal editor 90; recovery archive 78; consumer widgets 57; total 352.
- Artifact: 15570024288, navin-apk03-consumer-QA-NON-SENSITIVE-ONLY, 74,553,051-byte ZIP.
- ZIP SHA-256: 646df183f075cb98fa6c10d1aeb024f2d2f9be70254f83ae549ab7ba10504ee6. This is the ZIP digest, NOT the APK digest. The artifact contains SHA256SUMS and SOURCE_COMMIT; independently verify the downloaded APK before claiming its hash.
- Artifact: https://github.com/rayadinaveen98-ship-it/navin-journal/actions/runs/46811118117/artifacts/15570024288
- Scheduled artifact expiration 2026-12-16 04:41:16 UTC. Source preserved by Git; permanent binary retention not established.

## Founder feedback
Reported much better than previous APK, with substantial room to improve. Onboarding, first-journal setup, home, Writing Studio, saving and management are good. Do not replace these working flows merely for novelty. Welcome is not visible on repeated launches; wants at least three seconds, smooth book opening and name reveal. Photo/audio attachment limit of 2 MB is insufficient; wants at least 50 MB. Real Google account registration/sign-in/linking, backup/restore/automatic sync/deletion required. Missing soul and recognizable identity is the principal creative issue. Refine existing capabilities before unrelated expansion.

Founder observations are not a formal certification of every route or privacy operation. Existing acceptance audit and gaps remain applicable. No promotion of main, no actual deletion, no production release.

## Branch policy
APK04 refinement starts from this precise tested SHA in feature/navin-apk04-living-journal. All subsequent source work belongs there. The APK03 workflow currently targets its own branch; a separately reviewed APK04 workflow trigger is needed only at the consolidated QA gate. No QA request or release in R01.
