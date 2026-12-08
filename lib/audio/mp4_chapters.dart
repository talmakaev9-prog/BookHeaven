import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../core/models.dart';

class _Atom {
  _Atom(this.type, this.start, this.size, this.header);
  final String type;
  final int start; // absolute offset in moov buffer
  final int size;
  final int header;
  int get body => start + header;
  int get end => start + size;
}

/// Reads chapters from an M4B/M4A: Nero `chpl` first, then a QuickTime chapter
/// track (tref/chap), which is what Apple's own audiobooks use.
Future<List<AudioChapter>> readMp4Chapters(String path, {int totalMs = 0}) async {
  final raf = await File(path).open();
  try {
    final len = await raf.length();
    Uint8List? moov;
    var pos = 0;
    while (pos + 8 <= len) {
      await raf.setPosition(pos);
      final h = await raf.read(16);
      if (h.length < 8) break;
      final bd = ByteData.sublistView(h);
      var size = bd.getUint32(0);
      final type = latin1.decode(h.sublist(4, 8));
      var hl = 8;
      if (size == 1 && h.length >= 16) {
        size = bd.getUint64(8);
        hl = 16;
      } else if (size == 0) {
        size = len - pos;
      }
      if (size < hl) break;
      if (type == 'moov') {
        await raf.setPosition(pos);
        moov = await raf.read(size);
        break;
      }
      pos += size;
    }
    if (moov == null) return const [];
    final m = moov;
    final bd = ByteData.sublistView(m);

    List<_Atom> children(int start, int end) {
      final out = <_Atom>[];
      var p = start;
      while (p + 8 <= end) {
        var size = bd.getUint32(p);
        final type = latin1.decode(m.sublist(p + 4, p + 8));
        var hl = 8;
        if (size == 1) {
          size = bd.getUint64(p + 8);
          hl = 16;
        }
        if (size < hl || p + size > end) break;
        out.add(_Atom(type, p, size, hl));
        p += size;
      }
      return out;
    }

    _Atom? child(_Atom a, String type, {int skip = 0}) {
      for (final c in children(a.body + skip, a.end)) {
        if (c.type == type) return c;
      }
      return null;
    }

    final root = _Atom('moov', 0, m.length, 8);
    var movieTimescale = 1000;
    var movieDuration = 0;
    final mvhd = child(root, 'mvhd');
    if (mvhd != null) {
      final v = m[mvhd.body];
      if (v == 1) {
        movieTimescale = bd.getUint32(mvhd.body + 20);
        movieDuration = bd.getUint64(mvhd.body + 24);
      } else {
        movieTimescale = bd.getUint32(mvhd.body + 12);
        movieDuration = bd.getUint32(mvhd.body + 16);
      }
    }
    final total = totalMs > 0 ? totalMs : (movieTimescale > 0 ? movieDuration * 1000 ~/ movieTimescale : 0);

    List<AudioChapter> finish(List<(int, String)> starts) {
      starts.sort((a, b) => a.$1.compareTo(b.$1));
      final out = <AudioChapter>[];
      for (var i = 0; i < starts.length; i++) {
        final s = starts[i].$1;
        final e = i + 1 < starts.length ? starts[i + 1].$1 : total;
        out.add(AudioChapter(title: starts[i].$2, startMs: s, durationMs: (e - s) < 0 ? 0 : e - s));
      }
      return out;
    }

    // Nero chpl (moov/udta/chpl)
    final udta = child(root, 'udta');
    final chpl = udta == null ? null : child(udta, 'chpl');
    if (chpl != null) {
      var p = chpl.body + 4; // version/flags
      final version = m[chpl.body];
      if (version == 1) p += 4;
      final count = m[p];
      p += 1;
      final starts = <(int, String)>[];
      for (var i = 0; i < count && p + 9 <= chpl.end; i++) {
        final t100ns = bd.getUint64(p);
        p += 8;
        final l = m[p];
        p += 1;
        if (p + l > chpl.end) break;
        final title = utf8.decode(m.sublist(p, p + l), allowMalformed: true);
        p += l;
        starts.add((t100ns ~/ 10000, title));
      }
      if (starts.isNotEmpty) return finish(starts);
    }

    // QuickTime chapter track.
    final traks = children(root.body, root.end).where((a) => a.type == 'trak').toList();
    int? chapTrackId;
    int trackId(_Atom trak) {
      final tkhd = child(trak, 'tkhd');
      if (tkhd == null) return -1;
      final v = m[tkhd.body];
      return bd.getUint32(tkhd.body + (v == 1 ? 20 : 12));
    }

    for (final t in traks) {
      final tref = child(t, 'tref');
      final chap = tref == null ? null : child(tref, 'chap');
      if (chap != null && chap.size >= 12) chapTrackId = bd.getUint32(chap.body);
    }
    if (chapTrackId == null) return const [];
    final ct = traks.where((t) => trackId(t) == chapTrackId).firstOrNull;
    if (ct == null) return const [];
    final mdia = child(ct, 'mdia');
    final mdhd = mdia == null ? null : child(mdia, 'mdhd');
    final minf = mdia == null ? null : child(mdia, 'minf');
    final stbl = minf == null ? null : child(minf, 'stbl');
    if (mdhd == null || stbl == null) return const [];
    final mv = m[mdhd.body];
    final timescale = bd.getUint32(mdhd.body + (mv == 1 ? 20 : 12));

    final durations = <int>[];
    final stts = child(stbl, 'stts');
    if (stts != null) {
      final n = bd.getUint32(stts.body + 4);
      for (var i = 0; i < n; i++) {
        final count = bd.getUint32(stts.body + 8 + i * 8);
        final delta = bd.getUint32(stts.body + 12 + i * 8);
        for (var k = 0; k < count && durations.length < 10000; k++) {
          durations.add(delta);
        }
      }
    }
    final sizes = <int>[];
    final stsz = child(stbl, 'stsz');
    if (stsz != null) {
      final fixed = bd.getUint32(stsz.body + 4);
      final n = bd.getUint32(stsz.body + 8);
      for (var i = 0; i < n; i++) {
        sizes.add(fixed != 0 ? fixed : bd.getUint32(stsz.body + 12 + i * 4));
      }
    }
    final chunkOffsets = <int>[];
    final stco = child(stbl, 'stco');
    final co64 = child(stbl, 'co64');
    if (stco != null) {
      final n = bd.getUint32(stco.body + 4);
      for (var i = 0; i < n; i++) {
        chunkOffsets.add(bd.getUint32(stco.body + 8 + i * 4));
      }
    } else if (co64 != null) {
      final n = bd.getUint32(co64.body + 4);
      for (var i = 0; i < n; i++) {
        chunkOffsets.add(bd.getUint64(co64.body + 8 + i * 8));
      }
    }
    final stscEntries = <(int, int)>[];
    final stsc = child(stbl, 'stsc');
    if (stsc != null) {
      final n = bd.getUint32(stsc.body + 4);
      for (var i = 0; i < n; i++) {
        stscEntries.add((bd.getUint32(stsc.body + 8 + i * 12), bd.getUint32(stsc.body + 12 + i * 12)));
      }
    }
    // Sample offsets from chunks.
    final sampleOffsets = <int>[];
    for (var c = 0; c < chunkOffsets.length; c++) {
      var perChunk = 1;
      for (final e in stscEntries) {
        if (e.$1 <= c + 1) perChunk = e.$2;
      }
      var off = chunkOffsets[c];
      for (var k = 0; k < perChunk && sampleOffsets.length < sizes.length; k++) {
        sampleOffsets.add(off);
        off += sizes[sampleOffsets.length - 1];
      }
    }
    final starts = <(int, String)>[];
    var t = 0;
    for (var i = 0; i < sampleOffsets.length && i < sizes.length; i++) {
      await raf.setPosition(sampleOffsets[i]);
      final s = await raf.read(sizes[i]);
      var title = '';
      if (s.length >= 2) {
        final l = (s[0] << 8) | s[1];
        if (2 + l <= s.length) title = utf8.decode(s.sublist(2, 2 + l), allowMalformed: true);
      }
      starts.add((timescale > 0 ? t * 1000 ~/ timescale : 0, title.isEmpty ? 'Chapter ${i + 1}' : title));
      if (i < durations.length) t += durations[i];
    }
    return finish(starts);
  } finally {
    await raf.close();
  }
}
