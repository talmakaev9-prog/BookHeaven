import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../app_state.dart';
import '../core/cover_gen.dart';
import '../core/models.dart';
import '../core/native.dart';
import '../core/paths.dart';
import '../core/settings.dart';
import '../core/xml_util.dart';
import '../epub/epub.dart';
import 'ao3.dart';
import 'generic.dart';
import 'http.dart';
import 'story_source.dart';
import 'syosetu.dart';

class StoryPreview {
  StoryPreview({required this.source, this.meta, this.collection, this.existingBookId});
  final StorySource source;
  final StoryMeta? meta;
  final List<Uri>? collection;
  final int? existingBookId;
}

class DownloadJob {
  DownloadJob(this.row);
  final Map<String, Object?> row;
  int get id => row['id'] as int;
  String get kind => row['kind'] as String;
  String get url => row['url'] as String;
  String? get title => row['title'] as String?;
  String get status => row['status'] as String;
  int get progress => row['progress'] as int? ?? 0;
  int get total => row['total'] as int? ?? 0;
  String? get message => row['message'] as String?;
  String? get error => row['error'] as String?;
  int? get bookId => row['book_id'] as int?;
  String? get site => row['site'] as String?;
}

/// Builds the site adapters around one polite HTTP client.
List<StorySource> buildSources(PoliteHttp http, String recipesDir) => [
      Ao3Source(http),
      SyosetuSource(http),
      GenericSource(http, recipesDir: recipesDir),
    ];

SourceOptions optionsFor(StorySource s, AppSettings settings, {bool? includeNotes}) => SourceOptions(
      allowAdult: s.id == 'ao3'
          ? settings.get<bool>('ao3Adult')
          : s.id == 'syosetu'
              ? settings.get<bool>('syosetuAdult')
              : false,
      includeNotes: includeNotes ?? settings.get<bool>('includeAuthorNotes'),
    );

/// Story downloads and update checks. One story at a time; every job resumes
/// from the page cache if interrupted.
class StoryDownloader {
  StoryDownloader(this.app);
  final AppServices app;

  late final PoliteHttp http = PoliteHttp(
    cacheDir: app.paths.webCache,
    cookiesFor: (host) async {
      if (host.endsWith('archiveofourown.org')) return Secrets.siteCookies('ao3');
      return Secrets.siteCookies(host);
    },
  );
  late final List<StorySource> sources = buildSources(http, app.paths.recipes);

  final ValueNotifier<String?> waitingMessage = ValueNotifier(null);
  bool _running = false;
  int? _currentJob;

  Listenable get changes => app.db.watch(['download_jobs', 'web_sources']);

  StorySource sourceFor(Uri url) => sources.firstWhere((s) => s.canHandle(url));

  Future<void> start() async {
    http.onWaiting = (m) => waitingMessage.value = m;
    app.db.exec("UPDATE download_jobs SET status='queued' WHERE status='running' OR status='waiting'");
    _pump();
  }

  List<DownloadJob> jobs() => app.db
      .query("SELECT * FROM download_jobs WHERE status != 'dismissed' ORDER BY id DESC LIMIT 100")
      .map(DownloadJob.new)
      .toList();

  WebSource? sourceForBook(int bookId) {
    final r = app.db.first('SELECT * FROM web_sources WHERE book_id=?', [bookId]);
    return r == null ? null : WebSource.fromRow(r);
  }

  WebSource? sourceById(int id) {
    final r = app.db.first('SELECT * FROM web_sources WHERE id=?', [id]);
    return r == null ? null : WebSource.fromRow(r);
  }

  /// Shows what a link is before downloading.
  Future<StoryPreview> preview(Uri url) async {
    final src = sourceFor(url);
    final opt = optionsFor(src, app.settings);
    final coll = await src.expandCollection(url, opt);
    if (coll != null) return StoryPreview(source: src, collection: coll);
    final meta = await src.fetchMeta(url, opt);
    if (meta.chapterCount == null && !src.crawls) {
      meta.chapterCount = (await src.listChapters(meta, opt)).length;
    }
    final existing = app.db.first('SELECT book_id FROM web_sources WHERE url=?', [meta.url.toString()]);
    return StoryPreview(source: src, meta: meta, existingBookId: existing?['book_id'] as int?);
  }

  int enqueue(Uri url, {bool follow = false, bool autoAudio = false, String? title}) {
    final src = sourceFor(url);
    final id = app.db.insert('download_jobs', {
      'kind': 'download',
      'url': url.toString(),
      'site': src.id,
      'title': title,
      'status': 'queued',
      'options': jsonEncode({'follow': follow, 'autoAudio': autoAudio}),
      'created_at': nowMs(),
      'updated_at': nowMs(),
    });
    _pump();
    return id;
  }

