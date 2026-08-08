/// Pure-Dart stub of package:desktop_webview_window (see pubspec.yaml for why).
///
/// Mirrors the API surface that flutter_web_auth_2's webview path touches.
/// [WebviewWindow.isWebviewAvailable] always answers false, so callers take
/// their no-webview fallback and nothing here is ever really used.
library;

import 'dart:async';

typedef OnUrlRequestCallback = bool Function(String url);
typedef OnHistoryChangedCallback = void Function(
    bool canGoBack, bool canGoForward);
typedef OnWebMessageReceivedCallback = void Function(String message);

class CreateConfiguration {
  final int windowWidth;
  final int windowHeight;
  final int windowPosX;
  final int windowPosY;
  final String title;
  final int titleBarHeight;
  final int titleBarTopPadding;
  final String userDataFolderWindows;
  final bool useWindowPositionAndSize;
  final bool openMaximized;

  const CreateConfiguration({
    this.windowWidth = 1280,
    this.windowHeight = 720,
    this.windowPosX = 0,
    this.windowPosY = 0,
    this.title = "",
    this.titleBarHeight = 40,
    this.titleBarTopPadding = 0,
    this.userDataFolderWindows = 'webview_window_WebView2',
    this.useWindowPositionAndSize = false,
    this.openMaximized = false,
  });
}

class Webview {
  Future<void> get onClose => Future.value();

  void launch(String url, {bool triggerOnUrlRequestEvent = true}) {}

  void setOnUrlRequestCallback(OnUrlRequestCallback? callback) {}

  void setOnHistoryChangedCallback(OnHistoryChangedCallback? callback) {}

  void addOnWebMessageReceivedCallback(OnWebMessageReceivedCallback callback) {}

  void removeOnWebMessageReceivedCallback(
      OnWebMessageReceivedCallback callback) {}

  void reload() {}

  void back() {}

  void forward() {}

  void stop() {}

  void close() {}
}

class WebviewWindow {
  /// Always false: this stub ships no webview, so flutter_web_auth_2 falls
  /// through to its no-webview error path and the app's own OAuth fallback.
  static Future<bool> isWebviewAvailable() async => false;

  static Future<Webview> create(
      {CreateConfiguration configuration = const CreateConfiguration()}) {
    throw StateError(
        'desktop_webview_window stub: no webview available on this platform');
  }

  static Future<void> clearAll(
      {String userDataFolderWindows = 'webview_window_WebView2'}) async {}
}
