import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

/// Where the PDF bytes come from. A file path on Android (PDFium reads it
/// lazily, so a 500 MB file never sits in Dart memory); raw bytes on the web.
sealed class PdfSource {
  const PdfSource();
  String get name;

  PdfDocumentRef toRef(PdfPasswordProvider passwordProvider);
}

class PdfFileSource extends PdfSource {
  const PdfFileSource(this.path);
  final String path;

  @override
  String get name => path;

  @override
  PdfDocumentRef toRef(PdfPasswordProvider passwordProvider) =>
      PdfDocumentRefFile(path, passwordProvider: passwordProvider, firstAttemptByEmptyPassword: true);
}

class PdfBytesSource extends PdfSource {
  const PdfBytesSource(this.bytes, this.name);
  final Uint8List bytes;
  @override
  final String name;

  @override
  PdfDocumentRef toRef(PdfPasswordProvider passwordProvider) => PdfDocumentRefData(
        bytes,
        sourceName: name,
        passwordProvider: passwordProvider,
        firstAttemptByEmptyPassword: true,
      );
}

enum PdfSpreadMode {
  /// Two pages side by side when the window is wide and landscape.
  auto,
  single,
  double;

  static PdfSpreadMode parse(String? s) =>
      PdfSpreadMode.values.firstWhere((m) => m.name == s, orElse: () => PdfSpreadMode.auto);
}

/// How pages follow each other.
enum PdfFlow {
  /// One page (or spread) per screen; swipe or tap to turn, pinch to zoom.
  paged,

  /// Every page in one long column (the old layout).
  scroll;

  static PdfFlow parse(String? s) => PdfFlow.values.firstWhere((m) => m.name == s, orElse: () => PdfFlow.paged);
}

/// The seam between the PDF reader module and the platform that hosts it.
///
/// Two adapters: the Android library (SQLite progress, annotations, debug log)
/// and the web library (IndexedDB). The reader module owns everything else:
/// opening, password prompts, errors, spreads, theming, page turns.
abstract class PdfReaderHost {
  String get title;
  PdfSource get source;
  int get initialPage;

  String get themeId;
  set themeId(String id);

  PdfSpreadMode get spreadMode;
  set spreadMode(PdfSpreadMode mode);

  PdfFlow _flow = PdfFlow.paged;

  /// Page by page (default) or one continuous scroll. Hosts that persist
  /// settings override both.
  PdfFlow get flow => _flow;
  set flow(PdfFlow f) => _flow = f;

  /// Throttled by the reader; called at most every 2 s and on close.
  void savePosition(int page, int pageCount);

  List<int> bookmarkedPages();
  void toggleBookmark(int page);

  /// Checks that can run before PDFium sees the file (exists, size, header).
  /// Returns a user-facing problem, or null when the file looks fine.
  Future<String?> preflight() async => null;

  void log(String message, {Object? error, StackTrace? stackTrace});

  /// Extra app-bar actions (e.g. brightness, debug log on Android).
  List<Widget> extraActions(BuildContext context) => const [];

  /// Offered on the error panel when the layout view cannot open the file.
  /// Null hides the button.
  VoidCallback? reflowFallback(BuildContext context) => null;

  /// Offered on the error panel; copies diagnostics. Null hides it.
  VoidCallback? get copyDiagnostics => null;
}
