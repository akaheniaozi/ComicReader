import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum TurnMode { scroll, forward, reverse }

/// 只影響正文顯示，不改系統亮度、原始檔案或應用主題。
class ReadingPreferences extends ChangeNotifier {
  ReadingPreferences(this._prefs) {
    final raw = _prefs.get(_key);
    if (raw is List<String> && raw.length >= 3) {
      _dim = (int.tryParse(raw[0]) ?? 0).clamp(0, 60);
      _warm = (int.tryParse(raw[1]) ?? 0).clamp(0, 30);
      _swipe = raw[2] != 'false';
      if (raw.length >= 13) _immersive = raw[12] != 'false';
      if (raw.length >= 12) {
        final value = int.tryParse(raw[11]);
        if (depths.contains(value)) _depth = value!;
      }
      if (raw.length >= 11) {
        _soft = raw[8] == 'true';
        _fill = raw[9] == 'true';
        _next = raw[10] == 'true';
      }
      if (raw.length >= 8) {
        _volume = raw[6] == 'true';
        _reverseVolume = raw[7] == 'true';
      }
      if (raw.length >= 6) {
        _mode =
            TurnMode.values.where((m) => m.name == raw[3]).firstOrNull ??
            TurnMode.scroll;
        _gap = (int.tryParse(raw[4]) ?? 0).clamp(0, 24);
        _counter = raw[5] == 'true';
      }
    }
  }
  static const _key = 'manga.view.v1';
  final SharedPreferences _prefs;
  static const depths = [0, 4, 8, 12];
  bool _immersive = true;
  bool get immersive => _immersive;
  int _depth = 8;
  int get depth => _depth;
  int _dim = 0;
  int _warm = 0;
  bool _swipe = true;
  TurnMode _mode = TurnMode.scroll;
  int _gap = 0;
  bool _counter = false;
  bool _volume = false, _reverseVolume = false;
  bool _soft = false, _fill = false, _next = false;
  bool get soft => _soft;
  bool get fill => _fill;
  bool get next => _next;
  bool get volume => _volume;
  bool get reverseVolume => _reverseVolume;
  TurnMode get mode => _mode;
  int get gap => _gap;
  bool get counter => _counter;
  int get dim => _dim;
  int get warm => _warm;
  bool get swipe => _swipe;

  void preview({
    bool? immersive,
    int? depth,
    int? dim,
    int? warm,
    bool? swipe,
    TurnMode? mode,
    int? gap,
    bool? counter,
    bool? soft,
    bool? fill,
    bool? next,
    bool? volume,
    bool? reverseVolume,
  }) {
    if (depth != null && depths.contains(depth)) _depth = depth;
    _immersive = immersive ?? _immersive;
    _dim = (dim ?? _dim).clamp(0, 60);
    _warm = (warm ?? _warm).clamp(0, 30);
    _swipe = swipe ?? _swipe;
    _mode = mode ?? _mode;
    _gap = (gap ?? _gap).clamp(0, 24);
    _counter = counter ?? _counter;
    _volume = volume ?? _volume;
    _reverseVolume = reverseVolume ?? _reverseVolume;
    _soft = soft ?? _soft;
    _fill = fill ?? _fill;
    _next = next ?? _next;
    notifyListeners();
  }

  Future<bool> save() => _prefs.setStringList(_key, [
    '$_dim',
    '$_warm',
    '$_swipe',
    _mode.name,
    '$_gap',
    '$_counter',
    '$_volume',
    '$_reverseVolume',
    '$_soft',
    '$_fill',
    '$_next',
    '$_depth',
    '$_immersive',
  ]);
}
