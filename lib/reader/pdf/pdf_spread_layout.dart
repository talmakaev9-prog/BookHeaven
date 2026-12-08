import 'package:pdfrx/pdfrx.dart';

/// Page arrangement for the PDF reader.
///
/// Spread: the cover alone, then facing pairs (2|3, 4|5, ...), like an open
/// book. Single: pages stacked in a column. Both strategies implement value
/// equality, so PdfViewerParams does not relayout when only the theme changes.
PdfPageLayoutStrategy pdfLayoutFor({required bool spread}) => spread
    ? const FacingPagesLayout(margin: 16, coverPage: true)
    : const SequentialPagesLayout(margin: 8);
