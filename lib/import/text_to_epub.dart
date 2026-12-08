import 'dart:convert';
import 'dart:typed_data';

import 'package:html/parser.dart' as html_parser;

import '../core/xml_util.dart';
import '../epub/epub.dart';

/// Decodes text that may be UTF-8, UTF-16 or Windows-1251/Latin-1.
String decodeText(Uint8List b) {
  if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) {
    final units = <int>[];
    for (var i = 2; i + 1 < b.length; i += 2) {
      units.add(b[i] | (b[i + 1] << 8));
    }
    return String.fromCharCodes(units);
  }
  if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) {
    final units = <int>[];
    for (var i = 2; i + 1 < b.length; i += 2) {
      units.add((b[i] << 8) | b[i + 1]);
    }
    return String.fromCharCodes(units);
  }
  try {
    var s = utf8.decode(b);
    if (s.startsWith('﻿')) s = s.substring(1);
    return s;
  } catch (_) {
    return _cp1251(b);
  }
}

String _cp1251(Uint8List b) {
  // Cyrillic block of Windows-1251; other high bytes map through Latin-1.
  final sb = StringBuffer();
  for (final c in b) {
    if (c >= 0xC0) {
      sb.writeCharCode(0x0410 + (c - 0xC0));
    } else if (c == 0xA8) {
      sb.write('Ё');
    } else if (c == 0xB8) {
      sb.write('ё');
    } else {
      sb.writeCharCode(c);
    }
  }
  return sb.toString();
}

final _chapterLine = RegExp(
  r'^\s*(chapter|part|book|prologue|epilogue|interlude|глава|часть|пролог|эпилог|第[0-9０-９一二三四五六七八九十百千]+[章話回節部]|序章|終章|プロローグ|エピローグ)(?:[\s.:0-9一-龯].{0,80})?$',
  caseSensitive: false,
);

class _Section {
  _Section(this.title);
  final String title;
  final List<String> paras = [];
}

/// Plain text / Markdown -> chapters. Chapters are guessed from Markdown
/// headings or "Chapter N" style lines.
List<_Section> _splitText(String text, {required bool markdown, required String fallbackTitle}) {
  final lines = const LineSplitter().convert(text);
  final sections = <_Section>[];
  var current = _Section(fallbackTitle);
  final para = StringBuffer();
  void endPara() {
    final t = para.toString().trim();
    para.clear();
    if (t.isNotEmpty) current.paras.add(t);
  }

  for (final raw in lines) {
    final line = raw.trimRight();
    String? heading;
    if (markdown) {
      final m = RegExp(r'^#{1,2}\s+(.+)$').firstMatch(line);
      if (m != null) heading = m.group(1)!.trim();
    }
    if (heading == null && _chapterLine.hasMatch(line) && line.trim().length < 90) heading = line.trim();
    if (heading != null) {
      endPara();
      if (current.paras.isNotEmpty || sections.isNotEmpty) {
        if (current.paras.isNotEmpty) sections.add(current);
      }
      current = _Section(heading);
      continue;
    }
    if (line.trim().isEmpty) {
      endPara();
    } else {
      if (para.isNotEmpty) para.write(markdown ? ' ' : '\n');
      para.write(line.trim());
    }
  }
  endPara();
  if (current.paras.isNotEmpty || sections.isEmpty) sections.add(current);
  // Very long single section: split every ~8000 characters at paragraph ends.
  if (sections.length == 1 && sections.first.paras.fold<int>(0, (a, b) => a + b.length) > 40000) {
    final one = sections.removeAt(0);
    var part = _Section('${one.title} (1)');
    var n = 0;
    var k = 1;
    for (final pgh in one.paras) {
      part.paras.add(pgh);
      n += pgh.length;
      if (n > 8000) {
        sections.add(part);
        k++;
        part = _Section('${one.title} ($k)');
        n = 0;
      }
    }
    if (part.paras.isNotEmpty) sections.add(part);
  }
  return sections;
}

String _inlineMd(String s) {
  var t = xmlEscape(s);
  t = t.replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (m) => '<strong>${m[1]}</strong>');
  t = t.replaceAllMapped(RegExp(r'(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])'), (m) => '<em>${m[1]}</em>');
  t = t.replaceAllMapped(RegExp(r'(?<!\w)_(?!\s)(.+?)(?<!\s)_(?!\w)'), (m) => '<em>${m[1]}</em>');
  return t;
}

Uint8List textToEpub({
  required Uint8List bytes,
  required String title,
  required String author,
  required String language,
  required bool markdown,
  Uint8List? cover,
}) {
  final text = decodeText(bytes);
  final sections = _splitText(text, markdown: markdown, fallbackTitle: title);
  final w = EpubWriter(
    title: title,
    author: author,
    language: language,
    identifier: 'urn:bookheaven:${text.hashCode.toUnsigned(32)}',
    coverBytes: cover,
  );
  for (final s in sections) {
    final body = StringBuffer('<h2>${xmlEscape(s.title)}</h2>\n');
    for (final pgh in s.paras) {
      if (RegExp(r'^(\*\s*){3,}$|^-{3,}$|^＊+$').hasMatch(pgh.trim())) {
        body.writeln('<p class="bh-sep">* * *</p>');
        continue;
      }
      final inner = markdown ? _inlineMd(pgh) : xmlEscape(pgh).replaceAll('\n', '<br/>');
      body.writeln('<p>$inner</p>');
    }
    w.add(EpubChapterInput(title: s.title, xhtmlBody: body.toString()));
  }
  return w.build();
}

Uint8List htmlToEpub({
  required Uint8List bytes,
  required String fallbackTitle,
  required String author,
  required String language,
  Uint8List? cover,
}) {
  final html = decodeText(bytes);
  final doc = html_parser.parse(html);
  final title = (doc.querySelector('title')?.text.trim().isNotEmpty ?? false)
      ? doc.querySelector('title')!.text.trim()
      : fallbackTitle;
  final body = doc.body?.innerHtml ?? html;
  // Split at h1/h2 headings.
  final parts = body.split(RegExp(r'(?=<h[12][\s>])', caseSensitive: false));
  final w = EpubWriter(
    title: title,
    author: author,
    language: language.isEmpty ? (doc.documentElement?.attributes['lang'] ?? '') : language,
    identifier: 'urn:bookheaven:${html.hashCode.toUnsigned(32)}',
    coverBytes: cover,
  );
  var i = 0;
  for (final part in parts) {
    final x = sanitizeToXhtml(part);
    if (x.replaceAll(RegExp(r'<[^>]+>'), '').trim().isEmpty) continue;
    final h = RegExp(r'<h[12][^>]*>(.*?)</h[12]>', caseSensitive: false, dotAll: true).firstMatch(part);
    final t = h != null ? html_parser.parseFragment(h.group(1)!).text?.trim() ?? '' : '';
    i++;
    w.add(EpubChapterInput(title: t.isNotEmpty ? t : (parts.length == 1 ? title : 'Part $i'), xhtmlBody: x));
  }
  if (w.chapters.isEmpty) w.add(EpubChapterInput(title: title, xhtmlBody: '<p></p>'));
  return w.build();
}
