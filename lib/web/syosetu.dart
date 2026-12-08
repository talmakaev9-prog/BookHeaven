import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../epub/epub.dart';
import 'story_source.dart';

/// 小説家になろう (Syosetu). Metadata and update checks come from the official
/// Narou API (one call per story); chapter text from the episode pages.
class SyosetuSource extends StorySource {
  SyosetuSource(super.http);

  @override
  String get id => 'syosetu';
  @override
  String get label => '小説家になろう';
  @override
  Duration get minDelay => const Duration(seconds: 3);

  static final _ncode = RegExp(r'/(n\d{4}[a-z]{1,3})', caseSensitive: false);

  @override
  bool canHandle(Uri url) =>
      (url.host == 'ncode.syosetu.com' || url.host == 'novel18.syosetu.com' || url.host == 'syosetu.com') &&
      _ncode.hasMatch(url.path);

  bool _is18(Uri u) => u.host.startsWith('novel18');

  Map<String, String> _headers(bool adult) => adult ? {'Cookie': 'over18=yes'} : const {};

  Future<Map<String, dynamic>> _api(String ncode, bool r18) async {
    final api = Uri.https('api.syosetu.com', r18 ? '/novel18api/api/' : '/novelapi/api/', {'out': 'json', 'ncode': ncode});
    final text = await http.getText(api, minDelay: const Duration(seconds: 1));
    final list = jsonDecode(text) as List;
    if (list.length < 2) throw StoryError('Syosetu: story $ncode not found');
    return Map<String, dynamic>.from(list[1] as Map);
  }

  @override
  Future<StoryMeta> fetchMeta(Uri url, SourceOptions opt) async {
    final ncode = _ncode.firstMatch(url.path)!.group(1)!.toLowerCase();
    final r18 = _is18(url);
    if (r18 && !opt.allowAdult) {
      throw StoryError('This story is in the adult section (novel18). Turn on "Allow adult stories on Syosetu" in Settings → Story sites.');
    }
    final j = await _api(ncode, r18);
    final host = r18 ? 'novel18.syosetu.com' : 'ncode.syosetu.com';
    final isShort = (j['novel_type'] as num?)?.toInt() == 2;
    final meta = StoryMeta(
      site: id,
      remoteId: ncode,
      url: Uri.https(host, '/$ncode/'),
      title: (j['title'] ?? ncode).toString(),
      author: (j['writer'] ?? '').toString(),
      summary: (j['story'] ?? '').toString(),
      language: 'ja',
      tags: (j['keyword'] ?? '').toString().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList(),
      words: (j['length'] as num?)?.toInt(),
      chapterCount: isShort ? 1 : (j['general_all_no'] as num?)?.toInt(),
      complete: (j['end'] as num?)?.toInt() == 0,
      updated: (j['general_lastup'] ?? j['novelupdated_at'])?.toString(),
    );
    meta.cache = {'short': isShort, 'r18': r18, 'host': host};
    return meta;
  }

  @override
  Future<List<ChapterRef>> listChapters(StoryMeta meta, SourceOptions opt) async {
    final c = meta.cache as Map;
    if (c['short'] == true) return [ChapterRef(0, meta.title, meta.url)];
    final n = meta.chapterCount ?? 0;
    return [
      for (var i = 1; i <= n; i++) ChapterRef(i - 1, '第$i話', Uri.https(c['host'] as String, '/${meta.remoteId}/$i/')),
    ];
  }

  String? _section(dom.Document doc, List<String> selectors) {
    for (final s in selectors) {
      final e = doc.querySelector(s);
      if (e != null && e.text.trim().isNotEmpty) return sanitizeToXhtml(e.innerHtml);
    }
    return null;
  }

  @override
  Future<ChapterContent> fetchChapter(StoryMeta meta, ChapterRef ref, SourceOptions opt) async {
    final c = meta.cache as Map;
    final html = await http.getText(ref.url, minDelay: minDelay, useCache: true, headers: _headers(c['r18'] == true));
    final doc = html_parser.parse(html);
    // Current layout (2024+) first, old layout second.
    final title = (doc.querySelector('h1.p-novel__title.p-novel__title--rensai') ??
                doc.querySelector('.p-novel__subtitle-episode') ??
                doc.querySelector('.novel_subtitle') ??
                doc.querySelector('h1.p-novel__title'))
            ?.text
            .trim() ??
        ref.title;
    String? body;
    final mainTexts = doc.querySelectorAll('.p-novel__text').where((e) =>
        !e.classes.contains('p-novel__text--preface') && !e.classes.contains('p-novel__text--afterword'));
    if (mainTexts.isNotEmpty) {
      body = mainTexts.map((e) => sanitizeToXhtml(e.innerHtml)).join('\n');
    } else {
      body = _section(doc, ['#novel_honbun', '.js-novel-text']);
    }
    if (body == null) throw StoryError('Syosetu page changed: text not found at ${ref.url}');
    final pre = _section(doc, ['.p-novel__text--preface', '#novel_p']);
    final post = _section(doc, ['.p-novel__text--afterword', '#novel_a']);
    ref.title = title;
    return ChapterContent(title: title, html: body, notesBefore: pre, notesAfter: post);
  }

  @override
  Future<UpdateInfo> checkForUpdate(String url, String remoteId, SourceOptions opt) async {
    final j = await _api(remoteId, _is18(Uri.parse(url)));
    final isShort = (j['novel_type'] as num?)?.toInt() == 2;
    return UpdateInfo(
      remoteChapters: isShort ? 1 : (j['general_all_no'] as num?)?.toInt() ?? 0,
      updated: (j['general_lastup'] ?? j['novelupdated_at'])?.toString(),
      complete: (j['end'] as num?)?.toInt() == 0,
    );
  }
}
