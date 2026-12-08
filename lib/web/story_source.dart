import 'http.dart';

class StoryMeta {
  StoryMeta({
    required this.site,
    required this.remoteId,
    required this.url,
    required this.title,
    required this.author,
    this.summary = '',
    this.language = '',
    this.tags = const [],
    this.rating,
    this.words,
    this.chapterCount,
    this.complete = false,
    this.updated,
    this.seriesName,
    this.seriesIndex,
    this.notesBefore,
    this.notesAfter,
  });

  final String site;
  final String remoteId;
  final Uri url;
  String title;
  String author;
  String summary;
  String language;
  List<String> tags;
  String? rating;
  int? words;
  int? chapterCount;
  bool complete;
  String? updated;
  String? seriesName;
  double? seriesIndex;

  /// Work-level author notes (HTML), if any.
  String? notesBefore;
  String? notesAfter;

  /// Adapter-private state (e.g. a parsed full-work page).
  Object? cache;
}

class ChapterRef {
  ChapterRef(this.index, this.title, this.url);
  final int index;
  String title;
  final Uri url;
}

class ChapterContent {
  ChapterContent({required this.title, required this.html, this.notesBefore, this.notesAfter, this.next});
  final String title;

  /// Sanitised XHTML body (no heading; the EPUB builder adds it).
  final String html;
  final String? notesBefore;
  final String? notesAfter;

  /// For crawling adapters: the next chapter, if any.
  final Uri? next;
}

class UpdateInfo {
  UpdateInfo({required this.remoteChapters, this.updated, this.complete = false});
  final int remoteChapters;
  final String? updated;
  final bool complete;
}

class StoryError implements Exception {
  StoryError(this.message, {this.needsBrowser = false, this.browserUrl});
  final String message;

  /// Sign-in or a site check must be completed in the in-app browser.
  final bool needsBrowser;
  final Uri? browserUrl;
  @override
  String toString() => message;
}

class SourceOptions {
  const SourceOptions({this.allowAdult = false, this.includeNotes = false});
  final bool allowAdult;
  final bool includeNotes;
}

/// One adapter per site.
abstract class StorySource {
  StorySource(this.http);
  final PoliteHttp http;

  String get id; // 'ao3', 'syosetu', 'generic'
  String get label;
  bool canHandle(Uri url);
  Future<StoryMeta> fetchMeta(Uri url, SourceOptions opt);
  Future<List<ChapterRef>> listChapters(StoryMeta meta, SourceOptions opt);
  Future<ChapterContent> fetchChapter(StoryMeta meta, ChapterRef ref, SourceOptions opt);
  Future<UpdateInfo> checkForUpdate(String url, String remoteId, SourceOptions opt);
  Duration get minDelay; // per-site politeness floor

  /// Crawling adapters discover chapters as they go (via ChapterContent.next).
  bool get crawls => false;

  /// Whether a story at [url] is crawled (decided from the URL, not the last fetch).
  bool crawlsFor(Uri url) => crawls;

  /// For series / collections: the work URLs it contains (or null).
  Future<List<Uri>?> expandCollection(Uri url, SourceOptions opt) async => null;
}
