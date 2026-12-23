import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysecrets/access/auto_lock_service.dart';

void main() {
  late int locks;
  late AutoLockService service;
  late DateTime now;

  // Must be called inside testWidgets so timers use the fake clock.
  void start() {
    locks = 0;
    now = DateTime.utc(2026);
    service = AutoLockService(
        inactivity: const Duration(seconds: 60),
        onLock: (_) => locks++,
        now: () => now);
    addTearDown(service.dispose);
  }

  testWidgets('losing focus does not lock, leaving the screen does',
      (tester) async {
    start();
    service.didChangeAppLifecycleState(AppLifecycleState.inactive);
    expect(locks, 0,
        reason: 'permission dialogs and the biometric prompt are inactive');
    service.didChangeAppLifecycleState(AppLifecycleState.hidden);
    expect(locks, 1);
  });

  testWidgets('activity postpones the inactivity lock', (tester) async {
    start();
    service.touch();
    await tester.pump(const Duration(seconds: 59));
    service.touch();
    await tester.pump(const Duration(seconds: 59));
    expect(locks, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(locks, 1);
  });

  testWidgets('a system screen does not lock while it is open',
      (tester) async {
    start();
    final picker = Completer<int>();
    final result = service.runExternalTask(() => picker.future);
    service.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 90));
    expect(locks, 0);

    picker.complete(5);
    expect(await result, 5);
    service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 10));
    expect(locks, 0);

    service.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(locks, 1, reason: 'normal locking is back');
    service.disarm();
  });

  // Timers stop while the phone sleeps; only the wall clock advances.
  testWidgets('a system screen that outlived its limit during sleep locks',
      (tester) async {
    start();
    final picker = Completer<int>();
    unawaited(service.runExternalTask(() => picker.future));
    service.didChangeAppLifecycleState(AppLifecycleState.paused);
    now = now.add(const Duration(hours: 1));
    service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(locks, 1);
    picker.complete(1);
    await tester.pump(const Duration(minutes: 5));
    expect(locks, 1);
  });

  testWidgets('a result that arrives after the limit locks', (tester) async {
    start();
    final picker = Completer<int>();
    final result = service.runExternalTask(() => picker.future);
    service.didChangeAppLifecycleState(AppLifecycleState.paused);
    now = now.add(const Duration(hours: 1));
    picker.complete(1);
    await result;
    expect(locks, 1);
    service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(const Duration(minutes: 5));
    expect(locks, 1);
  });

  testWidgets('a touch after sleeping past the idle limit locks',
      (tester) async {
    start();
    service.touch();
    now = now.add(const Duration(hours: 1));
    service.touch();
    expect(locks, 1);
    service.disarm();
  });

  testWidgets('a system screen left open too long locks', (tester) async {
    start();
    final picker = Completer<int>();
    unawaited(service.runExternalTask(() => picker.future));
    service.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump(AutoLockService.externalTaskLimit);
    expect(locks, 1);
  });

  testWidgets('locks when the app never comes back after the system screen',
      (tester) async {
    start();
    service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    final picker = Completer<int>();
    final result = service.runExternalTask(() => picker.future);
    service.didChangeAppLifecycleState(AppLifecycleState.paused);
    picker.complete(1);
    await result;
    await tester.pump(const Duration(seconds: 5));
    expect(locks, 1);
  });
}
