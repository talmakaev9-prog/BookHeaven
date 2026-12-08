import 'dart:convert';

/// One format-neutral position. Progress, bookmarks, highlights and the
/// read-along link between text and audio all use it.
class Locator {
  Locator({
    required this.bookId,
    required this.format,
    this.chapterIndex = 0,
    this.chapterHref,
    this.progression = 0,
    this.totalProgression = 0,
    this.cfi,
    this.pdfPage,
    this.audioMs,
    this.textBefore = '',
    this.textHighlight = '',
    this.textAfter = '',
    this.chapterTitle,
  });

  final int bookId;
  final String format;
  final int chapterIndex;
  final String? chapterHref;
  final double progression;
  final double totalProgression;
  final String? cfi;
  final int? pdfPage;
  final int? audioMs;
  final String textBefore;
  final String textHighlight;
  final String textAfter;
  final String? chapterTitle;

  Map<String, dynamic> toJson() => {
        'bookId': bookId,
        'format': format,
        'chapterIndex': chapterIndex,
        if (chapterHref != null) 'chapterHref': chapterHref,
        'progression': progression,
        'totalProgression': totalProgression,
        if (cfi != null) 'cfi': cfi,
        if (pdfPage != null) 'pdfPage': pdfPage,
        if (audioMs != null) 'audioMs': audioMs,
        'textBefore': textBefore,
        'textHighlight': textHighlight,
        'textAfter': textAfter,
        if (chapterTitle != null) 'chapterTitle': chapterTitle,
      };

  factory Locator.fromJson(Map<String, dynamic> j) => Locator(
        bookId: (j['bookId'] as num?)?.toInt() ?? 0,
        format: j['format'] as String? ?? '',
        chapterIndex: (j['chapterIndex'] as num?)?.toInt() ?? 0,
        chapterHref: j['chapterHref'] as String?,
        progression: (j['progression'] as num?)?.toDouble() ?? 0,
        totalProgression: (j['totalProgression'] as num?)?.toDouble() ?? 0,
        cfi: j['cfi'] as String?,
        pdfPage: (j['pdfPage'] as num?)?.toInt(),
        audioMs: (j['audioMs'] as num?)?.toInt(),
        textBefore: j['textBefore'] as String? ?? '',
        textHighlight: j['textHighlight'] as String? ?? '',
        textAfter: j['textAfter'] as String? ?? '',
        chapterTitle: j['chapterTitle'] as String?,
      );

  String encode() => jsonEncode(toJson());
  static Locator? decode(Object? s) {
    if (s is! String || s.isEmpty) return null;
    try {
      return Locator.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }
}

class Book {
  Book({
    required this.id,
    required this.hash,
    required this.title,
    required this.author,
    required this.language,
    required this.format,
    required this.kind,
    required this.path,
    this.cover,
    this.series,
    this.seriesIndex,
    this.description,
    this.addedAt = 0,
    this.openedAt,
    this.finished = false,
    this.size = 0,
    this.sourceId,
    this.voiceProfileId,
    this.hasNewChapters = false,
    this.progress = 0,
    this.hasAudio = false,
    this.wordCount,
  });

  final int id;
  final String hash;
  final String title;
  final String author;
  final String language;
  final String format; // epub, mobi, azw3, fb2, fbz, cbz, pdf, m4b, mp3dir
  final String kind; // ebook | audio
  final String path; // library-relative
  final String? cover; // library-relative
  final String? series;
  final double? seriesIndex;
  final String? description;
  final int addedAt;
  final int? openedAt;
  final bool finished;
  final int size;
  final int? sourceId;
  final int? voiceProfileId;
  final bool hasNewChapters;
  final double progress; // 0..1
  final bool hasAudio;
  final int? wordCount;

  bool get isAudio => kind == 'audio';
  bool get isPdf => format == 'pdf';
  bool get isWeb => sourceId != null;

