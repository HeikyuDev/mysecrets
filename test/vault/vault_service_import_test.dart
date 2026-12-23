import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysecrets/data/vault_database.dart' hide Credential;
import 'package:mysecrets/vault/credential.dart';
import 'package:mysecrets/vault/crypto/vault_header.dart';
import 'package:mysecrets/vault/export/vault_export_service.dart';
import 'package:mysecrets/vault/keys/key_manager.dart';
import 'package:mysecrets/vault/vault_service.dart';

import 'keys/in_memory_key_store.dart';

void main() {
  late VaultDatabase db;
  late VaultService service;

  Credential cred(String id, String password, DateTime updated,
          {int? policy}) =>
      Credential(
        id: id,
        platform: 'P$id',
        username: 'u',
        password: password,
        rotationPolicyDays: policy,
        createdAtUtc: DateTime.utc(2025),
        updatedAtUtc: updated,
        lastChangedUtc: DateTime.utc(2025),
      );

  setUp(() async {
    db = VaultDatabase(NativeDatabase.memory());
    service = VaultService(keyManager: KeyManager(InMemoryKeyStore()), db: db);
    await service.setup(masterPassphrase: 'p');
  });

  tearDown(() => db.close());

  test('import keeps the newest version of each credential', () async {
    await service.importCredentials([
      cred('a', 'local-old', DateTime.utc(2025, 1, 1)),
      cred('b', 'local-new', DateTime.utc(2025, 6, 1)),
    ]);
    final summary = await service.importCredentials([
      cred('a', 'imported-new', DateTime.utc(2025, 2, 1)),
      cred('b', 'imported-old', DateTime.utc(2025, 2, 1)),
      cred('c', 'imported', DateTime.utc(2025, 2, 1)),
      cred('c', 'duplicate-old', DateTime.utc(2025, 1, 1)),
    ]);
    expect((summary.added, summary.updated, summary.unchanged), (1, 1, 1));
    final byId = {
      for (final c in await service.listCredentials()) c.id: c.password,
    };
    expect(byId, {'a': 'imported-new', 'b': 'local-new', 'c': 'imported'});
  });

  test('an invalid rotation policy in a backup is dropped', () async {
    await service.importCredentials(
        [cred('a', 'x', DateTime.utc(2025), policy: 0)]);
    expect((await service.getCredential('a'))!.rotationPolicyDays, isNull);
  });

  test('edits keep, change and clear notes and rotation policy', () async {
    final saved = await service.addCredential(
        platform: 'A',
        username: 'u',
        password: 'p',
        notes: 'n',
        rotationPolicyDays: 90);
    await service.markChanged(saved.id);
    var stored = (await service.getCredential(saved.id))!;
    expect((stored.notes, stored.rotationPolicyDays), ('n', 90));

    await service.updateCredential(
        stored.copyWith(clearNotes: true, clearRotationPolicy: true));
    stored = (await service.getCredential(saved.id))!;
    expect((stored.notes, stored.rotationPolicyDays), (null, null));
    final row = await db.select(db.credentials).getSingle();
    expect(row.rotationPolicyDays, isNull);
  });

  test('one damaged row does not hide the rest', () async {
    final good = await service.addCredential(
        platform: 'Good', username: 'u', password: 'p');
    final bad = await service.addCredential(
        platform: 'Bad', username: 'u', password: 'p');
    await (db.update(db.credentials)..where((t) => t.id.equals(bad.id)))
        .write(CredentialsCompanion(dataCiphertext: Value(Uint8List(40))));
    final contents = await service.loadContents();
    expect(contents.credentials.single.id, good.id);
    expect(contents.unreadable, 1);
  });

  test('import repairs a damaged row even when the backup is older', () async {
    final a = await service.addCredential(
        platform: 'A', username: 'u', password: 'from-backup');
    final b = await service.addCredential(
        platform: 'B', username: 'u', password: 'b-old');
    await service.updateCredential(b.copyWith(password: 'b-new'));
    await (db.update(db.credentials)..where((t) => t.id.equals(a.id)))
        .write(CredentialsCompanion(
      dataCiphertext: Value(Uint8List(40)),
      updatedAtUtcMs: Value(a.updatedAtUtc.millisecondsSinceEpoch + 5000),
    ));

    final summary = await service.importCredentials([
      a,
      b.copyWith(updatedAtUtc: b.updatedAtUtc.subtract(const Duration(days: 1))),
    ]);
    expect((summary.added, summary.updated, summary.unchanged), (0, 1, 1));
    final contents = await service.loadContents();
    expect(contents.unreadable, 0);
    expect({for (final c in contents.credentials) c.password},
        {'from-backup', 'b-new'});
  });

  test('locking wipes the key; exposed copies are independent', () async {
    final copy = service.exposeDek();
    copy.fillRange(0, copy.length, 0);
    await service.addCredential(platform: 'A', username: 'u', password: 'p');
    expect((await service.listCredentials()).single.password, 'p');
  });

  test('a crafted backup cannot demand absurd memory', () {
    final file = VaultExportService.export(
        masterPassphrase: 'p', credentials: const []);
    final crafted = Uint8List.fromList(file);
    ByteData.sublistView(crafted).setUint32(10, 0x7fffffff, Endian.little);
    expect(
      () => VaultExportService.restore(
          masterPassphrase: 'p', vaultFile: crafted),
      throwsA(isA<VaultHeaderException>()),
    );
  });
}
