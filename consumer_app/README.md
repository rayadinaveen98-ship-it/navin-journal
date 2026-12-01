# Navin Journal consumer source — APK 03

Separate package for the approved Consumer Experience V1 milestone. It contains reusable design source, not an installable app yet. Consumer main.dart, native host source, first-run encrypted engine adapter and real Today/Journals catalog reads are staged. Android generated project/build recipe, native verification of writing, durable personalization, account and recovery services are not yet implemented. Native integration is untested. APK 01/02 remain diagnostic and must not be repurposed.

Current source: approved palette, Flutter light/dark themes, system serif/sans fallback, responsive breakpoints, accessible minimum-size actions, centered scrollable page, surface, contextual message and reduced-motion helper. The approved Folded Page assets are still in prototype/brand and need native consumer integration. Folded Page light/dark painting and reduced-motion animation are staged, as are shared navigation and welcome callbacks. Final fonts, native launcher, covers, actual screenshots and accessibility signoff remain open.

Validation queued: from consumer_app run flutter pub get, flutter analyze and flutter test. Widget test source is staged but not executed. No CI or APK triggered for this slice. Add a dedicated consumer build workflow only at the integrated validation stage.

See docs/APK03_CONSUMER_ARCHITECTURE.md and docs/APK03_CONSUMER_EXPERIENCE_V1.md.

UX-04: consumer plain-text editor and reader source connected to the existing worker. Non-sensitive QA only; tests authored, not executed.
