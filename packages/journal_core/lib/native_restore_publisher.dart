/// Fictional-only Android/Linux atomic restore publication and fsync layer.
///
/// The encrypted journal must be independently verified before calling this.
/// Linux renameat2(RENAME_NOREPLACE) ensures concurrent destination creation
/// is never overwritten; no ordinary-rename fallback is allowed.
///
/// This is not a production power-loss or multi-device security guarantee.
library;

import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

typedef _RenameNative = Int32 Function(
  Int32, Pointer<Utf8>, Int32, Pointer<Utf8>, Uint32);
typedef _RenameDart = int Function(
  int, Pointer<Utf8>, int, Pointer<Utf8>, int);
typedef _OpenNative = Int32 Function(Pointer<Utf8>, Int32);
typedef _OpenDart = int Function(Pointer<Utf8>, int);
typedef _FsyncNative = Int32 Function(Int32);
typedef _FsyncDart = int Function(int);
typedef _CloseNative = Int32 Function(Int32);
typedef _CloseDart = int Function(int);

class NativeRestorePublicationUnavailable implements Exception {
  const NativeRestorePublicationUnavailable();
  @override
  String toString() => 'NativeRestorePublicationUnavailable';
}

class NativeRestorePublisher {
  static const stagePrefix = '.navin-journal-restore-';
  static const markerName = '.navin-restore-ready-v1';
  static const markerContents = 'NJR-RESTORE-PUBLISHED-V1\n';
  static const _atFdcwd = -100;
  static const _renameNoreplace = 1;
  static const _readOnly = 0;
  static const _directoryFlag = 0x10000;
  static const _noFollow = 0x20000;
  static const _closeOnExec = 0x80000;

  final _RenameDart _rename;
  final _OpenDart _open;
  final _FsyncDart _fsync;
  final _CloseDart _close;

  NativeRestorePublisher() : this._fromLibrary(_loadLibc());

  NativeRestorePublisher._fromLibrary(DynamicLibrary lib)
      : _rename = lib.lookupFunction<_RenameNative, _RenameDart>('renameat2'),
        _open = lib.lookupFunction<_OpenNative, _OpenDart>('open'),
        _fsync = lib.lookupFunction<_FsyncNative, _FsyncDart>('fsync'),
        _close = lib.lookupFunction<_CloseNative, _CloseDart>('close');

  static DynamicLibrary _loadLibc() {
    if (Platform.isAndroid) return DynamicLibrary.open('libc.so');
    if (Platform.isLinux) return DynamicLibrary.open('libc.so.6');
    throw const NativeRestorePublicationUnavailable();
  }

