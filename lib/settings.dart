import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What each person likes, kept on this phone.
class Settings extends ChangeNotifier {
  Settings(this._kept);
  final SharedPreferences _kept;

  /// Darken everything but a window shaped like the card, with its faint outline.
  bool get outline => _kept.getBool('outline') ?? true;
  set outline(bool on) => _set('outline', on);

  /// Take photos with Google's document scanner instead of the app's own camera.
  bool get scanner => _kept.getBool('scanner') ?? false;
  set scanner(bool on) => _set('scanner', on);

  void _set(String name, bool on) {
    _kept.setBool(name, on);
    notifyListeners();
  }
}
