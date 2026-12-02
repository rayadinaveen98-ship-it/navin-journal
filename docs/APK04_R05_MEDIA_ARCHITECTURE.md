# R05 — 50 MiB media architecture and staged acceptance

2026-12-02. Founder continuation approves R05 scope; design below is a proposed implementation contract, not activated storage. APK03 exact baseline remains untouched. No user records accessed.

## Existing bottlenecks (verified source)
- Native MainActivity: maxMedia 2 MiB; readDocument and audio MemoryAudio use ByteArray; full media crosses MethodChannel.
- MetadataMediaPort and MetadataStorageWorker transfer whole Uint8List; readMedia decodes whole base64 row.
- MetadataFixtureStore.attachMedia writes SQL blob, validates full V4 snapshot before/after every mutation. ProductSnapshotCodec: 2 MiB per attachment, 25 rows, 6 MiB encoded payload.
- Native backup SAF: 12 MiB archive max; V4 compact JSON base64 envelope is bounded to 12 MiB. Schema 3 exact whitelist and vault directory whitelist reject new structures. Existing archive auth and restoration must not be weakened.
- Raising constants alone would increase memory, still fail archive validation, and slow writing.

## Proposed design
Use versioned encrypted blob files in private no-backup vault storage, separate from SQL metadata. Stream input from native SAF (bounded channel pulls or native isolated stream, no plaintext temp files), authenticate 256 KiB chunks, verify and durably publish no-replace, then insert manifest under exact entry version and writable guard. Dedicated key derived from vault DEK using reviewed domain separation; not directly reuse DEK or recovery key. Each blob generation uses new random nonces and external IDs in AAD. Manifest includes identity, size, MIME, generation/ciphertext digest, version and state, validated independently; digest and generation bind immutable file to record, prevent old-generation replay. Read under vault lease; quarantine until whole object verified before import/restore commit. Authenticated streaming preview/playback design must prevent excess decoded pixels and plaintext temp files. No video, PDF, or other new formats unless separately approved.

## Crash-safe lifecycle
1. Reserve operation in authoritative catalog with stable ID; do not expose incomplete media.
2. Encrypted stage created exclusively in same private filesystem. Check declared length and actual stream, content type, disk space; fail closed on malformed input.
3. Flush, independently verify immutable blob; fsync file and parent; no-clobber publication. Record verified manifest + entry CAS atomically. Unknown ACK => reconcile from catalog, never delete published file blindly.
4. Delete by confirmed exact manifest/tombstone; retain data until commit. Reconcile orphan/staged items after exclusive lease and verify no live references. No silent deletion of files with unresolved publication.
5. Migration: explicit schema version, authenticated old media, staged new directory, independent equivalence readback, preserve old vault until success/explicit retirement, safe interrupted-operation resolution. Legacy V2/V3/V4 archives remain readable, no silent overwrite. Reject incompatible rollback rather than create a parallel empty vault.
6. New archive format: bounded encrypted metadata manifest plus per-blob authenticated streaming records, independent recovery-key wrapping, exact completeness and no-clobber restore. Must support large files and multiple attachments, not old 6/12 MiB ceiling. Sync later consumes immutable encrypted objects plus manifest changes.

## R05-A staged primitive
ChunkedMediaCodec (journal_core) implements isolated binary NJRMEDIA1 format with 50 MiB bound, 256 KiB chunk cap, exact input length, random per-encryption generation, AES-256-GCM with library nonce per chunk; full header + entry/attachment IDs + chunk index and length in AAD. Authenticated plaintext delivered chunk-wise; EOF required before whole object success. Verify sink discards plaintext. Best effort wipe only; runtime/key internals not guaranteed erased. No filesystem publication, key derivation, manifest, content MIME validation, SHA digest, media playback, archive or DB activation. Caller owns bounded callback, quarantine and transactional publication. Fresh generation alone does not prevent replay of an entire old valid blob: manifest must bind expected digest/generation. Five test cases authored for bounds, multi-chunk roundtrip, tamper/truncation/trailing/wrong identity/key, mixed generation and read/write failures. No tests run yet; actual 50 MiB full roundtrip and device memory performance not measured.

## Remaining gates
R05-B reviewed key derivation, authenticated manifest and filesystem transaction/reconciliation foundation; R05-C schema migration and worker integration (no active migration until verified); R05-D streaming native import/preview and honest UI limits; R05-E versioned streaming backup/restore integration and exact compatibility/large-file tests. Consolidated QA follows user approval. No 50 MiB UI activation before complete backup/restore and safe migration. Test exactly 50 MiB, 50 MiB+1 reject, multiple large files, interrupted import, corruption, low storage, process death, deletion, wrong keys, archive roundtrip, old archive restoration and two-device later. Attachment count and quotas derived from validated storage rather than arbitrary 25; final disk and cloud budgets need approval.

Existing 2 MiB UI remains true until integrated. No service cost introduced.
