import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'token_storage.dart';

class XiaoanApiException implements Exception {
  final String? code;
  final String message;
  XiaoanApiException(this.message, {this.code});
  @override
  String toString() => 'XiaoanApiException($code): $message';
}

class XiaoanLoginResult {
  final String accessToken;
  final String? refreshToken;
  final String? pin;
  XiaoanLoginResult({required this.accessToken, this.refreshToken, this.pin});
}

class XiaoanApi {
  XiaoanApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  final TokenStorage _storage = TokenStorage();

  static const String _tenantId = '2735';
  static const String _secret = 'xiaoantech';
  static const String _platformSign =
      'baaa736828207439964309efde598b2a6ca3d9888cb6f1eaa03b2799b8c6780c';
  static const String _appId = 'wx9c7f32b0e0c51f94';
  static const String _clientVersion = '5.26.0';
  static const String _userAgent =
      'Mozilla/5.0 (Linux; Android 12; SM-F926U Build/V417IR; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/110.0.5481.154 Safari/537.36 MMWEBID/3244 MicroMessenger/8.0.80.3220(0x2800503E) WeChat/arm64 Weixin NetType/WIFI Language/en ABI/arm64 MiniProgramEnv/android';

  static const String _mainBaseUrl =
      'https://ebike-client-prod2.xiaoantech.com';

  String _genTraceId() {
    final t = DateTime.now().millisecondsSinceEpoch;
    final r = Random().nextInt(900000000) + 100000000;
    return '$t$r';
  }

  Future<_SignedRequest> _sign(Map<String, dynamic> params) async {
    final deviceId = await _storage.getOrCreateDeviceId();
    final t = DateTime.now().millisecondsSinceEpoch;

    final ordered = <String, dynamic>{
      'platform': 'wechat',
      'traceId': _genTraceId(),
      'deviceId': deviceId,
      'tenantId': _tenantId,
      'version': _clientVersion,
      ...params,
    };

    final bodyStr = jsonEncode(ordered);
    final sigSource = bodyStr + '_t=$t' + _platformSign;
    final sig = sha256.convert(utf8.encode(sigSource)).toString();

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'accept-language': 'zh-CN',
      'X-App-Id': _appId,
      'User-Agent': _userAgent,
      '_t': '$t',
      '_s': sig,
      '_ssv': '2.0',
    };

