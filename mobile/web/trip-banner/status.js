// Local notifications only. The open tab supplies the traveller-visible state.
(() => {
  if (!('Notification' in window) || !('serviceWorker' in navigator)) return;
  const tag = 'safecircle-trip';
  let registration;
  let status = '';
  let enabled = false;
  let generation = 0;
  let queue = Promise.resolve();

  function refresh() {
    if (!registration) return;
    queue = queue.then(async () => {
      if (!enabled || !status || !document.hidden) {
        for (const notice of await registration.getNotifications({ tag })) notice.close();
        return;
      }
      await registration.showNotification('SafeCircle', {
        body: status, tag, silent: true, icon: new URL('icons/Icon-192.png', document.baseURI).href,
      });
    }).catch(error => console.warn('Trip banner unavailable', error.name));
  }

  window.setTripStatus = text => {
    if (!text) {
      enabled = false;
      generation++;
    }
    if (status === text) return;
    status = text;
    refresh();
  };
  window.tripBannerEnabled = () => enabled;
  window.toggleTripBanner = async () => {
    const current = ++generation;
    if (enabled) {
      enabled = false;
      refresh();
      return true;
    }
    if (await Notification.requestPermission() !== 'granted') return false;
    const worker = await navigator.serviceWorker.register('trip-banner/worker.js');
    if (generation !== current || !status) return false;
    registration = worker;
    enabled = true;
    refresh();
    return true;
  };
  document.addEventListener('visibilitychange', refresh);
  window.addEventListener('pagehide', () => window.setTripStatus(''));
})();
