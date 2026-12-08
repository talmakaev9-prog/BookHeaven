# BookHeaven upgrade notes (2026-12-07)

What changed, why, and what to check on the first build.

## Why PDFs failed to load

`ReaderScreen` checked the reader engine before the file format:

```dart
if (settings.readerEngine == 'native' && initialCfi == null) return NativeReaderScreen(...);
if (book.isPdf) return PdfReaderScreen(...);   // never reached: 'native' is the default
```

So every PDF went to the native text reader, which runs
`loadStructuredText()` on every page before drawing anything. A long PDF sat on
the spinner for minutes (or ran out of memory); a scanned PDF has no text layer
and failed with "No readable text found in this book."

The old layout reader had problems of its own once it was reached:

- `PdfViewer.file(...)` was rebuilt on every page change, together with a
  full-screen `ColorFiltered` for dark themes. That is a `saveLayer` per frame,
  and on some Impeller/GLES drivers it can draw nothing at all.
- No `errorBannerBuilder` and no `passwordProvider`: a locked or damaged PDF
  showed pdfrx's raw banner, then the 20-second "not loaded" box with no reason.
- Toggling the app bar resized the viewer, forcing a relayout of every page.

## What was done

**PDF (lib/reader/)**
- `reader_screen.dart`: PDFs always open in the page-layout reader. Reflowed
  text is still one tap away from the error panel ("Open as text").
- `pdf/pdf_reader_view.dart`: new platform-free reader module. One stable
  document ref, password dialog, preflight (missing file, 0 bytes, HTML saved as
  .pdf, no permission), classified errors with Retry / Open as text / Copy
  diagnostics, a 25 s "still opening" panel that lets you keep waiting.
- Page changes, bars and the scrubber run on `ValueNotifier`s; the viewer is
  rebuilt only when theme or layout changes. Bars overlay the page.
- Dark, Pitch Black and Sepia are painted per page with blend modes
  (invert, lift the floor to the theme background, cap whites at the text
  colour) instead of a whole-screen colour filter.
- `pdf/pdf_spread_layout.dart`: facing pages (cover alone on the right) when
  the window is >= 900 dp wide and landscape, or always/never from the new
  Layout control. Tap the outer quarters to turn pages; arrows, Page Up/Down,
  Space, Home, End work with a keyboard.
- `pdf/pdf_reader_host.dart`: the interface each platform implements.
  `pdf_reader_screen.dart` is now the Android adapter (SQLite progress,
  bookmarks, debug log).

**Performance**
- `core/cover_thumbs.dart`: 320 px PNG thumbnails of covers in
  `cache/covers/thumbs`, built one at a time in the background and keyed by
  path + modification time.
- `ui/widgets.dart` `BookCover`: decodes at the drawn size (DPR-aware, 120 px
  buckets), uses the thumbnail, hairline edge instead of a blurred shadow
  (blurs were re-rasterised for every tile while scrolling).
- `ui/library_screen.dart`: the SQL query runs only when the library or a
  filter changes; fixed-height grid tiles and list rows (`mainAxisExtent`,
  `SliverFixedExtentList`), `itemExtent` on the Continue row, larger
  `cacheExtent`.
- `main.dart`: image cache raised to 600 images / 160 MB.

**Tablet and OLED**
- `ui/theme.dart`: `WindowClass` (compact < 600, medium >= 600, expanded
  >= 900); Pitch Black (OLED) rebuilt on #000000 for every surface, bar,
  sheet, dialog and menu, warm off-white text (#E6E2DA), 1 px outlines, no
  tint or shadows; 48 dp touch targets; sheets capped at 640 dp wide.
- `ui/shell.dart`: bottom bar < 600 dp, rail with labels >= 600 dp, extended
  rail >= 900 dp.
- `reader/reader_themes.dart`: shared themes; "Black" is now "Pitch Black
  (OLED)" with #D6D2CA text. Android navigation bar goes black too.
- New launcher icon: legacy, round and adaptive (`mipmap-anydpi-v26`, black
  background layer).

**Web (lib/main_web.dart, lib/web_app/, web/) - work in progress**
- A separate entry point; the Android code (dart:io, SQLite, Kotlin bridge,
  TTS) is never imported. Books are picked or dropped onto the page, stored as
  bytes in IndexedDB, and never uploaded. PDF uses the same `PdfReaderView`
  through a web adapter (`PdfBytesSource`); EPUB, MOBI, AZW3, FB2 and CBZ open
  in foliate-js inside a same-origin iframe (`web/reader/epub.html`).
- Build: `.\tool\build_web.ps1` (served at `/app/`), `-Local` for a test at
  `/`.

**Site and deployment**
- The landing page and Docker/nginx deployment files are not part of this
  repository. The web build in `build\web` is plain static files and can be
  served by any static host (`tool/serve_web.ps1` runs a local test server).

## First build: what to watch

Parts of this were written without a Flutter toolchain at hand. Static checks passed (brackets, imports, no dart:io
in the web graph), but expect a few one-line fixes:

1. `flutter pub get` (adds `web: ^1.1.0`).
2. `flutter analyze`. The pdfrx members used beyond what the app already
   compiled with: `PdfDocumentRefFile`/`PdfDocumentRefData` with
   `passwordProvider`, `PdfViewerParams.layoutPages`, `pagePaintCallbacks`,
   `errorBannerBuilder`, `loadingBannerBuilder`, `PdfPageLayout`, and
   `PdfPage.render` + `createImage()` (web covers). If 3.2.0 renamed one, the
   analyzer will say which.
3. Android: open a large PDF, a scanned PDF and a password-protected PDF;
   rotate a tablet to landscape for the spread; switch to Pitch Black.
4. Web: `.\tool\build_web.ps1 -Local`, serve `build\web`, add a PDF and an
   EPUB, reload the page and check they are still there.

## Not done

- Google Play: `MANAGE_EXTERNAL_STORAGE` is restricted on Play. The library
  folder design needs a Storage Access Framework mode (or Play's All-files
  declaration) before a Play listing.
