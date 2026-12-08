import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../core/xml_util.dart';

class EpubMeta {
  String title = '';
  final List<String> authors = [];
  String language = '';
  String? description;
  String? series;
  double? seriesIndex;
  String? source;
  final List<String> subjects = [];
  Uint8List? coverBytes;
  String? coverMime;
}

class EpubTocItem {
  EpubTocItem(this.label, this.href, this.depth);
  final String label;
  final String href; // zip path, with optional #fragment
  final int depth;
}

class EpubSpineItem {
  EpubSpineItem(this.id, this.href, this.mediaType, this.linear, this.properties);
  final String id;
  final String href; // zip path
  final String mediaType;
  final bool linear;
  final String properties;
}

/// A paragraph of text for TTS, with an anchor for read-along.
class TextPara {
  TextPara(this.text, {this.isHeading = false, this.isNote = false});
  final String text;
  final bool isHeading;
  final bool isNote;
}

class TextChapter {
  TextChapter({required this.index, required this.title, required this.href, required this.paragraphs});
  final int index;
  final String title;
  final String href;
  final List<TextPara> paragraphs;
  int get charCount => paragraphs.fold(0, (a, b) => a + b.text.length);
}

/// Minimal EPUB 2/3 reader for metadata, cover, TOC and plain text.
class EpubFile {
  EpubFile._(this.archive, this.opfPath, this.meta, this.spine, this.toc, this.encrypted);

  final Archive archive;
  final String opfPath;
  final EpubMeta meta;
  final List<EpubSpineItem> spine;
  final List<EpubTocItem> toc;

  /// True when META-INF/encryption.xml encrypts content (DRM), not just fonts.
  final bool encrypted;

