import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../app_state.dart';
import '../core/models.dart';

/// What is loaded in the player.
class NowPlaying {
  NowPlaying({required this.audiobook, required this.bookId, required this.title, required this.author, this.coverPath, required this.multiFile});
  final Audiobook audiobook;
  final int? bookId;
  final String title;
  final String author;
  final String? coverPath;
  final bool multiFile;
  List<AudioChapter> get chapters => audiobook.chapters;
}

/// One player and one progress table for imported and generated audiobooks.
/// audio_service gives lock-screen, notification and headset controls.
class PlayerService {
  PlayerService._(this.app, this._handler);

  final AppServices app;
  final _BhAudioHandler _handler;
  AudioPlayer get player => _handler.player;
  final AudioPlayer _preview = AudioPlayer();

  final ValueNotifier<NowPlaying?> nowPlaying = ValueNotifier(null);
  final ValueNotifier<int> chapterIndex = ValueNotifier(0);
  final ValueNotifier<DateTime?> sleepAt = ValueNotifier(null);
  final ValueNotifier<bool> sleepEndOfChapter = ValueNotifier(false);

  Timer? _saveTimer;
  Timer? _sleepTimer;
  DateTime? _pausedAt;
  StreamSubscription? _posSub;

  static Future<PlayerService> init(AppServices app) async {
    final player = AudioPlayer();
    final handler = await AudioService.init(
      builder: () => _BhAudioHandler(player),
      config: AudioServiceConfig(
        androidNotificationChannelId: 'com.sutekihost.bookheaven.audio',
        androidNotificationChannelName: 'Playback',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
        androidNotificationIcon: 'drawable/ic_stat_book',
        fastForwardInterval: Duration(seconds: app.settings.get<int>('skipForwardSec')),
        rewindInterval: Duration(seconds: app.settings.get<int>('skipBackSec')),
      ),
    );
    final s = PlayerService._(app, handler);
    handler.service = s;
    s._listen();
    return s;
  }

