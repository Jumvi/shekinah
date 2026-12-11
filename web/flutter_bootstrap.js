{{flutter_js}}
{{flutter_build_config}}

// Pas de service worker Flutter (obsolète, il se désinscrit tout seul) : voir pwa.js.
// CanvasKit est servi par notre site, pour que l'application s'ouvre hors ligne.
_flutter.loader.load({config: {canvasKitBaseUrl: 'canvaskit/'}});