  int enqueueUpdate(WebSource s) {
    final existing = app.db.first(
        "SELECT id FROM download_jobs WHERE kind='update' AND source_id=? AND status IN ('queued','running','waiting')", [s.id]);
    if (existing != null) return existing['id'] as int;
    final book = s.bookId == null ? null : app.library.bookById(s.bookId!);
    final id = app.db.insert('download_jobs', {
      'kind': 'update',
      'url': s.url,
      'site': s.site,
      'title': book?.title,
      'status': 'queued',
      'source_id': s.id,
      'book_id': s.bookId,
      'created_at': nowMs(),
      'updated_at': nowMs(),
    });
    _pump();
    return id;
  }

  void cancel(int jobId) {
    if (_currentJob == jobId) http.cancelled = true;
    _set(jobId, {'status': 'cancelled'});
  }

  void retry(int jobId) {
    _set(jobId, {'status': 'queued', 'error': null, 'message': null});
    _pump();
  }

  void dismiss(int jobId) => _set(jobId, {'status': 'dismissed'});

  void setFollow(WebSource s, {bool? followed, bool? autoAudio, bool? includeNotes}) {
    app.db.update(
      'web_sources',
      {
        if (followed != null) 'followed': followed ? 1 : 0,
        if (autoAudio != null) 'auto_audio': autoAudio ? 1 : 0,
        if (includeNotes != null) 'include_notes': includeNotes ? 1 : 0,
      },
      'id=?',
      [s.id],
    );
  }

  /// Followed stories whose last check is older than the interval.
  void checkDueUpdates() {
    if (!app.settings.get<bool>('updateChecks')) return;
    final hours = app.settings.get<int>('updateIntervalHours');
    final cutoff = nowMs() - hours * 3600 * 1000;
    final rows = app.db.query(
      "SELECT * FROM web_sources WHERE followed=1 AND book_id IS NOT NULL AND (last_check IS NULL OR last_check < ? OR status='new')",
      [cutoff],
    );
    for (final r in rows) {
      enqueueUpdate(WebSource.fromRow(r));
    }
  }

  void _set(int id, Map<String, Object?> v) => app.db.update('download_jobs', {...v, 'updated_at': nowMs()}, 'id=?', [id]);

  Future<void> _pump() async {
    if (_running || app.libraryMoved) return;
    _running = true;
    var startedService = false;
    try {
      while (true) {
        final r = app.db.first("SELECT * FROM download_jobs WHERE status='queued' ORDER BY id LIMIT 1");
        if (r == null) break;
        final job = DownloadJob(r);
        if (!startedService) {
          startedService = true;
          await app.tts.acquireService('Downloading stories');
        }
        _currentJob = job.id;
        http.cancelled = false;
        _set(job.id, {'status': 'running', 'error': null});
        try {
          if (job.kind == 'update') {
            await _runUpdate(job);
          } else {
            await _runDownload(job);
          }
        } on StoryError catch (e) {
          final cancelled = e.message == 'Cancelled';
          _set(job.id, {
            'status': cancelled ? 'cancelled' : (e.needsBrowser ? 'needs_browser' : 'failed'),
            'error': cancelled ? null : e.message,
            'message': e.browserUrl?.toString(),
          });
        } catch (e, st) {
          debugPrint('download failed: $e\n$st');
          _set(job.id, {'status': 'failed', 'error': e.toString()});
        }
        _currentJob = null;
        waitingMessage.value = null;
      }
    } finally {
      _running = false;
      if (startedService) await app.tts.releaseService('Downloading stories');
    }
  }

  // --------------------------------------------------------------- download