  void _listen() {
    player.playerStateStream.listen((st) {
      if (!st.playing) {
        _pausedAt ??= DateTime.now();
        savePosition();
      }
      if (st.processingState == ProcessingState.completed) {
        savePosition();
        final b = nowPlaying.value?.bookId;
        if (b != null) app.library.setFinished(b, true);
      }
    });
    _posSub = player.positionStream.listen((_) => _updateChapter());
    player.currentIndexStream.listen((_) => _updateChapter());
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (player.playing) savePosition();
    });
  }

  void dispose() {
    _saveTimer?.cancel();
    _posSub?.cancel();
  }

  bool get isMultiFile => nowPlaying.value?.multiFile ?? false;

  /// Absolute position across the book (ms).
  int get absolutePositionMs {
    final np = nowPlaying.value;
    if (np == null) return 0;
    final pos = player.position.inMilliseconds;
    if (!np.multiFile) return pos;
    final idx = player.currentIndex ?? 0;
    var before = 0;
    for (var i = 0; i < idx && i < np.chapters.length; i++) {
      before += np.chapters[i].durationMs;
    }
    return before + pos;
  }

  int _chapterAt(int ms) {
    final np = nowPlaying.value;
    if (np == null || np.chapters.isEmpty) return 0;
    if (np.multiFile) return player.currentIndex ?? 0;
    var idx = 0;
    for (var i = 0; i < np.chapters.length; i++) {
      if (np.chapters[i].startMs <= ms) idx = i;
    }
    return idx;
  }

  void _updateChapter() {
    final np = nowPlaying.value;
    if (np == null) return;
    final idx = _chapterAt(player.position.inMilliseconds);
    if (idx != chapterIndex.value) {
      final prev = chapterIndex.value;
      chapterIndex.value = idx;
      savePosition();
      _handler.updateChapterItem(np, idx);
      if (sleepEndOfChapter.value && idx > prev) {
        sleepEndOfChapter.value = false;
        player.pause();
      }
    }
  }

  void savePosition() {
    final np = nowPlaying.value;
    if (np == null) return;
    final idx = isMultiFile ? (player.currentIndex ?? 0) : chapterIndex.value;
    app.audio.saveProgress(np.audiobook.id, idx, player.position.inMilliseconds);
  }

  Future<void> openAudiobook(Audiobook ab, {int? startAtMs, bool autoplay = true}) async {
    final book = ab.bookId == null ? null : app.library.bookById(ab.bookId!);
    final cover = ab.cover != null ? app.paths.abs(ab.cover!) : (book == null ? null : app.library.coverPath(book));
    final multi = ab.chapters.isNotEmpty && ab.chapters.every((c) => c.file != null) && ab.chapters.length > 1 ||
        (ab.chapters.length == 1 && ab.chapters.first.file != null && !ab.path.toLowerCase().endsWith('.m4b'));
    final np = NowPlaying(
      audiobook: ab,
      bookId: ab.bookId,
      title: ab.title.isEmpty ? (book?.title ?? 'Audiobook') : ab.title,
      author: book?.author ?? '',
      coverPath: cover != null && File(cover).existsSync() ? cover : null,
      multiFile: multi,
    );
    final same = nowPlaying.value?.audiobook.id == ab.id && ab.id > 0 && player.audioSource != null;
    nowPlaying.value = np;
    if (book != null) app.library.markOpened(book.id);
    final saved = app.audio.progress(ab.id);
    if (!same) {
      if (multi) {
        final sources = [
          for (final c in ab.chapters) AudioSource.file(app.paths.abs(c.file!), tag: c.title),
        ];
        var index = saved?.$1 ?? 0;
        var pos = saved?.$2 ?? 0;
        if (startAtMs != null) {
          (index, pos) = _splitAbsolute(ab, startAtMs);
        }
        await player.setAudioSources(sources, initialIndex: index.clamp(0, sources.length - 1).toInt(), initialPosition: Duration(milliseconds: pos));
      } else {
        final pos = startAtMs ?? saved?.$2 ?? 0;
        await player.setFilePath(app.paths.abs(ab.path), initialPosition: Duration(milliseconds: pos));
      }
    } else if (startAtMs != null) {
      await seekAbsolute(startAtMs);
    }
    await player.setSpeed(app.settings.get<double>('playbackSpeed'));
    chapterIndex.value = _chapterAt(player.position.inMilliseconds);
    _handler.updateChapterItem(np, chapterIndex.value);
    if (autoplay) await play();
  }

  /// Plays the chapters already encoded while a generation job is running.
  Future<void> openParts(Book book) async {
    final parts = app.tts.encodedParts(book.id);
    if (parts.isEmpty) return;
    final ab = Audiobook(
      id: -book.id,
      bookId: book.id,
      path: app.paths.rel(app.paths.partsDir(book.id)),
      title: book.title,
      durationMs: parts.fold(0, (a, c) => a + c.durationMs),
      chapters: parts,
      generated: true,
      cover: book.cover,
    );
    await openAudiobook(ab);
  }

  (int, int) _splitAbsolute(Audiobook ab, int ms) {
    var acc = 0;
    for (var i = 0; i < ab.chapters.length; i++) {
      final d = ab.chapters[i].durationMs;
      if (ms < acc + d || i == ab.chapters.length - 1) return (i, math.max(0, ms - acc));
      acc += d;
    }
    return (0, 0);
  }

  Future<void> seekAbsolute(int ms) async {
    final np = nowPlaying.value;
    if (np == null) return;
    if (np.multiFile) {
      final (i, pos) = _splitAbsolute(np.audiobook, ms);
      await player.seek(Duration(milliseconds: pos), index: i);
    } else {
      await player.seek(Duration(milliseconds: ms));
    }
  }

  Future<void> play() async {
    // Smart resume: rewind 2–10 s, scaled by how long the pause was.
    final pausedAt = _pausedAt;
    _pausedAt = null;
    if (pausedAt != null) {
      final minutes = DateTime.now().difference(pausedAt).inSeconds / 60.0;
      if (minutes > 0.1) {
        final back = (2 + math.log(1 + minutes) / math.ln2 * 1.3).clamp(2.0, 10.0);
        final target = player.position - Duration(milliseconds: (back * 1000).round());
        await player.seek(target.isNegative ? Duration.zero : target);
      }
    }
    unawaited(player.play());
  }

  Future<void> pause() async {
    await player.pause();
    savePosition();
  }

  Future<void> togglePlay() => player.playing ? pause() : play();

  Future<void> skip(int seconds) async {
    final np = nowPlaying.value;
    if (np == null) return;
    final target = absolutePositionMs + seconds * 1000;
    await seekAbsolute(target.clamp(0, math.max(0, np.audiobook.durationMs > 0 ? np.audiobook.durationMs : target)).toInt());
  }

  Future<void> goToChapter(int i) async {
    final np = nowPlaying.value;
    if (np == null || i < 0 || i >= np.chapters.length) return;
    if (np.multiFile) {
      await player.seek(Duration.zero, index: i);
    } else {
      await player.seek(Duration(milliseconds: np.chapters[i].startMs));
    }
  }

  Future<void> setSpeed(double v) async {
    app.settings.set('playbackSpeed', v);
    await player.setSpeed(v);
  }

  void setSleepTimer(Duration? d, {bool endOfChapter = false}) {
    _sleepTimer?.cancel();
    sleepEndOfChapter.value = endOfChapter;
    if (d == null) {
      sleepAt.value = null;
      return;
    }
    sleepAt.value = DateTime.now().add(d);
    _sleepTimer = Timer(d, () {
      sleepAt.value = null;
      pause();
    });
  }

  Future<void> stop() async {
    savePosition();
    await player.stop();
    nowPlaying.value = null;
  }

  Future<void> playPreview(String path) async {
    if (player.playing) await pause();
    await _preview.setFilePath(path);
    await _preview.play();
  }
}

