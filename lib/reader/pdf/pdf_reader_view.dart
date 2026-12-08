import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';

import '../reader_themes.dart';
import 'pdf_paged_view.dart';
import 'pdf_reader_host.dart';
import 'pdf_spread_layout.dart';

/// The PDF reader module. Platform-free: no dart:io, no AppServices.
///
/// Everything a platform needs to supply goes through [PdfReaderHost]; the
/// module owns opening (with password prompts), error and slow-load panels,
/// single/two-page layouts, theme painting and page navigation.
///
/// Performance notes:
/// * The [PdfViewer] is rebuilt only when the theme or spread mode changes.
///   Page changes, chrome toggles and the scrubber run on ValueNotifiers.
/// * Chrome overlays the viewer instead of resizing it, so toggling the bars
///   never triggers a relayout of the page grid.
/// * Dark/sepia theming is painted per page with blend modes instead of a
///   ColorFiltered over the whole viewer (which forced a full-screen
///   saveLayer every frame and drew blank on some Impeller/GLES drivers).
class PdfReaderView extends StatefulWidget {
  const PdfReaderView({super.key, required this.host});
  final PdfReaderHost host;

  @override
  State<PdfReaderView> createState() => _PdfReaderViewState();
}

class _PdfReaderViewState extends State<PdfReaderView> {
  PdfReaderHost get host => widget.host;

  final _controller = PdfViewerController();
  final _page = ValueNotifier<int>(1);
  final _pageCount = ValueNotifier<int>(0);
  final _chrome = ValueNotifier<bool>(true);
  final _marks = ValueNotifier<int>(0); // bumped when bookmarks change
  final _focus = FocusNode(debugLabel: 'pdf-reader');

  PdfDocumentRef? _ref;
  int _attempt = 0;
  String? _preflightProblem;
  bool _slow = false;
  Timer? _slowTimer;
  Timer? _saveTimer;
  List<PdfOutlineNode> _outline = const [];
  bool _spreadActive = false;

  /// Page-by-page mode.
  final _pagedKey = GlobalKey<PdfPagedViewState>();
  PdfDocument? _readyDoc;
  bool get _paged => host.flow == PdfFlow.paged;

