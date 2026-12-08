import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../epub/epub.dart';
import 'story_source.dart';

/// Archive of Our Own. One request per work (the "Entire work" page), which is
/// as light as AO3's own download link and lets the app keep or drop author notes.
class Ao3Source extends StorySource {
  Ao3Source(super.http);

  @override
  String get id => 'ao3';
  @override
  String get label => 'Archive of Our Own';
  @override
  Duration get minDelay => const Duration(seconds: 8);

  static final _work = RegExp(r'/works/(\d+)');
  static final _series = RegExp(r'/series/(\d+)');

  @override
  bool canHandle(Uri url) =>
      (url.host.endsWith('archiveofourown.org') || url.host.endsWith('ao3.org')) &&
      (_work.hasMatch(url.path) || _series.hasMatch(url.path));

  Uri _workUrl(String id, {bool full = false, bool adult = false}) => Uri.https('archiveofourown.org', '/works/$id', {
        if (full) 'view_full_work': 'true',
        if (adult) 'view_adult': 'true',
      });

  @override
  Future<List<Uri>?> expandCollection(Uri url, SourceOptions opt) async {
    final m = _series.firstMatch(url.path);
    if (m == null) return null;
    final works = <Uri>[];
    var page = 1;
    while (page < 20) {
      final html = await http.getText(
        Uri.https('archiveofourown.org', '/series/${m.group(1)}', {'page': '$page'}),
        minDelay: minDelay,
      );
      final doc = html_parser.parse(html);
      final links = doc.querySelectorAll('ul.series.work li.work h4.heading a').where((a) {
        final h = a.attributes['href'] ?? '';
        return _work.hasMatch(h);
      });
      final before = works.length;
      for (final a in links) {
        final id = _work.firstMatch(a.attributes['href']!)!.group(1)!;
        final u = _workUrl(id);
        if (!works.contains(u)) works.add(u);
      }
      if (works.length == before || doc.querySelector('ol.pagination li.next a') == null) break;
      page++;
    }
    return works;
  }

  void _checkAccess(dom.Document doc, String html, SourceOptions opt, Uri url) {
    if (html.contains('This work could have adult content') || doc.querySelector('p.caution') != null) {
      throw StoryError(opt.allowAdult
          ? 'AO3 asked for an adult-content confirmation.'
          : 'This work is marked as adult content. Turn on "Allow adult works on AO3" in Settings → Story sites to download it.');
    }
    if (doc.querySelector('#workskin') == null &&
        (html.contains('only available to registered users') || doc.querySelector('form#new_user_session_small') != null ||
            doc.querySelector('#loginform') != null)) {
      throw StoryError('This work is only for logged-in AO3 users. Sign in once in Settings → Story sites → AO3.',
          needsBrowser: true, browserUrl: Uri.https('archiveofourown.org', '/users/login'));
    }
  }

  String _text(dom.Element? e) => e?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';

  @override
  Future<StoryMeta> fetchMeta(Uri url, SourceOptions opt) async {
    final m = _work.firstMatch(url.path);
    if (m == null) throw StoryError('Not an AO3 work link');
    final id = m.group(1)!;
    final html = await http.getText(_workUrl(id, full: true, adult: opt.allowAdult), minDelay: minDelay);
    final doc = html_parser.parse(html);
    _checkAccess(doc, html, opt, url);
    final title = _text(doc.querySelector('h2.title.heading'));
    final authors = doc.querySelectorAll('h3.byline a[rel="author"]').map(_text).where((s) => s.isNotEmpty).toList();
    final summary = doc.querySelector('div.preface.group div.summary blockquote.userstuff') ??
        doc.querySelector('div.summary blockquote.userstuff');
    final lang = _text(doc.querySelector('dd.language'));
    final words = int.tryParse(_text(doc.querySelector('dd.words')).replaceAll(RegExp(r'[^0-9]'), ''));
    final chap = _text(doc.querySelector('dd.chapters')); // "3/10" or "3/?"
    final parts = chap.split('/');
    final done = int.tryParse(parts.first);
    final total = parts.length > 1 ? int.tryParse(parts[1]) : null;
    final status = _text(doc.querySelector('dd.status'));
    final published = _text(doc.querySelector('dd.published'));
    final tags = [
      ...doc.querySelectorAll('dd.fandom a.tag').map(_text),
      ...doc.querySelectorAll('dd.relationship a.tag').map(_text),
      ...doc.querySelectorAll('dd.freeform a.tag').map(_text),
    ];
    final rating = _text(doc.querySelector('dd.rating a.tag'));
    String? seriesName;
    double? seriesIndex;
    final pos = doc.querySelector('dd.series span.position');
    if (pos != null) {
      final sm = RegExp(r'Part (\d+) of').firstMatch(pos.text);
      seriesIndex = sm == null ? null : double.tryParse(sm.group(1)!);
      seriesName = _text(pos.querySelector('a'));
    }
    final notesBefore = doc.querySelector('div.preface.group div.notes.module blockquote.userstuff');
    final endNotes = doc.querySelector('#work_endnotes blockquote.userstuff');

    final meta = StoryMeta(
      site: 'ao3',
      remoteId: id,
      url: _workUrl(id),
      title: title.isEmpty ? 'AO3 work $id' : title,
      author: authors.isEmpty ? 'Anonymous' : authors.join(', '),
      summary: summary?.text.trim() ?? '',
      language: _langCode(lang),
      tags: tags,
      rating: rating.isEmpty ? null : rating,
      words: words,
      chapterCount: done,
      complete: total != null && done != null && done >= total,
      updated: status.isNotEmpty ? status : published,
      seriesName: seriesName,
      seriesIndex: seriesIndex,
      notesBefore: notesBefore == null ? null : sanitizeToXhtml(notesBefore.innerHtml),
      notesAfter: endNotes == null ? null : sanitizeToXhtml(endNotes.innerHtml),
    );
    meta.cache = doc;
    return meta;
  }

