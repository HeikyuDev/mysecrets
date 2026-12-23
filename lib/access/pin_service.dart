import 'dart:convert';
import 'dart:typed_data';

import '../vault/crypto/crypto_worker.dart';
import '../vault/crypto/vault_random.dart';
import '../vault/keys/vault_key_store.dart';
import 'pbkdf2.dart';

class PinService {
  static const int pinLength = 6;
  static const int saltLength = 16;
  static const int hashLength = 32;
  static const int iterations = 120000;

  PinService();

  Future<void> enroll(
      {required VaultKeyStore store, required String pin}) async {
    _assertPin(pin);
    final salt = VaultRandom.salt(length: saltLength);
    final hash = await _derive(pin, salt);
    await store.save(VaultKeyStore.pinHashKey, Uint8List.fromList([
      ...salt,
      ...hash,
    ]));
  }

  Future<bool> verify(
      {required VaultKeyStore store, required String pin}) async {
    final stored = await store.load(VaultKeyStore.pinHashKey);
    if (stored == null || stored.length != saltLength + hashLength) {
      return false;
    }
    final salt =
        Uint8List.fromList(Uint8List.sublistView(stored, 0, saltLength));
    final expected = Uint8List.sublistView(stored, saltLength);
    final candidate = await _derive(pin, salt);
    return constantTimeEquals(expected, candidate);
  }

  Future<void> clear({required VaultKeyStore store}) =>
      store.delete(VaultKeyStore.pinHashKey);

  static Future<Uint8List> _derive(String pin, Uint8List salt) =>
      runCrypto(() => pbkdf2HmacSha256(
            password: utf8.encode(pin),
            salt: salt,
            iterations: iterations,
            length: hashLength,
          ));

  static void _assertPin(String pin) {
    if (pin.length != pinLength || !RegExp(r'^\d+$').hasMatch(pin)) {
      throw ArgumentError.value(pin, 'pin', 'must be exactly 6 digits');
    }
  }

  static bool constantTimeEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