  Future<void> _runDownload(DownloadJob job) async {
    final url = Uri.parse(job.url);
    final src = sourceFor(url);
    final opts = jsonDecode(job.row['options'] as String? ?? '{}') as Map<String, dynamic>;
    final opt = optionsFor(src, app.settings);
    _set(job.id, {'message': 'Checking ${src.label}…'});

    final coll = await src.expandCollection(url, opt);
    if (coll != null) {
      for (final u in coll) {
        enqueue(u, follow: opts['follow'] == true, autoAudio: opts['autoAudio'] == true);
      }
      _set(job.id, {'status': 'done', 'message': 'Added ${coll.length} works to the queue'});
      return;
    }

    final meta = await src.fetchMeta(url, opt);
    _set(job.id, {'title': meta.title, 'message': 'Fetching chapters'});
    final refs = await src.listChapters(meta, opt);
    final contents = <ChapterContent>[];
    final urls = <String>[];
    var i = 0;
    final visited = <String>{};
    while (i < refs.length) {
      final ref = refs[i];
      if (!visited.add(ref.url.toString())) break;
      _set(job.id, {'progress': i, 'total': src.crawls ? i + 1 : refs.length, 'message': 'Chapter ${i + 1}'});
      final c = await src.fetchChapter(meta, ref, opt);
      contents.add(c);
      urls.add(ref.url.toString());
      if (src.crawls && c.next != null && refs.length < 5000) {
        refs.add(ChapterRef(refs.length, 'Chapter ${refs.length + 1}', c.next!));
      }
      i++;
    }
    if (contents.isEmpty) throw StoryError('No chapters found');
    _set(job.id, {'progress': contents.length, 'total': contents.length, 'message': 'Building EPUB'});

    final bytes = await _buildEpub(meta, contents, includeNotes: opt.includeNotes, existing: const []);
    final tmp = p.join(app.paths.cache, 'incoming_web', '${safeName(meta.title)}.epub');
    await atomicWriteBytes(tmp, bytes);

    // Same story again? Replace the old file in place.
    final existingSrc = app.db.first('SELECT * FROM web_sources WHERE url=?', [meta.url.toString()]);
    int bookId;
    if (existingSrc != null && existingSrc['book_id'] != null && app.library.bookById(existingSrc['book_id'] as int) != null) {
      bookId = existingSrc['book_id'] as int;
      await _replaceBookFile(bookId, tmp, contents.length, meta);
    } else {
      final r = await app.importer.importFile(tmp, languageHint: meta.language);
      if (r.book == null) throw StoryError(r.error ?? 'Import failed');
      bookId = r.book!.id;
      try {
        await File(tmp).delete();
      } catch (_) {}
    }

    final srcRow = {
      'book_id': bookId,
      'site': src.id,
      'url': meta.url.toString(),
      'remote_id': meta.remoteId,
      'followed': (opts['follow'] == true) ? 1 : 0,
      'auto_audio': (opts['autoAudio'] == true) ? 1 : 0,
      'include_notes': opt.includeNotes ? 1 : 0,
      'last_check': nowMs(),
      'last_remote_update': meta.updated,
      'chapter_count': contents.length,
      'chapter_hash': _hashChapters(contents.map((c) => c.title)),
      'status': meta.complete ? 'complete' : 'ongoing',
      'meta': jsonEncode({'lastUrl': urls.last, 'site': src.label}),
    };
    int sourceId;
    if (existingSrc != null) {
      sourceId = existingSrc['id'] as int;
      app.db.update('web_sources', srcRow, 'id=?', [sourceId]);
    } else {
      sourceId = app.db.insert('web_sources', srcRow);
    }
    app.db.update('books', {'source_id': sourceId}, 'id=?', [bookId]);
    _set(job.id, {'status': 'done', 'book_id': bookId, 'source_id': sourceId, 'message': '${contents.length} chapters'});
    await http.clearCacheFor(urls.map(Uri.parse));
  }

  // ----------------------------------------------------------------- update

