# APK 03 — branding, navigation and welcome source handoff
Date: 2026-12-01. Source staged, tests authored but not executed.

- FoldedPage painter uses the approved SVG path geometry and exact light/dark brand colors. Motion opens the pages from the spine over 850 ms; reduced-motion mode resolves immediately to the finished mark. No timer blocks entry. First-run owner must determine when animation plays.
- JournalNavigation provides the four approved destinations, compact bottom bar and medium/expanded side navigation. Large text uses compact icon-only visual labels with semantic names and tooltips. Tablet write action only if supplied; phone write action belongs to each destination's actual screen. Hide navigation for writing. Parent owns all routing and state.
- WelcomeScreen provides actual callbacks for local start and optional restore/signup/signin. Missing services are omitted; no faux account or recovery. This screen is not a startup coordinator and never creates a vault.
- Design QA pending: final font assets/coverage and licenses, native launcher integration, polished covers, screen-reader and 200% navigation review. Tests are staged only. No package fetch, CI, APK or private-data approval.
- Next UX-02: onboarding screens with skip/replay, setup draft and explicit completion, injected vault inspection/creation service, route decisions (absent/present/locked/recovery/unsafe) and durable setup state. Do not persist personal names or journal contents in preferences. Auth remains separately gated.
