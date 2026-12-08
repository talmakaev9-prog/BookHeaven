import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../epub/epub.dart';
import 'mp4_writer.dart';
import 'pcm.dart';
import 'text_prep.dart';

// Heavy, pure work of the audiobook pipeline, moved off the main isolate.
//
// The main isolate also runs the UI and the loopback server that feeds the
// reader WebView. Anything that blocks it for more than a frame makes the app
// stutter; blocking it for seconds (as the full-book work below did) makes the
// reader go white and the whole app look frozen.
//
// Every function here is top-level, so the closures handed to Isolate.run
// only capture their own arguments.

/// Which chunk hashes already have a cached .pcm file, with its sample count.
Future<Map<String, int>> cachedChunkSamples(String cacheDir, List<String> hashes) =>
    Isolate.run(() {
      final out = <String, int>{};
      for (final h in hashes) {
        final f = File(p.join(cacheDir, '$h.pcm'));
        if (f.existsSync()) out[h] = f.lengthSync() ~/ 2;
      }
      return out;
    });

/// Resample, trim, level and save one synthesised chunk. Returns the number of
/// samples written.
Future<int> processAndSaveChunk(Int16List samples, int fromRate, int toRate, String path) => Isolate.run(() {
      var s = fromRate == toRate ? samples : resample(samples, fromRate, toRate);
      s = trimSilence(s, toRate);
      s = normalizeLoudness(s);
      final tmp = File('$path.tmp${DateTime.now().microsecondsSinceEpoch}');
      tmp.parent.createSync(recursive: true);
      tmp.writeAsBytesSync(int16ToBytes(s), flush: true);
      final dest = File(path);
      if (dest.existsSync()) dest.deleteSync();
      tmp.renameSync(path);
      return s.length;
    });

/// Splits a whole book into TTS chunks.
Future<List<PreparedChapter>> prepareChaptersInBackground(
  List<TextChapter> chapters, {
  required String bookLang,
  required int targetChars,
  required bool speakNotes,
  required Map<String, String> pronunciations,
  Set<int>? onlyChapters,
}) =>
    Isolate.run(() => prepareChapters(
          chapters,
          bookLang: bookLang,
          targetChars: targetChars,
          speakNotes: speakNotes,
          pronunciations: pronunciations,
          onlyChapters: onlyChapters,
        ));

/// Writes the final .m4b (reads every chapter's AAC into memory, so never on
/// the main isolate).
Future<({int durationMs, List<int> chapterStartMs})> writeM4bInBackground({
  required String outPath,
  required List<AacChapter> chapters,
  required int sampleRate,
  required int bitrate,
  required String title,
  required String artist,
  required String album,
  Uint8List? cover,
}) =>
    Isolate.run(() => M4bWriter.write(
          outPath: outPath,
          chapters: chapters,
          sampleRate: sampleRate,
          bitrate: bitrate,
          title: title,
          artist: artist,
          album: album,
          cover: cover,
        ));
