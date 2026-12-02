# R02 — Living Journal art direction and implementation contract

2026-12-02. Proposed detailed creative system for founder review. Based on verified APK03 source and founder feedback. No screenshots, fonts, runtime implementation or visual validation claimed. The approved palette, emblem, navigation, and successful flows are invariants.

## Identity
Promise: Your life, quietly unfolding.
Character: a personal bound volume, not a productivity dashboard. Understated editorial craftsmanship, intimacy and restraint. The product is the journal, not a mascot. The user supplies the story. No fabricated memories, fake handwriting, generic motivational feed, decorative particles, animated background behind text, forced rituals or invented statistics.

Signature device: a fine clay ribbon and curved page edge recur at meaningful transitions (launch, covers, memory date marker). Not every card gets a ribbon. Three surface roles: desk (canvas), page (paper), binding (cover). Decorative grain restricted to cover/desk accents; never behind long editable text. One focal point per screen.

## Tokens
Retain existing JournalPalette semantic colors unchanged:
Still Pages canvas F8F5EE, paper FFFCF7, subtle EFE8DE, ink 282923, secondary 56594F, action 475A43, clay A45E42, stroke DAD6CB.
Midnight Archive canvas 15191C, paper 1D2226, subtle 272D31, ink F1EDE4, secondary B9C0B9, action AEBF9B, clay D9A289, stroke 3B4142.
Retain strong interactive outline 85877B / 7C8886 and success/error colors. Cover colors sage 475A43, clay A45E42, linen EFE8DE, slate 46515C. Never communicate state only with color.
Spacing scale 4/8/12/16/20/24/32/40/48/64 dp. Standard phone inset 20, tablet 32; reading max width 720dp. Keep 600/840dp breakpoints. 48dp touch targets, no global text scaling cap. Decorative radius 8–12, interactive radius 12, paper container 12–16. Use a 1dp spine/edge and restrained elevation (one layered shadow, no blurred full-screen effects). No decorative raster assets over private content.

Typography proposal: Playfair Display for signature editorial headings, Source Serif 4 for reading/writing, Inter for controls, Noto Sans Telugu for Telugu fallback. All candidate assets require verified upstream license, redistribution notice, glyph tests and deterministic offline inclusion before bundling. Until then use current platform serif/sans fallback. Editorial hierarchy: launch wordmark 36–40sp, screen headline 30–32sp, section 20–22sp, controls 15sp, meta 12–13sp, body default 18sp adjustable 16/18/20/22, line height 1.65. Preserve Telugu shaping and grapheme-aware formatting. No letterspacing on Telugu body.

## Three signature moments
1. The Living Book: 3400ms normal fresh Flutter process launch, not repeated on returning from keyboard, picker, authentication, rotation or ordinary resume. Existing 850ms first-run FoldedPage animation remains baseline until R03. Planned timeline: 0–350ms closed book arrives; 350–1900ms asymmetric hinge opening and curved paper; 1900–2600ms settle and clay ribbon; 2300–3100ms wordmark fade/translate; 3100–3400ms quiet hold/handoff. Paint with CustomPainter, AnimationController, curved paths, deterministic geometry and bounded shadows; final approved Folded Page silhouette preserved. No forced network or sound. Static reduced-motion presentation with no 3.4s delay. Mount launch before private root content; vault/credential readiness remains authoritative, no fake ready state. Start readiness work in parallel only if privacy permits. No repeated onboarding. Cancellation/disposal and activity lifecycle tests mandatory.
2. The Writing Desk: real date and greeting as editorial masthead, one primary write action on a tactile page, existing default-journal context visible, real recent entries as chronological excerpts. No fake entries. Writer: stable title/body focus and keyboard, margin rhythm, uncluttered formatting tools, visible honest save state, no decoration during editing. Acknowledged save may animate a tiny ribbon/ink mark once, never before commit or on repeated rebuild. Focus mode remains functional.
3. The Memory Archive: use real entry date as a page marker, grouped chronological entries, restrained bookmark accents for favorites. Discover remains a search index, not a duplicate feed. Images only when actually saved; no synthetic memories or unrelated decorative photos. Preserve filtering, pagination and existing reader routes.

