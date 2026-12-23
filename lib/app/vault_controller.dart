import 'dart:async';

import 'package:flutter/foundation.dart';

import '../access/auto_lock_service.dart';
import '../access/biometric_port.dart';
import '../access/gate_controller.dart';
import '../access/pin_service.dart';
import '../access/quick_unlock_store.dart';
import '../data/vault_database.dart' hide Credential;
import '../reminders/os_notifier.dart';
import '../reminders/reminder_service.dart';
import '../vault/credential.dart';
import '../vault/crypto/vault_cipher.dart';
import '../vault/export/vault_export_service.dart';
import '../vault/keys/key_manager.dart';
import '../vault/keys/secure_key_store.dart';
import '../vault/vault_service.dart';
import 'backup_file_port.dart';

enum AppPhase { loading, failed, needsSetup, enrollingGate, locked, unlocked }

class WrongPassphraseException implements Exception {
  @override
  String toString() => 'Wrong master passphrase';
}

class QuickUnlockUnavailableException implements Exception {
  @override
  String toString() => 'Quick unlock is no longer available';
}

class VaultController extends ChangeNotifier {
  final VaultService vault;
  final VaultDatabase db;
  final GateController gate;
  final ReminderService reminders;
  final BackupFilePort backupFiles;

  /// Set by the app widget; null in tests that do not need auto-lock.
  AutoLockService? autoLock;

  Timer? _recheckTimer;
  bool _disposed = false;

  /// Bumped by every [lock]. Async work compares it to detect that the vault
  /// was locked while it was running, and then discards its result.
  int _lockEpoch = 0;

  AppPhase phase = AppPhase.loading;
  List<Credential> credentials = const [];
  int unreadableCount = 0;
  bool quickUnlockEnrolled = false;
  bool biometricsAvailable = false;

  /// Set when the lock screen should open the biometric prompt by itself:
  /// on app start and after leaving the app, not after locking on screen.
  bool _offerBiometrics = false;

  /// Consumes the pending automatic prompt, so it can never repeat in a loop.
  bool takeBiometricOffer() {
    final offer = _offerBiometrics && biometricsAvailable;
    _offerBiometrics = false;
    return offer;
  }

  /// Returns a check that stays true until the vault is next locked. Screens
  /// use it after every await: a closed screen is still `mounted` until the
  /// next frame, and by then the lock screen is on top.
  bool Function() watchSession() {
    final epoch = _lockEpoch;
    return () => phase == AppPhase.unlocked && epoch == _lockEpoch;
  }

  VaultController({
    required this.vault,
    required this.db,
    required this.gate,
    ReminderService? reminders,
    this.backupFiles = const SystemBackupFilePort(),
  }) : reminders = reminders ?? ReminderService(notifier: OsNotifier());

  static VaultController create() {
    final store = SecureKeyStore();
    final db = VaultDatabase.open();
    return VaultController(
      vault: VaultService(keyManager: KeyManager(store), db: db),
      db: db,
      gate: GateController(
        pinService: PinService(),
        keyStore: store,
        quickUnlockStore: SecureQuickUnlockStore(),
        biometricPort: LocalAuthBiometricPort(),
      ),
    );
  }

  /// Resolves the first screen. Safe to call again after a failure.
  Future<void> bootstrap() async {
    if (phase == AppPhase.failed) _setPhase(AppPhase.loading);
    try {
      final (initialized, enrolled, biometrics) = await (
        vault.isBackendInitialized(),
        gate.hasQuickUnlock,
        gate.canUseBiometrics,
      ).wait;
      quickUnlockEnrolled = enrolled;
      biometricsAvailable = biometrics;
      _offerBiometrics = initialized;
      _setPhase(initialized ? AppPhase.locked : AppPhase.needsSetup);
    } catch (e) {
      debugPrint('Bootstrap failed: ${e.runtimeType}');
      _setPhase(AppPhase.failed);
    }
  }

  Future<void> setup({required String masterPassphrase}) async {
    final epoch = _lockEpoch;
    await vault.setup(masterPassphrase: masterPassphrase);
    if (epoch != _lockEpoch) {
      vault.lock();
      _setPhase(AppPhase.locked);
      return;
    }
    _setPhase(AppPhase.enrollingGate);
  }

