import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../reader_themes.dart';

/// Page-by-page PDF reading: one page (or a two-page spread) fills the
/// screen, swipe or tap to turn, pinch (or the zoom buttons) to zoom. While
/// zoomed, dragging pans the page instead of turning it.
class PdfPagedView extends StatefulWidget {
  const PdfPagedView({
    super.key,
    required this.document,
    required this.spread,
    required this.initialPage,
    required this.onPageChanged,
    this.pageFilter,
  });

  final PdfDocument document;

  /// Cover alone, then facing pairs (2|3, 4|5, …), like an open book.
  final bool spread;
  final int initialPage;
  final ValueChanged<int> onPageChanged;

  /// Theme tint for dark / sepia pages (null: as printed).
  final ColorFilter? pageFilter;

  @override
  State<PdfPagedView> createState() => PdfPagedViewState();
}

const double kPdfMaxZoom = 6;

class PdfPagedViewState extends State<PdfPagedView> {
  late int _current = widget.initialPage.clamp(1, _n).toInt();
  late int _index = _indexOf(_current, widget.spread);
  late PageController _pc = PageController(initialPage: _index);

  /// One zoom controller per page slot, owned here so the zoom buttons can
  /// reach the page on screen.
  final Map<int, TransformationController> _tcs = {};

  bool _zoomed = false;

  /// Two or more fingers down: page swiping is switched off at once, so a
  /// pinch is never taken for a swipe.
  int _pointers = 0;
  bool _pinching = false;

  Size _viewport = Size.zero;

  int get _n => widget.document.pages.length < 1 ? 1 : widget.document.pages.length;

  int _count(bool spread) => !spread ? _n : 1 + _n ~/ 2;

  int _indexOf(int page, bool spread) => !spread ? page - 1 : (page <= 1 ? 0 : page ~/ 2);

  List<int> _pagesAt(int i, bool spread) {
    if (!spread) return [i + 1];
    if (i == 0) return [1];
    return [2 * i, if (2 * i + 1 <= _n) 2 * i + 1];
  }

  TransformationController _tcFor(int i) => _tcs.putIfAbsent(i, () {
        final tc = TransformationController();
        tc.addListener(() {
          if (i != _index) return;
          final z = tc.value.getMaxScaleOnAxis() > 1.02;
          if (z != _zoomed && mounted) setState(() => _zoomed = z);
        });
        return tc;
      });

  @override
  void didUpdateWidget(PdfPagedView old) {
    super.didUpdateWidget(old);
    if (old.spread != widget.spread || !identical(old.document, widget.document)) {
      _current = _current.clamp(1, _n).toInt();
      _index = _indexOf(_current, widget.spread);
      final prev = _pc;
      _pc = PageController(initialPage: _index);
      WidgetsBinding.instance.addPostFrameCallback((_) => prev.dispose());
      final stale = Map.of(_tcs);
      _tcs.clear();
      _zoomed = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final tc in stale.values) {
          tc.dispose();
        }
      });
    }
  }

  @override
  void dispose() {
    _pc.dispose();
    for (final tc in _tcs.values) {
      tc.dispose();
    }
    super.dispose();
  }

  // --------------------------------------------------------------- control

  /// Turn to [page]: animated when it is close, a jump when it is far.
  void goToPage(int page) {
    final p = page.clamp(1, _n).toInt();
    final idx = _indexOf(p, widget.spread);
    if (!_pc.hasClients) return;
    final at = (_pc.page ?? idx.toDouble()).round();
    if ((idx - at).abs() <= 2) {
      _pc.animateToPage(idx, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic);
    } else {
      _pc.jumpToPage(idx);
    }
  }

  bool get zoomed => _zoomed;

  /// Zoom the page on screen by [factor] around the middle of the screen.
  void zoomBy(double factor) {
    final tc = _tcFor(_index);
    final cur = tc.value.getMaxScaleOnAxis();
    final target = (cur * factor).clamp(1.0, kPdfMaxZoom).toDouble();
    if (target <= 1.001) {
      tc.value = Matrix4.identity();
      return;
    }
    final k = target / cur;
    final c = Offset(_viewport.width / 2, _viewport.height / 2);
    final m = Matrix4.translationValues(c.dx, c.dy, 0)
        .multiplied(Matrix4.diagonal3Values(k, k, 1))
        .multiplied(Matrix4.translationValues(-c.dx, -c.dy, 0))
        .multiplied(tc.value);
    tc.value = _clampToViewport(m);
  }

  /// Back to the whole page.
  void resetZoom() => _tcFor(_index).value = Matrix4.identity();

  /// Keeps a zoomed page covering the screen (no empty margins dragged in).
  Matrix4 _clampToViewport(Matrix4 m) {
    final s = m.getMaxScaleOnAxis();
    final w = _viewport.width, h = _viewport.height;
    final tx = m.storage[12].clamp(w - w * s, 0.0).toDouble();
    final ty = m.storage[13].clamp(h - h * s, 0.0).toDouble();
    return Matrix4.diagonal3Values(s, s, 1)..setTranslationRaw(tx, ty, 0);
  }

  // ----------------------------------------------------------------- build

  void _onPointerDown(PointerDownEvent e) {
    _pointers++;
    if (_pointers >= 2 && !_pinching) setState(() => _pinching = true);
  }

  void _onPointerUp(PointerEvent e) {
    _pointers = math.max(0, _pointers - 1);
    if (_pointers == 0 && _pinching) setState(() => _pinching = false);
  }

  @override
  Widget build(BuildContext context) {
    final spread = widget.spread;
    return LayoutBuilder(builder: (context, box) {
      _viewport = Size(box.maxWidth, box.maxHeight);
      return Listener(
        onPointerDown: _onPointerDown,
        onPointerUp: _onPointerUp,
        onPointerCancel: _onPointerUp,
        child: PageView.builder(
          key: ValueKey('paged-$spread'),
          controller: _pc,
          // No swiping while zoomed or while two fingers are down.
          physics: (_zoomed || _pinching) ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
          itemCount: _count(spread),
          onPageChanged: (i) {
            final leaving = _tcs[_index];
            _index = i;
            _current = _pagesAt(i, spread).first;
            // The page we left goes back to whole-page view.
            if (leaving != null) leaving.value = Matrix4.identity();
            if (_zoomed) setState(() => _zoomed = false);
            widget.onPageChanged(_current);
          },
          itemBuilder: (context, i) => _ZoomablePage(
            key: ValueKey('page-$spread-$i'),
            document: widget.document,
            pages: _pagesAt(i, spread),
            filter: widget.pageFilter,
            controller: _tcFor(i),
          ),
        ),
      );
    });
  }
}

