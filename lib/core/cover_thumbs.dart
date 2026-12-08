import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'paths.dart';

/// Small on-disk thumbnails of book covers, so the library grid decodes a
/// 320 px PNG instead of a full-size cover (often 1600 px or more) every time
/// a tile scrolls back into view.
///
/// Lookups are synchronous and memoised (one stat per cover per session).
/// Missing thumbnails are queued and built one at a time on the engine's
/// image threads; until then the caller shows the original, downscaled.
class CoverThumbs {
  CoverThumbs._();

  static const int width = 320;
  static final Map<String, String?> _known = {};
  static final Queue<(String, String)> _queue = Queue();
  static bool _working = false;
  static String? _dir;

  static void init(LibraryPaths paths) {
    _dir = p.join(paths.covers, 'thumbs');
    _known.clear();
  }

  /// Thumbnail path for [original] if it exists; otherwise null (and a
  /// thumbnail is queued).
  static String? lookup(String original) {
    final dir = _dir;
    if (dir == null) return null;
    if (_known.containsKey(original)) return _known[original];
    // Path + modification time: a replaced cover gets a fresh thumbnail.
    int stamp;
    try {
      stamp = File(original).lastModifiedSync().millisecondsSinceEpoch;
    } catch (_) {
      return _known[original] = null;
    }
    final thumb = p.join(dir, '${md5.convert(utf8.encode('$original@$stamp'))}.png');
    if (File(thumb).existsSync()) return _known[original] = thumb;
    _known[original] = null;
    _queue.add((original, thumb));
    _pump();
    return null;
  }

  /// Forget a cover (call after the cover file changes).
  static void evict(String original) {
    final t = _known.remove(original);
    if (t != null) {
      try {
        File(t).deleteSync();
      } catch (_) {}
    }
  }

  static Future<void> _pump() async {
    if (_working) return;
    _working = true;
    try {
      while (_queue.isNotEmpty) {
        final (src, dst) = _queue.removeFirst();
        try {
          await _build(src, dst);
          _known[src] = dst;
        } catch (e) {
          if (kDebugMode) debugPrint('cover thumb failed for $src: $e');
        }
        // Yield between covers so a big first import never competes with
        // scrolling for more than one frame.
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
    } finally {
      _working = false;
    }
  }

  static Future<void> _build(String src, String dst) async {
    final bytes = await File(src).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: width);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    codec.dispose();
    if (data == null) return;
    await atomicWriteBytes(dst, data.buffer.asUint8List());
  }
}
