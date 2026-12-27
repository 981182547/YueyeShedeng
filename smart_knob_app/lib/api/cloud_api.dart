import 'dart:convert';
import 'dart:io';

import '../models/knob_models.dart';

/// 对接 Python FastAPI 后台的轻量 HTTP 客户端。
///
/// 直接复用标准库 dart:io HttpClient，不引入额外第三方网络依赖。
class CloudApi {
  // One product endpoint; customers never enter a server URL or shared secret.
  static const productUrl = String.fromEnvironment(
    'SPOTLIGHT_API_URL',
    defaultValue: 'http://101.201.141.90:8000',
  );
  String baseUrl;
  String? authToken;
  void Function()? onUnauthorized;

  CloudApi({this.baseUrl = productUrl, this.authToken});

  Future<Map<String, dynamic>> weather(String id, {int? cityId, bool clear = false}) =>
      _request(clear ? 'DELETE' : cityId == null ? 'GET' : 'PUT',
        '/api/v1/devices/${Uri.encodeComponent(id)}/weather',
        body: cityId == null ? null : {'city_id': cityId});

  Future<List<Map<String, dynamic>>> cities(String id, String query) async {
    final data = await _request('POST','/api/v1/devices/${Uri.encodeComponent(id)}/weather-cities',
      body: {'query': query});
    return (data['cities'] as List).cast<Map<String,dynamic>>();
  }

  Future<Map<String, dynamic>> bindingChallenge(
    String deviceId,
    String clientId,
  ) => _request(
    'POST',
    '/api/v1/activation/app/challenge',
    body: {'device_id': deviceId, 'client_id': clientId},
  );

  Future<Map<String, dynamic>> completeBinding(
    String challengeId,
    String proof,
  ) => _request(
    'POST',
    '/api/v1/activation/app/complete',
    body: {'challenge_id': challengeId, 'proof': proof},
  );

