import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class EncryptionHelper {
  /// Leitet eine eindeutige, deterministische Raum-ID aus zwei Kontakt-IDs ab
  static String deriveRoomId(String id1, String id2) {
    final ids = [id1, id2]..sort();
    final combined = ids.join('_');
    final bytes = utf8.encode(combined);
    final digest = sha256.convert(bytes);
    return digest.toString().substring(0, 15);
  }

  /// Generiert einen zufälligen 32-Byte AES-Schlüssel (Base64)
  static String generateRandomKey() {
    final key = encrypt.Key.fromSecureRandom(32);
    return key.base64;
  }

  static Uint8List _decodeKeyBytes(String keyStr) {
    String normalized = keyStr.trim().replaceAll('-', '+').replaceAll('_', '/');
    while (normalized.length % 4 != 0) {
      normalized += '=';
    }
    try {
      final decoded = base64.decode(normalized);
      if (decoded.length == 32) {
        return Uint8List.fromList(decoded);
      }
    } catch (_) {}

    // Fallback: SHA-256 Hash des Key-Strings garantiert exakt 32 Bytes auf beiden Seiten
    final hash = sha256.convert(utf8.encode(keyStr));
    return Uint8List.fromList(hash.bytes);
  }

  /// Verschlüsselt Text im Format: iv_base64:ciphertext_base64 (kompatibel zu Adlos App)
  static String encryptText(String plainText, String base64Key) {
    if (plainText.isEmpty) return plainText;
    try {
      final keyBytes = _decodeKeyBytes(base64Key);
      final key = encrypt.Key(keyBytes);
      final iv = encrypt.IV.fromSecureRandom(16);
      final encrypter = encrypt.Encrypter(encrypt.AES(key, mode: encrypt.AESMode.cbc));
      final encrypted = encrypter.encrypt(plainText, iv: iv);
      return "${iv.base64}:${encrypted.base64}";
    } catch (e) {
      debugPrint("Verschlüsselungsfehler: $e");
      return plainText;
    }
  }

  /// Entschlüsselt Text im Adlos App Format (iv:ciphertext) oder Raw-Bytes-Format
  static String decryptText(String cipherText, String base64Key) {
    if (cipherText.isEmpty) return cipherText;
    try {
      final keyBytes = _decodeKeyBytes(base64Key);
      final key = encrypt.Key(keyBytes);

      // 1. Format: iv_base64:ciphertext_base64 (Adlos App Standard)
      if (cipherText.contains(':')) {
        final parts = cipherText.split(':');
        if (parts.length == 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
          final iv = encrypt.IV.fromBase64(parts[0]);
          final encrypter = encrypt.Encrypter(encrypt.AES(key, mode: encrypt.AESMode.cbc));
          return encrypter.decrypt64(parts[1], iv: iv);
        }
      }

      // 2. Format: Kombinierte Raw-Bytes
      final combinedBytes = base64.decode(cipherText);
      if (combinedBytes.length > 16) {
        final iv = encrypt.IV(combinedBytes.sublist(0, 16));
        final encryptedBytes = combinedBytes.sublist(16);
        final encrypter = encrypt.Encrypter(encrypt.AES(key, mode: encrypt.AESMode.cbc));
        final encrypted = encrypt.Encrypted(Uint8List.fromList(encryptedBytes));
        return encrypter.decrypt(encrypted, iv: iv);
      }
    } catch (e) {
      debugPrint("Entschlüsselungsfehler: $e");
    }
    return cipherText;
  }

  /// Generiert einen deterministischen E2EE-Schlüssel für einen Raum als Fallback
  static String deriveDeterministicRoomKey(String roomId) {
    final bytes = utf8.encode('adlos_e2ee_secret_v1_$roomId');
    final hash = sha256.convert(bytes);
    return base64.encode(hash.bytes);
  }

  /// Speichert den Raum-Schlüssel in SharedPreferences
  static Future<void> saveRoomKey(String roomId, String roomKey) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('room_key_$roomId', roomKey);
  }

  /// Liest den Raum-Schlüssel aus SharedPreferences (Direkt-Chats nutzen immer den deterministischen E2EE-Schlüssel)
  static Future<String> getRoomKey(String roomId) async {
    if (!roomId.startsWith('g_')) {
      return deriveDeterministicRoomKey(roomId);
    }
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getString('room_key_$roomId');
    if (key != null && key.trim().isNotEmpty) {
      return key.trim();
    }
    return deriveDeterministicRoomKey(roomId);
  }

  /// Probiert automatisch den deterministischen Raumschlüssel und alle gespeicherten Raumschlüssel aus
  static Future<String> decryptWithAnyKey(String cipherText, {String? roomId}) async {
    if (cipherText.isEmpty) return cipherText;

    // Falls der Text bereits valides JSON ist
    if (cipherText.startsWith('{') && cipherText.endsWith('}')) {
      return cipherText;
    }

    if (roomId != null && roomId.isNotEmpty) {
      final detKey = deriveDeterministicRoomKey(roomId);
      try {
        final dec = decryptText(cipherText, detKey);
        if (dec != cipherText && dec.isNotEmpty && (dec.startsWith('{') || !isEncryptedBase64(dec))) {
          return dec;
        }
      } catch (_) {}
    }

    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getKeys().where((k) => k.startsWith('room_key_')).toList();

    for (final k in keys) {
      final roomKey = prefs.getString(k);
      if (roomKey != null && roomKey.isNotEmpty) {
        try {
          final decrypted = decryptText(cipherText, roomKey);
          if (decrypted != cipherText && decrypted.isNotEmpty) {
            if (decrypted.startsWith('{') || !isEncryptedBase64(decrypted)) {
              return decrypted;
            }
          }
        } catch (_) {}
      }
    }
    return cipherText;
  }

  /// Prüft, ob ein String aussieht wie ein unentschlüsselter AES/Base64-Ciphertext
  static bool isEncryptedBase64(String input) {
    if (input.length > 30 && !input.contains(' ') && RegExp(r'^[A-Za-z0-9+/=]+$').hasMatch(input)) {
      return true;
    }
    return false;
  }

  /// Bereinigt Titel, sodass niemals roher Verschlüsselungstext angezeigt wird
  static String sanitizeTitle(String rawTitle) {
    final trimmed = rawTitle.trim();
    if (trimmed.isEmpty) return 'Aufgabe / Termin';
    if (isEncryptedBase64(trimmed)) {
      return 'Aufgabe / Termin';
    }
    return trimmed;
  }
}
