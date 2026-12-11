// Installe le service worker, puis lui donne la liste des fichiers chargés au premier
// démarrage : ils l'ont été avant qu'il soit actif, il doit donc les mettre en cache après coup.
if ('serviceWorker' in navigator) {
  const firstFrame = new Promise((resolve) => {
    window.addEventListener('flutter-first-frame', resolve, {once: true});
  });

  navigator.serviceWorker.register('service_worker.js', {updateViaCache: 'none'}).catch((e) => {
    console.warn('Mode hors ligne indisponible :', e);
  });

  Promise.all([firstFrame, navigator.serviceWorker.ready]).then(([, registration]) => {
    // Petit délai : laisse finir le chargement des polices.
    setTimeout(() => {
      const urls = performance.getEntriesByType('resource').map((r) => r.name);
      registration.active.postMessage({type: 'cache', urls});
    }, 3000);
  });
}
