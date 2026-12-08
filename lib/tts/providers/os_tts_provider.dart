import 'dart:async';
import 'dart:io';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:path/path.dart' as p;

import '../audio_decode.dart';
import '../engine.dart';
import '../languages.dart';

/// The phone's own voices (Android TextToSpeech, iOS AVSpeechSynthesizer)
/// through flutter_tts: works offline with no setup, in any language the
/// phone has a voice for. Also the last fallback when nothing else can read
/// a passage.
///
/// Voice ids are "locale|name"; an empty voice means the phone's default for
/// the passage's language.
class OsTtsProvider extends TtsEngine {
  final FlutterTts _tts = FlutterTts();
  Future<void> _lock = Future.value();
  bool _ready = false;
  List<Voice>? _voices;

  @override
  String get id => 'os-tts';
  @override
  String get label => "Phone's built-in voices";
  @override
  bool get isRemote => false;
  @override
  ProviderPlace get place => ProviderPlace.device;
  @override
  EngineCaps get caps => EngineCaps(languages: kBookLanguages.toSet(), sampleRate: 24000, maxChars: 3000, maxParallel: 1);

  Future<void> _init() async {
    if (_ready) return;
    await _tts.awaitSynthCompletion(true);
    _ready = true;
  }

  /// flutter_tts drives one platform engine: calls must not overlap.
  Future<T> _serial<T>(Future<T> Function() f) {
    final c = Completer<T>();
    _lock = _lock.then((_) async {
      try {
        c.complete(await f());
      } catch (e, st) {
        c.completeError(e, st);
      }
    });
    return c.future;
  }

  @override
  Future<bool> isAvailable() async {
    try {
      return (await listVoices()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<Voice>> listVoices() async {
    if (_voices != null) return _voices!;
    final raw = await _serial(() async {
      await _init();
      return await _tts.getVoices;
    });
    final out = <Voice>[];
    for (final v in (raw as List? ?? const [])) {
      if (v is! Map) continue;
      final name = '${v['name'] ?? ''}';
      final locale = '${v['locale'] ?? ''}';
      if (name.isEmpty || locale.isEmpty) continue;
      final network = '${v['network_required'] ?? v['networkRequired'] ?? ''}' == '1' || v['network_required'] == true;
      final parts = locale.split(RegExp('[-_]'));
      out.add(Voice(
        id: '$locale|$name',
        name: _pretty(name),
        lang: langOfLocale(locale),
        accent: parts.length > 1 ? parts[1].toUpperCase() : null,
        gender: _genderOf(v['gender']),
        tags: [if (network) 'Needs internet', if ('${v['quality'] ?? ''}'.contains('high') || '${v['quality']}' == '400') 'High quality'],
      ));
    }
    out.sort((a, b) => a.lang == b.lang ? a.name.compareTo(b.name) : a.lang.compareTo(b.lang));
    return _voices = out;
  }

  static String? _genderOf(dynamic g) {
    final s = '${g ?? ''}'.toLowerCase();
    if (s.startsWith('f')) return 'f';
    if (s.startsWith('m')) return 'm';
    return null;
  }

  /// "en-us-x-iol-local" -> "en-us iol"; iOS names are already readable.
  static String _pretty(String n) {
    if (!n.contains('-x-')) return n;
    final parts = n.split('-x-');
    return '${parts[0]} ${parts[1].replaceAll('-local', '').replaceAll('-network', ' (online)')}';
  }

  @override
  Future<PcmAudio> synthesize(String text, String voice, SynthParams sp) => _serial(() async {
        await _init();
        if (voice.contains('|')) {
          final i = voice.indexOf('|');
          await _tts.setVoice({'locale': voice.substring(0, i), 'name': voice.substring(i + 1)});
        } else {
          final ok = await _tts.isLanguageAvailable(localeFor(sp.lang));
          if (ok == false) {
            throw ProviderError(ProviderErrorKind.badRequest, 'The phone has no voice for ${localeFor(sp.lang)}. Install one in the system text-to-speech settings.');
          }
          await _tts.setLanguage(localeFor(sp.lang));
        }
        // 0.5 is normal speed on both Android and iOS.
        await _tts.setSpeechRate((0.5 * sp.speed).clamp(0.1, 1.0));
        final dir = await Directory(p.join(Directory.systemTemp.path, 'bh_os_tts')).create(recursive: true);
        final path = p.join(dir.path, 'utt_${DateTime.now().microsecondsSinceEpoch}.wav');
        final f = File(path);
        try {
          final r = await _tts.synthesizeToFile(text, path, true);
          if (r != 1 && r != true && !await f.exists()) {
            throw ProviderError(ProviderErrorKind.transient, "The phone's text-to-speech did not write any audio");
          }
          // Android finishes writing just after reporting completion on some phones.
          for (var i = 0; i < 20 && (!await f.exists() || await f.length() < 64); i++) {
            await Future.delayed(const Duration(milliseconds: 100));
          }
          final bytes = await f.readAsBytes();
          return await toPipelinePcm(bytes, contentType: 'audio/wav');
        } finally {
          try {
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      });

  @override
  Future<String?> testConnection() async {
    try {
      final v = await listVoices();
      if (v.isEmpty) return 'The phone has no text-to-speech voices installed.';
      return null;
    } catch (e) {
      return '$e';
    }
  }
}
