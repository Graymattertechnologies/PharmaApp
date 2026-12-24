{{flutter_js}}
{{flutter_build_config}}

// Keep the app's files on this device so it also opens without a connection.
if ('serviceWorker' in navigator) {
  navigator.serviceWorker.register('offline_sw.js').catch(() => {});
}

_flutter.loader.load({
  config: {
    // Load the drawing engine from this app's own files, not Google's
    // servers, so it is available offline.
    canvasKitBaseUrl: 'canvaskit/',
  },
});
