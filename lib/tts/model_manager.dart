import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../app_state.dart';
import 'sherpa_local.dart';

/// Top-level so the isolate closure captures only the two paths.
Future<void> _extract(String archive, String outDir) => Isolate.run(() => extractFileToDisk(archive, outDir));

class ModelSpec {
  const ModelSpec({
    required this.id,
    required this.name,
    required this.kind,
    required this.url,
    required this.sizeMb,
    required this.license,
    required this.attribution,
  });
  final String id;
  final String name;
  final LocalModelKind kind;
  final String url;
  final int sizeMb;
  final String license;
  final String attribution;
}

/// On-device models are downloaded into <Library>/models/ only when the user
/// asks. They come from the sherpa-onnx model releases on GitHub.
class ModelManager {
  ModelManager(this.app);
  final AppServices app;

  static const pocket = ModelSpec(
    id: 'pocket-tts',
    name: 'Pocket TTS (English, int8)',
    kind: LocalModelKind.pocket,
    url: 'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/sherpa-onnx-pocket-tts-int8-2026-01-26.tar.bz2',
    sizeMb: 130,
    license: 'CC-BY-4.0',
    attribution: 'Pocket TTS by Kyutai (kyutai-labs/pocket-tts), weights under CC BY 4.0. '
        'Converted for sherpa-onnx by the k2-fsa project (Apache-2.0).',
  );

  static const kokoro = ModelSpec(
    id: 'kokoro-multi-lang',
    name: 'Kokoro multi-lang v1.0 (Chinese + English)',
    kind: LocalModelKind.kokoro,
    url: 'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-int8-multi-lang-v1_0.tar.bz2',
    sizeMb: 140,
    license: 'Apache-2.0',
    attribution: 'Kokoro-82M by hexgrad (Apache-2.0). Converted for sherpa-onnx by the k2-fsa project.',
  );

  static const all = [pocket, kokoro];

  final ValueNotifier<Map<String, double>> progress = ValueNotifier({});
  final Map<String, CancelToken> _cancel = {};

  String dirFor(ModelSpec m) => p.join(app.paths.models, m.id);

  LocalModelFiles? files(ModelSpec m) => LocalModelFiles.detect(m.kind, dirFor(m));

  bool installed(ModelSpec m) => files(m) != null;

  Future<String?> download(ModelSpec m, {String? overrideUrl}) async {
    final dir = dirFor(m);
    final tmp = p.join(app.paths.models, '${m.id}.download.tar.bz2');
    final token = CancelToken();
    _cancel[m.id] = token;
    void setP(double v) => progress.value = {...progress.value, m.id: v};
    try {
      setP(0);
      await Dio().download(
        overrideUrl ?? m.url,
        tmp,
        cancelToken: token,
        onReceiveProgress: (r, t) => setP(t > 0 ? r / t * 0.8 : 0),
      );
      setP(0.82);
      if (await Directory(dir).exists()) await Directory(dir).delete(recursive: true);
      await Directory(dir).create(recursive: true);
      await _extract(tmp, dir);
      await File(tmp).delete();
      setP(1);
      if (files(m) == null) return 'Downloaded, but the model files were not recognised.';
      await app.tts.resetLocalEngines();
      if (m.kind == LocalModelKind.pocket) await app.voices.ensurePocketProfile();
      return null;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) return 'Cancelled';
      return 'Download failed: ${e.message}';
    } catch (e) {
      return 'Install failed: $e';
    } finally {
      _cancel.remove(m.id);
      final pr = {...progress.value}..remove(m.id);
      progress.value = pr;
      try {
        if (await File(tmp).exists()) await File(tmp).delete();
      } catch (_) {}
    }
  }

  void cancel(ModelSpec m) => _cancel[m.id]?.cancel();

  Future<void> remove(ModelSpec m) async {
    await app.tts.resetLocalEngines();
    final d = Directory(dirFor(m));
    if (await d.exists()) await d.delete(recursive: true);
  }
}
