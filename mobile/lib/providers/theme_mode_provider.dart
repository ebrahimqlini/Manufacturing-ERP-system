import 'package:flutter/material.dart';

import '../services/storage_service.dart';

/// App-wide light / dark / system theme selection, persisted in
/// [StorageService].
class ThemeModeProvider extends ChangeNotifier {
  ThemeModeProvider(this._storage) : _mode = _parse(_storage.getThemeMode());

  final StorageService _storage;
  ThemeMode _mode;

  ThemeMode get themeMode => _mode;

  Future<void> setThemeMode(ThemeMode mode) async {
    if (mode == _mode) return;
    _mode = mode;
    await _storage.saveThemeMode(mode.name);
    notifyListeners();
  }

  static ThemeMode _parse(String? value) {
    for (final mode in ThemeMode.values) {
      if (mode.name == value) return mode;
    }
    return ThemeMode.system;
  }
}