  static EpubFile open(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    String? read(String name) {
      final f = archive.findFile(name);
      if (f == null) return null;
      return utf8.decode(f.content as List<int>, allowMalformed: true);
    }

    final container = read('META-INF/container.xml');
    if (container == null) throw const FormatException('Not an EPUB (no container.xml)');
    final cdoc = XmlDocument.parse(container);
    final rootfile = firstDescendant(cdoc, 'rootfile');
    final opfPath = rootfile == null ? null : attr(rootfile, 'full-path');
    if (opfPath == null) throw const FormatException('EPUB has no OPF');
    final opfText = read(opfPath);
    if (opfText == null) throw const FormatException('EPUB OPF missing');
    final opf = XmlDocument.parse(opfText);
    final base = p.posix.dirname(opfPath) == '.' ? '' : p.posix.dirname(opfPath);
    String resolve(String href) {
      final clean = Uri.decodeFull(href.split('#').first);
      final joined = base.isEmpty ? clean : p.posix.normalize(p.posix.join(base, clean));
      final frag = href.contains('#') ? '#${href.split('#').last}' : '';
      return '$joined$frag';
    }

    // Metadata
    final meta = EpubMeta();
    final md = firstDescendant(opf, 'metadata');
    if (md != null) {
      meta.title = textOf(firstDescendant(md, 'title'));
      for (final c in descendantsNamed(md, 'creator')) {
        final role = attr(c, 'role');
        if (role == null || role == 'aut') {
          final t = textOf(c);
          if (t.isNotEmpty) meta.authors.add(t);
        }
      }
      meta.language = textOf(firstDescendant(md, 'language'));
      final desc = textOf(firstDescendant(md, 'description'));
      if (desc.isNotEmpty) meta.description = _stripTags(desc);
      final src = textOf(firstDescendant(md, 'source'));
      if (src.isNotEmpty) meta.source = src;
      for (final s in descendantsNamed(md, 'subject')) {
        final t = textOf(s);
        if (t.isNotEmpty) meta.subjects.add(t);
      }
      for (final m in descendantsNamed(md, 'meta')) {
        final name = attr(m, 'name');
        final prop = attr(m, 'property');
        if (name == 'calibre:series') meta.series = attr(m, 'content');
        if (name == 'calibre:series_index') meta.seriesIndex = double.tryParse(attr(m, 'content') ?? '');
        if (prop == 'belongs-to-collection') meta.series ??= textOf(m);
        if (prop == 'group-position') meta.seriesIndex ??= double.tryParse(textOf(m));
      }
    }

    // Manifest
    final manifest = <String, ({String href, String type, String props})>{};
    for (final it in descendantsNamed(opf, 'item')) {
      final id = attr(it, 'id');
      final href = attr(it, 'href');
      if (id == null || href == null) continue;
      manifest[id] = (href: resolve(href), type: attr(it, 'media-type') ?? '', props: attr(it, 'properties') ?? '');
    }

    // Cover
    String? coverHref;
    for (final e in manifest.values) {
      if (e.props.split(' ').contains('cover-image')) coverHref = e.href;
    }
    if (coverHref == null && md != null) {
      for (final m in descendantsNamed(md, 'meta')) {
        if (attr(m, 'name') == 'cover') {
          final id = attr(m, 'content');
          if (id != null && manifest[id] != null) coverHref = manifest[id]!.href;
        }
      }
    }
    if (coverHref == null) {
      for (final e in manifest.entries) {
        if (e.value.type.startsWith('image/') && e.key.toLowerCase().contains('cover')) coverHref = e.value.href;
      }
    }
    if (coverHref != null) {
      final f = archive.findFile(coverHref);
      if (f != null) {
        meta.coverBytes = Uint8List.fromList(f.content as List<int>);
        meta.coverMime = coverHref.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
      }
    }

    // Spine
    final spine = <EpubSpineItem>[];
    String? ncxId;
    final spineEl = firstDescendant(opf, 'spine');
    if (spineEl != null) {
      ncxId = attr(spineEl, 'toc');
      for (final ir in childrenNamed(spineEl, 'itemref')) {
        final idref = attr(ir, 'idref');
        final e = idref == null ? null : manifest[idref];
        if (e == null) continue;
        spine.add(EpubSpineItem(idref!, e.href, e.type, attr(ir, 'linear') != 'no', e.props));
      }
    }

    // TOC: EPUB 3 nav first, NCX second.
    final toc = <EpubTocItem>[];
    final navEntry = manifest.values.where((e) => e.props.split(' ').contains('nav')).firstOrNull;
    if (navEntry != null) {
      final navText = read(navEntry.href);
      if (navText != null) _parseNav(navText, p.posix.dirname(navEntry.href), toc);
    }
    if (toc.isEmpty) {
      final ncx = ncxId != null ? manifest[ncxId] : manifest.values.where((e) => e.type.contains('ncx')).firstOrNull;
      if (ncx != null) {
        final ncxText = read(ncx.href);
        if (ncxText != null) _parseNcx(ncxText, p.posix.dirname(ncx.href), toc);
      }
    }

    // DRM check
    var encrypted = false;
    final enc = read('META-INF/encryption.xml');
    if (enc != null) {
      try {
        final edoc = XmlDocument.parse(enc);
        for (final m in descendantsNamed(edoc, 'EncryptionMethod')) {
          final alg = attr(m, 'Algorithm') ?? '';
          final isFontObf = alg == 'http://www.idpf.org/2008/embedding' || alg == 'http://ns.adobe.com/pdf/enc#RC';
          if (!isFontObf) encrypted = true;
        }
      } catch (_) {
        encrypted = true;
      }
    }
    if (archive.findFile('META-INF/rights.xml') != null) encrypted = true;

    return EpubFile._(archive, opfPath, meta, spine, toc, encrypted);
  }

  static String _stripTags(String s) =>
      html_parser.parseFragment(s).text?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? s;

