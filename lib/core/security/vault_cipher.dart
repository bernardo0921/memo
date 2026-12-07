import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

class IncorrectVaultPassword implements Exception {
  const IncorrectVaultPassword();
}

class InvalidVaultFile implements Exception {
  const InvalidVaultFile();
}

class VaultCipher {
  static const format = 'memo-encrypted-vault-v1';
  static const _iterations = 310000;
  static const _saltLength = 16;
  static const _aad = 'memo-vault-v1';

  static final _cipher = AesGcm.with256bits();
  bool isEncrypted(List<int> data) {
    try {
      final decoded = jsonDecode(utf8.decode(data));
      return decoded is Map<String, dynamic> && decoded['format'] == format;
    } on FormatException {
      return false;
    }
  }

  Future<VaultSession> createSession(String password) async {
    final random = Random.secure();
    final salt = List<int>.generate(
      _saltLength,
      (_) => random.nextInt(256),
      growable: false,
    );
    final key = await _deriveKey(password, salt);
    return VaultSession._(key: key, salt: salt);
  }

  Future<VaultSession> openSession(
    String password,
    List<int> encryptedFile,
  ) async {
    final envelope = _decodeEnvelope(encryptedFile);
    final key = await _deriveKey(password, envelope.salt);
    final session = VaultSession._(key: key, salt: envelope.salt);
    try {
      await session.decrypt(encryptedFile);
    } on SecretBoxAuthenticationError {
      throw const IncorrectVaultPassword();
    }
    return session;
  }

  _VaultEnvelope _decodeEnvelope(List<int> data) {
    try {
      final decoded = jsonDecode(utf8.decode(data));
      if (decoded is! Map<String, dynamic> ||
          decoded['format'] != format ||
          decoded['iterations'] != _iterations) {
        throw const InvalidVaultFile();
      }
      final salt = base64.decode(decoded['salt'] as String);
      final nonce = base64.decode(decoded['nonce'] as String);
      final cipherText = base64.decode(decoded['cipherText'] as String);
      final mac = base64.decode(decoded['mac'] as String);
      if (salt.length != _saltLength ||
          nonce.length != _cipher.nonceLength ||
          mac.length != _cipher.macAlgorithm.macLength) {
        throw const InvalidVaultFile();
      }
      return _VaultEnvelope(
        salt: salt,
        nonce: nonce,
        cipherText: cipherText,
        mac: mac,
      );
    } on IncorrectVaultPassword {
      rethrow;
    } on InvalidVaultFile {
      rethrow;
    } on Object {
      throw const InvalidVaultFile();
    }
  }

  static Map<String, Object> envelopeJson({
    required List<int> salt,
    required SecretBox box,
  }) => {
    'format': format,
    'iterations': _iterations,
    'salt': base64.encode(salt),
    'nonce': base64.encode(box.nonce),
    'cipherText': base64.encode(box.cipherText),
    'mac': base64.encode(box.mac.bytes),
  };

  static List<int> aadBytes() => utf8.encode(_aad);

  static Future<SecretKey> _deriveKey(String password, List<int> salt) async {
    final bytes = await Isolate.run(() async {
      final kdf = Pbkdf2.hmacSha256(iterations: _iterations, bits: 256);
      final key = await kdf.deriveKeyFromPassword(
        password: password,
        nonce: salt,
      );
      return key.extractBytes();
    });
    return SecretKey(bytes);
  }
}

class VaultSession {
  VaultSession._({required this._key, required this.salt});

  final List<int> salt;
  SecretKey? _key;

  Future<List<int>> encrypt(String plaintext) async {
    final key = _key;
    if (key == null) throw StateError('The diary vault is locked.');
    final box = await VaultCipher._cipher.encrypt(
      utf8.encode(plaintext),
      secretKey: key,
      aad: VaultCipher.aadBytes(),
    );
    return utf8.encode(
      jsonEncode(VaultCipher.envelopeJson(salt: salt, box: box)),
    );
  }

  Future<String> decrypt(List<int> encryptedFile) async {
    final key = _key;
    if (key == null) throw StateError('The diary vault is locked.');
    final envelope = VaultCipher()._decodeEnvelope(encryptedFile);
    final clearBytes = await VaultCipher._cipher.decrypt(
      SecretBox(
        envelope.cipherText,
        nonce: envelope.nonce,
        mac: Mac(envelope.mac),
      ),
      secretKey: key,
      aad: VaultCipher.aadBytes(),
    );
    return utf8.decode(clearBytes);
  }

  void lock() {
    _key = null;
  }
}

class _VaultEnvelope {
  const _VaultEnvelope({
    required this.salt,
    required this.nonce,
    required this.cipherText,
    required this.mac,
  });

  final List<int> salt;
  final List<int> nonce;
  final List<int> cipherText;
  final List<int> mac;
}
