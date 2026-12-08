import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../app_state.dart';
import '../core/models.dart';

/// Queries and edits over books, progress and annotations.
class LibraryService {
  LibraryService(this.app);
  final AppServices app;

  static const _select = '''
    SELECT b.*, COALESCE(pr.total, 0) AS progress,
      (SELECT COUNT(*) FROM audiobooks a WHERE a.book_id = b.id) AS has_audio
    FROM books b LEFT JOIN progress pr ON pr.book_id = b.id''';

  Listenable get changes => app.db.watch(['books', 'progress', 'audiobooks', 'audio_progress']);

  List<Book> books({String filter = 'all', String query = '', String? lang, String sort = 'recent'}) {
    final where = <String>[];
    final args = <Object?>[];
    switch (filter) {
      case 'reading':
        where.add('COALESCE(pr.total,0) > 0 AND b.finished = 0');
      case 'finished':
        where.add('b.finished = 1');
      case 'audio':
        where.add("(b.kind = 'audio' OR EXISTS(SELECT 1 FROM audiobooks a WHERE a.book_id=b.id))");
      case 'web':
        where.add('b.source_id IS NOT NULL');
    }
    if (lang != null && lang.isNotEmpty) {
      where.add('b.language = ?');
      args.add(lang);
    }
    if (query.trim().isNotEmpty) {
      where.add('(b.title LIKE ? OR b.author LIKE ? OR b.series LIKE ?)');
      final q = '%${query.trim()}%';
      args.addAll([q, q, q]);
    }
    final order = switch (sort) {
      'title' => 'b.title COLLATE NOCASE',
      'author' => 'b.author COLLATE NOCASE, b.series, b.series_index',
      'added' => 'b.added_at DESC',
      _ => 'COALESCE(b.opened_at, b.added_at) DESC',
    };
    final sql = '$_select ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} ORDER BY $order';
    return app.db.query(sql, args).map(Book.fromRow).toList();
  }

  List<Book> continueReading({int limit = 10}) {
    final rows = app.db.query(
      '$_select WHERE b.opened_at IS NOT NULL AND b.finished = 0 ORDER BY b.opened_at DESC LIMIT ?',
      [limit],
    );
    return rows.map(Book.fromRow).toList();
  }

  List<String> languages() => app.db
      .query("SELECT DISTINCT language FROM books WHERE language IS NOT NULL AND language != '' ORDER BY language")
      .map((r) => r['language'] as String)
      .toList();

  Book? bookById(int id) {
    final r = app.db.first('$_select WHERE b.id = ?', [id]);
    return r == null ? null : Book.fromRow(r);
  }

  String absPath(Book b) => app.paths.abs(b.path);
  String? coverPath(Book b) => b.cover == null ? null : app.paths.abs(b.cover!);

  void markOpened(int bookId) {
    app.db.update('books', {'opened_at': nowMs(), 'has_new_chapters': 0}, 'id=?', [bookId]);
  }

  void setFinished(int bookId, bool v) => app.db.update('books', {'finished': v ? 1 : 0}, 'id=?', [bookId]);

  void updateMeta(int bookId, {String? title, String? author, String? language, String? series}) {
    final m = <String, Object?>{};
    if (title != null) m['title'] = title;
    if (author != null) m['author'] = author;
    if (language != null) m['language'] = language;
    if (series != null) m['series'] = series.isEmpty ? null : series;
    if (m.isNotEmpty) app.db.update('books', m, 'id=?', [bookId]);
  }

  void setVoiceProfile(int bookId, int? profileId) =>
      app.db.update('books', {'voice_profile_id': profileId}, 'id=?', [bookId]);

  Future<void> deleteBook(Book b, {bool deleteFiles = true}) async {
    if (deleteFiles) {
      final path = absPath(b);
      try {
        if (b.format == 'mp3dir') {
          // Leave user audio folders alone; only forget them.
        } else if (await File(path).exists()) {
          final dir = Directory(p.dirname(path));
          await File(path).delete();
          // Remove the per-book folder if it only held our files.
          if (dir.path.startsWith(app.paths.books)) {
            final left = dir.listSync().where((e) {
              final n = p.basename(e.path);
              return !(n.startsWith('cover.') || n.startsWith('original.'));
            });
            if (left.isEmpty) await dir.delete(recursive: true);
          }
        }
        final abDir = Directory(app.paths.audiobookDir(b.id));
        if (await abDir.exists()) await abDir.delete(recursive: true);
      } catch (e) {
        debugPrint('delete failed: $e');
      }
    }
    app.db.transaction(() {
      app.db.exec('DELETE FROM progress WHERE book_id=?', [b.id]);
      app.db.exec('DELETE FROM annotations WHERE book_id=?', [b.id]);
      app.db.exec('DELETE FROM audio_progress WHERE audiobook_id IN (SELECT id FROM audiobooks WHERE book_id=?)', [b.id]);
      app.db.exec('DELETE FROM audiobooks WHERE book_id=?', [b.id]);
      app.db.exec('DELETE FROM tts_chunks WHERE job_id IN (SELECT id FROM tts_jobs WHERE book_id=?)', [b.id]);
      app.db.exec('DELETE FROM tts_chapters WHERE job_id IN (SELECT id FROM tts_jobs WHERE book_id=?)', [b.id]);
      app.db.exec('DELETE FROM tts_jobs WHERE book_id=?', [b.id]);
      app.db.exec('UPDATE web_sources SET book_id=NULL, followed=0 WHERE book_id=?', [b.id]);
      app.db.exec('DELETE FROM books WHERE id=?', [b.id]);
    });
    for (final t in ['books', 'progress', 'annotations', 'audiobooks', 'tts_jobs', 'web_sources']) {
      app.db.touch(t);
    }
  }