  @override
  void initState() {
    super.initState();
    _page.value = math.max(1, host.initialPage);
    // After initState: _open() calls setState.
    Future.microtask(_open);
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    _saveNow();
    _page.dispose();
    _pageCount.dispose();
    _chrome.dispose();
    _marks.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ open

  Future<void> _open() async {
    if (!mounted) return;
    _slowTimer?.cancel();
    setState(() {
      _ref = null; // unmount the old viewer so pdfrx releases the document
      _preflightProblem = null;
      _slow = false;
    });
    final problem = await host.preflight();
    if (!mounted) return;
    if (problem != null) {
      host.log('Preflight refused ${host.source.name}: $problem');
      setState(() => _preflightProblem = problem);
      return;
    }
    host.log('Opening ${host.source.name} at page ${_page.value} (attempt ${_attempt + 1})');
    setState(() {
      _attempt++;
      _ref = host.source.toRef(_askPassword);
    });
    _slowTimer = Timer(const Duration(seconds: 25), () {
      if (mounted && _pageCount.value == 0) {
        host.log('PDF not ready after 25 s');
        setState(() => _slow = true);
      }
    });
  }

  Future<String?> _askPassword() async {
    if (!mounted) return null;
    final ctl = TextEditingController();
    final pw = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Password required'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'PDF password'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Open')),
        ],
      ),
    );
    ctl.dispose();
    return pw;
  }

  // ------------------------------------------------------------ position

  void _onReady(PdfDocument doc) {
    _slowTimer?.cancel();
    host.log('Ready: ${doc.pages.length} pages');
    _pageCount.value = doc.pages.length;
    if (_page.value > doc.pages.length) _page.value = doc.pages.length;
    if (_slow) setState(() => _slow = false);
    doc.loadOutline().then((o) {
      if (mounted) _outline = o;
    }, onError: (Object e) => host.log('Outline unavailable', error: e));
  }

  void _onPageChanged(int? page) {
    if (page == null) return;
    _page.value = page;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), _saveNow);
  }

  void _saveNow() {
    _saveTimer?.cancel();
    if (_pageCount.value > 0) host.savePosition(_page.value, _pageCount.value);
  }

  void _goTo(int page) {
    final n = _pageCount.value;
    if (n == 0) return;
    if (_paged) {
      _pagedKey.currentState?.goToPage(page.clamp(1, n));
    } else {
      _controller.goToPage(pageNumber: page.clamp(1, n));
    }
  }

  void _turn(int dir) {
    HapticFeedback.selectionClick();
    _goTo(_page.value + dir * (_spreadActive ? 2 : 1));
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.pageDown || k == LogicalKeyboardKey.space) {
      _turn(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.pageUp) {
      _turn(-1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.home) {
      _goTo(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.end) {
      _goTo(_pageCount.value);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Left quarter: back. Right quarter: forward. Middle: show/hide bars.
  void _onTapUp(TapUpDetails d, double width) {
    final x = d.localPosition.dx / width;
    // Zoomed into a page: taps never turn it (you are reading a corner).
    if (_paged && (_pagedKey.currentState?.zoomed ?? false)) {
      if (x >= 0.25 && x <= 0.75) _chrome.value = !_chrome.value;
      return;
    }
    if (x < 0.25) {
      _turn(-1);
    } else if (x > 0.75) {
      _turn(1);
    } else {
      _chrome.value = !_chrome.value;
    }
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final theme = readerThemeById(host.themeId);
    return LayoutBuilder(builder: (context, box) {
      final wantSpread = switch (host.spreadMode) {
        PdfSpreadMode.single => false,
        PdfSpreadMode.double => true,
        PdfSpreadMode.auto => box.maxWidth >= 900 && box.maxWidth > box.maxHeight,
      };
      _spreadActive = wantSpread;
      final body = _preflightProblem != null
          ? _ReaderMessage(
              theme: theme,
              icon: Icons.description_outlined,
              title: 'This file cannot be opened',
              body: _preflightProblem!,
              actions: _errorActions(context, retry: false),
            )
          : _ref == null
              ? _LoadingPanel(theme: theme, name: host.title)
              : (_paged ? _pagedViewer(theme, wantSpread, box.maxWidth) : _viewer(theme, wantSpread, box.maxWidth));
      return Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: ColoredBox(
          color: theme.bg,
          child: Stack(children: [
            Positioned.fill(child: body),
            if (_slow)
              Positioned.fill(
                child: _ReaderMessage(
                  theme: theme,
                  icon: Icons.hourglass_bottom,
                  title: 'Still opening',
                  body: 'Large or damaged PDFs can take a while. You can keep waiting, try again, '
                      'or open the text without the page layout.',
                  actions: [
                    TextButton(onPressed: () => setState(() => _slow = false), child: const Text('Keep waiting')),
                    ..._errorActions(context, retry: true),
                  ],
                ),
              ),
            if (_paged && _ref != null && _preflightProblem == null)
              Positioned(
                right: 12,
                bottom: 112 + MediaQuery.paddingOf(context).bottom,
                child: ValueListenableBuilder<bool>(
                  valueListenable: _chrome,
                  builder: (c, show, _) => IgnorePointer(
                    ignoring: !show,
                    child: AnimatedOpacity(
                      opacity: show ? 1 : 0,
                      duration: _motion(c),
                      child: PdfZoomButtons(
                        theme: theme,
                        onZoomIn: () => _pagedKey.currentState?.zoomBy(1.6),
                        onZoomOut: () => _pagedKey.currentState?.zoomBy(1 / 1.6),
                        onFit: () => _pagedKey.currentState?.resetZoom(),
                      ),
                    ),
                  ),
                ),
              ),
            _TopBar(
              visible: _chrome,
              theme: theme,
              title: host.title,
              page: _page,
              marks: _marks,
              host: host,
              onOutline: _openOutline,
              onDisplay: _openDisplaySheet,
              onToggleBookmark: () {
                HapticFeedback.mediumImpact();
                host.toggleBookmark(_page.value);
                _marks.value++;
              },
              extraActions: host.extraActions(context),
            ),
            _BottomBar(
              visible: _chrome,
              theme: theme,
              page: _page,
              pageCount: _pageCount,
              onSeek: _goTo,
            ),
          ]),
        ),
      );
    });
  }

  Widget _viewer(ReaderTheme theme, bool spread, double width) {
    final paint = pdfPagePaintFor(theme);
    final viewer = PdfViewer(
      _ref!,
      key: ValueKey('pdf-$_attempt'),
      controller: _controller,
      initialPageNumber: _page.value,
      params: PdfViewerParams(
        backgroundColor: theme.bg,
        layoutStrategy: pdfLayoutFor(spread: spread),
        pagePaintCallbacks: paint == null ? null : [paint],
        loadingBannerBuilder: (context, bytesDownloaded, totalBytes) => _LoadingPanel(theme: theme, name: host.title),
        errorBannerBuilder: (context, error, stackTrace, documentRef) {
          _slowTimer?.cancel();
          host.log('PDF failed to open', error: error, stackTrace: stackTrace);
          final d = describePdfError(error);
          return _ReaderMessage(
            theme: theme,
            icon: d.icon,
            title: d.title,
            body: d.body,
            actions: _errorActions(context, retry: true),
          );
        },
        onViewerReady: (document, controller) => _onReady(document),
        onPageChanged: _onPageChanged,
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapUp: (d) => _onTapUp(d, width),
      child: RepaintBoundary(child: viewer),
    );
  }

  /// One page (or spread) per screen: swipe or tap the edges to turn, pinch
  /// to zoom. Uses the same document reference as the scrolling viewer.
  Widget _pagedViewer(ReaderTheme theme, bool spread, double width) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapUp: (d) => _onTapUp(d, width),
      child: PdfDocumentViewBuilder(
        key: ValueKey('pdf-paged-$_attempt'),
        documentRef: _ref!,
        builder: (context, document) {
          if (document == null) return _LoadingPanel(theme: theme, name: host.title);
          if (!identical(_readyDoc, document)) {
            _readyDoc = document;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _onReady(document);
            });
          }
          return RepaintBoundary(
            child: PdfPagedView(
              key: _pagedKey,
              document: document,
              spread: spread,
              initialPage: _page.value,
              pageFilter: pdfPageFilterFor(theme),
              onPageChanged: _onPageChanged,
            ),
          );
        },
      ),
    );
  }

  List<Widget> _errorActions(BuildContext context, {required bool retry}) {
    final reflow = host.reflowFallback(context);
    final copy = host.copyDiagnostics;
    return [
      if (retry) FilledButton(onPressed: _open, child: const Text('Try again')),
      if (reflow != null) OutlinedButton(onPressed: reflow, child: const Text('Open as text')),
      if (copy != null) TextButton(onPressed: copy, child: const Text('Copy diagnostics')),
      TextButton(onPressed: () => Navigator.maybePop(context), child: const Text('Back')),
    ];
  }

  // --------------------------------------------------------------- sheets

  void _openDisplaySheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final current = host.themeId;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Page colour', style: Theme.of(ctx).textTheme.titleSmall),
                const SizedBox(height: 12),
                Wrap(spacing: 12, runSpacing: 12, children: [
                  for (final t in readerThemes)
                    _ThemeSwatch(
                      theme: t,
                      selected: t.id == current,
                      onTap: () {
                        host.themeId = t.id;
                        setSheet(() {});
                        setState(() {});
                      },
                    ),
                ]),
                const SizedBox(height: 20),
                Text('Reading', style: Theme.of(ctx).textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<PdfFlow>(
                  segments: const [
                    ButtonSegment(value: PdfFlow.paged, label: Text('Page by page'), icon: Icon(Icons.auto_stories_outlined)),
                    ButtonSegment(value: PdfFlow.scroll, label: Text('Continuous scroll'), icon: Icon(Icons.view_day_outlined)),
                  ],
                  selected: {host.flow},
                  onSelectionChanged: (s) {
                    _saveNow();
                    host.flow = s.first;
                    _readyDoc = null;
                    setSheet(() {});
                    setState(() {});
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  'Page by page: swipe or tap the edges to turn, pinch to zoom. '
                  'Continuous scroll: all pages in one column.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 20),
                Text('Layout', style: Theme.of(ctx).textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<PdfSpreadMode>(
                  segments: const [
                    ButtonSegment(value: PdfSpreadMode.auto, label: Text('Auto'), icon: Icon(Icons.auto_awesome_mosaic_outlined)),
                    ButtonSegment(value: PdfSpreadMode.single, label: Text('One page'), icon: Icon(Icons.crop_portrait)),
                    ButtonSegment(value: PdfSpreadMode.double, label: Text('Two pages'), icon: Icon(Icons.menu_book_outlined)),
                  ],
                  selected: {host.spreadMode},
                  onSelectionChanged: (s) {
                    host.spreadMode = s.first;
                    setSheet(() {});
                    setState(() {});
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  'Auto shows two pages side by side on wide landscape screens.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ]),
            ),
          );
        },
      ),
    );
  }

  void _openOutline() {
    final marks = [...host.bookmarkedPages()]..sort();
    final items = <(String, int, int)>[];
    void walk(List<PdfOutlineNode> nodes, int depth) {
      for (final n in nodes) {
        final page = n.dest?.pageNumber;
        if (page != null) items.add((n.title, page, depth));
        walk(n.children, depth + 1);
      }
    }

    walk(_outline, 0);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        void go(int p) {
          Navigator.pop(ctx);
          _goTo(p);
        }

        final rows = <Widget>[
          if (marks.isNotEmpty) ...[
            const ListTile(title: Text('Bookmarks')),
            for (final p in marks)
              ListTile(leading: const Icon(Icons.bookmark), title: Text('Page $p'), onTap: () => go(p)),
            const Divider(),
          ],
          const ListTile(title: Text('Contents')),
          if (items.isEmpty) const ListTile(subtitle: Text('This PDF has no table of contents.')),
        ];
        return SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.7,
          child: ListView.builder(
            itemCount: rows.length + items.length,
            itemBuilder: (c, i) {
              if (i < rows.length) return rows[i];
              final (title, page, depth) = items[i - rows.length];
              return ListTile(
                contentPadding: EdgeInsets.only(left: 16.0 + depth * 16, right: 16),
                title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: Text('$page', style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                onTap: () => go(page),
              );
            },
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------------- theming

/// Per-page paint for the reader theme. Null for Light (no work at all).
///
/// Dark themes: invert (difference with white), lift the black floor to the
/// theme background, then cap the brightest pixels at the theme's text colour
/// so white page areas never glare on an OLED panel.
void Function(Canvas canvas, Rect pageRect, PdfPage page)? pdfPagePaintFor(ReaderTheme t) {
  if (t.id == 'sepia') {
    final multiply = Paint()
      ..blendMode = BlendMode.multiply
      ..color = t.bg;
    return (canvas, rect, page) => canvas.drawRect(rect, multiply);
  }
  if (!t.dark) return null;
  final invert = Paint()
    ..blendMode = BlendMode.difference
    ..color = const Color(0xFFFFFFFF);
  final floor = Paint()
    ..blendMode = BlendMode.lighten
    ..color = t.bg;
  final ceiling = Paint()
    ..blendMode = BlendMode.darken
    ..color = t.fg;
  final liftFloor = t.bg.toARGB32() != 0xFF000000;
  return (canvas, rect, page) {
    canvas.drawRect(rect, invert);
    if (liftFloor) canvas.drawRect(rect, floor);
    canvas.drawRect(rect, ceiling);
  };
}

// --------------------------------------------------------------- errors

typedef PdfErrorText = ({IconData icon, String title, String body});

/// Turns PDFium / pdfrx failures into something a reader can act on.
PdfErrorText describePdfError(Object error) {
  final s = error.toString().toLowerCase();
  if (s.contains('password')) {
    return (
      icon: Icons.lock_outline,
      title: 'This PDF is locked',
      body: 'It needs a password, and none was entered or it was wrong. Try again to enter it.',
    );
  }
  if (s.contains('not found') || s.contains('no such file') || s.contains('errno = 2') || s.contains('file_err')) {
    return (
      icon: Icons.search_off,
      title: 'The file is missing',
      body: 'It may have been moved, renamed or deleted. Import it again from where it is now.',
    );
  }
  if (s.contains('memory') || s.contains('oom')) {
    return (
      icon: Icons.memory,
      title: 'Not enough memory',
      body: 'This PDF is too large to open on this device. Close other apps and try again.',
    );
  }
  if (s.contains('format') || s.contains('corrupt') || s.contains('header') || s.contains('invalid')) {
    return (
      icon: Icons.broken_image_outlined,
      title: 'This PDF is damaged',
      body: 'Its structure could not be read. Download it again, or open it as text if it has any.',
    );
  }
  if (s.contains('security') || s.contains('unsupported')) {
    return (
      icon: Icons.gpp_maybe_outlined,
      title: 'This PDF is protected',
      body: 'It uses an encryption or DRM scheme that PDFium cannot open.',
    );
  }
  return (
    icon: Icons.error_outline,
    title: 'The PDF could not be opened',
    body: error.toString().length > 240 ? '${error.toString().substring(0, 240)}…' : error.toString(),
  );
}

// ---------------------------------------------------------------- chrome

Duration _motion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180);

Color _barColor(ReaderTheme t) => t.id == 'black' ? Colors.black : t.bg.withValues(alpha: 0.96);
Color _barLine(ReaderTheme t) => t.dark ? const Color(0x1FFFFFFF) : const Color(0x1F000000);

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.visible,
    required this.theme,
    required this.title,
    required this.page,
    required this.marks,
    required this.host,
    required this.onOutline,
    required this.onDisplay,
    required this.onToggleBookmark,
    required this.extraActions,
  });
  final ValueNotifier<bool> visible;
  final ReaderTheme theme;
  final String title;
  final ValueNotifier<int> page;
  final ValueNotifier<int> marks;
  final PdfReaderHost host;
  final VoidCallback onOutline;
  final VoidCallback onDisplay;
  final VoidCallback onToggleBookmark;
  final List<Widget> extraActions;

  @override
  Widget build(BuildContext context) {
    final fg = theme.fg;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: ValueListenableBuilder<bool>(
        valueListenable: visible,
        builder: (context, show, child) => IgnorePointer(
          ignoring: !show,
          child: ExcludeFocus(
            excluding: !show, // hidden bars must not take keyboard focus
            child: AnimatedSlide(
            offset: show ? Offset.zero : const Offset(0, -1),
            duration: _motion(context),
            curve: Curves.easeOutCubic,
            child: AnimatedOpacity(opacity: show ? 1 : 0, duration: _motion(context), child: child),
          ),
          ),
        ),
        child: Material(
          color: _barColor(theme),
          shape: Border(bottom: BorderSide(color: _barLine(theme))),
          child: SafeArea(
            bottom: false,
            child: IconTheme(
              data: IconThemeData(color: fg),
              child: SizedBox(
                height: 56,
                child: Row(children: [
                  IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.maybePop(context)),
                  Expanded(
                    child: Text(title,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontSize: 16, fontWeight: FontWeight.w500)),
                  ),
                  ListenableBuilder(
                    listenable: Listenable.merge([page, marks]),
                    builder: (context, _) {
                      final marked = host.bookmarkedPages().contains(page.value);
                      return IconButton(
                        tooltip: marked ? 'Remove bookmark' : 'Bookmark this page',
                        isSelected: marked,
                        icon: const Icon(Icons.bookmark_border),
                        selectedIcon: const Icon(Icons.bookmark),
                        onPressed: onToggleBookmark,
                      );
                    },
                  ),
                  IconButton(tooltip: 'Contents and bookmarks', icon: const Icon(Icons.toc), onPressed: onOutline),
                  IconButton(tooltip: 'Page colour and layout', icon: const Icon(Icons.contrast), onPressed: onDisplay),
                  ...extraActions,
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.visible, required this.theme, required this.page, required this.pageCount, required this.onSeek});
  final ValueNotifier<bool> visible;
  final ReaderTheme theme;
  final ValueNotifier<int> page;
  final ValueNotifier<int> pageCount;
  final ValueChanged<int> onSeek;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: ValueListenableBuilder<bool>(
        valueListenable: visible,
        builder: (context, show, child) => IgnorePointer(
          ignoring: !show,
          child: ExcludeFocus(
            excluding: !show, // hidden bars must not take keyboard focus
            child: AnimatedSlide(
            offset: show ? Offset.zero : const Offset(0, 1),
            duration: _motion(context),
            curve: Curves.easeOutCubic,
            child: AnimatedOpacity(opacity: show ? 1 : 0, duration: _motion(context), child: child),
          ),
          ),
        ),
        child: ValueListenableBuilder<int>(
          valueListenable: pageCount,
          builder: (context, n, _) => n == 0
              ? const SizedBox.shrink()
              : Material(
                  color: _barColor(theme),
                  shape: Border(top: BorderSide(color: _barLine(theme))),
                  child: SafeArea(
                    top: false,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          child: _PageScrubber(theme: theme, page: page, pageCount: n, onSeek: onSeek),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// Slider that tracks the finger locally and jumps once on release, so the
/// viewer is not asked to lay out dozens of pages mid-drag.
class _PageScrubber extends StatefulWidget {
  const _PageScrubber({required this.theme, required this.page, required this.pageCount, required this.onSeek});
  final ReaderTheme theme;
  final ValueNotifier<int> page;
  final int pageCount;
  final ValueChanged<int> onSeek;

  @override
  State<_PageScrubber> createState() => _PageScrubberState();
}

class _PageScrubberState extends State<_PageScrubber> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final n = widget.pageCount;
    final fg = widget.theme.fg;
    return ValueListenableBuilder<int>(
      valueListenable: widget.page,
      builder: (context, p, _) {
        final shown = (_drag?.round() ?? p).clamp(1, n);
        return Row(children: [
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: fg.withValues(alpha: 0.85),
                inactiveTrackColor: fg.withValues(alpha: 0.2),
                thumbColor: fg,
                overlayColor: fg.withValues(alpha: 0.12),
              ),
              child: Slider(
                value: (_drag ?? p.toDouble()).clamp(1.0, math.max(1.0, n.toDouble())),
                min: 1,
                max: math.max(1.0, n.toDouble()),
                semanticFormatterCallback: (v) => 'Page ${v.round()} of $n',
                onChanged: n < 2 ? null : (v) => setState(() => _drag = v),
                onChangeEnd: (v) {
                  setState(() => _drag = null);
                  widget.onSeek(v.round());
                },
              ),
            ),
          ),
          SizedBox(
            width: 88,
            child: Text(
              '$shown / $n',
              textAlign: TextAlign.end,
              style: TextStyle(color: fg, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
        ]);
      },
    );
  }
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({required this.theme, required this.selected, required this.onTap});
  final ReaderTheme theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: '${theme.label} page colour',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 64,
            height: 48,
            decoration: BoxDecoration(
              color: theme.bg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected ? scheme.primary : scheme.outlineVariant,
                width: selected ? 3 : 1,
              ),
            ),
            alignment: Alignment.center,
            child: Text('Aa', style: TextStyle(color: theme.fg, fontWeight: FontWeight.w600, fontSize: 16)),
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: 84,
            child: Text(theme.label, textAlign: TextAlign.center, maxLines: 2, style: Theme.of(context).textTheme.labelSmall),
          ),
        ]),
      ),
    );
  }
}

class _LoadingPanel extends StatelessWidget {
  const _LoadingPanel({required this.theme, required this.name});
  final ReaderTheme theme;
  final String name;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5, color: theme.fg.withValues(alpha: 0.7))),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text('Opening $name',
              textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: theme.fg.withValues(alpha: 0.75))),
        ),
      ]),
    );
  }
}

class _ReaderMessage extends StatelessWidget {
  const _ReaderMessage({required this.theme, required this.icon, required this.title, required this.body, required this.actions});
  final ReaderTheme theme;
  final IconData icon;
  final String title;
  final String body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: theme.bg,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 40, color: theme.fg.withValues(alpha: 0.8)),
              const SizedBox(height: 16),
              Text(title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(color: theme.fg)),
              const SizedBox(height: 8),
              Text(body, textAlign: TextAlign.center, style: TextStyle(color: theme.fg.withValues(alpha: 0.8), height: 1.5)),
              const SizedBox(height: 20),
              Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: actions),
            ]),
          ),
        ),
      ),
    );
  }
}
