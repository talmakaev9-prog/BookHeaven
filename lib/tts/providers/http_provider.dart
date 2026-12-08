import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../core/settings.dart';
import '../engine.dart';
import '../languages.dart';
import '../rate_limiter.dart';

/// A provider the user added (a row in tts_providers). The API key is not
/// here: it is in secure storage under the row id.
class ProviderConfig {
  ProviderConfig({required this.row, required this.kind, required this.name, required this.fields});
  final int row;
  final String kind;
  final String name;
  final Map<String, dynamic> fields;

  String get providerId => '$kind#$row';

  String str(String key, [String fallback = '']) {
    final v = fields[key];
    if (v == null) return fallback;
    final s = '$v'.trim();
    return s.isEmpty ? fallback : s;
  }

  int? integer(String key) {
    final v = fields[key];
    if (v is num) return v.toInt();
    return int.tryParse('${v ?? ''}'.trim());
  }

  factory ProviderConfig.fromRow(Map<String, Object?> r) {
    Map<String, dynamic> f = {};
    try {
      f = Map<String, dynamic>.from(jsonDecode(r['config'] as String? ?? '{}') as Map);
    } catch (_) {}
    return ProviderConfig(row: r['id'] as int, kind: r['kind'] as String, name: r['name'] as String, fields: f);
  }

  /// 'elevenlabs#3' -> 3; null for built-in providers.
  static int? rowOf(String providerId) {
    final i = providerId.lastIndexOf('#');
    return i < 0 ? null : int.tryParse(providerId.substring(i + 1));
  }

  static String? kindOf(String providerId) {
    final i = providerId.lastIndexOf('#');
    return i < 0 ? null : providerId.substring(0, i);
  }
}

/// Base for providers reached over HTTP: rate limiting, typed errors, voice
/// list caching. Subclasses only build requests and parse answers.
abstract class HttpTtsProvider extends TtsEngine {
  HttpTtsProvider(this.config, {required this.defaultParallel, required this.defaultRpm, required this.where});

  final ProviderConfig config;
  final int defaultParallel;
  final int defaultRpm;
  final ProviderPlace where;

  late final RateLimiter limiter = RateLimiter(requestsPerMinute);

