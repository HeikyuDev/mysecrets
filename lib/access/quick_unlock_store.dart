import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../vault/keys/vault_key_store.dart';

/// Port for storing a copy of the DEK in OS-protected storage so biometric/PIN
/// gates can unlock without the master passphrase.
abstract class QuickUnlockStore {
  Future<bool> get isEnrolled;

  Future<void> enroll(Uint8List dek);

  Future<Uint8List?> retrieve();

  Future<void> clear();
}

/// Encrypts the copy with a hardware-backed Keychain/Keystore key. The user
/// presence check (biometric or PIN) is enforced by the app, not by the OS.
class SecureQuickUnlockStore implements QuickUnlockStore {
  final FlutterSecureStorage _storage;

  SecureQuickUnlockStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
                // Shares its storage with SecureKeyStore: never erase on error.
                aOptions: AndroidOptions(resetOnError: false),
                iOptions: IOSOptions(
                    accessibility:
                        KeychainAccessibility.first_unlock_this_device));

  @override
  Future<bool> get isEnrolled async => await _storage.read(
      key: VaultKeyStore.quickUnlockDekKey) != null;

  @override
  Future<void> enroll(Uint8List dek) async {
    await _storage.write(
      key: VaultKeyStore.quickUnlockDekKey,
      value: base64Encode(dek),
    );
  }

  @override
  Future<Uint8List?> retrieve() async {
    final raw = await _storage.read(key: VaultKeyStore.quickUnlockDekKey);
    if (raw == null) return null;
    return Uint8List.fromList(base64Decode(raw));
  }

  @override
  Future<void> clear() => _storage.delete(key: VaultKeyStore.quickUnlockDekKey);
}
