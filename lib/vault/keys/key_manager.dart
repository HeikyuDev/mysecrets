import 'dart:typed_data';

import 'package:mysecrets/vault/crypto/crypto_worker.dart';
import 'package:mysecrets/vault/crypto/key_derivation_service.dart';
import 'package:mysecrets/vault/crypto/vault_cipher.dart';
import 'package:mysecrets/vault/crypto/vault_random.dart';

import 'vault_key_store.dart';

class KeyManagerException implements Exception {
  final String message;

  KeyManagerException(this.message);

  @override
  String toString() => 'KeyManagerException: $message';
}

class KeyManager {
  static const int _saltLength = 16;

  final VaultKeyStore _keyStore;

  KeyManager(this._keyStore);

  Future<Uint8List> createVault({
    required String masterPassphrase,
  }) async {
    if (await _keyStore.load(VaultKeyStore.wrappedDekKey) != null) {
      throw KeyManagerException('vault already initialized');
    }
    final salt = KeyDerivationService.newSalt();
    final dek = VaultRandom.dek();
    final sealedDek = await _wrapDek(masterPassphrase, salt, dek);
    await _keyStore.save(
        VaultKeyStore.wrappedDekKey,
        Uint8List.fromList([
          ...salt,
          ...sealedDek,
        ]));
    return dek;
  }

  /// Returns the DEK. Throws [VaultCipherException] on a wrong passphrase.
  Future<Uint8List> unlock({
    required String masterPassphrase,
  }) async {
    final stored = await _keyStore.load(VaultKeyStore.wrappedDekKey);
    if (stored == null) {
      throw KeyManagerException('vault not initialized');
    }
    if (stored.length <= _saltLength) {
      throw KeyManagerException('stored vault key is corrupted');
    }
    return _unwrapDek(
      masterPassphrase,
      Uint8List.fromList(Uint8List.sublistView(stored, 0, _saltLength)),
      Uint8List.fromList(Uint8List.sublistView(stored, _saltLength)),
    );
  }

  Future<bool> isInitialized() async =>
      await _keyStore.load(VaultKeyStore.wrappedDekKey) != null;

  Future<void> destroy() async {
    await _keyStore.delete(VaultKeyStore.wrappedDekKey);
  }

  static Future<Uint8List> _wrapDek(
          String masterPassphrase, Uint8List salt, Uint8List dek) =>
      runCrypto(() => VaultCipher.encrypt(
            key: _deriveKek(masterPassphrase, salt),
            plaintext: dek,
          ));

  static Future<Uint8List> _unwrapDek(
          String masterPassphrase, Uint8List salt, Uint8List sealedDek) =>
      runCrypto(() => Uint8List.fromList(VaultCipher.decrypt(
            key: _deriveKek(masterPassphrase, salt),
            sealed: sealedDek,
          )));

  static Uint8List _deriveKek(String masterPassphrase, Uint8List salt) =>
      KeyDerivationService.deriveKek(
        masterPassphrase: masterPassphrase,
        salt: salt,
        iterations: defaultIterations,
        memoryKiB: defaultMemoryKiB,
        lanes: defaultLanes,
      );
}