    return _SignedRequest(headers: headers, body: bodyStr);
  }

  Future<Map<String, dynamic>> _post(
      String host, String path, Map<String, dynamic> params,
      {bool basicAuth = false, bool auth = false}) async {
    final req = await _sign(params);
    if (basicAuth) {
      final basic = base64Encode(utf8.encode('$_tenantId:$_secret'));
      req.headers['Authorization'] = 'Basic $basic';
    } else if (auth) {
      final accessToken = await _storage.getAccessToken();
      if (accessToken != null && accessToken.isNotEmpty) {
        req.headers['Authorization'] = 'Bearer $accessToken';
      }
    }
    final resp = await _client.post(
      Uri.parse('$host$path'),
      headers: req.headers,
      body: req.body,
    );

    Map<String, dynamic> json;
    try {
      json = jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {
      throw XiaoanApiException('HTTP ${resp.statusCode}: ${resp.body}');
    }

    final success = json['success'] == true;
    final code = json['code']?.toString();
    final msg = json['msg']?.toString() ?? '';

    if (!success) {
      throw XiaoanApiException(msg.isEmpty ? '请求失败' : msg, code: code);
    }
    return json;
  }

  Future<void> sendSmsCode(String phone) async {
    await _post(_mainBaseUrl, '/client/code/send', {
      'phone': '+86-$phone',
      'scene': 1,
    });
  }

  Future<XiaoanLoginResult> login({
    required String phone,
    required String smsCode,
  }) async {
    final json = await _post(
        _mainBaseUrl,
        '/oauth/token',
        {
          'grant_type': 'phone_code',
          'phone': '+86-$phone',
          'messageCode': smsCode,
        },
        basicAuth: true);
    final data = (json['data'] as Map?) ?? {};
    final accessToken =
        data['accessToken']?.toString() ?? data['access_token']?.toString();
    final refreshToken =
        data['refreshToken']?.toString() ?? data['refresh_token']?.toString();
    final pin = data['pin']?.toString();
    if (accessToken == null || accessToken.isEmpty) {
      throw XiaoanApiException('登录返回里没有 accessToken：$json');
    }
    await _storage.saveTokens(
      accessToken: accessToken,
      refreshToken: refreshToken,
      pin: pin,
    );
    return XiaoanLoginResult(
        accessToken: accessToken, refreshToken: refreshToken, pin: pin);
  }

  Future<XiaoanLoginResult> refreshAccessToken() async {
    final refreshToken = await _storage.getRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) {
      throw XiaoanApiException('本地没有 refreshToken');
    }
    final json = await _post(
        _mainBaseUrl,
        '/oauth/token',
        {
          'grant_type': 'refresh_token',
          'refresh_token': refreshToken,
        },
        basicAuth: true);
    final data = (json['data'] as Map?) ?? {};
    final accessToken =
        data['accessToken']?.toString() ?? data['access_token']?.toString();
    final newRefreshToken =
        data['refreshToken']?.toString() ?? data['refresh_token']?.toString();
    if (accessToken == null || accessToken.isEmpty) {
      throw XiaoanApiException('刷新返回里没有 accessToken：$json');
    }
    await _storage.saveTokens(
      accessToken: accessToken,
      refreshToken: newRefreshToken ?? refreshToken,
    );
    return XiaoanLoginResult(
        accessToken: accessToken, refreshToken: newRefreshToken);
  }

  Future<Map<String, dynamic>> getServiceArea({
    required double lat,
    required double lng,
  }) async {
    final json =
        await _postAuthed('/client/fence/serviceArea/getByLocationV2', {
      'lat': lat,
      'lng': lng,
    });
    return (json['data'] as Map?)?.cast<String, dynamic>() ?? {};
  }

  Future<Map<String, dynamic>> getNearFence({
    required double lat,
    required double lng,
    required String serviceId,
  }) async {
    final json = await _postAuthed('/client/fence/serviceArea/getNearFenceV2', {
      'locationDTO': {'lat': lat, 'lng': lng},
      'serviceId': serviceId,
    });
    return (json['data'] as Map?)?.cast<String, dynamic>() ?? {};
  }

  Future<Map<String, dynamic>> getCarInfoData(String carId) async {
    final json = await _post(_mainBaseUrl, '/client/rent/getCarInfoData', {
      'carId': carId,
    });
    return (json['data'] as Map?)?.cast<String, dynamic>() ?? {};
  }

  Future<Map<String, dynamic>> openBikeByNetwork({
    required String carId,
    required double userLat,
    required double userLng,
    String bookId = '',
  }) async {
    final pin = await _storage.getPin() ?? '';
    final json = await _postAuthed('/client/rent/network/ride', {
      'carId': carId,
      'userLat': userLat,
      'userLng': userLng,
      'userPin': pin,
      'bookId': bookId,
    });
    return (json['data'] as Map?)?.cast<String, dynamic>() ?? {};
  }

  Future<Map<String, dynamic>> getRideInfo({
    required double userLat,
    required double userLng,
  }) async {
    final pin = await _storage.getPin() ?? '';
    final json = await _postAuthed('/client/rent/getRideInfo', {
      'userLat': userLat,
      'userLng': userLng,
      'userPin': pin,
    });
    return (json['data'] as Map?)?.cast<String, dynamic>() ?? {};
  }

  Future<void> playBikeVoice(String imei) async {
    await _postAuthed('/client/paas/device/carSearchVoice', {
      'imei': imei,
    });
  }

  Future<void> tempPark({
    required String carId,
    required double userLat,
    required double userLng,
  }) async {
    final pin = await _storage.getPin() ?? '';
    await _postAuthed('/client/rent/tempParking', {
      'carId': carId,
      'userLat': userLat,
      'userLng': userLng,
      'userPin': pin,
    });
  }

  Future<void> endTempPark({
    required String carId,
    required double userLat,
    required double userLng,
  }) async {
    final pin = await _storage.getPin() ?? '';
    await _postAuthed('/client/rent/endParking', {
      'carId': carId,
      'userLat': userLat,
      'userLng': userLng,
      'userPin': pin,
    });
  }

  Future<Map<String, dynamic>> returnBike({
    required String carId,
    required String orderId,
    required double userLat,
    required double userLng,
  }) async {
    final pin = await _storage.getPin() ?? '';
    final json = await _postAuthed('/client/rent/network/return', {
      'carId': carId,
      'orderId': orderId,
      'userLat': userLat,
      'userLng': userLng,
      'userPin': pin,
    });
    return (json['data'] as Map?)?.cast<String, dynamic>() ?? {};
  }

  static const Set<String> _tokenExpiredCodes = {'00005', '00013'};
  static Future<XiaoanLoginResult>? _refreshing;

  Future<Map<String, dynamic>> _postAuthed(
      String path, Map<String, dynamic> params) async {
    final usedToken = await _storage.getAccessToken();
    try {
      return await _post(_mainBaseUrl, path, params, auth: true);
    } on XiaoanApiException catch (e) {
      if (!_tokenExpiredCodes.contains(e.code)) rethrow;
      final currentToken = await _storage.getAccessToken();
      if (currentToken == usedToken) {
        await (_refreshing ??=
            refreshAccessToken().whenComplete(() => _refreshing = null));
      }
      return await _post(_mainBaseUrl, path, params, auth: true);
    }
  }

  Future<String?> getStoredPin() => _storage.getPin();

  Future<Map<String, dynamic>> getPersonInfo() async {
    final json = await _postAuthed('/client/user/user/personInfoV2', {});
    return (json['data'] as Map?)?.cast<String, dynamic>() ?? {};
  }

  Future<Map<String, dynamic>> getUserAccount({
    required String pin,
    required String serviceId,
  }) async {
    final json =
        await _postAuthed('/ebike_account/user_account/client/user_account', {
      'pin': pin,
      'service_id': serviceId,
    });
    return (json['data'] as Map?)?.cast<String, dynamic>() ?? {};
  }

  Future<Map<String, dynamic>> getUserRidingCards({
    required String pin,
    required String serviceId,
  }) async {
    final json =
        await _postAuthed('/ebike_account/riding_card/client/get_riding_card', {
      'pin': pin,
      'service_id': serviceId,
    });
    return (json['data'] as Map?)?.cast<String, dynamic>() ?? {};
  }

  List<Map<String, dynamic>> _mapList(dynamic v) {
    if (v is Map && v['data'] is List) v = v['data'];
    if (v is! List) return [];
    return v.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  }

  Future<List<Map<String, dynamic>>> getRidingCardConfigs(
      String serviceId) async {
    final json = await _postAuthed(
        '/ebike_marketing/riding_config/client/platform/riding_config_list', {
      'service_id': serviceId,
    });
    return _mapList(json['data']);
  }

  Future<Map<String, dynamic>> getRidingCardConfigDetail(
      String configId) async {
    final json = await _postAuthed(
        '/ebike_marketing/riding_config/client/platform/riding_config_detail', {
      'riding_card_config_id': configId,
    });
    return (json['data'] as Map?)?.cast<String, dynamic>() ?? {};
  }

  Future<Map<String, dynamic>> getRidingCardRule(String serviceId) async {
    final json = await _postAuthed(
        '/ebike_marketing/riding_config/client/platform/riding_config_get_rule',
        {
          'service_id': serviceId,
        });
    final data = json['data'];
    if (data is Map && data['data'] is Map) {
      return (data['data'] as Map).cast<String, dynamic>();
    }
    return data is Map ? data.cast<String, dynamic>() : {};
  }

  Future<void> logout() => _storage.clear();
}

class _SignedRequest {
  final Map<String, String> headers;
  final String body;
  _SignedRequest({required this.headers, required this.body});
}