  static void _parseNav(String text, String dir, List<EpubTocItem> out) {
    final doc = html_parser.parse(text);
    dom.Element? nav;
    for (final n in doc.querySelectorAll('nav')) {
      final t = n.attributes['epub:type'] ?? n.attributes['type'] ?? '';
      if (t.contains('toc')) nav = n;
    }
    nav ??= doc.querySelector('nav');
    if (nav == null) return;
    void walk(dom.Element ol, int depth) {
      for (final li in ol.children.where((e) => e.localName == 'li')) {
        final a = li.children.where((e) => e.localName == 'a' || e.localName == 'span').firstOrNull;
        if (a != null) {
          final href = a.attributes['href'];
          final label = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
          if (href != null && label.isNotEmpty) {
            out.add(EpubTocItem(label, _join(dir, href), depth));
          }
        }
        for (final sub in li.children.where((e) => e.localName == 'ol')) {
          walk(sub, depth + 1);
        }
      }
    }

    for (final ol in nav.children.where((e) => e.localName == 'ol')) {
      walk(ol, 0);
    }
  }

  static void _parseNcx(String text, String dir, List<EpubTocItem> out) {
    final doc = XmlDocument.parse(text);
    final navMap = firstDescendant(doc, 'navMap');
    if (navMap == null) return;
    void walk(XmlElement parent, int depth) {
      for (final np in childrenNamed(parent, 'navPoint')) {
        final label = textOf(firstDescendant(np, 'text'));
        final content = firstChild(np, 'content');
        final src = content == null ? null : attr(content, 'src');
        if (src != null && label.isNotEmpty) out.add(EpubTocItem(label, _join(dir, src), depth));
        walk(np, depth + 1);
      }
    }

    walk(navMap, 0);
  }

  static String _join(String dir, String href) {
    if (href.startsWith('http')) return href;
    final parts = href.split('#');
    final path = Uri.decodeFull(parts.first);
    final joined = (dir.isEmpty || dir == '.') ? path : p.posix.normalize(p.posix.join(dir, path));
    return parts.length > 1 ? '$joined#${parts[1]}' : joined;
  }

  String? readText(String zipPath) {
    final f = archive.findFile(zipPath.split('#').first);
    if (f == null) return null;
    return utf8.decode(f.content as List<int>, allowMalformed: true);
  }

  /// Chapters as plain paragraphs for TTS. One chapter per spine document that
  /// has text; titles from the TOC, else the first heading.
  List<TextChapter> textChapters({bool useRubyReadings = false, bool includeNotes = false}) {
    final tocTitleByFile = <String, String>{};
    for (final t in toc) {
      final file = t.href.split('#').first;
      tocTitleByFile.putIfAbsent(file, () => t.label);
    }
    final out = <TextChapter>[];
    var idx = 0;
    for (final s in spine) {
      if (!s.mediaType.contains('html') && !s.mediaType.contains('xml')) continue;
      if (s.properties.contains('nav')) continue;
      final lower = s.href.toLowerCase();
      if (!includeNotes && (lower.contains('preface') || lower.contains('afterword'))) continue;
      final text = readText(s.href);
      if (text == null) continue;
      final paras = htmlToParagraphs(text, useRubyReadings: useRubyReadings, includeNotes: includeNotes);
      final chars = paras.fold<int>(0, (a, b) => a + b.text.length);
      if (chars < 2) continue;
      var title = tocTitleByFile[s.href];
      if (title == null) {
        final h = paras.where((p) => p.isHeading).firstOrNull;
        title = h?.text ?? 'Chapter ${idx + 1}';
      }
      out.add(TextChapter(index: idx, title: title, href: s.href, paragraphs: paras));
      idx++;
    }
    return out;
  }

  int wordCount() {
    var n = 0;
    for (final c in textChapters(includeNotes: true)) {
      for (final pgh in c.paragraphs) {
        n += countWords(pgh.text);
      }
    }
    return n;
  }
}

int countWords(String s) {
  final cjk = RegExp(r'[぀-ヿ㐀-鿿가-힯]').allMatches(s).length;
  final latin = RegExp(r"[A-Za-zÀ-ɏЀ-ӿ0-9']+").allMatches(s).length;
  return latin + (cjk / 2).round();
}