  Uri _uri(String path, [Map<String, String>? query]) {
    final clean = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$clean$path').replace(queryParameters: query);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, Object?>? body,
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final token = authToken;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.openUrl(method, _uri(path, query));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token != null && token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final resp = await req.close().timeout(timeout);
      final text = await resp.transform(utf8.decoder).join().timeout(timeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        if (resp.statusCode == 401 &&
            req.headers.value(HttpHeaders.authorizationHeader) ==
                'Bearer $authToken') {
          onUnauthorized?.call();
        }
        throw HttpException('HTTP ${resp.statusCode}: $text');
      }
      final decoded = jsonDecode(text);
      return decoded is Map<String, dynamic> ? decoded : {'data': decoded};
    } finally {
      client.close(force: true);
    }
  }

  /// 查询设备 AI 语音额度与套餐状态：GET /api/v1/devices/{id}/quota
  Future<AiQuota> fetchQuota(String deviceId) async {
    final d = await _request('GET', '/api/v1/devices/$deviceId/quota');
    return _account(d);
  }

  AiQuota _account(Map<String, dynamic> d) {
    return AiQuota(
      aiEnabled: d['ai_enabled'] as bool?,
      roleId: d['role_id'] as String?,
      toneId: d['tone_id'] as String?,
      planNameZh: (d['plan_name_zh'] as String?) ?? '基础套餐',
      planNameEn: (d['plan_name_en'] as String?) ?? 'Standard Plan',
      expireDate: (d['expire_date'] as String?) ?? '--',
      todayUsed: (d['today_used'] as num?)?.toInt() ?? 0,
      todayLimit: (d['today_limit'] as num?)?.toInt() ?? 0,
      monthUsed: (d['month_used'] as num?)?.toInt() ?? 0,
      monthLimit: (d['month_limit'] as num?)?.toInt() ?? 0,
      longTermMemory: (d['memory_enabled'] as bool?) ?? true,
      memorySummaryZh: (d['memory_zh'] as String?) ?? '',
      memorySummaryEn: (d['memory_en'] as String?) ?? '',
    );
  }

  Future<Set<String>> availableTones() async {
    final json = await _request(
      'GET',
      '/api/v1/voice/voices',
      timeout: const Duration(seconds: 4),
    );
    final items = json['voices'] as List;
    final ids = items
        .whereType<Map>()
        .map((e) => e['id'])
        .whereType<String>()
        .toSet();
    if (!kVoiceTones.any((t) => ids.contains(t.id))) {
      throw const FormatException('No compatible voices');
    }
    return ids;
  }

  /// 同步 AI 角色 / 音色 / 记忆设置：PUT /api/v1/devices/{id}/ai-config
  Future<void> updateAiConfig({
    required String deviceId,
    required bool enabled,
    required String roleId,
    required String toneId,
    required bool longTermMemory,
  }) async {
    await _request(
      'PUT',
      '/api/v1/devices/$deviceId/ai-config',
      body: {
        'enabled': enabled,
        'role_id': roleId,
        'tone_id': toneId,
        'memory_enabled': longTermMemory,
      },
    );
  }

  /// 激活码（卡密）兑换续期：POST /api/v1/devices/{id}/redeem
  Future<Map<String, dynamic>> redeemCode(String deviceId, String code) =>
      _request(
        'POST',
        '/api/v1/devices/$deviceId/redeem',
        body: {'code': code},
      );

  /// 检查最新固件版本：GET /api/v1/ota/latest?current=2.0.1&board=knob
  Future<Map<String, dynamic>> checkOta(
    String currentFw, {
    String board = 'knob',
  }) => _request(
    'GET',
    '/api/v1/ota/latest',
    query: {'current': currentFw, 'board': board},
  );

  /// 绑定设备及模块能力：POST /api/v1/devices/bind
  Future<AiQuota> bindDevice(
    String deviceId,
    String alias, {
    bool? hasCampModule,
  }) {
    final body = <String, Object?>{'device_id': deviceId, 'alias': alias};
    if (hasCampModule != null) body['has_camp_module'] = hasCampModule;
    return _request('POST', '/api/v1/devices/bind', body: body).then(_account);
  }

  /// 同步设备选配模块（纯射灯 vs 含露营电机盒）：PUT /api/v1/devices/{id}/modules
  Future<void> updateModules(String deviceId, {required bool hasCampModule}) =>
      _request(
        'PUT',
        '/api/v1/devices/$deviceId/modules',
        body: {'has_camp_module': hasCampModule},
      );

  /// 发送多轮记忆 AI 对话与控灯意图请求：POST /api/v1/voice/chat
  Future<Map<String, dynamic>> sendVoiceChat({
    required String deviceId,
    required String text,
    Map<String, Object?>? context,
  }) {
    final body = <String, Object?>{'device_id': deviceId, 'text': text};
    if (context != null) body['context'] = context;
    return _request(
      'POST',
      '/api/v1/voice/chat',
      body: body,
      timeout: const Duration(seconds: 90),
    );
  }

  /// 合成试听或回复音频，密钥始终保存在服务器端。
  Future<String> synthesizeSpeech({
    required String deviceId,
    required String toneId,
    required String language,
    String? text,
  }) async {
    final result = await _request(
      'POST',
      '/api/v1/voice/tts',
      body: {
        'device_id': deviceId,
        'tone_id': toneId,
        'language': language,
        'text': ?text,
      },
      timeout: const Duration(seconds: 40),
    );
    final url = result['audio_url'] as String?;
    if (url == null || Uri.tryParse(url)?.scheme != 'https') {
      throw const FormatException('Invalid speech audio URL');
    }
    return url;
  }

  /// 清空设备对话记忆：DELETE /api/v1/devices/{id}/memory
  Future<void> clearMemory(String deviceId) =>
      _request('DELETE', '/api/v1/devices/$deviceId/memory');
}