  final Dio dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 20),
    sendTimeout: const Duration(seconds: 60),
    receiveTimeout: const Duration(seconds: 180),
    validateStatus: (_) => true,
  ));

  List<Voice>? _voices;
  DateTime? _voicesAt;

  /// Base URL without a trailing slash.
  String get baseUrl;

  /// Longest text in one request.
  int get maxChars;

  /// Languages it can read (default: every book language).
  Set<String> get languages => kBookLanguages.toSet();

  /// Whether the provider can work without a key (self-hosted servers).
  bool get keyOptional => false;

  @override
  String get id => config.providerId;
  @override
  String get label => config.name;
  @override
  bool get isRemote => true;
  @override
  ProviderPlace get place => where;
  @override
  String? get host => Uri.tryParse(baseUrl)?.host;
  @override
  int get requestsPerMinute => config.integer('rpm') ?? defaultRpm;
  int get parallel => (config.integer('parallel') ?? defaultParallel).clamp(1, 8).toInt();
  @override
  EngineCaps get caps => EngineCaps(languages: languages, sampleRate: 24000, maxChars: maxChars, maxParallel: parallel);
  @override
  String get cacheTag => '$id|${config.str('model')}';

  Future<String?> apiKey() => Secrets.providerKey(config.row);

  Future<String> requireKey() async {
    final k = await apiKey();
    if (k == null || k.isEmpty) {
      throw ProviderError(ProviderErrorKind.auth, 'No API key for ${config.name}. Add it in Settings → TTS providers.');
    }
    return k;
  }

  @override
  Future<bool> isAvailable() async => (await testConnection()) == null;

  @override
  Future<List<Voice>> listVoices() async {
    final at = _voicesAt;
    if (_voices != null && at != null && DateTime.now().difference(at) < const Duration(minutes: 10)) return _voices!;
    try {
      _voices = await fetchVoices();
    } on DioException catch (e) {
      throw fromDio(e);
    }
    _voicesAt = DateTime.now();
    return _voices!;
  }

  Future<List<Voice>> fetchVoices();

  @override
  Future<PcmAudio> synthesize(String text, String voice, SynthParams p) async {
    await limiter.acquire();
    try {
      return await synth(text, voice, p);
    } on DioException catch (e) {
      throw fromDio(e);
    }
  }

  Future<PcmAudio> synth(String text, String voice, SynthParams p);

  @override
  Future<String?> testConnection() async {
    if (!keyOptional && ((await apiKey()) ?? '').isEmpty) return 'Add your API key first.';
    try {
      _voicesAt = null;
      final v = await listVoices();
      return v.isEmpty ? 'Connected, but no voices were listed.' : null;
    } catch (e) {
      return '$e';
    }
  }

  // ------------------------------------------------------------------ errors

  ProviderError fromDio(DioException e) => switch (e.type) {
        DioExceptionType.connectionError || DioExceptionType.connectionTimeout || DioExceptionType.unknown =>
          ProviderError(ProviderErrorKind.unavailable, '${config.name} is not reachable (${e.message ?? e.type.name})'),
        DioExceptionType.badCertificate => ProviderError(ProviderErrorKind.unavailable, '${config.name}: TLS certificate rejected'),
        _ => ProviderError(ProviderErrorKind.transient, '${config.name}: ${e.message ?? e.type.name}'),
      };

  /// Pulls a readable message out of an error body.
  static String messageOf(dynamic data) {
    String? find(dynamic v) {
      if (v == null) return null;
      if (v is String) return v.trim().isEmpty ? null : v.trim();
      if (v is Map) {
        for (final k in const ['message', 'detail', 'error', 'error_description', 'msg', 'status']) {
          final f = find(v[k]);
          if (f != null) return f;
        }
      }
      if (v is List && v.isNotEmpty) return find(v.first);
      return null;
    }

    dynamic d = data;
    if (d is List<int>) {
      try {
        d = utf8.decode(d, allowMalformed: true);
      } catch (_) {
        return '';
      }
    }
    if (d is String) {
      try {
        d = jsonDecode(d);
      } catch (_) {
        return d.length > 300 ? d.substring(0, 300) : d;
      }
    }
    final m = find(d) ?? '';
    return m.length > 300 ? m.substring(0, 300) : m;
  }

  /// Returns when [r] is a success; otherwise throws the typed error.
  void check(Response<dynamic> r) {
    final code = r.statusCode ?? 0;
    if (code >= 200 && code < 300) return;
    final msg = messageOf(r.data);
    final low = msg.toLowerCase();
    final who = config.name;
    final quotaWords = low.contains('quota') || low.contains('credit') || low.contains('insufficient') || low.contains('billing') ||
        low.contains('payment') || low.contains('exceeded your');
    if (code == 402 || ((code == 401 || code == 403 || code == 429) && quotaWords && !low.contains('concurrent'))) {
      throw ProviderError(ProviderErrorKind.quota, '$who: out of credit or quota${msg.isEmpty ? '' : ' ($msg)'}');
    }
    if (code == 401 || code == 403) {
      throw ProviderError(ProviderErrorKind.auth, '$who rejected the API key${msg.isEmpty ? '' : ' ($msg)'}');
    }
    if (code == 429) {
      final wait = parseRetryAfter(r.headers.value('retry-after')) ?? const Duration(seconds: 20);
      limiter.backoff(wait);
      throw ProviderError(ProviderErrorKind.rateLimited, '$who: too many requests; waiting ${wait.inSeconds} s', retryAfter: wait);
    }
    if (code == 400 || code == 404 || code == 413 || code == 415 || code == 422) {
      throw ProviderError(ProviderErrorKind.badRequest, '$who refused the request (HTTP $code)${msg.isEmpty ? '' : ': $msg'}');
    }
    if (code == 502 || code == 503 || code == 504) {
      throw ProviderError(ProviderErrorKind.transient, '$who is busy or down (HTTP $code)');
    }
    throw ProviderError(ProviderErrorKind.transient, '$who: HTTP $code${msg.isEmpty ? '' : ' ($msg)'}');
  }

  /// JSON body of a response that may arrive as a string.
  static Map<String, dynamic> jsonMap(dynamic data) {
    dynamic d = data;
    if (d is List<int>) d = utf8.decode(d);
    if (d is String) d = jsonDecode(d);
    if (d is Map) return Map<String, dynamic>.from(d);
    throw ProviderError(ProviderErrorKind.transient, 'Unexpected answer from the provider');
  }

  static List<dynamic> jsonList(dynamic data, [List<String> keys = const ['voices', 'data', 'items', 'results']]) {
    dynamic d = data;
    if (d is List<int>) d = utf8.decode(d);
    if (d is String) d = jsonDecode(d);
    if (d is List) return d;
    if (d is Map) {
      for (final k in keys) {
        if (d[k] is List) return d[k] as List;
      }
      // { "voiceName": {...}, ... } (Piper)
      return [
        for (final e in d.entries) {'id': e.key, if (e.value is Map) ...Map<String, dynamic>.from(e.value as Map)},
      ];
    }
    return const [];
  }

  static Uint8List bytesOf(dynamic data) {
    if (data is Uint8List) return data;
    if (data is List<int>) return Uint8List.fromList(data);
    if (data is String) return Uint8List.fromList(utf8.encode(data));
    return Uint8List(0);
  }

  /// "female" / "FEMALE" / "f" -> "f".
  static String? genderOf(dynamic v) {
    final s = '${v ?? ''}'.toLowerCase();
    if (s.startsWith('f') || s == 'woman') return 'f';
    if (s.startsWith('m') || s == 'man') return 'm';
    return null;
  }

  static String titleCase(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  /// Strips "/v1" and slashes users paste at the end of a base URL.
  static String normalizeBase(String url) {
    var u = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (u.endsWith('/v1')) u = u.substring(0, u.length - 3);
    return u;
  }
}
