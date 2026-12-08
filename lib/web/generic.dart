import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../epub/epub.dart';
import 'story_source.dart';

/// A site recipe: CSS selectors saved as a small JSON file in
/// <Library>/.bookheaven/recipes/, shareable and fixable without an app update.
class SiteRecipe {
  SiteRecipe({
    required this.name,
    required this.hostPattern,
    this.title,
    this.author,
    this.chapterList,
    this.content,
    this.chapterTitle,
    this.next,
    this.remove = const [],
    this.language,
    this.delaySeconds = 5,
  });
  final String name;
  final String hostPattern; // regex matched against host
  final String? title;
  final String? author;
  final String? chapterList; // anchors on the index page
  final String? content;
  final String? chapterTitle;
  final String? next;
  final List<String> remove;
  final String? language;
  final int delaySeconds;

  factory SiteRecipe.fromJson(Map<String, dynamic> j) => SiteRecipe(
        name: j['name'] as String? ?? 'Recipe',
        hostPattern: j['host'] as String? ?? r'^$',
        title: j['title'] as String?,
        author: j['author'] as String?,
        chapterList: j['chapterList'] as String?,
        content: j['content'] as String?,
        chapterTitle: j['chapterTitle'] as String?,
        next: j['next'] as String?,
        remove: (j['remove'] as List?)?.cast<String>() ?? const [],
        language: j['language'] as String?,
        delaySeconds: (j['delaySeconds'] as num?)?.toInt() ?? 5,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'host': hostPattern,
        if (title != null) 'title': title,
        if (author != null) 'author': author,
        if (chapterList != null) 'chapterList': chapterList,
        if (content != null) 'content': content,
        if (chapterTitle != null) 'chapterTitle': chapterTitle,
        if (next != null) 'next': next,
        if (remove.isNotEmpty) 'remove': remove,
        if (language != null) 'language': language,
        'delaySeconds': delaySeconds,
      };

  bool matches(Uri u) {
    try {
      return RegExp(hostPattern, caseSensitive: false).hasMatch(u.host);
    } catch (_) {
      return false;
    }
  }

  static List<SiteRecipe> loadAll(String dir) {
    final d = Directory(dir);
    if (!d.existsSync()) return const [];
    final out = <SiteRecipe>[];
    for (final f in d.listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) {
      try {
        out.add(SiteRecipe.fromJson(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>));
      } catch (_) {}
    }
    return out;
  }

  static Future<void> save(String dir, SiteRecipe r) async {
    await Directory(dir).create(recursive: true);
    final name = r.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    await File(p.join(dir, '$name.json')).writeAsString(const JsonEncoder.withIndent('  ').convert(r.toJson()));
  }
}

/// Generic adapter for text-only sites: readability-style main-text
/// extraction and following the "next chapter" link, or a saved recipe.
class GenericSource extends StorySource {
  GenericSource(super.http, {required this.recipesDir});
  final String recipesDir;

  @override
  String get id => 'generic';
  @override
  String get label => 'Web page';
  @override
  Duration get minDelay => const Duration(seconds: 5);
  @override
  bool get crawls => _recipeFor == null || _recipeFor!.chapterList == null;

  SiteRecipe? _recipeFor;

  @override
  bool crawlsFor(Uri url) => recipeFor(url)?.chapterList == null;

  @override
  bool canHandle(Uri url) => url.scheme == 'https' || url.scheme == 'http';

  SiteRecipe? recipeFor(Uri url) {
    for (final r in SiteRecipe.loadAll(recipesDir)) {
      if (r.matches(url)) return r;
    }
    return null;
  }

  Duration _delay(SiteRecipe? r) => r == null ? minDelay : Duration(seconds: r.delaySeconds < 2 ? 2 : r.delaySeconds);

  @override
  Future<StoryMeta> fetchMeta(Uri url, SourceOptions opt) async {
    final recipe = recipeFor(url);
    _recipeFor = recipe;
    // Index pages are always fetched fresh so update checks see new chapters.
    final html = await http.getText(url, minDelay: _delay(recipe));
    final doc = html_parser.parse(html);
    String pick(String? sel) => sel == null ? '' : (doc.querySelector(sel)?.text.trim() ?? '');
    var title = pick(recipe?.title);
    if (title.isEmpty) title = doc.querySelector('meta[property="og:title"]')?.attributes['content']?.trim() ?? '';
    if (title.isEmpty) title = doc.querySelector('h1')?.text.trim() ?? '';
    if (title.isEmpty) title = doc.querySelector('title')?.text.trim() ?? url.host;
    var author = pick(recipe?.author);
    if (author.isEmpty) author = doc.querySelector('meta[name="author"]')?.attributes['content']?.trim() ?? '';
    final lang = recipe?.language ?? doc.documentElement?.attributes['lang'] ?? '';
    final meta = StoryMeta(
      site: recipe == null ? 'generic' : 'recipe:${recipe.name}',
      remoteId: url.toString(),
      url: url,
      title: title,
      author: author.isEmpty ? url.host : author,
      summary: doc.querySelector('meta[name="description"]')?.attributes['content'] ?? '',
      language: lang.split('-').first.toLowerCase(),
    );
    meta.cache = {'doc': doc, 'recipe': recipe};
    if (recipe?.chapterList != null) {
      final links = _chapterLinks(doc, url, recipe!.chapterList!);
      meta.chapterCount = links.length;
    }
    return meta;
  }