  /// A successful return establishes no-clobber rename and parent fsync.
  /// A failure AFTER the rename may leave a complete, visible target.
  /// Never auto-delete that target: reopen and verify it independently.
  Future<void> publish({
    required Directory staging,
    required Directory destination,
    void Function(String checkpoint)? injectFailure,
  }) async {
    final sourcePath = staging.absolute.path;
    final targetPath = destination.absolute.path;
    final parentPath = destination.parent.absolute.path;
    if (sourcePath == targetPath ||
        staging.parent.absolute.path != parentPath ||
        await FileSystemEntity.type(sourcePath, followLinks: false) !=
            FileSystemEntityType.directory ||
        await FileSystemEntity.type(parentPath, followLinks: false) !=
            FileSystemEntityType.directory ||
        await FileSystemEntity.type(targetPath, followLinks: false) !=
            FileSystemEntityType.notFound) {
      throw const NativeRestorePublicationUnavailable();
    }

    final entries = await staging.list(followLinks: false).toList();
    for (final item in entries) {
      // File-only staging directory. Reject links and nested directories.
      if (await FileSystemEntity.type(item.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const NativeRestorePublicationUnavailable();
      }
    }
    if (!await File(sourcePath + Platform.pathSeparator +
        'journal.sqlite3').exists()) {
      throw const NativeRestorePublicationUnavailable();
    }

    final marker = File(sourcePath + Platform.pathSeparator + markerName);
    if (await marker.exists()) {
      throw const NativeRestorePublicationUnavailable();
    }
    // Readiness marker is a commit-state flag, not a crypto authenticator.
    injectFailure?.call('before_ready_marker_write');
    await marker.writeAsString(markerContents, flush: true);
    injectFailure?.call('after_ready_marker_write');
    injectFailure?.call('before_staged_file_fsync');
    final synced = await staging.list(followLinks: false).toList();
    for (final item in synced) {
      if (await FileSystemEntity.type(item.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const NativeRestorePublicationUnavailable();
      }
      _sync(item.path);
    }
    injectFailure?.call('before_staging_dir_fsync');
    _sync(sourcePath, directory: true);
    injectFailure?.call('before_parent_pre_rename_fsync');
    _sync(parentPath, directory: true);
    injectFailure?.call('after_durable_stage_before_noreplace');

    final from = sourcePath.toNativeUtf8();
    final to = targetPath.toNativeUtf8();
    try {
      if (_rename(_atFdcwd, from, _atFdcwd, to, _renameNoreplace) != 0) {
        throw const NativeRestorePublicationUnavailable();
      }
    } finally {
      calloc.free(from);
      calloc.free(to);
    }
    // The directory is now visible: a failed parent fsync is an ambiguous
    // commit that must NOT be cleaned up or silently retried.
    injectFailure?.call('after_atomic_noreplace_rename');
    injectFailure?.call('before_parent_post_rename_fsync');
    _sync(parentPath, directory: true);
  }

  /// FICTIONAL STAGE 5A ONLY. Promote an independently verified, complete
  /// device-wrapped candidate to an ABSENT active directory. Keeps
  /// envelope.json and vault/ in the SAME atomic no-clobber rename; the
  /// existing Android Keystore alias and wrapped database key are untouched.
  ///
  /// The caller must prove explicit approval and reserve the active slot
  /// exclusively BEFORE calling. This method never retries, replaces or
  /// deletes either directory. An exception after rename is an AMBIGUOUS
  /// committed state requiring independent reopen, not an invitation to
  /// roll back or erase.
  static const fictionalActivationMarker = '.navin-activation-approved-v1';
  static const fictionalActivationContents =
      'NJR-FICTIONAL-ACTIVATION-APPROVED-V1\n';

  Future<void> activateApprovedFictionalCandidate({
    required Directory candidate,
    required Directory activeDestination,
    required File exclusiveActivationReservation,
    void Function(String checkpoint)? injectFailure,
  }) async {
    final parent = activeDestination.parent.absolute.path;
    final source = candidate.absolute.path;
    final target = activeDestination.absolute.path;
    if (source == target ||
        candidate.parent.absolute.path != parent ||
        exclusiveActivationReservation.parent.absolute.path != parent ||
        await FileSystemEntity.type(parent, followLinks: false) !=
            FileSystemEntityType.directory ||
        await FileSystemEntity.type(source, followLinks: false) !=
            FileSystemEntityType.directory ||
        await FileSystemEntity.type(target, followLinks: false) !=
            FileSystemEntityType.notFound ||
        await FileSystemEntity.type(
            exclusiveActivationReservation.path, followLinks: false) !=
            FileSystemEntityType.file) {
      throw const NativeRestorePublicationUnavailable();
    }
    final envelopePath = source + Platform.pathSeparator + 'envelope.json';
    final vault = Directory(source + Platform.pathSeparator + 'vault');
    if (await FileSystemEntity.type(envelopePath, followLinks: false) !=
            FileSystemEntityType.file ||
        await FileSystemEntity.type(vault.path, followLinks: false) !=
            FileSystemEntityType.directory ||
        !await isReady(vault)) {
      throw const NativeRestorePublicationUnavailable();
    }

    // Whitelist candidate children and forbid all symlinks and unknown
    // recovery stages. A previous interrupted partial candidate must not
    // be promoted just because a database filename exists.
    final children = await candidate.list(followLinks: false).toList();
    if (children.length != 2 || children.any((item) =>
        item.path != envelopePath && item.path != vault.path)) {
      throw const NativeRestorePublicationUnavailable();
    }
    final nested = await vault.list(followLinks: false).toList();
    if (nested.isEmpty || nested.length > 12) {
      throw const NativeRestorePublicationUnavailable();
    }
    for (final item in nested) {
      if (await FileSystemEntity.type(item.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const NativeRestorePublicationUnavailable();
      }
    }

    final marker = File(source + Platform.pathSeparator +
        fictionalActivationMarker);
    if (await FileSystemEntity.type(marker.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const NativeRestorePublicationUnavailable();
    }
    injectFailure?.call('before_activation_approval_marker');
    await marker.writeAsString(fictionalActivationContents, flush: true);
    injectFailure?.call('after_activation_approval_marker');

    // Sync the complete encrypted vault and its existing authenticated
    // wrapped DEK before moving the parent directory. No plaintext export.
    _sync(exclusiveActivationReservation.path);
    _sync(envelopePath);
    for (final item in nested) {
      _sync(item.path);
    }
    _sync(vault.path, directory: true);
    _sync(marker.path);
    _sync(source, directory: true);
    _sync(parent, directory: true);
    injectFailure?.call('after_activation_sync_before_noreplace');

    final from = source.toNativeUtf8();
    final to = target.toNativeUtf8();
    try {
      if (_rename(_atFdcwd, from, _atFdcwd, to, _renameNoreplace) != 0) {
        throw const NativeRestorePublicationUnavailable();
      }
    } finally {
      calloc.free(from);
      calloc.free(to);
    }
    injectFailure?.call('after_activation_atomic_rename');
    // A failure here is ambiguous: the moved vault might be complete.
    // Never delete it, recreate a key, or silently retry the rename.
    _sync(parent, directory: true);
  }

  static Future<bool> isFictionalActivationReady(
      Directory activeDestination) async {
    if (await FileSystemEntity.type(activeDestination.path,
        followLinks: false) != FileSystemEntityType.directory ||
        !await isReady(Directory(activeDestination.path +
            Platform.pathSeparator + 'vault'))) return false;
    final marker = File(activeDestination.path + Platform.pathSeparator +
        fictionalActivationMarker);
    if (await FileSystemEntity.type(marker.path, followLinks: false) !=
        FileSystemEntityType.file) return false;
    try {
      return await marker.readAsString() == fictionalActivationContents;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isReady(Directory destination) async {
    final marker = File(
        destination.path + Platform.pathSeparator + markerName);
    final database = File(
        destination.path + Platform.pathSeparator + 'journal.sqlite3');
    if (!await marker.exists() || !await database.exists()) return false;
    try {
      return await marker.readAsString() == markerContents;
    } on FileSystemException {
      return false;
    }
  }

  /// Persist the blocking restore reservation before any key provisioning.
  /// Exact private-root sibling name and contents, never a caller data file.
  Future<void> syncMediaRecoveryReservation(File reservation)async{
    final match=RegExp(r'^\.navin-v5-verified-([0-9a-f]{32})\.reservation$')
      .firstMatch(reservation.uri.pathSegments.last);
    if(match==null||
      await FileSystemEntity.type(reservation.path,followLinks:false)!=FileSystemEntityType.file||
      await FileSystemEntity.type(reservation.parent.path,followLinks:false)!=FileSystemEntityType.directory||
      await reservation.length()!=32||await reservation.readAsString()!=match.group(1)){
      throw const NativeRestorePublicationUnavailable();
    }
    _sync(reservation.path);_sync(reservation.parent.path,directory:true);
  }

  /// Flush the wrapped key file and directory before any candidate write.
  /// No raw keys or unrelated files are accepted.
  Future<void> syncMediaRecoveryEnvelope(Directory envelope,File reservation)async{
    await syncMediaRecoveryReservation(reservation);
    final op=await reservation.readAsString();
    if(envelope.parent.absolute.path!=reservation.parent.absolute.path||
      envelope.absolute.path!=reservation.parent.absolute.path+
        Platform.pathSeparator+'.navin-v5-envelope-'+op||
      await FileSystemEntity.type(envelope.path,followLinks:false)!=FileSystemEntityType.directory){
      throw const NativeRestorePublicationUnavailable();
    }
    final children=await envelope.list(followLinks:false).toList();
    final file=File(envelope.path+Platform.pathSeparator+'envelope.json');
    if(children.length!=1||children.single.path!=file.path||
      await FileSystemEntity.type(file.path,followLinks:false)!=FileSystemEntityType.file||
      await file.length()<1||await file.length()>8192){
      throw const NativeRestorePublicationUnavailable();
    }
    _sync(file.path);_sync(envelope.path,directory:true);
    _sync(envelope.parent.path,directory:true);
  }

  /// Explicit fresh-install QA activation. Caller owns root lease and
  /// independently verified destination key + archive. Reservation blocks
  /// startup until post-publication verification; never overwrite active.
  Future<void> activateMediaCandidate({required Directory candidate,
    required Directory envelope,required Directory activeDestination,
    required File reservation,void Function(String)? injectFailure})async{
    await syncMediaRecoveryEnvelope(envelope,reservation);
    final root=reservation.parent.absolute.path,op=await reservation.readAsString();
    final source=candidate.absolute.path,target=activeDestination.absolute.path;
    if(source!=root+Platform.pathSeparator+'.navin-v5-verified-'+op||
      target!=root+Platform.pathSeparator+'consumer-vault-v1'||
      await FileSystemEntity.type(source,followLinks:false)!=FileSystemEntityType.directory||
      await FileSystemEntity.type(target,followLinks:false)!=FileSystemEntityType.notFound){
      throw const NativeRestorePublicationUnavailable();
    }
    final media=Directory(source+'/media'),db=File(source+'/journal.sqlite3');
    final marker=File(source+'/'+mediaCandidateMarker);
    final children=await candidate.list(followLinks:false).toList();
    if(children.length!=3||children.any((e)=>e.path!=media.path&&e.path!=db.path&&e.path!=marker.path)||
      await FileSystemEntity.type(media.path,followLinks:false)!=FileSystemEntityType.directory||
      await FileSystemEntity.type(db.path,followLinks:false)!=FileSystemEntityType.file||
      await FileSystemEntity.type(marker.path,followLinks:false)!=FileSystemEntityType.file||
      await marker.length()!=mediaCandidateContents.length||
      await marker.readAsString()!=mediaCandidateContents){
      throw const NativeRestorePublicationUnavailable();
    }
    // Copy wrapped ciphertext only; keep original envelope as recovery
    // evidence until the activated vault has been reopened and compared.
    final wrapped=await File(envelope.path+'/envelope.json').readAsBytes();
    final copied=File(source+'/envelope.json');
    await copied.create(exclusive:true);
    await copied.writeAsBytes(wrapped,flush:true);
    final ready=File(source+'/ready-v4');
    await ready.create(exclusive:true);await ready.writeAsString('4',flush:true);
    await marker.delete();
    await for(final file in media.list(followLinks:false)){
      if(!RegExp(r'^[0-9a-f]{32}\.njm$').hasMatch(file.uri.pathSegments.last)||
        await FileSystemEntity.type(file.path,followLinks:false)!=FileSystemEntityType.file){
        throw const NativeRestorePublicationUnavailable();
      }
      _sync(file.path);
    }
    _sync(media.path,directory:true);_sync(db.path);_sync(copied.path);_sync(ready.path);
    _sync(source,directory:true);_sync(root,directory:true);
    injectFailure?.call('before_v5_active_rename');
    final from=source.toNativeUtf8(),to=target.toNativeUtf8();
    try{
      if(_rename(_atFdcwd,from,_atFdcwd,to,_renameNoreplace)!=0){
        throw const NativeRestorePublicationUnavailable();
      }
    }finally{calloc.free(from);calloc.free(to);}
    injectFailure?.call('after_v5_active_rename');
    _sync(root,directory:true);
  }

  /// Finalize only after independently reopening active vault and comparing
  /// archive. Remove exact redundant envelope (not its alias), reservation
  /// last. Interrupted cleanup stays blocked; no automatic adoption.
  Future<void> finishMediaActivation({required Directory active,required Directory envelope,
    required File reservation})async{
    await syncMediaRecoveryEnvelope(envelope,reservation);
    final root=reservation.parent.absolute.path,op=await reservation.readAsString();
    if(active.absolute.path!=root+'/consumer-vault-v1'||
      await FileSystemEntity.type(root+'/.navin-v5-verified-'+op,followLinks:false)!=FileSystemEntityType.notFound||
      await FileSystemEntity.type(active.path+'/ready-v4',followLinks:false)!=FileSystemEntityType.file||
      await File(active.path+'/ready-v4').length()!=1||
      await File(active.path+'/ready-v4').readAsString()!='4'){
      throw const NativeRestorePublicationUnavailable();
    }
    final existing=File(active.path+'/envelope.json'),redundant=File(envelope.path+'/envelope.json');
    if(await FileSystemEntity.type(existing.path,followLinks:false)!=FileSystemEntityType.file||
      await existing.length()!=await redundant.length()||
      await existing.readAsString()!=await redundant.readAsString()){
      throw const NativeRestorePublicationUnavailable();
    }
    await redundant.delete();_sync(envelope.path,directory:true);
    await envelope.delete();_sync(root,directory:true);
    await reservation.delete();_sync(root,directory:true);
  }

  /// Publish only a reserved NON-ACTIVE fixture candidate. Caller has
  /// independently verified its contents and owns the exclusive lease.
  static const mediaCandidateMarker='.navin-v5-verified-candidate';
  static const mediaCandidateContents='NJR-V5-VERIFIED-FIXTURE-ONLY\n';
  Future<void> publishMediaCandidate({required Directory staging,
    required Directory destination,required File reservation,
    void Function(String checkpoint)? injectFailure}) async {
    final source=staging.absolute.path,target=destination.absolute.path;
    final parent=destination.parent.absolute.path;
    final name=target.split(Platform.pathSeparator).last;
    final match=RegExp(r'^\.navin-v5-verified-([0-9a-f]{32})$').firstMatch(name);
    if(match==null||staging.parent.absolute.path!=parent||
      !source.split(Platform.pathSeparator).last.startsWith('.navin-v5-candidate-')||
      reservation.absolute.path!=parent+Platform.pathSeparator+name+'.reservation'||
      await FileSystemEntity.type(parent,followLinks:false)!=FileSystemEntityType.directory||
      await FileSystemEntity.type(source,followLinks:false)!=FileSystemEntityType.directory||
      await FileSystemEntity.type(target,followLinks:false)!=FileSystemEntityType.notFound||
      await FileSystemEntity.type(reservation.path,followLinks:false)!=FileSystemEntityType.file||
      await reservation.length()!=32||await reservation.readAsString()!=match.group(1)){
      throw const NativeRestorePublicationUnavailable();
    }
    final media=Directory(source+Platform.pathSeparator+'media');
    final db=File(source+Platform.pathSeparator+'journal.sqlite3');
    if(await FileSystemEntity.type(media.path,followLinks:false)!=FileSystemEntityType.directory||
      await FileSystemEntity.type(db.path,followLinks:false)!=FileSystemEntityType.file){
      throw const NativeRestorePublicationUnavailable();
    }
    final top=await staging.list(followLinks:false).toList();
    if(top.length!=2||top.any((e)=>e.path!=media.path&&e.path!=db.path)){
      throw const NativeRestorePublicationUnavailable();
    }
    await for(final file in media.list(followLinks:false)){
      if(!RegExp(r'^[0-9a-f]{32}\.njm$').hasMatch(file.path.split(Platform.pathSeparator).last)||
        await FileSystemEntity.type(file.path,followLinks:false)!=FileSystemEntityType.file){
        throw const NativeRestorePublicationUnavailable();
      }
      _sync(file.path);
    }
    _sync(media.path,directory:true);_sync(db.path);_sync(reservation.path);
    final marker=File(source+Platform.pathSeparator+mediaCandidateMarker);
    await marker.create(exclusive:true);
    await marker.writeAsString(mediaCandidateContents,flush:true);
    _sync(marker.path);_sync(source,directory:true);_sync(parent,directory:true);
    injectFailure?.call('before_v5_candidate_noreplace');
    final from=source.toNativeUtf8(),to=target.toNativeUtf8();
    try{
      if(_rename(_atFdcwd,from,_atFdcwd,to,_renameNoreplace)!=0){
        throw const NativeRestorePublicationUnavailable();
      }
    }finally{calloc.free(from);calloc.free(to);}
    injectFailure?.call('after_v5_candidate_noreplace');
    _sync(parent,directory:true);
  }

  /// R05 isolated media publication. Caller owns an exclusive vault lease
  /// and an independently authenticated stage inside a private directory.
  /// Never replaces an existing file or cleans up an uncertain publication.
  Future<void> publishMediaFile({
    required File staging, required File destination,
    void Function(String checkpoint)? injectFailure,
  }) async {
    final source=staging.absolute.path,target=destination.absolute.path;
    final parent=destination.parent.absolute.path;
    if(source==target||staging.parent.absolute.path!=parent||
      await FileSystemEntity.type(parent,followLinks:false)!=FileSystemEntityType.directory||
      await FileSystemEntity.type(source,followLinks:false)!=FileSystemEntityType.file||
      await FileSystemEntity.type(target,followLinks:false)!=FileSystemEntityType.notFound){
      throw const NativeRestorePublicationUnavailable();
    }
    _sync(source);
    _sync(parent,directory:true);
    injectFailure?.call('before_media_noreplace');
    final from=source.toNativeUtf8(),to=target.toNativeUtf8();
    try{
      if(_rename(_atFdcwd,from,_atFdcwd,to,_renameNoreplace)!=0){
        throw const NativeRestorePublicationUnavailable();
      }
    }finally{calloc.free(from);calloc.free(to);}
    injectFailure?.call('after_media_noreplace');
    _sync(parent,directory:true);
  }

  /// Exact app-private local lifecycle markers. The host owns the
  /// exclusive root lease. Persist directory entries before irreversible
  /// actions, not just the bytes inside a marker.
  Future<void> syncLocalLifecycleMarker(File marker,String expected)async{
    final name=marker.uri.pathSegments.last,dir=marker.parent.absolute;
    const values={
      'consumer-metadata-creation-v3':{'metadata-creation-approved-v3','metadata-creation-approved-v4-qa'},
      'consumer-metadata-restore-reservation-v3':{'metadata-restore-approved-v3'},
      'consumer-metadata-erase-v3':{'approved-local-erase-v3'},
      'ready-v3':{'3'},'ready-v4':{'4'},
    };
    if(!(values[name]?.contains(expected)??false)||
      await FileSystemEntity.type(dir.path,followLinks:false)!=FileSystemEntityType.directory||
      await FileSystemEntity.type(marker.path,followLinks:false)!=FileSystemEntityType.file||
      await marker.length()!=expected.length||await marker.readAsString()!=expected){
      throw const NativeRestorePublicationUnavailable();
    }
    if(name=='ready-v3'||name=='ready-v4'){
      if(dir.uri.pathSegments.where((p)=>p.isNotEmpty).last!='consumer-vault-v1'||
        await FileSystemEntity.type(dir.parent.path,followLinks:false)!=FileSystemEntityType.directory||
        await FileSystemEntity.type(dir.path+'/envelope.json',followLinks:false)!=FileSystemEntityType.file){
        throw const NativeRestorePublicationUnavailable();
      }
      _sync(dir.path+'/envelope.json');
    }
    _sync(marker.path);_sync(dir.path,directory:true);
    if(name=='ready-v3'||name=='ready-v4')_sync(dir.parent.path,directory:true);
  }

  /// Verify durable absence of the erased private vault and reservations
  /// before dropping the blocking erase marker. No provider file access.
  Future<void> finishLocalErase(File marker)async{
    final root=marker.parent.absolute;
    if(marker.uri.pathSegments.last!='consumer-metadata-erase-v3')throw const NativeRestorePublicationUnavailable();
    await syncLocalLifecycleMarker(marker,'approved-local-erase-v3');
    for(final name in ['consumer-vault-v1','consumer-metadata-creation-v3',
      'consumer-metadata-restore-reservation-v3','consumer-metadata-restore-candidate-v3']){
      if(await FileSystemEntity.type(root.path+'/'+name,followLinks:false)!=FileSystemEntityType.notFound){
        throw const NativeRestorePublicationUnavailable();
      }
    }
    _sync(root.path,directory:true);
    await marker.delete();_sync(root.path,directory:true);
    if(await FileSystemEntity.type(marker.path,followLinks:false)!=FileSystemEntityType.notFound){
      throw const NativeRestorePublicationUnavailable();
    }
  }

  /// Remove only the fixed editor checkpoint after caller's independent
  /// content verification under the exclusive vault lease.
  Future<void> removeVerifiedEditorCheckpoint(File file)async{
    if(file.uri.pathSegments.last!='editor-save-v1.enc'||
      await FileSystemEntity.type(file.path,followLinks:false)!=FileSystemEntityType.file||
      await FileSystemEntity.type(file.parent.path,followLinks:false)!=FileSystemEntityType.directory){
      throw const NativeRestorePublicationUnavailable();
    }
    await file.delete();
    _sync(file.parent.absolute.path,directory:true);
    if(await FileSystemEntity.type(file.path,followLinks:false)!=FileSystemEntityType.notFound){
      throw const NativeRestorePublicationUnavailable();
    }
  }

  /// QA backup spool durability. No publication, rename or deletion.
  /// Exclusive trusted parent lease required. Only exact paired files.
  Future<void> syncBackupSpool(Directory spool)async{
    final dir=spool.absolute;
    if(await FileSystemEntity.type(dir.path,followLinks:false)!=FileSystemEntityType.directory||
      await FileSystemEntity.type(dir.parent.path,followLinks:false)!=FileSystemEntityType.directory){
      throw const NativeRestorePublicationUnavailable();
    }
    final files=await dir.list(followLinks:false).toList();
    if(files.length!=2)throw const NativeRestorePublicationUnavailable();
    for(final name in ['journal.njr','cloud-ledger.enc']){
      final path=dir.path+'/'+name;
      if(await FileSystemEntity.type(path,followLinks:false)!=FileSystemEntityType.file){
        throw const NativeRestorePublicationUnavailable();
      }
      _sync(path);
    }
    _sync(dir.path,directory:true);_sync(dir.parent.path,directory:true);
  }

  void _sync(String path, {bool directory = false}) {
    final nativePath = path.toNativeUtf8();
    int fd = -1;
    try {
      fd = _open(nativePath,
          _readOnly | _noFollow | _closeOnExec |
          (directory ? _directoryFlag : 0));
      if (fd < 0 || _fsync(fd) != 0) {
        throw const NativeRestorePublicationUnavailable();
      }
    } finally {
      if (fd >= 0) _close(fd);
      calloc.free(nativePath);
    }
  }
}