class _BhAudioHandler extends BaseAudioHandler with SeekHandler {
  _BhAudioHandler(this.player) {
    player.playbackEventStream.listen(_broadcast, onError: (Object e, StackTrace st) => debugPrint('player: $e'));
    player.playingStream.listen((_) => _broadcast(player.playbackEvent));
  }

  final AudioPlayer player;
  PlayerService? service;

  void updateChapterItem(NowPlaying np, int chapter) {
    final ch = chapter < np.chapters.length ? np.chapters[chapter].title : '';
    mediaItem.add(MediaItem(
      id: '${np.audiobook.id}',
      title: np.title,
      album: ch.isEmpty ? np.title : ch,
      artist: np.author,
      duration: np.audiobook.durationMs > 0 ? Duration(milliseconds: np.audiobook.durationMs) : player.duration,
      artUri: np.coverPath == null ? null : Uri.file(np.coverPath!),
    ));
  }

  void _broadcast(PlaybackEvent e) {
    final playing = player.playing;
    playbackState.add(playbackState.value.copyWith(
      controls: [MediaControl.rewind, if (playing) MediaControl.pause else MediaControl.play, MediaControl.fastForward],
      systemActions: const {MediaAction.seek, MediaAction.seekForward, MediaAction.seekBackward},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[player.processingState]!,
      playing: playing,
      updatePosition: player.position,
      bufferedPosition: player.bufferedPosition,
      speed: player.speed,
      queueIndex: e.currentIndex,
    ));
  }

  @override
  Future<void> play() async => service?.play() ?? player.play();
  @override
  Future<void> pause() async => service?.pause() ?? player.pause();
  @override
  Future<void> seek(Duration position) => player.seek(position);
  @override
  Future<void> stop() async {
    service?.savePosition();
    await player.pause();
    await super.stop();
  }

  @override
  Future<void> fastForward() async =>
      service?.skip(service!.app.settings.get<int>('skipForwardSec')) ?? player.seek(player.position + const Duration(seconds: 30));
  @override
  Future<void> rewind() async =>
      service?.skip(-service!.app.settings.get<int>('skipBackSec')) ?? player.seek(player.position - const Duration(seconds: 15));
  @override
  Future<void> skipToNext() async => service?.goToChapter(service!.chapterIndex.value + 1);
  @override
  Future<void> skipToPrevious() async => service?.goToChapter(service!.chapterIndex.value - 1);
}
