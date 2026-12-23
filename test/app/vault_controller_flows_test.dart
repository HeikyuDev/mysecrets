import 'dart:async';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysecrets/access/biometric_port.dart';
import 'package:mysecrets/access/gate_controller.dart';
import 'package:mysecrets/access/pin_service.dart';
import 'package:mysecrets/app/vault_controller.dart';
import 'package:mysecrets/data/vault_database.dart' hide Credential;
import 'package:mysecrets/reminders/reminder_service.dart';
import 'package:mysecrets/vault/credential.dart';
import 'package:mysecrets/vault/keys/key_manager.dart';
import 'package:mysecrets/vault/keys/vault_key_store.dart';
import 'package:mysecrets/vault/vault_service.dart';

import '../access/fakes.dart';
import '../vault/keys/in_memory_key_store.dart';

const _master = 'master-with-strength 42!';

class _ThrowingNotifier implements NotifierPort {
  @override
  Future<void> notify(Credential credential, int daysOverdue) =>
      throw StateError('no notifications here');

  @override
  Future<void> clearFor(String credentialId) =>
      throw StateError('no notifications here');
}

class _HangingNotifier implements NotifierPort {
  @override
  Future<void> notify(Credential credential, int daysOverdue) =>
      Completer<void>().future;

  @override
  Future<void> clearFor(String credentialId) => Completer<void>().future;
}

class _FlakyKeyStore extends InMemoryKeyStore {
  bool broken = false;

  @override
  Future<Uint8List?> load(String key) async {
    if (broken) throw StateError('keystore unavailable');
    return super.load(key);
  }
}

