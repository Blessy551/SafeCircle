// A separate scope keeps the app's fetch and caching behaviour untouched.
self.addEventListener('notificationclick', event => {
  event.notification.close();
  event.waitUntil((async () => {
    const home = new URL('../', self.registration.scope);
    const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    const app = windows.find(client => new URL(client.url).pathname === home.pathname);
    if (app) return app.focus();
    return self.clients.openWindow(home.href);
  })());
});
