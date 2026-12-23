import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mysecrets/access/biometric_port.dart';
import 'package:mysecrets/access/gate_controller.dart';
import 'package:mysecrets/access/pin_service.dart';

import '../vault/keys/in_memory_key_store.dart';
import 'fakes.dart';

void main() {
  late InMemoryKeyStore keyStore;
  late InMemoryQuickUnlockStore quickUnlockStore;
  late DateTime now;
  final dek = Uint8List.fromList(List.filled(32, 7));

  GateController newGate(
          [BiometricResult biometric = BiometricResult.success]) =>
      GateController(
        pinService: PinService(),
        keyStore: keyStore,
        quickUnlockStore: quickUnlockStore,
        biometricPort: StubBiometricPort(results: [biometric]),
        now: () => now,
      );

  setUp(() {
    keyStore = InMemoryKeyStore();
    quickUnlockStore = InMemoryQuickUnlockStore();
    now = DateTime.utc(2026, 1, 1);
  });

  test('the right PIN works again once the wait is over', () async {
    final gate = newGate();
    await gate.enrollQuickUnlock(pin: '654321', dek: dek);
    expect((await gate.unlockWithPin('000000')).retryAfterSeconds, 2);

    now = now.add(const Duration(seconds: 1));
    final early = await gate.unlockWithPin('654321');
    expect(early.unlocked, isFalse);
    expect(early.retryAfterSeconds, 1);

    now = now.add(const Duration(seconds: 1));
    expect((await gate.unlockWithPin('654321')).unlocked, isTrue);
    expect(await gate.pinRetryAfterSeconds(), 0);
  });

  test('the wait doubles with each wrong PIN up to 64 seconds', () async {
    final gate = newGate();
    await gate.enrollQuickUnlock(pin: '654321', dek: dek);
    final waits = <int>[];
    for (var i = 0; i < 8; i++) {
      final wait = (await gate.unlockWithPin('000000')).retryAfterSeconds;
      waits.add(wait);
      now = now.add(Duration(seconds: wait));
    }
    expect(waits, [2, 4, 8, 16, 32, 64, 64, 64]);
  });

  test('restarting the app does not reset the wait or the attempts', () async {
    final first = newGate();
    await first.enrollQuickUnlock(pin: '654321', dek: dek);
    await first.unlockWithPin('000000');

    final restarted = newGate();
    expect(await restarted.pinRetryAfterSeconds(), 2);
    now = now.add(const Duration(seconds: 2));
    expect((await restarted.unlockWithPin('000000')).retryAfterSeconds, 4);
  });

  test('moving the clock back never waits longer than the backoff', () async {
    final gate = newGate();
    await gate.enrollQuickUnlock(pin: '654321', dek: dek);
    await gate.unlockWithPin('000000');

    now = now.subtract(const Duration(days: 365));
    expect(await gate.pinRetryAfterSeconds(), 2);
    now = now.add(const Duration(seconds: 2));
    expect((await gate.unlockWithPin('654321')).unlocked, isTrue);
  });

  test('ten wrong PINs turn PIN entry off until it is reset', () async {
    var gate = newGate();
    await gate.enrollQuickUnlock(pin: '654321', dek: dek);
    for (var i = 0; i < 10; i++) {
      expect(await gate.isPinDisabled(), isFalse);
      await gate.unlockWithPin('000000');
      now = now.add(const Duration(days: 1));
    }

    gate = newGate();
    expect(await gate.isPinDisabled(), isTrue, reason: 'survives a restart');
    expect((await gate.unlockWithPin('654321')).unlocked, isFalse);

    expect((await gate.unlockWithBiometrics()).unlocked, isTrue);
    expect(await gate.isPinDisabled(), isFalse);
    expect((await gate.unlockWithPin('654321')).unlocked, isTrue);
  });

  test('biometrics are not blocked by wrong PINs and clear them', () async {
    final gate = newGate();
    await gate.enrollQuickUnlock(pin: '654321', dek: dek);
    await gate.unlockWithPin('000000');

    expect((await gate.unlockWithBiometrics()).unlocked, isTrue);
    expect(await gate.pinRetryAfterSeconds(), 0);
  });

  test('a cancelled biometric prompt is reported as such', () async {
    final decision =
        await newGate(BiometricResult.canceled).unlockWithBiometrics();
    expect(decision.unlocked, isFalse);
    expect(decision.biometric, BiometricResult.canceled);
  });

  test('disabling quick unlock removes the DEK copy and the PIN', () async {
    final gate = newGate();
    await gate.enrollQuickUnlock(pin: '654321', dek: dek);
    await gate.disableQuickUnlock();
    expect(await gate.hasQuickUnlock, isFalse);
    expect(await gate.hasPinEnrolled, isFalse);
    expect(await gate.retrieveDekForUnlock(), isNull);
  });
}