## Screen contract
| Route | Visual revision | Preserve |
|---|---|---|
| Launch | Full-screen cloth-bound book to emblem, wordmark reveal | lock/recovery gate, one-time onboarding |
| Welcome | Spacious half-title page, quiet emblem and account/local choices when implemented | local start/restore; no fake Google action |
| Onboarding | Three editorial illustrations using deterministic vector art | skip/back, setup |
| First setup | Four actual cloth cover miniatures with embossed title/spine/ribbon | name, cover, validation and durable creation |
| Today | Date masthead, warm writing page, recent entries as editorial index | real greeting, write/default, navigation |
| Journals | Cover-led shelf rows, consistent miniature materials | create/rename/move/archive/order/default/trash |
| Writing Studio | Paper, readable type, clear tools and save feedback | existing IME, autosave, undo/redo, conflict, focus |
| Reader/history | Bound-page margins, date chapter header, restrained annotations | exact stored body/marks, edit/version history/media |
| Memories | Chronological album layout | calendar, anniversary, filter/favorites and reader |
| Discover | Archival index, clear results/filters | English/Telugu search, pagination |
| Profile | Author-like heading and real counts | name/default and settings |
| Settings/recovery/privacy | Quiet utility surfaces and explicit statuses, no decorative friction | all real controls, destructive confirmations and error state |

## Motion and engineering
Use shared material, typography and motion helpers rather than per-screen style drift. Micro-feedback 120–180ms; route transitions 180–240ms where safe; ordinary state fades 180ms; no unbounded loops, no unnecessary hero transitions carrying private text through lock boundaries. Use ThemeExtension or shared constants; no dependency on network images. Prefer CustomPainter for book/cover art, isolate repaint and avoid allocating paths on each unrelated rebuild. Static on reduced motion. Preserve current worker serialization and unmount-on-switch behavior. Do not create a hidden second query owner using transition effects.

## Acceptance and handoff
Founder approves this design contract before major changes. R03 implements launch only. R04 staged in four screen groups (welcome/setup, Today/library, writer/reader, memories/discover/profile/settings) with shared primitives. For each, compare original workflow, no changed save semantics, capture actual light/dark phone and tablet screenshots during device QA. Test 320dp/2x text, 600dp and 840dp, landscape, IME, screen reader, offline, reduced motion, canceled picker, locked startup, restoration error and return from background. Check launch >=3s normal first-frame-to-handoff target, no replay on resume, responsiveness and no private data before auth. Performance targets, not measurements: 60fps where supported, no avoidable per-frame decoding, first write path remains fast. User's judgment of warmth and distinctiveness is a release gate. No visual or accessibility certification without actual tests.

## R03 source record
Implemented separate LivingBookLaunchGate in metadata consumer host (3400ms from animation start after display preference read). Cloth cover projected around spine, flexible curved paper turn, deterministic line texture and ribbon, crossfade into exact FoldedPage emblem, delayed wordmark and tagline. No sound/network/dependency. No private destination mounted during launch; existing privacy and FirstRunGate follow. Ordinary resume does not recreate root; native Android splash and warm resume behavior not modified. No claim of 60fps or final visual approval. Four widget cases authored for timing, reduced motion/preference readiness, rebuild and small landscape. Tests deferred to consolidated QA.

R04-A source record: first-run welcome uses bound-paper half-title surface, tour uses three distinct offline vector illustrations, setup uses editorial header and actual live title in the four shared cloth-binding cover miniatures. Original routes, callbacks, validation, cover enums and persisted request preserved. No new fonts or image assets; actual rendering and accessibility pending. Shared cover painter also applies to existing library thumbnails. Two regression tests authored, not executed.

R04-B source record: WritingDeskPage and JournalIndexRow reusable components; Today date masthead and real default-journal context, one write CTA, actual daily count and recent titles/dates; collection volume heading and cover-led rows with small-width stack, detail bound-paper header and date-led rows. No fabricated entry excerpt or extra database reads. Existing menu operations preserved. Two tests authored; actual device review pending.

R04-C source record: PageImprint and PageSaveSeal shared primitives. Save confirmation icon only when SavePhase.saved, no unsaved changes, databaseVersion>0, not composing or blocked; original accessible status text retained. Writer margins, bounded toolbar and marginal notes; reader and version history editorial typography and date marker, conflict panels share bound paper. No grain behind editable content; platform fonts unchanged. No modification of saving, formatting, history, or attachment limits. Two regression tests authored; no device rendering or test result.

R04-D source record: Memories/Discover date-led archive and filter page; profile author identity/real counts; settings editorial reading preview and section headings. Shared JournalIndexRow handles optional grouped date and projected metadata. No extra worker queries or cloud actions. Existing backup/privacy paths unchanged and require integrated visual audit. Tests deferred; no visual certification.