  // ------------------------------------------------------------- progress

  Locator? progress(int bookId) {
    final r = app.db.first('SELECT locator FROM progress WHERE book_id=?', [bookId]);
    return r == null ? null : Locator.decode(r['locator']);
  }

  void saveProgress(Locator loc) {
    app.db.insert(
      'progress',
      {'book_id': loc.bookId, 'locator': loc.encode(), 'total': loc.totalProgression, 'updated_at': nowMs()},
      replace: true,
    );
    if (loc.totalProgression >= 0.995) setFinished(loc.bookId, true);
  }

  // ---------------------------------------------------------- annotations

  List<Annotation> annotations(int bookId, {String? kind}) {
    final rows = kind == null
        ? app.db.query('SELECT * FROM annotations WHERE book_id=? ORDER BY created_at', [bookId])
        : app.db.query('SELECT * FROM annotations WHERE book_id=? AND kind=? ORDER BY created_at', [bookId, kind]);
    return rows.map(Annotation.fromRow).toList();
  }

  Annotation addAnnotation(int bookId, String kind, Locator loc, {String? color, String? note, String? text}) {
    final uid = '${nowMs().toRadixString(36)}-${(loc.cfi ?? loc.audioMs ?? loc.pdfPage).hashCode.toRadixString(36)}';
    final id = app.db.insert('annotations', {
      'uid': uid,
      'book_id': bookId,
      'kind': kind,
      'locator': loc.encode(),
      'color': color,
      'note': note,
      'text': text,
      'created_at': nowMs(),
      'updated_at': nowMs(),
    });
    return Annotation.fromRow(app.db.first('SELECT * FROM annotations WHERE id=?', [id])!);
  }

  void updateAnnotationNote(int id, String? note) =>
      app.db.update('annotations', {'note': note, 'updated_at': nowMs()}, 'id=?', [id]);

  void deleteAnnotation(int id) => app.db.delete('annotations', 'id=?', [id]);

  /// Markdown export of highlights, notes and bookmarks.
  String annotationsMarkdown(Book b) {
    final sb = StringBuffer('# ${b.title}\n\n_${b.author}_\n\n');
    for (final a in annotations(b.id)) {
      final where = a.locator.chapterTitle ?? 'Chapter ${a.locator.chapterIndex + 1}';
      final pct = (a.locator.totalProgression * 100).toStringAsFixed(0);
      sb.writeln('## ${a.kind[0].toUpperCase()}${a.kind.substring(1)} · $where · $pct%');
      if (a.text != null && a.text!.isNotEmpty) sb.writeln('\n> ${a.text!.replaceAll('\n', '\n> ')}');
      if (a.note != null && a.note!.isNotEmpty) sb.writeln('\n${a.note}');
      sb.writeln();
    }
    return sb.toString();
  }

  Map<String, int> storageUsage() {
    int dirSize(String path) {
      var n = 0;
      final d = Directory(path);
      if (!d.existsSync()) return 0;
      for (final e in d.listSync(recursive: true, followLinks: false)) {
        if (e is File) {
          try {
            n += e.lengthSync();
          } catch (_) {}
        }
      }
      return n;
    }

    return {
      'Books': dirSize(app.paths.books),
      'Audiobooks': dirSize(app.paths.audiobooks),
      'Dictionaries': dirSize(app.paths.dictionaries) +
          ((app.db.scalar('SELECT COUNT(*) FROM dict_entries') as int? ?? 0) * 120),
      'Models': dirSize(app.paths.models),
      'Cache': dirSize(app.paths.cache),
      'Backups': dirSize(app.paths.backups),
    };
  }

  String exportJson(int bookId) => jsonEncode({
        'progress': progress(bookId)?.toJson(),
        'annotations': annotations(bookId).map((a) => a.locator.toJson()).toList(),
      });
}
