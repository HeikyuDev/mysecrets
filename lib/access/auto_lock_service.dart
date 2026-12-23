import 'dart:async';

import 'package:flutter/widgets.dart';

enum LockReason {
  /// The app left the screen.
  background,

  /// Nothing was touched or typed for a while.
  inactivity,
}

/// Locks when the app leaves the screen and after a period of inactivity.
///
/// `touch()` resets the inactivity timer; the app wires it to pointer events
/// and text input. The `inactive` state is ignored on purpose: Android reports
/// it for the notification shade, permission dialogs and the biometric prompt.
///
/// Timers stop while the phone sleeps, so every limit is also a wall-clock
/// deadline that is checked when the app comes back.
class AutoLockService with WidgetsBindingObserver {
  /// How long a system screen (file picker) may keep the vault open.
  static const Duration externalTaskLimit = Duration(minutes: 2);
  static const Duration _returnGrace = Duration(seconds: 5);

  final Duration inactivity;
  final void Function(LockReason reason) onLock;

  /// False while there is nothing to lock; activity is ignored then.
  final bool Function() isOpen;
  final DateTime Function() _now;

  Timer? _idleTimer;
  DateTime? _idleDeadline;
  _ExternalTask? _external;
  bool _inBackground = false;

  AutoLockService({
    required this.inactivity,
    required this.onLock,
    this.isOpen = _alwaysOpen,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    WidgetsBinding.instance.addObserver(this);
  }

  static bool _alwaysOpen() => true;

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    disarm();
    _external?.timer?.cancel();
  }

  void touch() {
    if (_external != null || !isOpen()) return;
    if (_passed(_idleDeadline)) {
      _lock(LockReason.inactivity);
      return;
    }
    _idleTimer?.cancel();
    _idleDeadline = _now().add(inactivity);
    _idleTimer = Timer(inactivity, () => _lock(LockReason.inactivity));
  }

  /// Stops the inactivity limit, once there is nothing left to lock.
  void disarm() {
    _idleTimer?.cancel();
    _idleDeadline = null;
  }

  /// Keeps the vault open while [task] shows a system screen over the app,
  /// for at most [externalTaskLimit].
  Future<T> runExternalTask<T>(Future<T> Function() task) async {
    disarm();
    _external?.timer?.cancel();
    final current = _external = _ExternalTask();
    _limit(current, externalTaskLimit);
    try {
      return await task();
    } finally {
      if (identical(_external, current)) {
        if (_passed(current.deadline)) {
          _expire();
        } else if (_inBackground) {
          // The result arrives slightly before the app is resumed.
          current.finished = true;
          _limit(current, _returnGrace);
        } else {
          _endExternal();
        }
      }
    }
  }

  void _limit(_ExternalTask task, Duration limit) {
    task.timer?.cancel();
    task.deadline = _now().add(limit);
    task.timer = Timer(limit, _expire);
  }

  void _endExternal() {
    _external?.timer?.cancel();
    _external = null;
    touch();
  }

  void _expire() {
    _external?.timer?.cancel();
    _external = null;
    _lock(LockReason.background);
  }

  void _lock(LockReason reason) {
    disarm();
    onLock(reason);
  }

  bool _passed(DateTime? deadline) =>
      deadline != null && !_now().isBefore(deadline);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _inBackground = true;
        if (_external == null) _lock(LockReason.background);
      case AppLifecycleState.resumed:
        _inBackground = false;
        final external = _external;
        if (external == null) {
          if (_passed(_idleDeadline)) _lock(LockReason.inactivity);
        } else if (_passed(external.deadline)) {
          _expire();
        } else if (external.finished) {
          _endExternal();
        }
      case AppLifecycleState.inactive:
        break;
    }
  }
}

class _ExternalTask {
  Timer? timer;
  DateTime? deadline;
  bool finished = false;
}
