{{flutter_js}}
{{flutter_build_config}}

// No `serviceWorkerSettings`: Flutter's own service worker is deprecated (the generated file only unregisters itself)
// and would replace sw.js, which owns the scope "/". sw.js is registered by sw-register.js.
_flutter.loader.load();
