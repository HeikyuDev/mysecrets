import 'package:drift/drift.dart' hide isNull, isNotNull;

import '../data/vault_database.dart' hide Credential;
import 'credential.dart';
import 'credential_codec.dart';
import 'crypto/crypto_worker.dart';
import 'crypto/vault_cipher.dart';
import 'crypto/vault_random.dart';
import 'keys/key_manager.dart';

enum VaultState { lockedByMissingSetup, locked, unlocked }

class VaultSetupRequiredException implements Exception {
  @override
  String toString() =>
      'VaultSetupRequiredException: vault has no master key yet';
}

class VaultLockedException implements Exception {
  @override
  String toString() => 'VaultLockedException: vault is locked';
}

/// Result of merging a backup into the vault.
class ImportSummary {
  final int added;
  final int updated;
  final int unchanged;

  const ImportSummary(
      {required this.added, required this.updated, required this.unchanged});
}

/// Decrypted vault contents plus the number of rows that failed to decrypt.
class VaultContents {
  final List<Credential> credentials;
  final int unreadable;

  const VaultContents(this.credentials, {this.unreadable = 0});
}

class VaultService {
  final KeyManager _keyManager;
  final VaultDatabase _db;

  VaultState _state = VaultState.lockedByMissingSetup;
  Uint8List? _dek;

  VaultService({required this._keyManager, required this._db});

  /// Opens the service, resolving whether a master key already exists.
  static Future<VaultService> open({
    required KeyManager keyManager,
    required VaultDatabase db,
  }) async {
    final service = VaultService(keyManager: keyManager, db: db);
    if (await keyManager.isInitialized()) {
      service._state = VaultState.locked;
    }
    return service;
  }

  VaultState get state => _state;

  bool get isInitialized => _state != VaultState.lockedByMissingSetup;

  Future<bool> isBackendInitialized() => _keyManager.isInitialized();

  Future<void> setup({required String masterPassphrase}) async {
    if (_state == VaultState.unlocked || _state == VaultState.locked) {
      throw ArgumentError('vault already set up in this session');
    }
    _open(await _keyManager.createVault(masterPassphrase: masterPassphrase));
  }

  Future<void> unlock({required String masterPassphrase}) async {
    _open(await _keyManager.unlock(masterPassphrase: masterPassphrase));
  }

  /// Fast-path unlock using the DEK provided by the access gate (biometric
  /// or PIN verified by the app).
  void unlockWithDek(Uint8List dek) => _open(Uint8List.fromList(dek));

  /// Checks [masterPassphrase] against the stored key without changing state.
  Future<bool> verifyPassphrase(String masterPassphrase) async {
    try {
      final dek = await _keyManager.unlock(masterPassphrase: masterPassphrase);
      dek.fillRange(0, dek.length, 0);
      return true;
    } on VaultCipherException {
      return false;
    }
  }

  /// Returns a copy of the DEK for quick-unlock enrollment. Only callable
  /// unlocked; the caller should wipe the copy after use.
  Uint8List exposeDek() => Uint8List.fromList(_requireDek);

  void lock() {
    _wipeDek();
    _state = VaultState.locked;
  }

  void _open(Uint8List dek) {
    _wipeDek();
    _dek = dek;
    _state = VaultState.unlocked;
  }

  void _wipeDek() {
    final dek = _dek;
    dek?.fillRange(0, dek.length, 0);
    _dek = null;
  }

  Uint8List get _requireDek {
    if (_state == VaultState.lockedByMissingSetup) {
      throw VaultSetupRequiredException();
    }
    if (_state != VaultState.unlocked || _dek == null) {
      throw VaultLockedException();
    }
    return _dek!;
  }

  Future<Credential> addCredential({
    required String platform,
    required String username,
    required String password,
    String? notes,
    int? rotationPolicyDays,
  }) async {
    final dek = _requireDek;
    final now = DateTime.now().toUtc();
    final credential = Credential(
      id: _newId(),
      platform: platform,
      username: username,
      password: password,
      notes: notes,
      rotationPolicyDays: rotationPolicyDays,
      createdAtUtc: now,
      updatedAtUtc: now,
      lastChangedUtc: now,
    );
    await _insert(
        credential, CredentialCodec.encode(dek: dek, credential: credential));
    return credential;
  }

  Future<List<Credential>> listCredentials() async =>
      (await loadContents()).credentials;

  /// Decrypts every credential on a background isolate. Rows that cannot be
  /// decrypted are counted instead of making the whole vault unusable.
  Future<VaultContents> loadContents() async {
    _requireDek;
    final rows = await _db.select(_db.credentials).get();
    // Read again: the vault may have been locked during the query.
    final dek = Uint8List.fromList(_requireDek);
    if (rows.isEmpty) return const VaultContents([]);
    return _decodeAll(dek, [for (final r in rows) r.dataCiphertext]);
  }

  static Future<VaultContents> _decodeAll(
          Uint8List dek, List<Uint8List> ciphertexts) =>
      runCrypto(() {
        final credentials = <Credential>[];
        var unreadable = 0;
        for (final ciphertext in ciphertexts) {
          try {
            credentials
                .add(CredentialCodec.decode(dek: dek, ciphertext: ciphertext));
          } catch (_) {
            unreadable++;
          }
        }
        return VaultContents(credentials, unreadable: unreadable);
      });