const _blockTags = {
  'p', 'div', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'li', 'blockquote', 'pre', 'dt', 'dd', 'tr',
  'section', 'article', 'header', 'footer', 'figcaption', 'caption', 'td', 'th', 'hr', 'br',
};
const _skipTags = {'script', 'style', 'head', 'title', 'nav', 'svg', 'math', 'img', 'rp'};

bool _isNoteElement(dom.Element e) {
  final cls = e.className.toLowerCase();
  final type = (e.attributes['epub:type'] ?? '').toLowerCase();
  if (type.contains('footnote') || type.contains('endnote') || type.contains('rearnote')) return true;
  return cls.contains('bh-note') || cls.contains('notes') || cls.contains('summary') ||
      cls.contains('afterword') || cls.contains('preface') || cls.contains('endnote');
}

/// XHTML -> paragraphs. With [useRubyReadings], ruby text (furigana) replaces
/// the base text so TTS reads names correctly.
List<TextPara> htmlToParagraphs(String html, {bool useRubyReadings = false, bool includeNotes = false}) {
  final doc = html_parser.parse(html);
  final body = doc.body ?? doc.documentElement;
  final out = <TextPara>[];
  if (body == null) return out;
  final buf = StringBuffer();
  var heading = false;
  var note = false;

  void flush() {
    final t = buf.toString().replaceAll(RegExp(r'[ \t\r\n ]+'), ' ').trim();
    buf.clear();
    if (t.isNotEmpty) out.add(TextPara(t, isHeading: heading, isNote: note));
    heading = false;
  }

  void walk(dom.Node n, bool inNote) {
    if (n is dom.Text) {
      buf.write(n.data);
      return;
    }
    if (n is! dom.Element) return;
    final tag = n.localName ?? '';
    if (_skipTags.contains(tag)) return;
    final isNote = inNote || _isNoteElement(n);
    if (isNote && !includeNotes) return;
    if (tag == 'ruby') {
      if (useRubyReadings) {
        final rts = n.children.where((c) => c.localName == 'rt').map((c) => c.text).join();
        if (rts.trim().isNotEmpty) {
          buf.write(rts);
          return;
        }
      }
      for (final c in n.nodes) {
        if (c is dom.Element && (c.localName == 'rt' || c.localName == 'rp')) continue;
        walk(c, isNote);
      }
      return;
    }
    if (tag == 'rt') return;
    final block = _blockTags.contains(tag);
    if (block) flush();
    if (tag.length == 2 && tag[0] == 'h' && '123456'.contains(tag[1])) heading = true;
    note = isNote;
    for (final c in n.nodes) {
      walk(c, isNote);
    }
    if (block) {
      flush();
      note = inNote;
    }
  }

  walk(body, false);
  flush();
  return out;
}

// ---------------------------------------------------------------------------
// Writer

class EpubChapterInput {
  EpubChapterInput({required this.title, required this.xhtmlBody, this.id});
  final String title;

  /// Inner HTML of <body> (well-formed XHTML).
  final String xhtmlBody;
  final String? id;
}

/// Small EPUB 3 writer (with an NCX for older readers).
class EpubWriter {
  EpubWriter({
    required this.title,
    required this.author,
    required this.language,
    required this.identifier,
    this.description,
    this.source,
    this.subjects = const [],
    this.series,
    this.seriesIndex,
    this.coverBytes,
    this.coverMime = 'image/png',
    this.extraCss = '',
    this.verticalText = false,
  });

  final String title;
  final String author;
  final String language;
  final String identifier;
  final String? description;
  final String? source;
  final List<String> subjects;
  final String? series;
  final double? seriesIndex;
  final Uint8List? coverBytes;
  final String coverMime;
  final String extraCss;
  final bool verticalText;
  final List<EpubChapterInput> chapters = [];

  void add(EpubChapterInput c) => chapters.add(c);

