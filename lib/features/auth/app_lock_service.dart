import 'dart:convert';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class AppLockService {
  AppLockService([FlutterSecureStorage? storage]) : _storage=storage??const FlutterSecureStorage();
  final FlutterSecureStorage _storage;
  Future<bool> get enabled async => await _storage.read(key:'app_lock_pin_hash_v1') != null;
  Future<void> setPin(String pin) async {
    if(!RegExp(r'^\d{6}$').hasMatch(pin)) throw ArgumentError('PIN must have 6 digits.');
    final salt=List<int>.generate(16, (_) => Random.secure().nextInt(256));
    final key=await Pbkdf2(macAlgorithm:Hmac.sha256(),iterations:210000,bits:256).deriveKey(secretKey:SecretKey(utf8.encode(pin)),nonce:salt);
    await _storage.write(key:'app_lock_pin_salt_v1',value:base64Encode(salt));
    await _storage.write(key:'app_lock_pin_hash_v1',value:base64Encode(await key.extractBytes()));
  }
  Future<bool> verify(String pin) async {
    try {final encoded=await _storage.read(key:'app_lock_pin_salt_v1'); final expected=await _storage.read(key:'app_lock_pin_hash_v1'); if(encoded==null||expected==null)return false;
      final actual=await Pbkdf2(macAlgorithm:Hmac.sha256(),iterations:210000,bits:256).deriveKey(secretKey:SecretKey(utf8.encode(pin)),nonce:base64Decode(encoded));
      final bytes=await actual.extractBytes(), target=base64Decode(expected); if(bytes.length!=target.length)return false; var diff=0;for(var i=0;i<bytes.length;i++){diff|=bytes[i]^target[i];}return diff==0;
    }catch(_){return false;}
  }
  Future<void> disable() async {await _storage.delete(key:'app_lock_pin_hash_v1'); await _storage.delete(key:'app_lock_pin_salt_v1');}
}
