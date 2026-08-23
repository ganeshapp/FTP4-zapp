import 'dart:convert' show utf8;
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

/// Stores and exports both activity files a finished ride leaves behind:
/// the FIT (primary — Strava's manual upload tags it as a Virtual Ride) in
/// `<docs>/fit/<sessionId>.fit` and the TCX (the proven fallback) in
/// `<docs>/tcx/<sessionId>.tcx`. The class keeps its historical name; the
/// format-specific methods pair up as `...Tcx`/`...Fit`, and [delete]
/// removes whichever of the two files exist.
class TcxFileManager {
  /// Android writes into the real Downloads folder from Kotlin: API 29+
  /// blocks direct writes to `/Download`, so the save goes through
  /// MediaStore (see `MainActivity.kt`).
  static const _exportChannel = MethodChannel('com.gapp.ftp4/exports');

  static const _tcxMimeType = 'application/vnd.garmin.tcx+xml';

  /// No registered MIME type exists for FIT; octet-stream keeps every
  /// receiver honest about it being binary.
  static const _fitMimeType = 'application/octet-stream';

  static Future<String> _formatDir(String format) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, format));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir.path;
  }

  /// Save a TCX string and return the file path.
  static Future<String> save(int sessionId, String tcxContent) async {
    final dir = await _formatDir('tcx');
    final path = p.join(dir, '$sessionId.tcx');
    await File(path).writeAsString(tcxContent);
    return path;
  }

  /// Save FIT bytes and return the file path.
  static Future<String> saveFit(int sessionId, Uint8List fitBytes) async {
    final dir = await _formatDir('fit');
    final path = p.join(dir, '$sessionId.fit');
    await File(path).writeAsBytes(fitBytes);
    return path;
  }

  /// Check if a TCX file exists for a session.
  static Future<bool> hasTcx(int sessionId) async {
    final dir = await _formatDir('tcx');
    return File(p.join(dir, '$sessionId.tcx')).existsSync();
  }

  /// Check if a FIT file exists for a session. Legacy sessions saved before
  /// FIT export, and sessions whose FIT generation failed, have none.
  static Future<bool> hasFit(int sessionId) async {
    final dir = await _formatDir('fit');
    return File(p.join(dir, '$sessionId.fit')).existsSync();
  }

  /// Read a saved TCX file. Returns null if not found.
  static Future<String?> read(int sessionId) async {
    final dir = await _formatDir('tcx');
    final file = File(p.join(dir, '$sessionId.tcx'));
    if (!file.existsSync()) return null;
    return file.readAsString();
  }

  /// Read a saved FIT file. Returns null if not found.
  static Future<Uint8List?> readFit(int sessionId) async {
    final dir = await _formatDir('fit');
    final file = File(p.join(dir, '$sessionId.fit'));
    if (!file.existsSync()) return null;
    return file.readAsBytes();
  }

  /// Delete whichever of the session's exported files exist (called when a
  /// session is deleted).
  static Future<void> delete(int sessionId) async {
    final tcx = File(p.join(await _formatDir('tcx'), '$sessionId.tcx'));
    if (tcx.existsSync()) await tcx.delete();
    final fit = File(p.join(await _formatDir('fit'), '$sessionId.fit'));
    if (fit.existsSync()) await fit.delete();
  }

  /// iOS has no user-visible Downloads folder — there the share sheet is
  /// the only way a file leaves the app.
  static bool get supportsDownloads => !kIsWeb && !Platform.isIOS;

  /// share_plus has no Linux implementation — `shareXFiles` throws
  /// `UnimplementedError` there — so the released Linux bundle must not
  /// offer Share at all. Saving to Downloads already covers it.
  static bool get supportsShare => kIsWeb || !Platform.isLinux;

  /// `<sanitised name>.tcx`.
  static String tcxFileName(String baseName) =>
      _exportFileName(baseName, '.tcx');

  /// `<sanitised name>.fit`.
  static String fitFileName(String baseName) =>
      _exportFileName(baseName, '.fit');

  static String _exportFileName(String baseName, String extension) {
    final safe = baseName.replaceAll(RegExp(r'[^\w\-. ]'), '_').trim();
    return '${safe.isEmpty ? 'ride' : safe}$extension';
  }

  /// Save session [sessionId]'s TCX where the rider can actually find it —
  /// Android's Downloads folder via MediaStore, `~/Downloads` on desktop —
  /// and return the short display path, e.g. `Download/FTP4_Ride.tcx`.
  ///
  /// Callers typically pass a name like `FTP4_<displayName>_<yyyy-MM-dd>`.
  /// Throws on iOS, where [supportsDownloads] is false: use [shareTcx].
  static Future<String> exportTcxToDownloads(
      int sessionId, String fileName) async {
    final content = await read(sessionId);
    if (content == null) {
      throw Exception('TCX file not found for session $sessionId');
    }
    return _exportBytesToDownloads(
      tcxFileName(fileName),
      _tcxMimeType,
      Uint8List.fromList(utf8.encode(content)),
    );
  }

  /// [exportTcxToDownloads] for the FIT file.
  static Future<String> exportFitToDownloads(
      int sessionId, String fileName) async {
    final bytes = await readFit(sessionId);
    if (bytes == null) {
      throw Exception('FIT file not found for session $sessionId');
    }
    return _exportBytesToDownloads(fitFileName(fileName), _fitMimeType, bytes);
  }

  /// One byte path for both formats — a String channel argument would
  /// mangle the FIT binary, and UTF-8 keeps the TCX bytes identical.
  static Future<String> _exportBytesToDownloads(
      String name, String mimeType, Uint8List bytes) async {
    if (!kIsWeb && Platform.isAndroid) {
      final path = await _exportChannel.invokeMethod<String>(
        'saveToDownloads',
        {'fileName': name, 'mimeType': mimeType, 'bytes': bytes},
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
    await file.writeAsBytes(bytes);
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
    await _shareBytes(
      tcxFileName(fileName),
      _tcxMimeType,
      Uint8List.fromList(utf8.encode(content)),
      subject: fileName,
      sharePositionOrigin: sharePositionOrigin,
    );
  }

  /// [shareTcx] for the FIT file.
  static Future<void> shareFit(
    int sessionId,
    String fileName, {
    Rect? sharePositionOrigin,
  }) async {
    final bytes = await readFit(sessionId);
    if (bytes == null) {
      throw Exception('FIT file not found for session $sessionId');
    }
    await _shareBytes(
      fitFileName(fileName),
      _fitMimeType,
      bytes,
      subject: fileName,
      sharePositionOrigin: sharePositionOrigin,
    );
  }

  /// The stored file is named `<sessionId>.<ext>`; stage a copy under the
  /// readable export name so that is what the rider receives.
  static Future<void> _shareBytes(
    String name,
    String mimeType,
    Uint8List bytes, {
    String? subject,
    Rect? sharePositionOrigin,
  }) async {
    final tmp =
        Directory(p.join((await getTemporaryDirectory()).path, 'ftp4_share'));
    if (!tmp.existsSync()) tmp.createSync(recursive: true);
    final staged = File(p.join(tmp.path, name));
    await staged.writeAsBytes(bytes);

    await Share.shareXFiles(
      [XFile(staged.path, mimeType: mimeType)],
      subject: subject,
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
