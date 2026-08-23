import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/services/tcx_file_manager.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

/// Stands in for the real path_provider so the test controls exactly which
/// directory `getTemporaryDirectory()` hands back.
class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider({required this.temp, required this.documents});

  final String temp;
  final String documents;

  @override
  Future<String?> getTemporaryPath() async => temp;

  @override
  Future<String?> getApplicationDocumentsPath() async => documents;

  @override
  Future<String?> getDownloadsPath() async => null;
}

class _ShareCall {
  _ShareCall(this.files, this.subject, this.origin);
  final List<XFile> files;
  final String? subject;
  final Rect? origin;
}

class _RecordingShare extends SharePlatform {
  final calls = <_ShareCall>[];

  @override
  Future<ShareResult> shareXFiles(
    List<XFile> files, {
    String? subject,
    String? text,
    Rect? sharePositionOrigin,
    List<String>? fileNameOverrides,
  }) async {
    calls.add(_ShareCall(files, subject, sharePositionOrigin));
    return const ShareResult('ok', ShareResultStatus.success);
  }
}

/// A recognisable stand-in for real FIT bytes, including a zero byte and a
/// high bit that a String round-trip would mangle.
final _fitBytes = Uint8List.fromList([0x0E, 0x10, 0x00, 0xF7, 0x2E, 0x46]);

void main() {
  group('FIT export file names (§1)', () {
    test('adds the extension and keeps a readable name', () {
      expect(TcxFileManager.fitFileName('FTP4_Hillview to Holland V_2026-08-12'),
          'FTP4_Hillview to Holland V_2026-08-12.fit');
    });

    test('strips characters a file system would choke on', () {
      expect(TcxFileManager.fitFileName('FTP4_3x12 @ 90%/95%_2026-08-12'),
          'FTP4_3x12 _ 90__95__2026-08-12.fit');
      expect(TcxFileManager.fitFileName('../../etc/passwd'),
          '.._.._etc_passwd.fit');
    });

    test('never produces a bare extension', () {
      expect(TcxFileManager.fitFileName(''), 'ride.fit');
      expect(TcxFileManager.fitFileName('   '), 'ride.fit');
    });
  });

  group('FIT share staging (§1)', () {
    late Directory root;
    late Directory appTemp;
    late _RecordingShare share;

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      root = Directory.systemTemp.createTempSync('ftp4_fit_share_test');
      appTemp = Directory(p.join(root.path, 'cache'))..createSync();
      final docs = Directory(p.join(root.path, 'documents'))..createSync();
      PathProviderPlatform.instance =
          _FakePathProvider(temp: appTemp.path, documents: docs.path);
      share = _RecordingShare();
      SharePlatform.instance = share;
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('stages the FIT bytes intact in the app temp dir', () async {
      await TcxFileManager.saveFit(7, _fitBytes);
      await TcxFileManager.shareFit(7, 'FTP4_Hillview_2026-08-12');

      final staged = share.calls.single.files.single;
      expect(p.isWithin(appTemp.path, staged.path), isTrue,
          reason: 'staged at ${staged.path}, outside the app temp dir');
      expect(p.basename(staged.path), 'FTP4_Hillview_2026-08-12.fit');
      expect(staged.mimeType, 'application/octet-stream');
      expect(File(staged.path).readAsBytesSync(), _fitBytes);
    });

    test('forwards the iPad popover anchor', () async {
      await TcxFileManager.saveFit(8, _fitBytes);
      await TcxFileManager.shareFit(8, 'FTP4_Ride',
          sharePositionOrigin: const Rect.fromLTWH(10, 20, 300, 400));

      expect(share.calls.single.origin, const Rect.fromLTWH(10, 20, 300, 400));
    });

    test('a session saved with both formats reports both, and delete '
        'removes both', () async {
      await TcxFileManager.save(9, '<TrainingCenterDatabase/>');
      await TcxFileManager.saveFit(9, _fitBytes);
      expect(await TcxFileManager.hasTcx(9), isTrue);
      expect(await TcxFileManager.hasFit(9), isTrue);

      await TcxFileManager.delete(9);
      expect(await TcxFileManager.hasTcx(9), isFalse);
      expect(await TcxFileManager.hasFit(9), isFalse);
    });
  });
}