  factory Book.fromRow(Map<String, Object?> r) => Book(
        id: r['id'] as int,
        hash: r['hash'] as String,
        title: r['title'] as String? ?? 'Untitled',
        author: r['author'] as String? ?? 'Unknown',
        language: r['language'] as String? ?? 'und',
        format: r['format'] as String,
        kind: r['kind'] as String? ?? 'ebook',
        path: r['path'] as String,
        cover: r['cover'] as String?,
        series: r['series'] as String?,
        seriesIndex: (r['series_index'] as num?)?.toDouble(),
        description: r['description'] as String?,
        addedAt: (r['added_at'] as int?) ?? 0,
        openedAt: r['opened_at'] as int?,
        finished: (r['finished'] as int? ?? 0) == 1,
        size: (r['size'] as int?) ?? 0,
        sourceId: r['source_id'] as int?,
        voiceProfileId: r['voice_profile_id'] as int?,
        hasNewChapters: (r['has_new_chapters'] as int? ?? 0) == 1,
        progress: (r['progress'] as num?)?.toDouble() ?? 0,
        hasAudio: (r['has_audio'] as int? ?? 0) == 1,
        wordCount: r['word_count'] as int?,
      );
}

class Annotation {
  Annotation({
    required this.id,
    required this.bookId,
    required this.kind,
    required this.locator,
    this.color,
    this.note,
    this.text,
    required this.createdAt,
    required this.uid,
  });
  final int id;
  final int bookId;
  final String kind; // bookmark | highlight | note | audio
  final Locator locator;
  final String? color;
  final String? note;
  final String? text;
  final int createdAt;
  final String uid;

  factory Annotation.fromRow(Map<String, Object?> r) => Annotation(
        id: r['id'] as int,
        bookId: r['book_id'] as int,
        kind: r['kind'] as String,
        locator: Locator.decode(r['locator']) ?? Locator(bookId: r['book_id'] as int, format: ''),
        color: r['color'] as String?,
        note: r['note'] as String?,
        text: r['text'] as String?,
        createdAt: r['created_at'] as int? ?? 0,
        uid: r['uid'] as String? ?? '',
      );
}

class VoiceProfile {
  VoiceProfile({
    required this.id,
    required this.name,
    required this.engine,
    required this.voice,
    required this.lang,
    this.speed = 1.0,
    this.sentencePauseMs,
    this.paragraphPauseMs,
    this.chapterPauseMs,
  });
  final int id;
  final String name;
  final String engine; // pocket-local | kokoro-local | kokoro-remote
  final String voice; // e.g. af_bella(2)+af_sky(1), a Pocket voice wav name, or a sid
  final String lang;
  final double speed;
  final int? sentencePauseMs;
  final int? paragraphPauseMs;
  final int? chapterPauseMs;

  factory VoiceProfile.fromRow(Map<String, Object?> r) => VoiceProfile(
        id: r['id'] as int,
        name: r['name'] as String,
        engine: r['engine'] as String,
        voice: r['voice'] as String,
        lang: r['lang'] as String,
        speed: (r['speed'] as num?)?.toDouble() ?? 1.0,
        sentencePauseMs: r['sentence_ms'] as int?,
        paragraphPauseMs: r['paragraph_ms'] as int?,
        chapterPauseMs: r['chapter_ms'] as int?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'engine': engine,
        'voice': voice,
        'lang': lang,
        'speed': speed,
        'sentence_ms': sentencePauseMs,
        'paragraph_ms': paragraphPauseMs,
        'chapter_ms': chapterPauseMs,
      };

  factory VoiceProfile.fromJson(Map<String, dynamic> j) => VoiceProfile.fromRow(j.cast<String, Object?>());

  String get engineLabel => engine.endsWith('-remote') ? 'Cloud' : 'Local';
}

class Audiobook {
  Audiobook({
    required this.id,
    required this.bookId,
    required this.path,
    required this.title,
    required this.durationMs,
    required this.chapters,
    required this.generated,
    this.timingPath,
    this.cover,
  });
  final int id;
  final int? bookId;
  final String path; // library-relative file, or folder for mp3dir
  final String title;
  final int durationMs;
  final List<AudioChapter> chapters;
  final bool generated;
  final String? timingPath;
  final String? cover;

