import 'package:dio/dio.dart';

import '../audio_decode.dart';
import '../engine.dart';
import 'http_provider.dart';

/// OpenAI's /v1/audio/speech and every server that copies it (OpenAI itself,
/// AllTalk, LocalAI, openedai-speech, …).
class OpenAiCompatibleProvider extends HttpTtsProvider {
  OpenAiCompatibleProvider(ProviderConfig config, {this.allTalk = false})
      : super(config, defaultParallel: 2, defaultRpm: 0, where: allTalk ? ProviderPlace.selfHosted : _placeOf(config));

  final bool allTalk;

  static ProviderPlace _placeOf(ProviderConfig c) =>
      HttpTtsProvider.normalizeBase(c.str('baseUrl', 'https://api.openai.com')).contains('api.openai.com')
          ? ProviderPlace.cloud
          : ProviderPlace.selfHosted;

  @override
  String get baseUrl => HttpTtsProvider.normalizeBase(config.str('baseUrl', allTalk ? 'http://192.168.1.10:7851' : 'https://api.openai.com'));
  bool get isOpenAi => baseUrl.contains('api.openai.com');
  @override
  bool get keyOptional => !isOpenAi;
  @override
  int get maxChars => 3000;
  String get model => config.str('model', isOpenAi ? 'gpt-4o-mini-tts' : 'tts-1');

  /// OpenAI's "pcm" is raw 24 kHz s16le; other servers use their own rate
  /// for "pcm", so WAV (self-describing) is the default for them.
  String get format => config.str('format', isOpenAi ? 'pcm' : 'wav');

  Future<Map<String, String>> _headers() async {
    final k = await apiKey();
    if (isOpenAi && (k == null || k.isEmpty)) await requireKey();
    return {if (k != null && k.isNotEmpty) 'Authorization': 'Bearer $k'};
  }

  static const _openAiVoices = ['alloy', 'ash', 'ballad', 'coral', 'echo', 'fable', 'nova', 'onyx', 'sage', 'shimmer', 'verse'];

  @override
  Future<List<Voice>> fetchVoices() async {
    // A list typed in the provider's settings wins.
    final typed = config.str('voices').split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    if (typed.isNotEmpty) return [for (final v in typed) Voice(id: v, name: v, lang: '*')];
    if (!isOpenAi) {
      for (final path in allTalk ? const ['/api/voices', '/v1/audio/voices'] : const ['/v1/audio/voices', '/v1/voices', '/api/voices']) {
        try {
          final r = await dio.get<dynamic>('$baseUrl$path', options: Options(headers: await _headers()));
          if (r.statusCode != 200) continue;
          final list = HttpTtsProvider.jsonList(r.data);
          final out = <Voice>[
            for (final v in list)
              if (v is String)
                Voice(id: v, name: v, lang: '*')
              else if (v is Map)
                Voice(
                  id: '${v['id'] ?? v['voice_id'] ?? v['name']}',
                  name: '${v['name'] ?? v['id']}',
                  lang: '${v['language'] ?? v['lang'] ?? '*'}'.split(RegExp('[-_]')).first,
                  gender: HttpTtsProvider.genderOf(v['gender']),
                ),
          ];
          if (out.isNotEmpty) return out;
        } on DioException {
          continue;
        }
      }
    } else {
      // OpenAI has no list endpoint; checking the key needs one call.
      final r = await dio.get<dynamic>('$baseUrl/v1/models', options: Options(headers: await _headers()));
      check(r);
    }
    return [for (final v in _openAiVoices) Voice(id: v, name: HttpTtsProvider.titleCase(v), lang: '*')];
  }

  @override
  Future<PcmAudio> synth(String text, String voice, SynthParams p) async {
    final r = await dio.post<List<int>>(
      '$baseUrl/v1/audio/speech',
      data: {
        'model': model,
        'input': text,
        'voice': voice,
        'response_format': format,
        if (p.speed != 1.0) 'speed': p.speed.clamp(0.25, 4.0),
      },
      options: Options(headers: await _headers(), responseType: ResponseType.bytes),
    );
    check(r);
    return toPipelinePcm(
      HttpTtsProvider.bytesOf(r.data),
      rawRate: format == 'pcm' ? 24000 : null,
      contentType: r.headers.value('content-type'),
    );
  }
}

/// Piper's HTTP server. The current server (piper1-gpl) takes JSON at "/"
/// and lists voices at /voices; the older one takes the plain text as the
/// body. Both answer with WAV at the model's own rate (often 22,050 Hz).
class PiperProvider extends HttpTtsProvider {
  PiperProvider(super.config) : super(defaultParallel: 1, defaultRpm: 0, where: ProviderPlace.selfHosted);

  @override
  String get baseUrl => HttpTtsProvider.normalizeBase(config.str('baseUrl', 'http://192.168.1.10:5000'));
  @override
  bool get keyOptional => true;
  @override
  int get maxChars => 2000;

  bool? _jsonServer;

  @override
  Future<List<Voice>> fetchVoices() async {
    final r = await dio.get<dynamic>('$baseUrl/voices');
    if (r.statusCode == 404) {
      _jsonServer = false;
      return [Voice(id: '', name: 'Server voice', lang: config.str('lang', '*'))];
    }
    check(r);
    _jsonServer = true;
    final out = <Voice>[];
    for (final v in HttpTtsProvider.jsonList(r.data)) {
      if (v is! Map) continue;
      final id = '${v['id'] ?? v['key'] ?? v['name']}';
      final lang = (v['language'] is Map ? (v['language'] as Map)['family'] : v['language'])?.toString() ?? id.split(RegExp('[-_]')).first;
      out.add(Voice(id: id, name: id.replaceAll('_', ' ').replaceAll('-', ' · '), lang: lang.isEmpty ? '*' : lang));
    }
    return out.isEmpty ? [Voice(id: '', name: 'Server voice', lang: '*')] : out;
  }

  @override
  Future<PcmAudio> synth(String text, String voice, SynthParams p) async {
    if (_jsonServer == null) {
      try {
        await listVoices();
      } catch (_) {
        _jsonServer = false;
      }
    }
    final Response<List<int>> r;
    if (_jsonServer == true) {
      r = await dio.post<List<int>>(
        '$baseUrl/',
        data: {
          'text': text,
          if (voice.isNotEmpty) 'voice': voice,
          if (p.speed != 1.0) 'length_scale': 1.0 / p.speed.clamp(0.5, 2.0),
        },
        options: Options(responseType: ResponseType.bytes),
      );
    } else {
      r = await dio.post<List<int>>(
        '$baseUrl/',
        data: text,
        options: Options(headers: {'Content-Type': 'text/plain; charset=utf-8'}, responseType: ResponseType.bytes),
      );
    }
    check(r);
    return toPipelinePcm(HttpTtsProvider.bytesOf(r.data), contentType: r.headers.value('content-type'));
  }
}
