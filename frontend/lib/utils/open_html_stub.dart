/// Native builds have no browser tab to open; callers fall back to a PDF.
Future<bool> openHtmlInNewTab(String html) async => false;
