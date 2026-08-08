import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:http/http.dart' as http;

class StravaService {
  static const _storage = FlutterSecureStorage();

  static const _keyAccessToken = 'strava_access_token';
  static const _keyRefreshToken = 'strava_refresh_token';
  static const _keyExpiresAt = 'strava_expires_at';

  static const _redirectUri = 'ftp4://ftp4.app/callback';
  static const _loopbackRedirectUri = 'http://localhost';
  static const _authUrl = 'https://www.strava.com/oauth/authorize';
  static const _tokenUrl = 'https://www.strava.com/oauth/token';
  static const _uploadUrl = 'https://www.strava.com/api/v3/uploads';

  static String get _clientId => dotenv.env['STRAVA_CLIENT_ID'] ?? '';
  static String get _clientSecret => dotenv.env['STRAVA_CLIENT_SECRET'] ?? '';

  // ── Token checks ──

  static Future<bool> get isLinked async {
    final token = await _storage.read(key: _keyAccessToken);
    return token != null && token.isNotEmpty;
  }

  static Future<String?> get accessToken async {
    final expiresStr = await _storage.read(key: _keyExpiresAt);
    final expiresAt = int.tryParse(expiresStr ?? '') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    if (now >= expiresAt) {
      return _refreshToken();
    }
    return _storage.read(key: _keyAccessToken);
  }

  // ── OAuth Authorization Code flow ──

  /// Build the authorization URL for a given redirect URI. Exposed so the
  /// Linux paste-the-code fallback can open it via url_launcher.
  static Uri authorizationUrl({String? redirectUri}) {
    return Uri.parse(_authUrl).replace(queryParameters: {
      'client_id': _clientId,
      'redirect_uri': redirectUri ?? _redirectUri,
      'response_type': 'code',
      'scope': 'activity:write,read',
      'approval_prompt': 'auto',
    });
  }

  static void _ensureCredentials() {
    if (_clientId.isEmpty || _clientSecret.isEmpty) {
      throw Exception(
        'Strava credentials not configured. '
        'Set STRAVA_CLIENT_ID and STRAVA_CLIENT_SECRET in .env',
      );
    }
  }

  /// Launch the OAuth browser flow. On Android/iOS/macOS this uses the
  /// `ftp4://ftp4.app/callback` custom scheme; on Linux (where custom-scheme
  /// callbacks aren't practical) it falls back to an `http://localhost`
  /// loopback callback. If this throws on Linux, the UI should offer a
  /// paste-the-code dialog built on [authorizationUrl] + [exchangeCode].
  static Future<bool> launchOAuth() async {
    _ensureCredentials();

    final useLoopback = Platform.isLinux;
    final redirectUri = useLoopback ? _loopbackRedirectUri : _redirectUri;

    final resultUrl = await FlutterWebAuth2.authenticate(
      url: authorizationUrl(redirectUri: redirectUri).toString(),
      callbackUrlScheme: useLoopback ? 'http' : 'ftp4',
    );

    final code = Uri.parse(resultUrl).queryParameters['code'];
    if (code == null || code.isEmpty) return false;

    return exchangeCode(code, redirectUri: redirectUri);
  }

  /// Exchange an authorization code for tokens. Public so the manual
  /// paste-the-code fallback can call it directly.
  static Future<bool> exchangeCode(String code, {String? redirectUri}) async {
    _ensureCredentials();
    final response = await http.post(
      Uri.parse(_tokenUrl),
      body: {
        'client_id': _clientId,
        'client_secret': _clientSecret,
        'code': code,
        'grant_type': 'authorization_code',
      },
    );

    if (response.statusCode != 200) return false;

    final json = jsonDecode(response.body);
    await _saveTokens(
      accessToken: json['access_token'],
      refreshToken: json['refresh_token'],
      expiresAt: json['expires_at'],
    );
    return true;
  }

  // ── Token refresh ──

  static Future<String?> _refreshToken() async {
    final refresh = await _storage.read(key: _keyRefreshToken);
    if (refresh == null) return null;

    final response = await http.post(
      Uri.parse(_tokenUrl),
      body: {
        'client_id': _clientId,
        'client_secret': _clientSecret,
        'refresh_token': refresh,
        'grant_type': 'refresh_token',
      },
    );

    if (response.statusCode != 200) return null;

    final json = jsonDecode(response.body);
    await _saveTokens(
      accessToken: json['access_token'],
      refreshToken: json['refresh_token'],
      expiresAt: json['expires_at'],
    );
    return json['access_token'];
  }

  // ── Token persistence (secure storage) ──

  static Future<void> _saveTokens({
    required String accessToken,
    required String refreshToken,
    required int expiresAt,
  }) async {
    await _storage.write(key: _keyAccessToken, value: accessToken);
    await _storage.write(key: _keyRefreshToken, value: refreshToken);
    await _storage.write(key: _keyExpiresAt, value: expiresAt.toString());
  }

  static Future<void> clearTokens() async {
    await _storage.delete(key: _keyAccessToken);
    await _storage.delete(key: _keyRefreshToken);
    await _storage.delete(key: _keyExpiresAt);
  }

  // ── Upload TCX ──

  /// Upload a TCX file as a virtual ride and poll for processing status.
  ///
  /// Returns the Strava activity id when processing finished in time, or
  /// null when the upload was accepted but still processing (treated as
  /// success, optimistically). Throws on upload rejection or processing
  /// errors (e.g. duplicate activity).
  static Future<int?> uploadTcx({
    required String tcxContent,
    required String activityName,
  }) async {
    final token = await accessToken;
    if (token == null) {
      throw Exception('Not authenticated with Strava');
    }

    final request = http.MultipartRequest('POST', Uri.parse(_uploadUrl))
      ..headers['Authorization'] = 'Bearer $token'
      ..fields['data_type'] = 'tcx'
      ..fields['sport_type'] = 'VirtualRide'
      ..fields['trainer'] = '1'
      ..fields['name'] = activityName
      ..fields['description'] = 'Uploaded from FTP4'
      ..files.add(http.MultipartFile.fromString(
        'file',
        tcxContent,
        filename: '${activityName.replaceAll(' ', '_')}.tcx',
      ));

    final streamed = await request.send();
    final response = await http.Response.fromStream(streamed);

    if (response.statusCode != 201) {
      throw Exception(
          'Strava upload failed (${response.statusCode}): ${response.body}');
    }

    final json = jsonDecode(response.body);
    final uploadId = json['id'] as int;
    return _pollUploadStatus(uploadId, token);
  }

  /// Poll GET /uploads/{id} up to 5 times, every 2 seconds:
  /// `error` non-null → surface it; `activity_id` non-null → success;
  /// otherwise accept optimistically (returns null).
  static Future<int?> _pollUploadStatus(int uploadId, String token) async {
    for (var i = 0; i < 5; i++) {
      await Future.delayed(const Duration(seconds: 2));
      try {
        final resp = await http.get(
          Uri.parse('$_uploadUrl/$uploadId'),
          headers: {'Authorization': 'Bearer $token'},
        );
        if (resp.statusCode != 200) continue;

        final json = jsonDecode(resp.body);
        final error = json['error'];
        if (error != null) {
          throw Exception('Strava processing error: $error');
        }
        final activityId = json['activity_id'];
        if (activityId != null) return activityId as int;
      } on Exception catch (e) {
        if (e.toString().contains('Strava processing error')) rethrow;
        // transient network issue while polling: keep trying
      }
    }
    return null; // still processing — accept optimistically
  }
}
