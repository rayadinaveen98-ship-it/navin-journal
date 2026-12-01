import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

@immutable
class LocalPreferences {
  const LocalPreferences({this.appearance = ThemeMode.system, this.textSize = 18,
    this.reduceMotion = false});
  final ThemeMode appearance;
  final double textSize;
  final bool reduceMotion;

  static const allowedSizes = [16.0, 18.0, 20.0, 22.0];
  factory LocalPreferences.fromMap(Map<Object?, Object?> map) {
    final mode = ThemeMode.values.singleWhere((m) => m.name == map['appearance']);
    final size = map['textSize'];
    final motion = map['reduceMotion'];
    if (size is! num || !allowedSizes.contains(size.toDouble()) || motion is! bool) {
      throw const FormatException('Invalid display preferences');
    }
    return LocalPreferences(appearance: mode, textSize: size.toDouble(), reduceMotion: motion);
  }
  Map<String, Object> toMap() => {'appearance': appearance.name,
    'textSize': textSize.toInt(), 'reduceMotion': reduceMotion};
  LocalPreferences copyWith({ThemeMode? appearance, double? textSize, bool? reduceMotion}) =>
    LocalPreferences(appearance: appearance ?? this.appearance,
      textSize: textSize ?? this.textSize, reduceMotion: reduceMotion ?? this.reduceMotion);
  bool matches(LocalPreferences other) => appearance == other.appearance &&
    textSize == other.textSize && reduceMotion == other.reduceMotion;
}

abstract interface class PreferencesPort {
  Future<LocalPreferences> read();
  Future<void> write(LocalPreferences value);
}

/// Only nonsecret display enums are permitted by this bridge.
class AndroidPreferencesPort implements PreferencesPort {
  static const _channel = MethodChannel('navin_journal/consumer_preferences_v1');
  @override
  Future<LocalPreferences> read() async {
    final map = await _channel.invokeMapMethod<Object?, Object?>('read');
    if (map == null) throw StateError('Preferences unavailable');
    return LocalPreferences.fromMap(map);
  }
  @override
  Future<void> write(LocalPreferences value) => _channel.invokeMethod<void>('write', value.toMap());
}

class PreferencesController extends ChangeNotifier {
  PreferencesController(this._port);
  final PreferencesPort _port;
  LocalPreferences _value = const LocalPreferences();
  LocalPreferences get value => _value;
  bool _busy = false, _available = false, _disposed = false;
  bool get busy => _busy;
  bool get available => _available;
  String? _error;
  String? get error => _error;
  void _notify() { if (!_disposed) notifyListeners(); }

  Future<void> reload() async {
    if (_busy || _disposed) return;
    _busy = true; _notify();
    try {
      final current = await _port.read();
      if (_disposed) return;
      _value = current; _available = true; _error = null;
    } catch (_) {
      _available = false;
      _error = 'Display preferences could not be read. Check again before changing them.';
    } finally { _busy = false; _notify(); }
  }

  Future<void> update(LocalPreferences next) async {
    if (_busy || !_available || _disposed || next.matches(_value)) return;
    _busy = true; _error = null; _notify();
    try {
      await _port.write(next);
      final confirmed = await _port.read();
      if (_disposed) return;
      if (!confirmed.matches(next)) throw StateError('Preference readback mismatch');
      _value = confirmed;
    } catch (_) {
      // Unknown acknowledgement: do not display the requested setting as saved.
      _available = false;
      _error = 'Change not confirmed. Check the saved preferences before retrying.';
    } finally { _busy = false; _notify(); }
  }
  @override
  void dispose() { _disposed = true; super.dispose(); }
}