  @override
  Future<List<ChapterRef>> listChapters(StoryMeta meta, SourceOptions opt) async {
    final doc = meta.cache as dom.Document;
    final chapters = doc.querySelectorAll('#chapters > div.chapter');
    if (chapters.isEmpty) {
      return [ChapterRef(0, meta.title, meta.url)];
    }
    return [
      for (var i = 0; i < chapters.length; i++)
        ChapterRef(
          i,
          _cleanChapterTitle(_text(chapters[i].querySelector('div.chapter.preface.group h3.title, h3.title')), i),
          meta.url.replace(fragment: 'chapter-${i + 1}'),
        ),
    ];
  }

  String _cleanChapterTitle(String t, int i) {
    if (t.isEmpty) return 'Chapter ${i + 1}';
    return t.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  @override
  Future<ChapterContent> fetchChapter(StoryMeta meta, ChapterRef ref, SourceOptions opt) async {
    final doc = meta.cache as dom.Document;
    final chapters = doc.querySelectorAll('#chapters > div.chapter');
    dom.Element? body;
    String? before;
    String? after;
    if (chapters.isEmpty) {
      body = doc.querySelector('#chapters > div.userstuff') ?? doc.querySelector('#chapters .userstuff');
    } else {
      final c = chapters[ref.index];
      body = c.querySelector('div.userstuff.module') ?? c.querySelector('div.userstuff');
      final n1 = c.querySelector('div.chapter.preface.group #notes blockquote.userstuff, div.chapter.preface.group div.notes blockquote.userstuff');
      final n2 = c.querySelector('div.chapter.preface.group.end div.end.notes blockquote.userstuff, div.end.notes blockquote.userstuff');
      if (n1 != null) before = sanitizeToXhtml(n1.innerHtml);
      if (n2 != null) after = sanitizeToXhtml(n2.innerHtml);
    }
    if (body == null) throw StoryError('AO3 page changed: chapter text not found');
    for (final h in body.querySelectorAll('h3.landmark')) {
      h.remove();
    }
    return ChapterContent(title: ref.title, html: sanitizeToXhtml(body.innerHtml), notesBefore: before, notesAfter: after);
  }

  @override
  Future<UpdateInfo> checkForUpdate(String url, String remoteId, SourceOptions opt) async {
    final html = await http.getText(_workUrl(remoteId, adult: opt.allowAdult), minDelay: minDelay);
    final doc = html_parser.parse(html);
    _checkAccess(doc, html, opt, Uri.parse(url));
    final chap = _text(doc.querySelector('dd.chapters'));
    final parts = chap.split('/');
    final done = int.tryParse(parts.first) ?? 0;
    final total = parts.length > 1 ? int.tryParse(parts[1]) : null;
    final status = _text(doc.querySelector('dd.status'));
    return UpdateInfo(remoteChapters: done, updated: status, complete: total != null && done >= total);
  }

  static String _langCode(String name) => switch (name.toLowerCase()) {
        'english' => 'en',
        'русский' || 'russian' => 'ru',
        '日本語' || 'japanese' => 'ja',
        '中文-普通话 國語' || '中文' || 'chinese' => 'zh',
        'español' => 'es',
        'français' => 'fr',
        'deutsch' => 'de',
        _ => name.isEmpty ? 'en' : (name.contains('中文') ? 'zh' : 'en'),
      };
}