  List<ChapterRef> _chapterLinks(dom.Document doc, Uri base, String selector) {
    final out = <ChapterRef>[];
    final seen = <String>{};
    for (final a in doc.querySelectorAll(selector)) {
      final href = a.attributes['href'];
      if (href == null) continue;
      final u = base.resolve(href);
      if (!seen.add(u.toString())) continue;
      out.add(ChapterRef(out.length, a.text.trim().isEmpty ? 'Chapter ${out.length + 1}' : a.text.trim(), u));
    }
    return out;
  }

  @override
  Future<List<ChapterRef>> listChapters(StoryMeta meta, SourceOptions opt) async {
    final c = meta.cache as Map;
    final recipe = c['recipe'] as SiteRecipe?;
    if (recipe?.chapterList != null) return _chapterLinks(c['doc'] as dom.Document, meta.url, recipe!.chapterList!);
    return [ChapterRef(0, meta.title, meta.url)];
  }

  @override
  Future<ChapterContent> fetchChapter(StoryMeta meta, ChapterRef ref, SourceOptions opt) async {
    final c = meta.cache as Map;
    final recipe = c['recipe'] as SiteRecipe?;
    final html = await http.getText(ref.url, minDelay: _delay(recipe), useCache: true);
    final doc = html_parser.parse(html);
    for (final sel in [...?recipe?.remove, 'script', 'style', 'noscript', 'iframe', 'form', 'nav', 'aside', 'footer', 'header']) {
      for (final e in doc.querySelectorAll(sel)) {
        e.remove();
      }
    }
    dom.Element? main;
    if (recipe?.content != null) main = doc.querySelector(recipe!.content!);
    main ??= _mainContent(doc);
    if (main == null) throw StoryError('Could not find the story text on ${ref.url.host}. Save a site recipe for it.');
    for (final e in main.querySelectorAll('[class*="comment"], [id*="comment"], [class*="share"], [class*="nav"]')) {
      e.remove();
    }
    var title = '';
    if (recipe?.chapterTitle != null) title = doc.querySelector(recipe!.chapterTitle!)?.text.trim() ?? '';
    if (title.isEmpty) title = main.querySelector('h1, h2, h3')?.text.trim() ?? '';
    if (title.isEmpty) title = doc.querySelector('h1')?.text.trim() ?? ref.title;
    for (final h in main.querySelectorAll('h1, h2')) {
      if (h.text.trim() == title) h.remove();
    }
    Uri? next;
    if (recipe?.chapterList == null) next = _nextLink(doc, ref.url, recipe?.next);
    return ChapterContent(title: title, html: sanitizeToXhtml(main.innerHtml), next: next);
  }

  /// Picks the element holding the most paragraph text.
  dom.Element? _mainContent(dom.Document doc) {
    dom.Element? best;
    var bestScore = 0.0;
    for (final e in doc.querySelectorAll('article, main, section, div, td')) {
      final ps = e.children.where((c) => c.localName == 'p' || c.localName == 'br' || c.localName == 'div');
      var textLen = 0;
      for (final c in e.children) {
        if (c.localName == 'p') textLen += c.text.trim().length;
      }
      // Direct text (sites that use <br> instead of <p>).
      for (final n in e.nodes) {
        if (n is dom.Text) textLen += n.data.trim().length;
      }
      final linkText = e.querySelectorAll('a').fold<int>(0, (a, b) => a + b.text.length);
      final score = textLen - linkText * 1.5 + ps.length * 10;
      final cls = '${e.className} ${e.id}'.toLowerCase();
      final bonus = RegExp(r'content|chapter|text|story|entry|article|post|body').hasMatch(cls) ? 1.25 : 1.0;
      final penalty = RegExp(r'comment|sidebar|footer|nav|menu|related|ad-').hasMatch(cls) ? 0.3 : 1.0;
      final s = score * bonus * penalty;
      if (s > bestScore) {
        bestScore = s;
        best = e;
      }
    }
    return best ?? doc.body;
  }

  Uri? _nextLink(dom.Document doc, Uri base, String? selector) {
    String? href;
    if (selector != null) href = doc.querySelector(selector)?.attributes['href'];
    href ??= doc.querySelector('link[rel="next"]')?.attributes['href'];
    href ??= doc.querySelector('a[rel="next"]')?.attributes['href'];
    if (href == null) {
      final re = RegExp(r'^\s*(next(\s+chapter)?|next\s*[›»>→]|次へ|次の話|次話|下一章|下一页|下一節|далее|следующая( глава)?)\s*[›»>→]?\s*$',
          caseSensitive: false);
      for (final a in doc.querySelectorAll('a[href]')) {
        if (re.hasMatch(a.text)) {
          href = a.attributes['href'];
          break;
        }
      }
    }
    if (href == null || href.startsWith('javascript') || href == '#') return null;
    final u = base.resolve(href);
    if (u.host != base.host) return null;
    return u;
  }

  @override
  Future<UpdateInfo> checkForUpdate(String url, String remoteId, SourceOptions opt) async {
    // Crawled stories are checked by fetching the last chapter's next link;
    // the downloader handles that. Recipes with a chapter list: count links.
    final u = Uri.parse(url);
    final recipe = recipeFor(u);
    if (recipe?.chapterList != null) {
      final html = await http.getText(u, minDelay: _delay(recipe));
      return UpdateInfo(remoteChapters: _chapterLinks(html_parser.parse(html), u, recipe!.chapterList!).length);
    }
    return UpdateInfo(remoteChapters: -1);
  }
}
