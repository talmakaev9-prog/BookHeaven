import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// Draws a simple 2:3 cover (title + author on a colour from the title hash),
/// used for web stories and books without a cover.
Future<Uint8List> generateCover(String title, String author, {int width = 600, int height = 900}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()));
  final hue = (title.hashCode.abs() % 360).toDouble();
  final c1 = HSLColor.fromAHSL(1, hue, 0.45, 0.32).toColor();
  final c2 = HSLColor.fromAHSL(1, (hue + 40) % 360, 0.5, 0.18).toColor();
  final paint = Paint()
    ..shader = ui.Gradient.linear(Offset.zero, Offset(width.toDouble(), height.toDouble()), [c1, c2]);
  canvas.drawRect(Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()), paint);
  final line = Paint()
    ..color = const Color(0x55FFFFFF)
    ..strokeWidth = 3;
  canvas.drawLine(Offset(60, height * 0.62), Offset(width - 60.0, height * 0.62), line);

  void text(String s, double top, double size, FontWeight w, {int maxLines = 5}) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(color: const Color(0xFFFFFFFF), fontSize: size, fontWeight: w, height: 1.2),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: maxLines,
      ellipsis: '…',
    )..layout(maxWidth: width - 100.0);
    tp.paint(canvas, Offset((width - tp.width) / 2, top));
  }

  text(title, height * 0.2, title.length > 40 ? 44 : 56, FontWeight.w700);
  text(author, height * 0.66, 32, FontWeight.w400, maxLines: 2);

  final picture = recorder.endRecording();
  final img = await picture.toImage(width, height);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}
