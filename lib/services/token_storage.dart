import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class TokenStorage {
  static const _kAccessToken = 'xa_access_token';
  static const _kRefreshToken = 'xa_refresh_token';
  static const _kPin = 'xa_pin';
  static const _kDeviceId = 'xa_device_id';
  static const _kAutoReset = 'xa_auto_reset';
  static const _kAutoTempParkAfterAutoReset =
      'xa_auto_temp_park_after_auto_reset';

  Future<void> saveTokens({
    required String accessToken,
    String? refreshToken,
    String? pin,
  }) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kAccessToken, accessToken);
    if (refreshToken != null) {
      await sp.setString(_kRefreshToken, refreshToken);
    }
    if (pin != null) {
      await sp.setString(_kPin, pin);
    }
  }

  Future<String?> getAccessToken() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(_kAccessToken);
  }

  Future<String?> getRefreshToken() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(_kRefreshToken);
  }

  Future<String?> getPin() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(_kPin);
  }

  Future<void> clear() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_kAccessToken);
    await sp.remove(_kRefreshToken);
    await sp.remove(_kPin);
  }

  Future<String> getOrCreateDeviceId() async {
    final sp = await SharedPreferences.getInstance();
    var id = sp.getString(_kDeviceId);
    if (id == null || id.isEmpty) {
      final now = DateTime.now();
      id = '${now.microsecondsSinceEpoch}${1000000 + now.millisecond}';
      await sp.setString(_kDeviceId, id);
    }
    return id;
  }

  Future<bool> getAutoReset() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getBool(_kAutoReset) ?? false;
  }

  Future<void> setAutoReset(bool value) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kAutoReset, value);
  }

  Future<bool> getAutoTempParkAfterAutoReset() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getBool(_kAutoTempParkAfterAutoReset) ?? false;
  }

  Future<void> setAutoTempParkAfterAutoReset(bool value) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kAutoTempParkAfterAutoReset, value);
  }

  Future<String> exportLoginState() async {
    return jsonEncode({
      'accessToken': await getAccessToken(),
      'refreshToken': await getRefreshToken(),
      'pin': await getPin(),
      'deviceId': await getOrCreateDeviceId(),
    });
  }

  Future<bool> importLoginState(String raw) async {
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return false;
      final accessToken = data['accessToken']?.toString();
      if (accessToken == null || accessToken.isEmpty) return false;
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kAccessToken, accessToken);
      final refreshToken = data['refreshToken']?.toString();
      if (refreshToken != null && refreshToken.isNotEmpty) {
        await sp.setString(_kRefreshToken, refreshToken);
      }
      final pin = data['pin']?.toString();
      if (pin != null && pin.isNotEmpty) {
        await sp.setString(_kPin, pin);
      }
      final deviceId = data['deviceId']?.toString();
      if (deviceId != null && deviceId.isNotEmpty) {
        await sp.setString(_kDeviceId, deviceId);
      }
      return true;
    } catch (_) {
      return false;
    }
  }
}
