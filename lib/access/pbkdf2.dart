import 'dart:typed_data';

/// PBKDF2-HMAC-SHA256 specialised for high iteration counts.
///
/// Produces exactly the same bytes as the generic pointycastle derivator, but
/// reuses the HMAC inner/outer midstates and works on machine integers, which
/// makes it several times faster in release builds. Equivalence is covered by
/// tests against pointycastle and published vectors.
Uint8List pbkdf2HmacSha256({
  required List<int> password,
  required List<int> salt,
  required int iterations,
  required int length,
}) {
  if (iterations < 1) {
    throw ArgumentError.value(iterations, 'iterations', 'must be positive');
  }
  if (length < 1) {
    throw ArgumentError.value(length, 'length', 'must be positive');
  }
  final sha = _Sha256();

  var key = password;
  if (key.length > 64) {
    key = _toBytes(sha.digest(_iv, key, 0));
  }
  final ipad = Uint8List(64)..fillRange(0, 64, 0x36);
  final opad = Uint8List(64)..fillRange(0, 64, 0x5c);
  for (var i = 0; i < key.length; i++) {
    ipad[i] ^= key[i];
    opad[i] ^= key[i];
  }
  final inner = Uint32List.fromList(_iv);
  final outer = Uint32List.fromList(_iv);
  sha.compressBytes(inner, ipad, 0);
  sha.compressBytes(outer, opad, 0);

  final out = BytesBuilder(copy: false);
  final state = Uint32List(8);
  for (var block = 1; out.length < length; block++) {
    final first = sha.digest(inner, [
      ...salt,
      (block >> 24) & 0xff,
      (block >> 16) & 0xff,
      (block >> 8) & 0xff,
      block & 0xff,
    ], 64);
    state.setAll(0, first);
    sha.finishDigest(outer, state);
    final acc = Uint32List.fromList(state);
    for (var i = 1; i < iterations; i++) {
      sha.finishDigest(inner, state);
      sha.finishDigest(outer, state);
      for (var j = 0; j < 8; j++) {
        acc[j] ^= state[j];
      }
    }
    out.add(_toBytes(acc));
  }
  return Uint8List.fromList(
      Uint8List.sublistView(out.takeBytes(), 0, length));
}

Uint8List _toBytes(Uint32List words) {
  final data = ByteData(words.length * 4);
  for (var i = 0; i < words.length; i++) {
    data.setUint32(i * 4, words[i]);
  }
  return data.buffer.asUint8List();
}

class _Sha256 {
  final Uint32List _w = Uint32List(64);

  /// Hashes [message] starting from [start], where [prefixLength] bytes were
  /// already absorbed into that state.
  Uint32List digest(List<int> start, List<int> message, int prefixLength) {
    final state = Uint32List.fromList(start);
    final padded = Uint8List(((message.length + 9 + 63) ~/ 64) * 64);
    padded.setAll(0, message);
    padded[message.length] = 0x80;
    ByteData.sublistView(padded)
        .setUint64(padded.length - 8, (prefixLength + message.length) * 8);
    for (var offset = 0; offset < padded.length; offset += 64) {
      compressBytes(state, padded, offset);
    }
    return state;
  }

  void compressBytes(Uint32List state, Uint8List block, int offset) {
    final data = ByteData.sublistView(block, offset, offset + 64);
    for (var i = 0; i < 16; i++) {
      _w[i] = data.getUint32(i * 4);
    }
    _compress(state, state);
  }

  /// Hashes the 32-byte [digest] from [midstate] (64 bytes already absorbed)
  /// and writes the result back into [digest].
  void finishDigest(Uint32List midstate, Uint32List digest) {
    final w = _w;
    for (var i = 0; i < 8; i++) {
      w[i] = digest[i];
    }
    w[8] = 0x80000000;
    for (var i = 9; i < 15; i++) {
      w[i] = 0;
    }
    w[15] = (64 + 32) * 8;
    _compress(midstate, digest);
  }

  void _compress(Uint32List from, Uint32List to) {
    final w = _w;
    final k = _k;
    for (var i = 16; i < 64; i++) {
      final x = w[i - 15];
      final y = w[i - 2];
      final s0 = ((x >>> 7) | (x << 25)) ^ ((x >>> 18) | (x << 14)) ^ (x >>> 3);
      final s1 =
          ((y >>> 17) | (y << 15)) ^ ((y >>> 19) | (y << 13)) ^ (y >>> 10);
      w[i] = w[i - 16] + (s0 & _mask) + w[i - 7] + (s1 & _mask);
    }
    var a = from[0], b = from[1], c = from[2], d = from[3];
    var e = from[4], f = from[5], g = from[6], h = from[7];
    for (var i = 0; i < 64; i++) {
      final s1 = ((e >>> 6) | (e << 26)) ^
          ((e >>> 11) | (e << 21)) ^
          ((e >>> 25) | (e << 7));
      final t1 = h + (s1 & _mask) + (g ^ (e & (f ^ g))) + k[i] + w[i];
      final s0 = ((a >>> 2) | (a << 30)) ^
          ((a >>> 13) | (a << 19)) ^
          ((a >>> 22) | (a << 10));
      final t2 = (s0 & _mask) + ((a & b) | (c & (a | b)));
      h = g;
      g = f;
      f = e;
      e = (d + t1) & _mask;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & _mask;
    }
    to[0] = from[0] + a;
    to[1] = from[1] + b;
    to[2] = from[2] + c;
    to[3] = from[3] + d;
    to[4] = from[4] + e;
    to[5] = from[5] + f;
    to[6] = from[6] + g;
    to[7] = from[7] + h;
  }
}

const int _mask = 0xffffffff;

final Uint32List _iv = Uint32List.fromList(const [
  0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, //
  0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
]);

final Uint32List _k = Uint32List.fromList(const [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, //
  0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
  0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
  0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
  0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
  0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]);
