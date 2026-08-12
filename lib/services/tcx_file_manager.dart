import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

class TcxFileManager {
  /// Android writes into the real Downloads folder from Kotlin: API 29+
  /// blocks direct writes to `/Download`, so the save goes through
  /// MediaStore (see `MainActivity.kt`).
  static const _exportChannel = MethodChannel('com.gapp.ftp4/exports');

  static const _mimeType = 'application/vnd.garmin.tcx+xml';

  static Future<String> _tcxDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'tcx'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir.path;
  }

  /// Save a TCX string and return the file path.
  static Future<String> save(int sessionId, String tcxContent) async {
    final dir = await _tcxDir();
    final path = p.join(dir, '$sessionId.tcx');
    await File(path).writeAsString(tcxContent);
    return path;
  }

  /// Check if a TCX file exists for a session.
  static Future<bool> exists(int sessionId) async {
    final dir = await _tcxDir();
    return File(p.join(dir, '$sessionId.tcx')).existsSync();
  }

  /// Read a saved TCX file. Returns null if not found.
  static Future<String?> read(int sessionId) async {
    final dir = await _tcxDir();
    final file = File(p.join(dir, '$sessionId.tcx'));
    if (!file.existsSync()) return null;
    return file.readAsString();
  }

  /// Delete a saved TCX file (called when a session is deleted).
  static Future<void> delete(int sessionId) async {
    final dir = await _tcxDir();
    final file = File(p.join(dir, '$sessionId.tcx'));
    if (file.existsSync()) await file.delete();
  }

  /// iOS has no user-visible Downloads folder — there the share sheet is
  /// the only way a file leaves the app.
  static bool get supportsDownloads => !kIsWeb && !Platform.isIOS;

  /// share_plus has no Linux implementation — `shareXFiles` throws
  /// `UnimplementedError` there — so the released Linux bundle must not
  /// offer Share at all. Saving to Downloads already covers it.
  static bool get supportsShare => kIsWeb || !Platform.isLinux;

  /// `<sanitised name>.tcx`.
  static String tcxFileName(String baseName) {
    final safe = baseName.replaceAll(RegExp(r'[^\w\-. ]'), '_').trim();
    return '${safe.isEmpty ? 'ride' : safe}.tcx';
  }

  /// Save session [sessionId]'s TCX where the rider can actually find it —
  /// Android's Downloads folder via MediaStore, `~/Downloads` on desktop —
  /// and return the short display path, e.g. `Download/FTP4_Ride.tcx`.
  ///
  /// Callers typically pass a name like `FTP4_<displayName>_<yyyy-MM-dd>`.
  /// Throws on iOS, where [supportsDownloads] is false: use [shareTcx].
  static Future<String> exportToDownloads(
      int sessionId, String fileName) async {
    final content = await read(sessionId);
    if (content == null) {
      throw Exception('TCX file not found for session $sessionId');
    }
    final name = tcxFileName(fileName);

    if (!kIsWeb && Platform.isAndroid) {
      final path = await _exportChannel.invokeMethod<String>(
        'saveToDownloads',
        {'fileName': name, 'mimeType': _mimeType, 'content': content},
      );
      return path ?? 'Download/$name';
    }

    if (!supportsDownloads) {
      throw UnsupportedError('This platform has no Downloads folder.');
    }

    // Desktop: the real Downloads folder, documents dir when unavailable.
    Directory dir;
    try {
      dir = await getDownloadsDirectory() ??
          await getApplicationDocumentsDirectory();
    } catch (_) {
      dir = await getApplicationDocumentsDirectory();
    }
    if (!dir.existsSync()) dir.createSync(recursive: true);

    final file = File(p.join(dir.path, uniqueFileName(dir, name)));
    await file.writeAsString(content);
    return '${p.basename(dir.path)}/${p.basename(file.path)}';
  }

  /// Hand the ride's TCX to the system share sheet under a readable name.
  /// [sharePositionOrigin] anchors the popover on iPad.
  static Future<void> shareTcx(
    int sessionId,
    String fileName, {
    Rect? sharePositionOrigin,
  }) async {
    final content = await read(sessionId);
    if (content == null) {
      throw Exception('TCX file not found for session $sessionId');
    }

    // The stored file is named `<sessionId>.tcx`; stage a copy under the
    // readable export name so that is what the rider receives.
    final tmp =
        Directory(p.join((await getTemporaryDirectory()).path, 'ftp4_share'));
    if (!tmp.existsSync()) tmp.createSync(recursive: true);
    final staged = File(p.join(tmp.path, tcxFileName(fileName)));
    await staged.writeAsString(content);

    await Share.shareXFiles(
      [XFile(staged.path, mimeType: _mimeType)],
      subject: fileName,
      sharePositionOrigin: sharePositionOrigin,
    );
  }

  /// Append ` (1)`, ` (2)` … until the name is free in [dir]. Android does
  /// not need this — MediaStore de-duplicates by itself.
  @visibleForTesting
  static String uniqueFileName(Directory dir, String fileName) {
    if (!File(p.join(dir.path, fileName)).existsSync()) return fileName;
    final ext = p.extension(fileName);
    final base = p.basenameWithoutExtension(fileName);
    for (var i = 1;; i++) {
      final candidate = '$base ($i)$ext';
      if (!File(p.join(dir.path, candidate)).existsSync()) return candidate;
    }
  }
}
