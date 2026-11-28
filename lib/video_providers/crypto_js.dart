import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart';

/// Pure-Dart MD5 (RFC 1321) and the crypto-js AES passphrase decryption
/// (OpenSSL EVP_BytesToKey, MD5-based, "Salted__" format).
///
/// Needed by the UpCloud embed resolver (FlixHQ): rabbitstream encrypts
/// its `sources` payload the crypto-js way — AES-256-CBC with a key
/// derived from a passphrase that is itself cut out of the player JS.
/// The app has no `crypto` package dependency, so MD5 lives here
/// instead of coming from a package. Verified against openssl vectors
/// in test/crypto_js_test.dart.
List<int> md5(List<int> input) {
  final bytes = Uint8List.fromList(input);
  final bitLength = bytes.length * 8;

  // Padding: 0x80, zeroes, then the 64-bit little-endian bit length.
  final paddedLength = ((bytes.length + 9 + 63) ~/ 64) * 64;
  final padded = Uint8List(paddedLength);
  padded.setAll(0, bytes);
  padded[bytes.length] = 0x80;
  final lengthBytes = ByteData(8)..setUint64(0, bitLength, Endian.little);
  padded.setAll(paddedLength - 8, lengthBytes.buffer.asUint8List());

  var a0 = 0x67452301;
  var b0 = 0xefcdab89;
  var c0 = 0x98badcfe;
  var d0 = 0x10325476;

  const s = <int>[
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
  ];
  const k = <int>[
    0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee,
    0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
    0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be,
    0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
    0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa,
    0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
    0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed,
    0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
    0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c,
    0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
    0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05,
    0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
    0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039,
    0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
    0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1,
    0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
  ];

  int leftRotate(int value, int shift) =>
      ((value << shift) | (value >> (32 - shift))) & 0xffffffff;

  final words = Uint32List(16);
  for (var offset = 0; offset < paddedLength; offset += 64) {
    final view = ByteData.sublistView(padded, offset, offset + 64);
    for (var i = 0; i < 16; i++) {
      words[i] = view.getUint32(i * 4, Endian.little);
    }
    var a = a0;
    var b = b0;
    var c = c0;
    var d = d0;
    for (var i = 0; i < 64; i++) {
      int f;
      int g;
      if (i < 16) {
        f = (b & c) | (~b & d);
        g = i;
      } else if (i < 32) {
        f = (d & b) | (~d & c);
        g = (5 * i + 1) % 16;
      } else if (i < 48) {
        f = b ^ c ^ d;
        g = (3 * i + 5) % 16;
      } else {
        f = c ^ (b | ~d);
        g = (7 * i) % 16;
      }
      f = (f + a + k[i] + words[g]) & 0xffffffff;
      a = d;
      d = c;
      c = b;
      b = (b + leftRotate(f, s[i])) & 0xffffffff;
    }
    a0 = (a0 + a) & 0xffffffff;
    b0 = (b0 + b) & 0xffffffff;
    c0 = (c0 + c) & 0xffffffff;
    d0 = (d0 + d) & 0xffffffff;
  }

  final out = ByteData(16);
  out.setUint32(0, a0, Endian.little);
  out.setUint32(4, b0, Endian.little);
  out.setUint32(8, c0, Endian.little);
  out.setUint32(12, d0, Endian.little);
  return out.buffer.asUint8List();
}

String md5Hex(List<int> input) =>
    md5(input).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// OpenSSL EVP_BytesToKey with MD5, one iteration — the exact
/// derivation crypto-js uses for `AES.decrypt(ciphertext, passphrase)`.
/// Returns (key, iv) of the requested lengths.
({List<int> key, List<int> iv}) evpBytesToKey(
  List<int> password,
  List<int> salt, {
  int keyLength = 32,
  int ivLength = 16,
}) {
  final derived = <int>[];
  var previous = <int>[];
  while (derived.length < keyLength + ivLength) {
    previous = md5([...previous, ...password, ...salt]);
    derived.addAll(previous);
  }
  return (
    key: derived.sublist(0, keyLength),
    iv: derived.sublist(keyLength, keyLength + ivLength),
  );
}

/// Decrypts a crypto-js `AES.decrypt(ciphertext, passphrase)` payload:
/// base64, "Salted__" + 8-byte salt + AES-256-CBC ciphertext, key/IV
/// from [evpBytesToKey]. Returns the UTF-8 plaintext, or null when the
/// input is not a Salted__ payload or the padding is invalid.
String? decryptCryptoJsAes(String ciphertextBase64, String passphrase) {
  try {
    final raw = base64Decode(ciphertextBase64.trim());
    if (raw.length < 16) return null;
    if (ascii.decode(raw.sublist(0, 8)) != 'Salted__') return null;
    final salt = raw.sublist(8, 16);
    final cipherBytes = raw.sublist(16);
    final derived = evpBytesToKey(utf8.encode(passphrase), salt);
    final encrypter = Encrypter(
      AES(Key(Uint8List.fromList(derived.key)), mode: AESMode.cbc),
    );
    final plain = encrypter.decrypt(
      Encrypted(Uint8List.fromList(cipherBytes)),
      iv: IV(Uint8List.fromList(derived.iv)),
    );
    return plain;
  } catch (_) {
    return null;
  }
}
