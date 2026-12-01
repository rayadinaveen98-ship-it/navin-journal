# APK03 encrypted metadata architecture — candidate contract
2026-12-01. Isolated snapshot validator, legacy conversion and authenticated V4 envelope source staged; no live database changes, UI or migration execution. Tests authored, unexecuted. Non-sensitive QA only.

## Proposed data model
Keep existing encrypted SQLite and version-2 database untouched until new version is reviewed. Preserve canonical title/body, original timestamps, revisions, attachments and conflict receipt ledger. New annotation records keyed by (entry ID, exact version) hold mood, tags, favorite and canonical formatting spans. Sparse missing annotation means plain text, no mood/tags/favorite. Rich spans use Unicode scalar offsets, ordered non-overlapping intervals with sorted allowed marks; editor must additionally enforce grapheme boundaries and define heading/quote paragraph behavior. No interpretation of historical Markdown-like strings. Annotation changes advance entry version; prior annotation is retained alongside previous revision in the same transaction. This deliberately includes favorite changes in revision history for simple CAS/restore semantics; review before DB migration. Tag matching is literal case-insensitive, not yet normalized multilingual search.

Journal presentation has one row for each journal (including trash), cover enum and unique order, and a single encrypted profile contains display name and optional writable default journal. Profile photo/custom cover images are not in this candidate; add separately bounded media contract before exposing. Deleting/archiving a default must clear it atomically. Device display preferences stay local. Date handling stays as existing milliseconds field; date-only timezone semantics remain open.

## Compatibility plan
Outer NJR-RECOVERY-4 staged in isolated codec, inner NJR-PRODUCT-SNAPSHOT-3 implemented in isolated validator. Domain-separated AES-GCM AAD required. V3 validator verifies all base records and ledger, then new validator verifies scope, version references, limits, types and unique order. Authenticated V2/V3 migration is pure in-memory deep-copy; legacy V2 origin stays explicitly unknown for missing historical provenance, even if new receipts accrue. V3 ledger retained exactly. No V2/V3 write downgrade once added fields exist. Old reader must reject new DB and archive, never silently strip metadata. Retain existing 6 MiB QA limit; scalable media/streaming design is separate required gate.

## Migration steps (not executed)
1. Validate existing encrypted schema and archive; run checks-only CI on baseline.
2. Isolated authenticated V4 codec and tamper/wrong-key/version-relabel test source staged (not executed).
3. Implement opt-in schema 3 migration under exclusive encrypted transaction with strict old/new schema checks, preserve all rows and rollback on fault; default annotations absent; deterministic journal order. Never open migrated vault in old client.
4. Add full transactional current/revision annotation CAS, conflict-copy preservation and metadata-aware journal mutations. Add full V4 snapshot/import and explicit no-downgrade guard; preserve provenance origin. All mutations and recovery need independently reopened exact comparisons.
5. Integrate editor, profile, cover, favorites and tag search only after complete storage/archive gate. Media/avatar and permanent deletion require separate contracts.
6. Run regression/fault injection/migration/restore tests and native hardware QA. No private-data approval.

## Decisions for founder review
Prefer minimal versioned spans over full block engine initially; true block document, embedded media, profile pictures, archive streaming and date-only semantics remain unresolved. Proposed schema/outer format are not active. No dependencies or paid services added. Explicit approval needed before active migration and choosing trade-offs.

V4 outer encoding uses compact canonical JSON, AES-256-GCM with version-4 domain separation, strict canonical base64 and bounded payload. Reject duplicate/unknown fields; legacy readers remain unchanged. V4 reader authenticates selected source format first and returns original format plus upgraded inner snapshot. No filesystem or consumer wiring, no claims of production security. Mutable byte buffers wiped best effort, managed strings and crypto copies cannot guarantee erasure.

## Prepared schema-3 fixture migration
Explicit offline fixture migration and independent read-only inspection source staged. Exact schema DDL comparison to in-memory reference, identity/key/integrity checks, bounded V3 validation, additive metadata tables, defaults, before/after base comparison, V4 validation, temporary write freeze and version update in one transaction. Schema-2 origin conservatively marked legacyV2Unknown; existing receipts retained. Tests authored for rollback, lost ACK, wrong key, exact reopen and stale writes. Normal clients reject schema 3; no actual migration or test run. Before activation, replace freeze with reviewed metadata transactions and full V4 restore/export; exclusive client ownership, real earlier DDL compatibility and native testing remain necessary. No downgrade or repair.