  Future<void> _runUpdate(DownloadJob job) async {
    final s = sourceById(job.row['source_id'] as int);
    if (s == null || s.bookId == null) throw StoryError('Story is no longer in the library');
    final book = app.library.bookById(s.bookId!);
    if (book == null) throw StoryError('Story is no longer in the library');
    final src = sources.firstWhere((x) => x.id == s.site, orElse: () => sourceFor(Uri.parse(s.url)));
    final opt = optionsFor(src, app.settings, includeNotes: s.includeNotes);
    _set(job.id, {'message': 'Checking for new chapters'});

    final existing = _readOwnEpubChapters(app.library.absPath(book));
    final newContents = <ChapterContent>[];
    final newUrls = <String>[];
    StoryMeta? meta;

    if (src.crawlsFor(Uri.parse(s.url))) {
      final m = jsonDecode(app.db.scalar('SELECT meta FROM web_sources WHERE id=?', [s.id]) as String? ?? '{}') as Map;
      final lastUrl = m['lastUrl'] as String?;
      if (lastUrl == null) throw StoryError('Cannot check this story: last chapter unknown');
      meta = await src.fetchMeta(Uri.parse(s.url), opt);
      // Re-fetch the last chapter without cache to see whether a next link appeared.
      await http.clearCacheFor([Uri.parse(lastUrl)]);
      final last = await src.fetchChapter(meta, ChapterRef(0, '', Uri.parse(lastUrl)), opt);
      var next = last.next;
      final seen = <String>{lastUrl};
      while (next != null && seen.add(next.toString()) && newContents.length < 500) {
        _set(job.id, {'message': 'New chapter ${newContents.length + 1}'});
        final c = await src.fetchChapter(meta, ChapterRef(existing.length + newContents.length, '', next), opt);
        newContents.add(c);
        newUrls.add(next.toString());
        next = c.next;
      }
    } else {
      final info = await src.checkForUpdate(s.url, s.remoteId, opt);
      if (info.remoteChapters <= s.chapterCount && info.updated == s.lastRemoteUpdate) {
        app.db.update('web_sources', {'last_check': nowMs(), 'status': info.complete ? 'complete' : 'ongoing'}, 'id=?', [s.id]);
        _set(job.id, {'status': 'done', 'message': 'No new chapters'});
        return;
      }
      meta = await src.fetchMeta(Uri.parse(s.url), opt);
      final refs = await src.listChapters(meta, opt);
      if (src.id == 'ao3') {
        // The whole work came in one request; rebuild every chapter (edits included).
        existing.clear();
        for (final r in refs) {
          newContents.add(await src.fetchChapter(meta, r, opt));
        }
      } else {
        for (final r in refs.skip(existing.length)) {
          _set(job.id, {'message': 'New chapter ${r.index + 1}', 'progress': r.index, 'total': refs.length});
          newContents.add(await src.fetchChapter(meta, r, opt));
          newUrls.add(r.url.toString());
        }
      }
    }

    final oldCount = s.chapterCount;
    final totalCount = existing.length + newContents.length;
    final added = totalCount - oldCount;
    if (newContents.isEmpty || added <= 0 && src.id != 'ao3') {
      app.db.update('web_sources', {'last_check': nowMs()}, 'id=?', [s.id]);
      _set(job.id, {'status': 'done', 'message': 'No new chapters'});
      return;
    }

    final bytes = await _buildEpub(meta, newContents, includeNotes: opt.includeNotes, existing: existing);
    final tmp = p.join(app.paths.cache, 'incoming_web', 'update_${book.id}.epub');
    await atomicWriteBytes(tmp, bytes);
    await _replaceBookFile(book.id, tmp, totalCount, meta);

    final titles = [...existing.map((e) => e.title), ...newContents.map((c) => c.title)];
    final metaJson = jsonDecode(app.db.scalar('SELECT meta FROM web_sources WHERE id=?', [s.id]) as String? ?? '{}') as Map;
    if (newUrls.isNotEmpty) metaJson['lastUrl'] = newUrls.last;
    app.db.update(
      'web_sources',
      {
        'last_check': nowMs(),
        'last_remote_update': meta.updated,
        'chapter_count': totalCount,
        'chapter_hash': _hashChapters(titles),
        'status': meta.complete ? 'complete' : 'ongoing',
        'meta': jsonEncode(metaJson),
      },
      'id=?',
      [s.id],
    );
    if (added > 0) {
      app.db.update('books', {'has_new_chapters': 1, 'finished': 0}, 'id=?', [book.id]);
      final msg = added == 1 ? '1 new chapter' : '$added new chapters';
      _set(job.id, {'status': 'done', 'message': msg});
      unawaited(Native.notify(book.title, msg));
      if (s.autoAudio && app.audio.audiobookForBook(book.id) != null) {
        await app.tts.queueNewChapters(book.id, fromChapter: oldCount);
      }
    } else {
      _set(job.id, {'status': 'done', 'message': 'Story refreshed'});
    }
    await http.clearCacheFor(newUrls.map(Uri.parse));
  }

  Future<void> _replaceBookFile(int bookId, String newFile, int chapterCount, StoryMeta meta) async {
    final book = app.library.bookById(bookId)!;
    final dest = app.library.absPath(book);
    final tmpDest = '$dest.new';
    await File(newFile).copy(tmpDest);
    if (await File(dest).exists()) await File(dest).delete();
    await File(tmpDest).rename(dest);
    try {
      await File(newFile).delete();
    } catch (_) {}
    final hash = await app.importer.hashFor(dest);
    app.db.update(
      'books',
      {
        'hash': hash,
        'size': await File(dest).length(),
        'description': meta.summary.isEmpty ? book.description : meta.summary,
      },
      'id=?',
      [bookId],
    );
  }