class _ZoomablePage extends StatefulWidget {
  const _ZoomablePage({super.key, required this.document, required this.pages, required this.controller, this.filter});
  final PdfDocument document;
  final List<int> pages;
  final ColorFilter? filter;
  final TransformationController controller;

  @override
  State<_ZoomablePage> createState() => _ZoomablePageState();
}

class _ZoomablePageState extends State<_ZoomablePage> {
  /// Render resolution multiplier: pages are redrawn larger once zoomed, so
  /// text stays sharp instead of being a stretched picture.
  double _quality = 1;
  Timer? _qualityTimer;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onZoom);
  }

  @override
  void didUpdateWidget(_ZoomablePage old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_onZoom);
      widget.controller.addListener(_onZoom);
    }
  }

  @override
  void dispose() {
    _qualityTimer?.cancel();
    widget.controller.removeListener(_onZoom);
    super.dispose();
  }

  void _onZoom() {
    // Settle first: re-rendering on every pinch frame would stutter.
    _qualityTimer?.cancel();
    _qualityTimer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      final s = widget.controller.value.getMaxScaleOnAxis();
      // 2x is plenty for reading small print and keeps memory sane.
      final q = s > 1.3 ? 2.0 : 1.0;
      if (q != _quality) setState(() => _quality = q);
    });
  }

  Widget _page(int number, Alignment align) {
    Widget w = PdfPageView(
      document: widget.document,
      pageNumber: number,
      alignment: align,
      maximumDpi: 600,
    );
    final f = widget.filter;
    if (f != null) w = ColorFiltered(colorFilter: f, child: w);
    return w;
  }

  Widget _content(double pad) {
    final two = widget.pages.length == 2;
    return Padding(
      padding: EdgeInsets.all(pad),
      child: two
          ? Row(children: [
              Expanded(child: _page(widget.pages[0], Alignment.centerRight)),
              SizedBox(width: pad / 2),
              Expanded(child: _page(widget.pages[1], Alignment.centerLeft)),
            ])
          : SizedBox.expand(child: _page(widget.pages[0], Alignment.center)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      transformationController: widget.controller,
      minScale: 1,
      maxScale: kPdfMaxZoom,
      clipBehavior: Clip.hardEdge,
      child: LayoutBuilder(builder: (context, box) {
        if (_quality == 1 || !box.hasBoundedWidth || !box.hasBoundedHeight) return _content(4);
        // Lay the page out [_quality] times larger and scale it back down:
        // PDFium then renders that many more pixels.
        return FittedBox(
          fit: BoxFit.fill,
          child: SizedBox(
            width: box.maxWidth * _quality,
            height: box.maxHeight * _quality,
            child: _content(4 * _quality),
          ),
        );
      }),
    );
  }
}

/// Zoom buttons shown with the reader's bars in page-by-page mode.
class PdfZoomButtons extends StatelessWidget {
  const PdfZoomButtons({super.key, required this.onZoomIn, required this.onZoomOut, required this.onFit, required this.theme});
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onFit;
  final ReaderTheme theme;

  @override
  Widget build(BuildContext context) {
    final bg = theme.dark ? const Color(0xE6202020) : const Color(0xF2FFFFFF);
    final fg = theme.dark ? Colors.white : Colors.black87;
    Widget b(IconData icon, String tip, VoidCallback onTap) => IconButton(
          tooltip: tip,
          icon: Icon(icon, color: fg),
          onPressed: onTap,
        );
    return Material(
      color: bg,
      elevation: 2,
      borderRadius: BorderRadius.circular(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        b(Icons.zoom_in, 'Zoom in', onZoomIn),
        b(Icons.zoom_out, 'Zoom out', onZoomOut),
        b(Icons.fit_screen_outlined, 'Whole page', onFit),
      ]),
    );
  }
}

/// Theme tint for a page in paged mode. Dark themes map black ink to the
/// theme's text colour and white paper to its background; sepia multiplies.
ColorFilter? pdfPageFilterFor(ReaderTheme t) {
  if (t.id == 'sepia') return ColorFilter.mode(t.bg, BlendMode.multiply);
  if (!t.dark) return null;
  List<double> row(double bg, double fg, int channel) {
    final r = <double>[0, 0, 0, 0, fg];
    r[channel] = -(fg - bg) / 255.0;
    return r;
  }

  final bg = t.bg, fg = t.fg;
  return ColorFilter.matrix([
    ...row(bg.r * 255, fg.r * 255, 0),
    ...row(bg.g * 255, fg.g * 255, 1),
    ...row(bg.b * 255, fg.b * 255, 2),
    0, 0, 0, 1, 0,
  ]);
}
