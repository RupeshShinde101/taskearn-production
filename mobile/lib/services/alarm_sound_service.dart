import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Plays and stops the device alarm tone via the Android native
/// `workmate4u/alarm_tone` MethodChannel while a 10-second helper offer
/// popup is actively awaiting response.
class AlarmSoundService {
  AlarmSoundService._();

  static const MethodChannel _channel = MethodChannel('workmate4u/alarm_tone');
  static bool _playing = false;

  /// Optional test hook to observe alarm playback in widget/unit tests.
  @visibleForTesting
  static void Function(bool active)? debugAlarmStateHook;

  static bool get isPlaying => _playing;

  static Future<void> startAlarm() async {
    if (_playing) return;
    _playing = true;
    debugAlarmStateHook?.call(true);
    try {
      await _channel.invokeMethod<void>('startAlarm');
    } catch (_) {
      // Safe no-op on non-Android targets or widget test bindings.
    }
  }

  static Future<void> stopAlarm() async {
    if (!_playing) return;
    _playing = false;
    debugAlarmStateHook?.call(false);
    try {
      await _channel.invokeMethod<void>('stopAlarm');
    } catch (_) {
      // Safe no-op on non-Android targets or widget test bindings.
    }
  }
}