  factory Audiobook.fromRow(Map<String, Object?> r) {
    final ch = <AudioChapter>[];
    final raw = r['chapters'];
    if (raw is String && raw.isNotEmpty) {
      for (final c in (jsonDecode(raw) as List)) {
        ch.add(AudioChapter.fromJson(Map<String, dynamic>.from(c as Map)));
      }
    }
    return Audiobook(
      id: r['id'] as int,
      bookId: r['book_id'] as int?,
      path: r['path'] as String,
      title: r['title'] as String? ?? '',
      durationMs: r['duration_ms'] as int? ?? 0,
      chapters: ch,
      generated: (r['generated'] as int? ?? 0) == 1,
      timingPath: r['timing_path'] as String?,
      cover: r['cover'] as String?,
    );
  }
}

/// A chapter inside an audiobook. For a single M4B, [startMs] is the offset in the
/// file; for a multi-file book, [file] is set and [startMs] is 0.
class AudioChapter {
  AudioChapter({required this.title, required this.startMs, required this.durationMs, this.file});
  final String title;
  final int startMs;
  final int durationMs;
  final String? file; // library-relative

  Map<String, dynamic> toJson() => {
        'title': title,
        'startMs': startMs,
        'durationMs': durationMs,
        if (file != null) 'file': file,
      };
  factory AudioChapter.fromJson(Map<String, dynamic> j) => AudioChapter(
        title: j['title'] as String? ?? '',
        startMs: (j['startMs'] as num?)?.toInt() ?? 0,
        durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
        file: j['file'] as String?,
      );
}

class WebSource {
  WebSource({
    required this.id,
    required this.bookId,
    required this.site,
    required this.url,
    required this.remoteId,
    required this.followed,
    this.lastCheck,
    this.lastRemoteUpdate,
    this.chapterHash,
    this.chapterCount = 0,
    this.autoAudio = false,
    this.includeNotes = false,
    this.status,
  });
  final int id;
  final int? bookId;
  final String site;
  final String url;
  final String remoteId;
  final bool followed;
  final int? lastCheck;
  final String? lastRemoteUpdate;
  final String? chapterHash;
  final int chapterCount;
  final bool autoAudio;
  final bool includeNotes;
  final String? status;

  factory WebSource.fromRow(Map<String, Object?> r) => WebSource(
        id: r['id'] as int,
        bookId: r['book_id'] as int?,
        site: r['site'] as String,
        url: r['url'] as String,
        remoteId: r['remote_id'] as String? ?? '',
        followed: (r['followed'] as int? ?? 0) == 1,
        lastCheck: r['last_check'] as int?,
        lastRemoteUpdate: r['last_remote_update'] as String?,
        chapterHash: r['chapter_hash'] as String?,
        chapterCount: r['chapter_count'] as int? ?? 0,
        autoAudio: (r['auto_audio'] as int? ?? 0) == 1,
        includeNotes: (r['include_notes'] as int? ?? 0) == 1,
        status: r['status'] as String?,
      );
}

class VocabEntry {
  VocabEntry({
    required this.id,
    required this.term,
    this.reading,
    this.definition,
    this.sentence,
    this.bookId,
    this.locator,
    this.lang,
    required this.createdAt,
  });
  final int id;
  final String term;
  final String? reading;
  final String? definition;
  final String? sentence;
  final int? bookId;
  final Locator? locator;
  final String? lang;
  final int createdAt;

  factory VocabEntry.fromRow(Map<String, Object?> r) => VocabEntry(
        id: r['id'] as int,
        term: r['term'] as String,
        reading: r['reading'] as String?,
        definition: r['definition'] as String?,
        sentence: r['sentence'] as String?,
        bookId: r['book_id'] as int?,
        locator: Locator.decode(r['locator']),
        lang: r['lang'] as String?,
        createdAt: r['created_at'] as int? ?? 0,
      );
}

int nowMs() => DateTime.now().millisecondsSinceEpoch;
