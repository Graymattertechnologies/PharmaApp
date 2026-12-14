import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Shows [html] in a new tab through a blob URL, so a signed-in invoice can be
/// printed or saved as PDF from the browser's own print dialog.
Future<bool> openHtmlInNewTab(String html) async {
  final blob = web.Blob(
    [html.toJS].toJS,
    web.BlobPropertyBag(type: 'text/html;charset=utf-8'),
  );
  final url = web.URL.createObjectURL(blob);
  final opened = web.window.open(url, '_blank');
  return opened != null;
}
