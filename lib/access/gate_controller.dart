import 'dart:math';

import 'package:flutter/foundation.dart';

import '../vault/keys/vault_key_store.dart';
import 'biometric_port.dart';
import 'pin_service.dart';
import 'quick_unlock_store.dart';

class GateDecision {
  final bool unlocked;
  final int retryAfterSeconds;

  /// PIN entry is off until the passphrase or biometrics are used.
  final bool pinDisabled;

  /// Outcome of the platform prompt; null for PIN attempts.
  final BiometricResult? biometric;

  const GateDecision(
      {required this.unlocked, this.retryAfterSeconds = 0,
      this.pinDisabled = false,
      this.biometric});
}

class GateController {
  final PinService pinService;
  final VaultKeyStore keyStore;
  final QuickUnlockStore quickUnlockStore;
  final BiometricPort biometricPort;
  final DateTime Function() _now;

  int _failedAttempts = 0;
  int _blockedUntilMs = 0;
  bool _lockoutLoaded = false;
  bool _busy = false;

  GateController({
    required this.pinService,
    required this.keyStore,
    required this.quickUnlockStore,
    required this.biometricPort,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  Future<bool> get hasPinEnrolled =>
      keyStore.load(VaultKeyStore.pinHashKey).then((v) => v != null);

  Future<bool> get hasQuickUnlock => quickUnlockStore.isEnrolled;

  Future<bool> get canUseBiometrics => biometricPort.canUseBiometrics();

  /// Seconds until another PIN attempt is accepted; 0 when allowed now.
  Future<int> pinRetryAfterSeconds() async {
    await _loadLockout();
    if (_failedAttempts == 0) return 0;
    final nowMs = _now().millisecondsSinceEpoch;
    final maxWaitMs = _backoffSeconds * 1000;
    if (_blockedUntilMs - nowMs > maxWaitMs) {
      // The device clock moved backwards: restart the wait instead of
      // blocking until the old wall-clock time comes around again.
      _blockedUntilMs = nowMs + maxWaitMs;
      await _saveLockout();
    }
    return max(0, ((_blockedUntilMs - nowMs) / 1000).ceil());
  }

  /// Also bounds how far moving the clock forward can help guess a PIN.
  static const int maxPinAttempts = 10;

  /// True after [maxPinAttempts] wrong PINs in a row, until [reset].
  Future<bool> isPinDisabled() async {
    await _loadLockout();
    return _failedAttempts >= maxPinAttempts;
  }

  int get _backoffSeconds => 1 << min(_failedAttempts, 6);

  /// Enrolls the PIN and stores a copy of the DEK in OS-encrypted storage,
  /// enabling biometric/PIN unlock for future sessions.
  Future<void> enrollQuickUnlock({
    required String pin,
    required Uint8List dek,
  }) async {
    await pinService.enroll(store: keyStore, pin: pin);
    await quickUnlockStore.enroll(dek);
    await reset();
  }

  Future<void> disableQuickUnlock() async {
    await quickUnlockStore.clear();
    await pinService.clear(store: keyStore);
    await reset();
  }

  Future<GateDecision> unlockWithBiometrics() async {
    if (_busy) return const GateDecision(unlocked: false);
    _busy = true;
    try {
      final result = await biometricPort.authenticate(
          reason: 'Unlock your mySecrets vault');
      if (result == BiometricResult.success) await reset();
      return GateDecision(
          unlocked: result == BiometricResult.success, biometric: result);
    } finally {
      _busy = false;
    }
  }

  Future<GateDecision> unlockWithPin(String pin) async {
    if (_busy) return const GateDecision(unlocked: false);
    _busy = true;
    try {
      if (await isPinDisabled()) {
        return const GateDecision(unlocked: false, pinDisabled: true);
      }
      final wait = await pinRetryAfterSeconds();
      if (wait > 0) {
        return GateDecision(unlocked: false, retryAfterSeconds: wait);
      }
      // Recorded before verifying, so killing the app mid-check cannot be
      // used to skip the backoff.
      await _recordFailure();
      if (await pinService.verify(store: keyStore, pin: pin)) {
        await reset();
        return const GateDecision(unlocked: true);
      }
      _blockedUntilMs = _now().millisecondsSinceEpoch + _backoffSeconds * 1000;
      await _saveLockout();
      return GateDecision(
        unlocked: false,
        retryAfterSeconds: await pinRetryAfterSeconds(),
        pinDisabled: await isPinDisabled(),
      );
    } finally {
      _busy = false;
    }
  }

  /// The DEK copy for VaultService. Only VaultController calls this, after a
  /// successful decision.
  Future<Uint8List?> retrieveDekForUnlock() => quickUnlockStore.retrieve();

  /// Forgets failed PIN attempts.
  Future<void> reset() async {
    _failedAttempts = 0;
    _blockedUntilMs = 0;
    _lockoutLoaded = true;
    await keyStore.delete(VaultKeyStore.pinLockoutKey);
  }

  Future<void> _recordFailure() async {
    _failedAttempts++;
    _blockedUntilMs = _now().millisecondsSinceEpoch + _backoffSeconds * 1000;
    await _saveLockout();
  }

  Future<void> _loadLockout() async {
    if (_lockoutLoaded) return;
    final raw = await keyStore.load(VaultKeyStore.pinLockoutKey);
    if (raw != null && raw.length == 12) {
      final data = ByteData.sublistView(raw);
      _failedAttempts = data.getUint32(0);
      _blockedUntilMs = data.getInt64(4);
    }
    _lockoutLoaded = true;
  }

  Future<void> _saveLockout() {
    final data = ByteData(12)
      ..setUint32(0, _failedAttempts)
      ..setInt64(4, _blockedUntilMs);
    return keyStore.save(
        VaultKeyStore.pinLockoutKey, data.buffer.asUint8List());
  }
}