  Uint8List build() {
    final a = Archive();
    final mimetype = utf8.encode('application/epub+zip');
    a.add(ArchiveFile.noCompress('mimetype', mimetype.length, mimetype));
    void addText(String name, String s) {
      final b = utf8.encode(s);
      a.add(ArchiveFile(name, b.length, b));
    }

    addText('META-INF/container.xml', '''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''');

    final css = StringBuffer('''
body { margin: 0 4%; line-height: 1.5; }
h1, h2 { text-align: center; margin: 1.5em 0 1em; }
p { margin: 0 0 0.8em; text-indent: 0; }
.bh-note { font-size: 0.9em; opacity: 0.8; border-left: 3px solid #888; padding-left: 0.8em; margin: 1em 0; }
.bh-sep { text-align: center; margin: 1.2em 0; }
.cover { text-align: center; margin: 0; padding: 0; }
.cover img { max-width: 100%; max-height: 100vh; }
''');
    if (verticalText) css.write('html { writing-mode: vertical-rl; -webkit-writing-mode: vertical-rl; }\n');
    css.write(extraCss);
    addText('OEBPS/style.css', css.toString());

    final manifest = StringBuffer();
    final spine = StringBuffer();
    final navItems = StringBuffer();
    final ncxItems = StringBuffer();
    final lang = language.isEmpty ? 'und' : language;

    if (coverBytes != null) {
      final ext = coverMime == 'image/png' ? 'png' : 'jpg';
      a.add(ArchiveFile('OEBPS/cover.$ext', coverBytes!.length, coverBytes!));
      manifest.writeln('<item id="cover-image" href="cover.$ext" media-type="$coverMime" properties="cover-image"/>');
      addText('OEBPS/cover.xhtml', _xhtml('Cover', lang, '<div class="cover"><img src="cover.$ext" alt="Cover"/></div>'));
      manifest.writeln('<item id="cover" href="cover.xhtml" media-type="application/xhtml+xml"/>');
      spine.writeln('<itemref idref="cover" linear="no"/>');
    }

    for (var i = 0; i < chapters.length; i++) {
      final c = chapters[i];
      final id = c.id ?? 'c${(i + 1).toString().padLeft(4, '0')}';
      final file = '$id.xhtml';
      addText('OEBPS/$file', _xhtml(c.title, lang, c.xhtmlBody));
      manifest.writeln('<item id="$id" href="$file" media-type="application/xhtml+xml"/>');
      spine.writeln('<itemref idref="$id"/>');
      navItems.writeln('<li><a href="$file">${xmlEscape(c.title)}</a></li>');
      ncxItems.writeln('<navPoint id="np$i" playOrder="${i + 1}"><navLabel><text>${xmlEscape(c.title)}</text></navLabel><content src="$file"/></navPoint>');
    }

    addText('OEBPS/nav.xhtml', '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="$lang" xml:lang="$lang">
<head><meta charset="UTF-8"/><title>${xmlEscape(title)}</title></head>
<body><nav epub:type="toc" id="toc"><h1>Contents</h1><ol>
$navItems</ol></nav></body></html>''');
    manifest.writeln('<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>');

    addText('OEBPS/toc.ncx', '''<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
<head><meta name="dtb:uid" content="${xmlEscape(identifier)}"/></head>
<docTitle><text>${xmlEscape(title)}</text></docTitle>
<navMap>
$ncxItems</navMap></ncx>''');
    manifest.writeln('<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>');
    manifest.writeln('<item id="css" href="style.css" media-type="text/css"/>');

    final modified = DateTime.now().toUtc().toIso8601String().split('.').first;
    final meta = StringBuffer()
      ..writeln('<dc:identifier id="uid">${xmlEscape(identifier)}</dc:identifier>')
      ..writeln('<dc:title>${xmlEscape(title)}</dc:title>')
      ..writeln('<dc:creator>${xmlEscape(author)}</dc:creator>')
      ..writeln('<dc:language>${xmlEscape(lang)}</dc:language>')
      ..writeln('<meta property="dcterms:modified">${modified}Z</meta>');
    if (description != null && description!.isNotEmpty) {
      meta.writeln('<dc:description>${xmlEscape(description!)}</dc:description>');
    }
    if (source != null) meta.writeln('<dc:source>${xmlEscape(source!)}</dc:source>');
    for (final s in subjects.take(40)) {
      meta.writeln('<dc:subject>${xmlEscape(s)}</dc:subject>');
    }
    if (series != null) {
      meta.writeln('<meta property="belongs-to-collection" id="series">${xmlEscape(series!)}</meta>');
      meta.writeln('<meta refines="#series" property="collection-type">series</meta>');
      if (seriesIndex != null) meta.writeln('<meta refines="#series" property="group-position">$seriesIndex</meta>');
      meta.writeln('<meta name="calibre:series" content="${xmlEscape(series!)}"/>');
      if (seriesIndex != null) meta.writeln('<meta name="calibre:series_index" content="$seriesIndex"/>');
    }
    if (coverBytes != null) meta.writeln('<meta name="cover" content="cover-image"/>');

    final ppd = verticalText ? ' page-progression-direction="rtl"' : '';
    addText('OEBPS/content.opf', '''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid" xml:lang="$lang">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
$meta</metadata>
<manifest>
$manifest</manifest>
<spine toc="ncx"$ppd>
$spine</spine>
</package>''');

    final out = ZipEncoder().encode(a);
    return Uint8List.fromList(out);
  }

  static String _xhtml(String title, String lang, String body) => '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="$lang" xml:lang="$lang">
<head><meta charset="UTF-8"/><title>${xmlEscape(title)}</title><link rel="stylesheet" type="text/css" href="style.css"/></head>
<body>
$body
</body></html>''';
}

/// Converts arbitrary (possibly sloppy) HTML into well-formed XHTML for an
/// EPUB chapter body: keeps text structure, ruby, emphasis and images out.
String sanitizeToXhtml(String html, {Set<String> keepClasses = const {}}) {
  final frag = html_parser.parseFragment(html);
  final out = StringBuffer();
  const allowed = {
    'p', 'br', 'hr', 'em', 'i', 'strong', 'b', 'u', 's', 'sub', 'sup', 'blockquote', 'h1', 'h2', 'h3', 'h4',
    'h5', 'h6', 'ul', 'ol', 'li', 'ruby', 'rt', 'rp', 'rb', 'span', 'div', 'pre', 'code', 'small', 'big', 'table',
    'tr', 'td', 'th', 'tbody', 'thead', 'center', 'del', 'ins', 'dl', 'dt', 'dd', 'a',
  };
  const voidTags = {'br', 'hr'};
  void walk(dom.Node n) {
    if (n is dom.Text) {
      out.write(xmlEscape(n.data));
      return;
    }
    if (n is! dom.Element) {
      for (final c in n.nodes) {
        walk(c);
      }
      return;
    }
    var tag = n.localName ?? 'span';
    if (const {'script', 'style', 'iframe', 'form', 'input', 'button', 'noscript', 'img', 'svg', 'video', 'audio'}
        .contains(tag)) {
      return;
    }
    if (!allowed.contains(tag)) {
      for (final c in n.nodes) {
        walk(c);
      }
      return;
    }
    if (tag == 'center') tag = 'div';
    if (tag == 'a') {
      // Links inside stories are rarely useful offline; keep the text only.
      for (final c in n.nodes) {
        walk(c);
      }
      return;
    }
    final cls = n.className.split(RegExp(r'\s+')).where(keepClasses.contains).join(' ');
    final clsAttr = cls.isEmpty ? '' : ' class="${xmlEscape(cls)}"';
    final align = n.attributes['align'];
    final alignAttr = (align != null && const {'center', 'right', 'left'}.contains(align)) ? ' style="text-align:$align"' : '';
    if (voidTags.contains(tag)) {
      out.write('<$tag/>');
      return;
    }
    out.write('<$tag$clsAttr$alignAttr>');
    for (final c in n.nodes) {
      walk(c);
    }
    out.write('</$tag>');
  }

  walk(frag);
  return out.toString();
}