  Future<Credential?> getCredential(String id) async {
    final dek = _requireDek;
    final row = await (_db.select(_db.credentials)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (row == null) return null;
    return CredentialCodec.decode(dek: dek, ciphertext: row.dataCiphertext);
  }

  /// Persists [updated] and returns it as stored; id is authoritative from
  /// storage lookup. updatedAt is always stamped to now. lastChanged only
  /// moves when [markChanged] is true (user rotated password on the external
  /// site).
  Future<Credential> updateCredential(Credential updated,
      {bool markChanged = false}) async {
    final dek = _requireDek;
    final now = DateTime.now().toUtc();
    final stamped = updated.copyWith(
      updatedAtUtc: now,
      lastChangedUtc: markChanged ? now : null,
    );
    final written = await _overwrite(
        stamped, CredentialCodec.encode(dek: dek, credential: stamped));
    if (written == 0) {
      throw ArgumentError.value(updated.id, 'credentialId', 'not found');
    }
    return stamped;
  }

  /// Stamps lastChangedUtc to now — used when the user marks a password
  /// as rotated after changing it on the external platform.
  Future<Credential> markChanged(String credentialId) async {
    final current = await getCredential(credentialId);
    if (current == null) {
      throw ArgumentError.value(credentialId, 'credentialId', 'not found');
    }
    return updateCredential(current, markChanged: true);
  }

  Future<void> deleteCredential(String credentialId) async {
    _requireDek;
    await (_db.delete(_db.credentials)..where((t) => t.id.equals(credentialId)))
        .go();
  }

  /// Merges [incoming] by id, atomically. The most recently updated version
  /// of a credential wins and timestamps are kept, so importing the same
  /// backup twice changes nothing. A stored row that no longer decrypts is
  /// always replaced: the backup is the only readable version left.
  Future<ImportSummary> importCredentials(List<Credential> incoming) async {
    final latest = <String, Credential>{};
    for (final raw in incoming) {
      final days = raw.rotationPolicyDays;
      final c =
          raw.copyWith(clearRotationPolicy: days != null && days <= 0);
      final seen = latest[c.id];
      if (seen == null || c.updatedAtUtc.isAfter(seen.updatedAtUtc)) {
        latest[c.id] = c;
      }
    }
    final credentials = latest.values.toList();
    final dek = Uint8List.fromList(_requireDek);
    final ciphertexts = await _encodeAll(dek, credentials);

    return _db.transaction(() async {
      final existing = {
        for (final row in await _db.select(_db.credentials).get())
          if (latest.containsKey(row.id)) row.id: row,
      };
      final damaged = await _undecryptable(dek, {
        for (final row in existing.values) row.id: row.dataCiphertext,
      });
      // The vault may have been locked meanwhile; this rolls back.
      _requireDek;
      var added = 0;
      var updated = 0;
      for (var i = 0; i < credentials.length; i++) {
        final c = credentials[i];
        final current = existing[c.id];
        if (current == null) {
          await _insert(c, ciphertexts[i]);
          added++;
        } else if (damaged.contains(c.id) ||
            c.updatedAtUtc.millisecondsSinceEpoch > current.updatedAtUtcMs) {
          await _overwrite(c, ciphertexts[i]);
          updated++;
        }
      }
      return ImportSummary(
        added: added,
        updated: updated,
        unchanged: credentials.length - added - updated,
      );
    });
  }

  static Future<Set<String>> _undecryptable(
          Uint8List dek, Map<String, Uint8List> ciphertexts) =>
      runCrypto(() {
        final damaged = <String>{};
        ciphertexts.forEach((id, ciphertext) {
          try {
            CredentialCodec.decode(dek: dek, ciphertext: ciphertext);
          } catch (_) {
            damaged.add(id);
          }
        });
        return damaged;
      });

  static Future<List<Uint8List>> _encodeAll(
          Uint8List dek, List<Credential> credentials) =>
      runCrypto(() => [
            for (final c in credentials)
              CredentialCodec.encode(dek: dek, credential: c),
          ]);

  Future<void> _insert(Credential c, Uint8List ciphertext) =>
      _db.into(_db.credentials).insert(CredentialsCompanion.insert(
            id: c.id,
            createdAtUtcMs: c.createdAtUtc.millisecondsSinceEpoch,
            updatedAtUtcMs: c.updatedAtUtc.millisecondsSinceEpoch,
            lastChangedUtcMs: c.lastChangedUtc.millisecondsSinceEpoch,
            rotationPolicyDays: Value(c.rotationPolicyDays),
            dataCiphertext: ciphertext,
          ));

  Future<int> _overwrite(Credential c, Uint8List ciphertext) =>
      (_db.update(_db.credentials)..where((t) => t.id.equals(c.id)))
          .write(CredentialsCompanion(
        updatedAtUtcMs: Value(c.updatedAtUtc.millisecondsSinceEpoch),
        lastChangedUtcMs: Value(c.lastChangedUtc.millisecondsSinceEpoch),
        rotationPolicyDays: Value(c.rotationPolicyDays),
        dataCiphertext: Value(ciphertext),
      ));

  String _newId() => VaultRandom.nextBytes(16)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
}
