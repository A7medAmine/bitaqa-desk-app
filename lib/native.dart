import 'package:flutter/services.dart';

/// The Kotlin side of the app, see MainActivity.kt.
abstract final class Native {
  static const _channel = MethodChannel('bitaqa');

  /// Called when the Wi-Fi comes or goes.
  static void onNetwork(void Function() then) => _channel.setMethodCallHandler((_) async => then());

  /// Upright JPEG of what is inside [rect] (fractions of the preview, whose height / width is [aspect]), or of the
  /// whole photo, with a small copy to show. [clear]: stronger contrast. [margin]: a dark edge around a card that was
  /// cut out exactly, because the PC looks for its outline. The file is deleted.
  static Future<(Uint8List, Uint8List)> photo(String path, {Rect? rect, double aspect = 1, bool clear = false, bool margin = false}) async {
    final r = await _channel.invokeMapMethod<String, Uint8List>('photo', {
      'path': path,
      'aspect': aspect,
      'clear': clear,
      'margin': margin,
      'rect': rect == null ? null : [rect.left, rect.top, rect.right, rect.bottom],
    });
    return (r!['photo']!, r['thumb']!);
  }

  static Future<String?> qr(Uint8List bytes, int stride, int width, int height) =>
      _channel.invokeMethod('qr', {'bytes': bytes, 'stride': stride, 'width': width, 'height': height});

  /// May the app use the camera? Doesn't ask.
  static Future<bool> allowed() async => await _channel.invokeMethod<bool>('allowed') ?? false;

  static Future<void> clean() => _channel.invokeMethod('clean');
  static Future<void> route(bool wifi) => _channel.invokeMethod('route', wifi);
  static Future<void> settings() => _channel.invokeMethod('settings');
}