  /// Enrolls PIN (+optional biometric) quick unlock using the DEK exposed by
  /// an already-unlocked vault.
  Future<void> enrollGate({required String pin}) async {
    final epoch = _lockEpoch;
    await _enroll(pin);
    if (epoch != _lockEpoch) {
      _notify();
      return;
    }
    await _enterUnlocked(epoch);
  }

  /// Continues with the master passphrase as the only way to unlock.
  Future<void> skipGateEnrollment() => _enterUnlocked(_lockEpoch);

  /// Sets or replaces the PIN. Throws [WrongPassphraseException].
  Future<void> changePin(
      {required String masterPassphrase, required String pin}) async {
    await _requirePassphrase(masterPassphrase);
    await _enroll(pin);
    _notify();
  }

  Future<void> disableQuickUnlock() async {
    await gate.disableQuickUnlock();
    quickUnlockEnrolled = false;
    _notify();
  }

  Future<void> _enroll(String pin) async {
    final dek = vault.exposeDek();
    try {
      await gate.enrollQuickUnlock(pin: pin, dek: dek);
      quickUnlockEnrolled = true;
    } finally {
      dek.fillRange(0, dek.length, 0);
    }
  }

  /// Throws [VaultLockedException] when the app was locked during the check
  /// and [QuickUnlockUnavailableException] when the stored key is gone.
  Future<GateDecision> unlockWithPin(String pin) =>
      _unlockThroughGate(() => gate.unlockWithPin(pin));

  /// Like [unlockWithPin]. Some devices show the prompt as a full screen,
  /// which sends the app to the background: that must not count as leaving.
  Future<GateDecision> unlockWithBiometrics() => _unlockThroughGate(() =>
      autoLock?.runExternalTask(gate.unlockWithBiometrics) ??
      gate.unlockWithBiometrics());

  Future<GateDecision> _unlockThroughGate(
      Future<GateDecision> Function() verify) async {
    final epoch = _lockEpoch;
    final decision = await verify();
    if (!decision.unlocked) return decision;
    if (epoch != _lockEpoch) throw VaultLockedException();
    final dek = await gate.retrieveDekForUnlock();
    if (dek == null) throw QuickUnlockUnavailableException();
    try {
      if (epoch != _lockEpoch) throw VaultLockedException();
      vault.unlockWithDek(dek);
    } finally {
      dek.fillRange(0, dek.length, 0);
    }
    await _enterUnlocked(epoch);
    return decision;
  }

  /// Returns false on a wrong passphrase; any other problem throws.
  Future<bool> unlock({required String masterPassphrase}) async {
    final epoch = _lockEpoch;
    try {
      await vault.unlock(masterPassphrase: masterPassphrase);
    } on VaultCipherException {
      return false;
    }
    await _enterUnlocked(epoch);
    try {
      await gate.reset();
    } catch (e) {
      debugPrint('Could not reset PIN attempts: ${e.runtimeType}');
    }
    return true;
  }

  Future<void> _enterUnlocked(int epoch) async {
    try {
      final contents = await vault.loadContents();
      if (epoch != _lockEpoch) throw VaultLockedException();
      _setContents(contents);
    } catch (_) {
      vault.lock();
      if (phase == AppPhase.enrollingGate) _setPhase(AppPhase.locked);
      rethrow;
    }
    _offerBiometrics = false;
    _setPhase(AppPhase.unlocked);
    _remind(credentials);
    _recheckTimer?.cancel();
    _recheckTimer =
        Timer.periodic(const Duration(days: 7), (_) => _remind(credentials));
  }

  void lock({LockReason reason = LockReason.inactivity}) {
    _lockEpoch++;
    if (phase != AppPhase.unlocked && phase != AppPhase.enrollingGate) return;
    _offerBiometrics = reason == LockReason.background;
    vault.lock();
    _recheckTimer?.cancel();
    credentials = const [];
    unreadableCount = 0;
    _setPhase(AppPhase.locked);
  }

  @override
  void dispose() {
    _disposed = true;
    _recheckTimer?.cancel();
    super.dispose();
  }

