import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

typedef PickedFile = (String name, Uint8List bytes);

const _accept = '.pdf,.epub,.mobi,.azw3,.azw,.fb2,.fbz,.cbz,application/pdf,application/epub+zip';

Future<List<PickedFile>> _read(List<web.File> files) async => [
      for (final f in files) (f.name, (await f.arrayBuffer().toDart).toDart.asUint8List()),
    ];

List<web.File> _list(web.FileList? fl) => [
      if (fl != null)
        for (var i = 0; i < fl.length; i++)
          if (fl.item(i) case final f?) f,
    ];

/// Opens the browser's file chooser. Resolves with [] when cancelled.
Future<List<PickedFile>> pickBookFiles() async {
  final input = web.document.createElement('input') as web.HTMLInputElement
    ..type = 'file'
    ..multiple = true
    ..accept = _accept;
  final done = Completer<List<web.File>>();
  input.addEventListener('change', ((web.Event _) {
    if (!done.isCompleted) done.complete(_list(input.files));
  }).toJS);
  input.addEventListener('cancel', ((web.Event _) {
    if (!done.isCompleted) done.complete(const []);
  }).toJS);
  input.click();
  return _read(await done.future);
}

/// Files dropped anywhere on the page.
Stream<List<PickedFile>> droppedFiles() {
  late final StreamController<List<PickedFile>> ctl;
  final over = ((web.DragEvent e) => e.preventDefault()).toJS;
  final drop = ((web.DragEvent e) {
    e.preventDefault();
    final files = _list(e.dataTransfer?.files);
    if (files.isNotEmpty) _read(files).then(ctl.add);
  }).toJS;
  ctl = StreamController<List<PickedFile>>.broadcast(
    onListen: () {
      web.window.addEventListener('dragover', over);
      web.window.addEventListener('drop', drop);
    },
    onCancel: () {
      web.window.removeEventListener('dragover', over);
      web.window.removeEventListener('drop', drop);
    },
  );
  return ctl.stream;
}

/// A blob: URL for bytes, so a same-origin iframe can fetch them.
String objectUrl(Uint8List bytes) =>
    web.URL.createObjectURL(web.Blob(<JSAny>[bytes.toJS].toJS, web.BlobPropertyBag(type: 'application/octet-stream')));

void revokeObjectUrl(String url) => web.URL.revokeObjectURL(url);
