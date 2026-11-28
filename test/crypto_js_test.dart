import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart';
import 'package:flixquest/video_providers/crypto_js.dart';
import 'package:flutter_test/flutter_test.dart';

/// Test vectors: MD5 from RFC 1321, and the UpCloud EVP vector
/// verified against openssl (2026-11-28) — crypto-js passphrase
/// `TESTKEY`, plaintext `{"file":"https://example.com/upcloud.m3u8"}`.
const _upCloudVector =
    'U2FsdGVkX1+++KqOSSvU8XgjLZ+maHyyA+ZQIUEiFhbVuBiQBxmKv84z4nhtgl2tVND1LBNMsaU5Wg564BGbmQ==';
const _upCloudPlaintext = '{"file":"https://example.com/upcloud.m3u8"}';

/// Salted__ encryption with the same derivation, so the decrypt
/// path can be round-tripped without an encrypt helper in the app.
String _encryptForTest(String plaintext, String passphrase) {
  final salt = [1, 2, 3, 4, 5, 6, 7, 8];
  final derived = evpBytesToKey(utf8.encode(passphrase), salt);
  final encrypter = Encrypter(
    AES(Key(Uint8List.fromList(derived.key)), mode: AESMode.cbc),
  );
  final encrypted = encrypter.encrypt(
    plaintext,
    iv: IV(Uint8List.fromList(derived.iv)),
  );
  return base64Encode([
    ...ascii.encode('Salted__'),
    ...salt,
    ...encrypted.bytes,
  ]);
}

void main() {
  group('md5Hex', () {
    test('RFC 1321 vectors', () {
      expect(md5Hex(utf8.encode('')),
          'd41d8cd98f00b204e9800998ecf8427e');
      expect(md5Hex(utf8.encode('abc')),
          '900150983cd24fb0d6963f7d28e17f72');
      expect(
        md5Hex(utf8.encode('The quick brown fox jumps over the lazy dog')),
        '9e107d9d372bb6826bd81d3542a419d6',
      );
    });

    test('unicode input is hashed as UTF-8', () {
      expect(md5Hex(utf8.encode('café')),
          isNot(md5Hex(utf8.encode('cafe'))));
      expect(md5Hex(utf8.encode('café')).length, 32);
    });
  });

  group('crypto-js EVP_BytesToKey AES', () {
    test('decrypts the openssl-generated UpCloud vector', () {
      expect(decryptCryptoJsAes(_upCloudVector, 'TESTKEY'),
          _upCloudPlaintext);
    });

    test('encrypt then decrypt round-trips', () {
      const plaintext = '{"sources":[{"file":"https://example.com/x.m3u8"}]}';
      final encrypted = _encryptForTest(plaintext, 'some-passphrase');
      expect(decryptCryptoJsAes(encrypted, 'some-passphrase'), plaintext);
    });

    test('evpBytesToKey is deterministic', () {
      final first = evpBytesToKey(utf8.encode('pass'), [1, 2, 3, 4, 5, 6, 7, 8]);
      final second = evpBytesToKey(utf8.encode('pass'), [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(first.key, second.key);
      expect(first.iv, second.iv);
      expect(first.key.length, 32);
      expect(first.iv.length, 16);
    });

    test('a wrong passphrase does not decrypt', () {
      expect(decryptCryptoJsAes(_upCloudVector, 'WRONGKEY'), isNull);
    });

    test('garbage and non-salted input return null', () {
      expect(decryptCryptoJsAes('not-base64!!!', 'TESTKEY'), isNull);
      expect(decryptCryptoJsAes('', 'TESTKEY'), isNull);
      expect(decryptCryptoJsAes('U2FsdGVkX1s=', 'TESTKEY'), isNull);
    });
  });
}