void main() {
  late _FlakyKeyStore store;
  late VaultDatabase db;

  VaultController build({NotifierPort? notifier, BiometricPort? biometrics}) =>
      VaultController(
        vault: VaultService(keyManager: KeyManager(store), db: db),
        db: db,
        gate: GateController(
          pinService: PinService(),
          keyStore: store,
          quickUnlockStore: InMemoryQuickUnlockStore(),
          biometricPort: biometrics ?? StubBiometricPort(),
        ),
        reminders: ReminderService(notifier: notifier ?? _ThrowingNotifier()),
      );

  Future<VaultController> unlocked(
      {NotifierPort? notifier, BiometricPort? biometrics}) async {
    final c = build(notifier: notifier, biometrics: biometrics);
    addTearDown(c.dispose);
    await c.bootstrap();
    await c.setup(masterPassphrase: _master);
    await c.enrollGate(pin: '123456');
    return c;
  }

  setUp(() {
    store = _FlakyKeyStore();
    db = VaultDatabase(NativeDatabase.memory());
  });

  tearDown(() => db.close());

  test('a notification failure or hang never affects unlocking', () async {
    for (final notifier in [_ThrowingNotifier(), _HangingNotifier()]) {
      store = _FlakyKeyStore();
      final c = await unlocked(notifier: notifier);
      await c.addCredential(
          platform: 'A', username: 'u', password: 'p', rotationPolicyDays: 90);
      c.lock();
      expect(
          await c
              .unlock(masterPassphrase: _master)
              .timeout(const Duration(seconds: 20)),
          isTrue);
      expect(c.phase, AppPhase.unlocked);
      for (final cred in c.credentials) {
        await c.deleteCredential(cred.id);
      }
    }
  });

  test('locking while an unlock is running keeps the vault locked', () async {
    final c = await unlocked();
    await c.addCredential(platform: 'A', username: 'u', password: 'p');
    c.lock();

    final pending = c.unlock(masterPassphrase: _master);
    c.lock();
    await expectLater(pending, throwsA(isA<VaultLockedException>()));
    expect(c.phase, AppPhase.locked);
    expect(c.vault.state, VaultState.locked);
    expect(c.credentials, isEmpty);
  });

  test('a PIN check that ends after a lock does not open the vault', () async {
    final c = await unlocked();
    c.lock();
    final pending = c.unlockWithPin('123456');
    final outcome = expectLater(pending, throwsA(isA<VaultLockedException>()));
    c.lock();
    await outcome;
    expect(c.phase, AppPhase.locked);
    expect(c.vault.state, VaultState.locked);
  });

  test('a biometric check that ends after a lock does not open the vault',
      () async {
    final port = PendingBiometricPort();
    final c = await unlocked(biometrics: port);
    c.lock();
    final outcome = expectLater(
        c.unlockWithBiometrics(), throwsA(isA<VaultLockedException>()));
    c.lock();
    port.prompts.single.complete(BiometricResult.success);
    await outcome;
    expect(c.phase, AppPhase.locked);
    expect(c.vault.state, VaultState.locked);
  });

  test('locking while the list is loading leaves nothing in memory', () async {
    final c = await unlocked();
    await c.addCredential(platform: 'A', username: 'u', password: 'p');
    final refresh = c.refreshCredentials();
    c.lock();
    await refresh.catchError((_) {});
    expect(c.credentials, isEmpty);
    expect(c.phase, AppPhase.locked);
  });

  test('lock is ignored before there is a vault', () async {
    final c = build();
    addTearDown(c.dispose);
    c.lock();
    expect(c.phase, AppPhase.loading);
    await c.bootstrap();
    c.lock();
    expect(c.phase, AppPhase.needsSetup);
  });

  test('a storage error is not reported as a wrong passphrase', () async {
    final c = await unlocked();
    c.lock();
    store.broken = true;
    await expectLater(
        c.unlock(masterPassphrase: _master), throwsA(isA<StateError>()));
    expect(c.phase, AppPhase.locked);
  });

  test('bootstrap reports a storage failure and can be retried', () async {
    store.broken = true;
    final c = build();
    addTearDown(c.dispose);
    await c.bootstrap();
    expect(c.phase, AppPhase.failed);
    store.broken = false;
    await c.bootstrap();
    expect(c.phase, AppPhase.needsSetup);
  });

  test('the list stays sorted through add, edit and delete', () async {
    final c = await unlocked();
    for (final p in ['gitlab', 'Amazon', 'GitHub']) {
      await c.addCredential(platform: p, username: 'u', password: 'p');
    }
    List<String> names() => [for (final x in c.credentials) x.platform];
    expect(names(), ['Amazon', 'GitHub', 'gitlab']);

    await c.updateCredential(
        c.credentials.first.copyWith(platform: 'Zoom'));
    expect(names(), ['GitHub', 'gitlab', 'Zoom']);

    await c.deleteCredential(c.credentials.first.id);
    expect(names(), ['gitlab', 'Zoom']);

    final inMemory = [for (final x in c.credentials) x.toJson()];
    await c.refreshCredentials();
    expect([for (final x in c.credentials) x.toJson()], inMemory);
  });

  test('changing the password counts as a rotation, other edits do not',
      () async {
    final c = await unlocked();
    final saved = await c.addCredential(
        platform: 'A', username: 'u', password: 'p', rotationPolicyDays: 90);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final renamed = await c.updateCredential(saved.copyWith(username: 'v'));
    expect(renamed.lastChangedUtc, saved.lastChangedUtc);
    expect(renamed.rotationPolicyDays, 90);
    final rotated = await c.updateCredential(renamed.copyWith(password: 'q'));
    expect(rotated.lastChangedUtc.isAfter(saved.lastChangedUtc), isTrue);
  });

  test('PIN unlock hands over a working key', () async {
    final c = await unlocked();
    await c.addCredential(platform: 'A', username: 'u', password: 'p');
    c.lock();
    expect((await c.unlockWithPin('123456')).unlocked, isTrue);
    expect(c.credentials.single.password, 'p');
  });

  test('the passphrase clears a PIN lockout', () async {
    final c = await unlocked();
    c.lock();
    await c.gate.unlockWithPin('000000');
    expect(await c.gate.pinRetryAfterSeconds(), greaterThan(0));
    await c.unlock(masterPassphrase: _master);
    expect(await c.gate.pinRetryAfterSeconds(), 0);
  });

  test('export refuses a mistyped passphrase', () async {
    final c = await unlocked();
    await expectLater(c.exportEncrypted(masterPassphrase: 'typo'),
        throwsA(isA<WrongPassphraseException>()));
  });

  test('a backup restores into a new vault with its timestamps', () async {
    final c = await unlocked();
    final saved = await c.addCredential(
        platform: 'GitHub',
        username: 'u',
        password: 'p',
        notes: 'n',
        rotationPolicyDays: 90);
    final file = await c.exportEncrypted(masterPassphrase: _master);
    await c.deleteCredential(saved.id);

    await expectLater(
        c.importEncrypted(masterPassphrase: 'other', file: file),
        throwsA(isA<WrongPassphraseException>()));
    final first = await c.importEncrypted(masterPassphrase: _master, file: file);
    expect((first.added, first.updated, first.unchanged), (1, 0, 0));
    expect(c.credentials.single.toJson(), saved.toJson());

    final again = await c.importEncrypted(masterPassphrase: _master, file: file);
    expect((again.added, again.updated, again.unchanged), (0, 0, 1));
  });

  test('changing the PIN needs the passphrase', () async {
    final c = await unlocked();
    await expectLater(c.changePin(masterPassphrase: 'nope', pin: '111111'),
        throwsA(isA<WrongPassphraseException>()));
    await c.changePin(masterPassphrase: _master, pin: '111111');
    expect((await c.gate.unlockWithPin('111111')).unlocked, isTrue);
    await c.disableQuickUnlock();
    expect(c.quickUnlockEnrolled, isFalse);
    expect(await store.load(VaultKeyStore.pinHashKey), isNull);
  });
}
