import 'dart:io';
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
  _ShareCall(this.paths, this.subject, this.origin);
  final List<String> paths;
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
    calls.add(_ShareCall(
      files.map((f) => f.path).toList(),
      subject,
      sharePositionOrigin,
    ));
    return const ShareResult('ok', ShareResultStatus.success);
  }
}

void main() {
  group('Export file names (§1)', () {
    test('adds the extension and keeps a readable name', () {
      expect(TcxFileManager.tcxFileName('FTP4_Hillview to Holland V_2026-08-12'),
          'FTP4_Hillview to Holland V_2026-08-12.tcx');
    });

    test('strips characters a file system would choke on', () {
      expect(TcxFileManager.tcxFileName('FTP4_3x12 @ 90%/95%_2026-08-12'),
          'FTP4_3x12 _ 90__95__2026-08-12.tcx');
      expect(TcxFileManager.tcxFileName('../../etc/passwd'),
          '.._.._etc_passwd.tcx');
    });

    test('never produces a bare extension', () {
      expect(TcxFileManager.tcxFileName(''), 'ride.tcx');
      expect(TcxFileManager.tcxFileName('   '), 'ride.tcx');
    });
  });

  group('Desktop collision handling (§1)', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('ftp4_export_test');
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('a free name is used as-is', () {
      expect(TcxFileManager.uniqueFileName(dir, 'ride.tcx'), 'ride.tcx');
    });

    test('appends (1), (2) … on collision', () {
      File('${dir.path}/ride.tcx').writeAsStringSync('x');
      expect(TcxFileManager.uniqueFileName(dir, 'ride.tcx'), 'ride (1).tcx');

      File('${dir.path}/ride (1).tcx').writeAsStringSync('x');
      expect(TcxFileManager.uniqueFileName(dir, 'ride.tcx'), 'ride (2).tcx');
    });

    test('a name with dots in it keeps its real extension', () {
      File('${dir.path}/FTP4_Ride_2026-08-12.tcx').writeAsStringSync('x');
      expect(
        TcxFileManager.uniqueFileName(dir, 'FTP4_Ride_2026-08-12.tcx'),
        'FTP4_Ride_2026-08-12 (1).tcx',
      );
    });
  });

  group('Share staging (§1)', () {
    late Directory root;
    late Directory appTemp;
    late _RecordingShare share;

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      root = Directory.systemTemp.createTempSync('ftp4_share_test');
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

    // Android's `Directory.systemTemp` is the hard-coded `/data/local/tmp`,
    // which is mode 0771 shell:shell — an app UID cannot create anything in
    // it, so staging there fails with errno 13 before the sheet ever opens.
    test('stages the copy in the app temp dir, never Directory.systemTemp',
        () async {
      await TcxFileManager.save(7, '<TrainingCenterDatabase/>');
      await TcxFileManager.shareTcx(7, 'FTP4_Hillview_2026-08-12');

      final staged = share.calls.single.paths.single;
      expect(p.isWithin(appTemp.path, staged), isTrue,
          reason: 'staged at $staged, outside the app temp dir');
      expect(p.basename(staged), 'FTP4_Hillview_2026-08-12.tcx');
      expect(File(staged).readAsStringSync(), '<TrainingCenterDatabase/>');
    });

    test('forwards the iPad popover anchor', () async {
      await TcxFileManager.save(8, '<TrainingCenterDatabase/>');
      await TcxFileManager.shareTcx(8, 'FTP4_Ride',
          sharePositionOrigin: const Rect.fromLTWH(10, 20, 300, 400));

      expect(share.calls.single.origin, const Rect.fromLTWH(10, 20, 300, 400));
    });
  });
}
