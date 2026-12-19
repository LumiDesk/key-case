import 'dart:async';

import 'package:flutter/foundation.dart';

/// 全应用唯一的秒级时钟。
///
/// 令牌列表与详情共用同一个 ticker：每行各自起 Timer 会让几十行在后台持续调度，
/// 既费电又难对齐。行内只监听 [seconds]，验证码按时间片边界自然刷新。
class OtpClock {
  OtpClock({DateTime Function()? now}) : _now = now ?? DateTime.now {
    seconds = ValueNotifier<int>(_now().millisecondsSinceEpoch ~/ 1000);
    _start();
  }

  final DateTime Function() _now;
  Timer? _ticker;
  bool _paused = false;
  bool _disposed = false;

  /// 当前 Unix 秒。同一秒内不会重复通知。
  late final ValueNotifier<int> seconds;

  /// 当前时间，供需要 Date 的调用方使用（每秒更新一次）。
  DateTime get now =>
      DateTime.fromMillisecondsSinceEpoch(seconds.value * 1000, isUtc: false);

  void _start() {
    if (_disposed) return;
    _ticker?.cancel();
    _paused = false;
    _tick();
    _scheduleNext();
  }

  /// 对齐到下一个整秒边界，避免定时器相位让过期验证码继续显示近一秒。
  void _scheduleNext() {
    if (_paused || _disposed) return;
    final milliseconds = _now().millisecondsSinceEpoch;
    final intoSecond = ((milliseconds % 1000) + 1000) % 1000;
    _ticker = Timer(Duration(milliseconds: 1000 - intoSecond), () {
      if (_paused || _disposed) return;
      _tick();
      _scheduleNext();
    });
  }

  void _tick() {
    final next = _now().millisecondsSinceEpoch ~/ 1000;
    if (next != seconds.value) {
      seconds.value = next;
    }
  }

  /// 应用进入后台/锁屏时暂停；恢复时补一次 tick，避免倒计时停在旧值。
  void pause() {
    _paused = true;
    _ticker?.cancel();
    _ticker = null;
  }

  void resume() {
    if (_disposed || !_paused) return;
    _start();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _ticker?.cancel();
    _ticker = null;
    seconds.dispose();
  }
}
