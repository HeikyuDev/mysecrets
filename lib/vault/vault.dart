import 'dart:typed_data';

import 'crypto/key_derivation_service.dart';
import 'crypto/vault_cipher.dart';
import 'crypto/vault_header.dart';
import 'crypto/vault_random.dart';

class Vault {
  static const int maxIterations = 10;
  static const int maxMemoryKiB = 128 * 1024;
  static const int maxLanes = 4;

  Vault._();

  static Uint8List newDek() => VaultRandom.dek();

  static Uint8List seal({
    required String masterPassphrase,
    required Uint8List dek,
    required Uint8List payload,
    int iterations = defaultIterations,
    int memoryKiB = defaultMemoryKiB,
    int lanes = defaultLanes,
  }) {
    final salt = KeyDerivationService.newSalt();
    final header = VaultHeader.create(
      iterations: iterations,
      memoryKiB: memoryKiB,
      lanes: lanes,
      salt: salt,
    );
    final kek = KeyDerivationService.deriveKek(
      masterPassphrase: masterPassphrase,
      salt: Uint8List.fromList(salt),
      iterations: iterations,
      memoryKiB: memoryKiB,
      lanes: lanes,
    );
    final sealedDek = VaultCipher.encrypt(key: kek, plaintext: dek);
    final sealedPayload =
        VaultCipher.encrypt(key: dek, plaintext: payload, associatedData: header.encode());

    final out = BytesBuilder();
    out.add(header.encode());
    out.add(sealedDek);
    out.add(sealedPayload);
    return out.toBytes();
  }

  static Uint8List unsealDek({
    required String masterPassphrase,
    required Uint8List vaultFile,
  }) {
    final header = VaultHeader.decode(vaultFile);
    _checkKdfBounds(header);
    const dekLengthWithNonceAndTag = 12 + 32 + 16;
    if (vaultFile.length < header.encode().length + dekLengthWithNonceAndTag) {
      throw VaultCipherException('vault file truncated');
    }
    final kek = KeyDerivationService.deriveKek(
      masterPassphrase: masterPassphrase,
      salt: Uint8List.fromList(header.salt),
      iterations: header.iterations,
      memoryKiB: header.memoryKiB,
      lanes: header.lanes,
    );
    final headerLength = header.encode().length;
    final sealedDek =
        Uint8List.sublistView(vaultFile, headerLength, headerLength + 12 + 32 + 16);
    return VaultCipher.decrypt(key: kek, sealed: sealedDek);
  }

  /// The header is read before anything is authenticated, so a crafted file
  /// must not be able to request an absurd amount of memory or work.
  static void _checkKdfBounds(VaultHeader header) {
    final valid = header.iterations >= 1 &&
        header.iterations <= maxIterations &&
        header.lanes >= 1 &&
        header.lanes <= maxLanes &&
        header.memoryKiB >= 8 * header.lanes &&
        header.memoryKiB <= maxMemoryKiB &&
        header.salt.length >= 8;
    if (!valid) {
      throw VaultHeaderException('unsupported key derivation parameters');
    }
  }

  static Uint8List unsealPayload({
    required String masterPassphrase,
    required Uint8List vaultFile,
  }) {
    final dek = unsealDek(
        masterPassphrase: masterPassphrase, vaultFile: vaultFile);
    final header = VaultHeader.decode(vaultFile);
    final headerLength = header.encode().length;
    const sealedDekLength = 12 + 32 + 16;
    final sealedPayload =
        Uint8List.sublistView(vaultFile, headerLength + sealedDekLength);
    return VaultCipher.decrypt(
        key: dek, sealed: sealedPayload, associatedData: header.encode());
  }
}
