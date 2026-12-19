// FINANCIA · Notificaciones del celular (Fase 7A, D55).
// Lo carga el service worker de la PWA (workbox.importScripts en vite.config.ts).
// Muestra el resumen que manda el servidor —sin importes ni nombres— y, al
// tocarlo, abre la bandeja de avisos. No guarda ni lee datos financieros.

self.addEventListener('push', (event) => {
  let data = {}
  try {
    data = event.data ? event.data.json() : {}
  } catch {
    data = {}
  }
  const title = typeof data.title === 'string' ? data.title : 'FINANCIA'
  const body = typeof data.body === 'string' ? data.body : 'Tienes avisos nuevos.'
  const url = typeof data.url === 'string' && data.url.startsWith('/') ? data.url : '/avisos'
  event.waitUntil(
    self.registration.showNotification(title, {
      body,
      icon: '/pwa-192.png',
      badge: '/pwa-192.png',
      tag: 'financia-avisos',
      renotify: true,
      data: { url },
    }),
  )
})

self.addEventListener('notificationclick', (event) => {
  event.notification.close()
  const path = event.notification.data && event.notification.data.url
  const target = new URL(typeof path === 'string' && path.startsWith('/') ? path : '/avisos', self.location.origin).href
  event.waitUntil(
    (async () => {
      const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true })
      for (const client of windows) {
        if (new URL(client.url).origin === self.location.origin) {
          await client.focus()
          if ('navigate' in client) await client.navigate(target)
          return
        }
      }
      await self.clients.openWindow(target)
    })(),
  )
})
