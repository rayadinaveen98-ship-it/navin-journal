# APK03 advanced writing source slice
2026-12-01. Source only, tests unexecuted.

Body editor uses Flutter UndoHistoryController, literal bullet/numbered/quote prefixes on complete selected lines, with composing and conflict freeze guards. No automatic interpretation of old text or schema change. Undo history is session-local (not revision history). Existing title/body autosave and archives carry exact Unicode text. Native IME, undo timing and toolbar layout require widget/device checks.

Saved-entry Reader exposes set/clear memory date. Serialized worker checks current version, journal scope and writable state, preserves text and writes historical revision. Discovery already uses event date when present. V2/V3 snapshots preserve eventAtMs; tests authored for date retention after reopen/edit and stale rejection. Initial date before first save and timezone/date-only policy remain open.

## Proposed contract for remaining rich text and metadata (not implemented)
- Preserve legacy plain body as readable fallback. Add explicitly versioned structured blocks and metadata, not magic Markdown prefixes or JSON hidden inside body. Define bounded blocks/spans, Unicode offset policy, allowed formatting and stable IDs. Unknown version fails closed.
- Store rich document, mood, tags, favorites and journal/profile metadata encrypted; transactional CAS and revision semantics. Define attachment ownership/deletion and historical metadata. No plaintext sidecars or preference identities.
- New authenticated archive schema must preserve added records; old V2/V3 migration retains original text and conflict receipts. Refuse legacy exports that would silently drop fields. Test exact roundtrip, wrong-key/tamper, interrupted migration, no-clobber publication and old-reader refusal.
- Media needs bounded picker/recording, permissions, encrypted temp storage, transactional commit, playback and larger archive policy.
- Founder architecture approval required for new schema/archive format. No new dependency or paid service in this slice.
