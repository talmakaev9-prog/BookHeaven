import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:workmanager/workmanager.dart';

import '../core/db.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../web/downloader.dart';
import '../web/http.dart';

const _updateTask = 'bookheaven.checkUpdates';

/// WorkManager entry point. Runs in a background isolate without the UI: it
/// only asks each followed story's site whether new chapters exist (one light
/// request each) and flags them; the app downloads (and generates audio for)
/// flagged stories the next time it runs.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      final root = await LibraryPointer.read();
      if (root == null) return true;
      final settings = await AppSettings.load(root);
      final db = await Db.open();
      try {
        final http = PoliteHttp(cacheDir: p.join(root, 'cache', 'web'));
        final sources = buildSources(http, p.join(root, '.bookheaven', 'recipes'));
        final rows = db.query('SELECT * FROM web_sources WHERE followed=1 AND book_id IS NOT NULL');
        for (final r in rows) {
          final s = WebSource.fromRow(r);
          final src = sources.where((x) => x.id == s.site).firstOrNull;
          if (src == null || src.crawlsFor(Uri.parse(s.url))) continue;
          try {
            final info = await src.checkForUpdate(s.url, s.remoteId, optionsFor(src, settings));
            if (info.remoteChapters > s.chapterCount) {
              db.exec("UPDATE web_sources SET status='new' WHERE id=?", [s.id]);
              db.exec('UPDATE books SET has_new_chapters=1 WHERE id=?', [s.bookId]);
            } else {
              db.exec('UPDATE web_sources SET last_check=? WHERE id=?', [nowMs(), s.id]);
            }
          } catch (e) {
            debugPrint('background check failed for ${s.url}: $e');
          }
        }
      } finally {
        db.close();
      }
    } catch (e) {
      debugPrint('background task failed: $e');
    }
    return true;
  });
}

class Background {
  static bool _initialized = false;

  static Future<void> configure(AppSettings s) async {
    try {
      if (!_initialized) {
        await Workmanager().initialize(callbackDispatcher);
        _initialized = true;
      }
      if (s.get<bool>('updateChecks')) {
        await Workmanager().registerPeriodicTask(
          'bh-updates',
          _updateTask,
          frequency: Duration(hours: s.get<int>('updateIntervalHours').clamp(1, 168)),
          constraints: Constraints(
            networkType: s.get<bool>('updateWifiOnly') ? NetworkType.unmetered : NetworkType.connected,
            requiresBatteryNotLow: true,
          ),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
        );
      } else {
        await Workmanager().cancelByUniqueName('bh-updates');
      }
    } catch (e) {
      debugPrint('workmanager setup failed: $e');
    }
  }
}