  String _hashChapters(Iterable<String> titles) => sha1.convert(utf8.encode(titles.join('\u0001'))).toString();

  /// Chapters of an EPUB we wrote ourselves, to append new ones without
  /// refetching the old.
  List<EpubChapterInput> _readOwnEpubChapters(String path) {
    final out = <EpubChapterInput>[];
    try {
      final e = EpubFile.open(File(path).readAsBytesSync());
      final titles = {for (final t in e.toc) t.href.split('#').first: t.label};
      for (final s in e.spine) {
        final name = p.posix.basename(s.href);
        if (!RegExp(r'^c\d{4,}\.xhtml$').hasMatch(name)) continue;
        final text = e.readText(s.href);
        if (text == null) continue;
        final doc = XmlDocument.parse(text);
        final body = firstDescendant(doc, 'body');
        if (body == null) continue;
        final inner = body.children.map((n) => n.toXmlString()).join();
        out.add(EpubChapterInput(
          title: titles[s.href] ?? 'Chapter ${out.length + 1}',
          xhtmlBody: inner,
          id: p.posix.basenameWithoutExtension(name),
        ));
      }
    } catch (e) {
      debugPrint('read own epub failed: $e');
    }
    return out;
  }

  Future<List<int>> _buildEpub(
    StoryMeta meta,
    List<ChapterContent> contents, {
    required bool includeNotes,
    required List<EpubChapterInput> existing,
  }) async {
    final cover = await generateCover(meta.title, meta.author);
    final w = EpubWriter(
      title: meta.title,
      author: meta.author,
      language: meta.language.isEmpty ? 'en' : meta.language,
      identifier: meta.url.toString(),
      description: meta.summary,
      source: meta.url.toString(),
      subjects: meta.tags,
      series: meta.seriesName,
      seriesIndex: meta.seriesIndex,
      coverBytes: cover,
    );
    if (existing.isEmpty) {
      // About page: summary, tags and source (skipped when reading aloud).
      final about = StringBuffer('<h2>${xmlEscape(meta.title)}</h2>\n<div class="bh-note bh-about">');
      about.writeln('<p><strong>${xmlEscape(meta.author)}</strong></p>');
      if (meta.summary.isNotEmpty) {
        for (final para in meta.summary.split(RegExp(r'\n\s*\n|\n'))) {
          if (para.trim().isNotEmpty) about.writeln('<p>${xmlEscape(para.trim())}</p>');
        }
      }
      if (meta.rating != null) about.writeln('<p>Rating: ${xmlEscape(meta.rating!)}</p>');
      if (meta.tags.isNotEmpty) about.writeln('<p><small>${xmlEscape(meta.tags.take(30).join(' · '))}</small></p>');
      about.writeln('<p><small>Source: ${xmlEscape(meta.url.toString())}</small></p>');
      if (includeNotes && meta.notesBefore != null) about.writeln('<div class="bh-note">${meta.notesBefore}</div>');
      about.writeln('</div>');
      w.add(EpubChapterInput(title: 'About this story', xhtmlBody: about.toString(), id: 'about'));
    } else {
      w.add(EpubChapterInput(
        title: 'About this story',
        xhtmlBody: '<h2>${xmlEscape(meta.title)}</h2>\n<div class="bh-note bh-about"><p><strong>${xmlEscape(meta.author)}</strong></p>'
            '<p>${xmlEscape(meta.summary)}</p><p><small>Source: ${xmlEscape(meta.url.toString())}</small></p></div>',
        id: 'about',
      ));
      for (final e in existing) {
        w.add(e);
      }
    }
    var n = existing.length;
    for (final c in contents) {
      n++;
      final body = StringBuffer('<h2>${xmlEscape(c.title)}</h2>\n');
      if (includeNotes && c.notesBefore != null) body.writeln('<div class="bh-note bh-note-before">${c.notesBefore}</div>');
      body.writeln(c.html);
      if (includeNotes && c.notesAfter != null) body.writeln('<div class="bh-note bh-note-after">${c.notesAfter}</div>');
      w.add(EpubChapterInput(title: c.title, xhtmlBody: body.toString(), id: 'c${n.toString().padLeft(4, '0')}'));
    }
    if (includeNotes && meta.notesAfter != null && existing.isEmpty) {
      w.add(EpubChapterInput(
        title: 'End notes',
        xhtmlBody: '<h2>End notes</h2><div class="bh-note">${meta.notesAfter}</div>',
        id: 'endnotes',
      ));
    }
    return w.build();
  }
}