  Future<void> refreshCredentials() async {
    if (phase != AppPhase.unlocked) return;
    final epoch = _lockEpoch;
    final contents = await vault.loadContents();
    if (epoch != _lockEpoch) return;
    _setContents(contents);
    _notify();
  }

  Future<Credential> addCredential({
    required String platform,
    required String username,
    required String password,
    String? notes,
    int? rotationPolicyDays,
  }) async {
    final epoch = _lockEpoch;
    final saved = await vault.addCredential(
      platform: platform,
      username: username,
      password: password,
      notes: notes,
      rotationPolicyDays: rotationPolicyDays,
    );
    _replace(epoch, saved.id, saved);
    return saved;
  }

  /// Saves edits. A different password also counts as a rotation.
  Future<Credential> updateCredential(Credential updated) async {
    final epoch = _lockEpoch;
    final previous =
        credentials.where((c) => c.id == updated.id).firstOrNull;
    final saved = await vault.updateCredential(
      updated,
      markChanged: previous != null && previous.password != updated.password,
    );
    _replace(epoch, saved.id, saved);
    return saved;
  }

  Future<void> deleteCredential(String id) async {
    final epoch = _lockEpoch;
    await vault.deleteCredential(id);
    _replace(epoch, id, null);
    unawaited(_quietly(() => reminders.clear(id)));
  }

  Future<void> markChanged(String id) async {
    final epoch = _lockEpoch;
    _replace(epoch, id, await vault.markChanged(id));
  }

  /// Seals a backup. The passphrase is checked first so a typo cannot
  /// produce a file nobody can open. Throws [WrongPassphraseException].
  Future<Uint8List> exportEncrypted({required String masterPassphrase}) async {
    final epoch = _lockEpoch;
    await _requirePassphrase(masterPassphrase);
    if (epoch != _lockEpoch) throw VaultLockedException();
    return VaultExportService.exportInBackground(
      masterPassphrase: masterPassphrase,
      credentials: credentials,
    );
  }

  /// Merges a backup sealed with [masterPassphrase] into this vault.
  /// Throws [WrongPassphraseException] on a wrong passphrase or damaged file.
  Future<ImportSummary> importEncrypted({
    required String masterPassphrase,
    required Uint8List file,
  }) async {
    final epoch = _lockEpoch;
    final List<Credential> incoming;
    try {
      incoming = await VaultExportService.restoreInBackground(
          masterPassphrase: masterPassphrase, vaultFile: file);
    } on VaultCipherException {
      throw WrongPassphraseException();
    }
    if (epoch != _lockEpoch) throw VaultLockedException();
    final summary = await vault.importCredentials(incoming);
    await refreshCredentials();
    _remind(credentials);
    return summary;
  }

  Future<void> _requirePassphrase(String masterPassphrase) async {
    if (!await vault.verifyPassphrase(masterPassphrase)) {
      throw WrongPassphraseException();
    }
  }

  void _setContents(VaultContents contents) {
    credentials = _sorted(contents.credentials);
    unreadableCount = contents.unreadable;
  }

  /// Applies one change to the in-memory list; a null [next] removes it.
  void _replace(int epoch, String id, Credential? next) {
    if (epoch != _lockEpoch) return;
    credentials = _sorted([
      ...credentials.where((c) => c.id != id),
      ?next,
    ]);
    _notify();
    if (next != null) _remind([next]);
  }

  static List<Credential> _sorted(List<Credential> list) {
    final keyed = [
      for (final c in list)
        ('${c.platform.toLowerCase()}\u0000${c.username.toLowerCase()}', c),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return List.unmodifiable([for (final (_, c) in keyed) c]);
  }

  /// Posts/clears rotation notifications without making anyone wait: a
  /// notification problem must never affect the vault.
  void _remind(List<Credential> list) {
    if (list.isEmpty) return;
    unawaited(_quietly(() => reminders.process(
        credentials: list, nowUtc: DateTime.now().toUtc())));
  }

  static Future<void> _quietly(Future<void> Function() work) async {
    try {
      await work();
    } catch (e) {
      debugPrint('Reminder update failed: ${e.runtimeType}');
    }
  }

  void _setPhase(AppPhase next) {
    phase = next;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }
}
