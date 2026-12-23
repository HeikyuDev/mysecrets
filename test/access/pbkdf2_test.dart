import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mysecrets/access/pbkdf2.dart';
import 'package:pointycastle/export.dart';

Uint8List _reference(List<int> password, List<int> salt, int c, int length) {
  final d = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
    ..init(Pbkdf2Parameters(Uint8List.fromList(salt), c, length));
  final out = Uint8List(length);
  d.deriveKey(Uint8List.fromList(password), 0, out, 0);
  return out;
}

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  test('matches published PBKDF2-HMAC-SHA256 vectors', () {
    String run(int c) => _hex(pbkdf2HmacSha256(
        password: utf8.encode('password'),
        salt: utf8.encode('salt'),
        iterations: c,
        length: 32));
    expect(run(1),
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b');
    expect(run(2),
        'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43');
    expect(run(4096),
        'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a');
  });

  test('matches pointycastle across password, salt and output sizes', () {
    for (final p in [1, 6, 63, 64, 65, 130]) {
      for (final s in [8, 16, 50, 51, 52, 60, 64, 120]) {
        for (final l in [16, 32, 33, 70]) {
          final password = List.generate(p, (i) => (i * 37 + p) & 0xff);
          final salt = List.generate(s, (i) => (i * 91 + s) & 0xff);
          expect(
            pbkdf2HmacSha256(
                password: password, salt: salt, iterations: 3, length: l),
            _reference(password, salt, 3, l),
            reason: 'password=$p salt=$s length=$l',
          );
        }
      }
    }
  });

  test('PIN parameters stay byte-compatible with existing enrollments', () {
    final salt = List.generate(16, (i) => i);
    expect(
      pbkdf2HmacSha256(
          password: utf8.encode('123456'),
          salt: salt,
          iterations: 120000,
          length: 32),
      _reference(utf8.encode('123456'), salt, 120000, 32),
    );
  });
}
