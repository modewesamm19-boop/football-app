const CACHE_NAME = "wain-nel3ab-v37";

const FILES_TO_CACHE = [
  "/football-app/",
  "/football-app/index.html",
  "/football-app/manifest.json",
  "/football-app/mal3ab-icon-192.png",
  "/football-app/mal3ab-icon-512.png",
  "/football-app/ad-booking-nearby-blue.jpg",
  "/football-app/ad-booking-easy-blue.jpg",
  "/football-app/ad-booking-tonight-blue.jpg",
  "/football-app/pitch-1.jpg",
  "/football-app/pitch-2.jpg",
  "/football-app/pitch-3.jpg"
];

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME).then((cache) => {
      return cache.addAll(FILES_TO_CACHE);
    })
  );

  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(
        keys
          .filter((key) => key !== CACHE_NAME)
          .map((key) => caches.delete(key))
      )
    )
  );

  self.clients.claim();
});

self.addEventListener("fetch", (event) => {
  if (event.request.method !== "GET") return;

  event.respondWith(
    fetch(event.request).catch(() => caches.match(event.request))
  );
});self.addEventListener("push", (event) => {
  let data = {};

  try {
    data = event.data ? event.data.json() : {};
  } catch {
    data = { body: event.data ? event.data.text() : "" };
  }

  event.waitUntil(
    self.registration.showNotification(data.title || "وين نلعب؟", {
      body: data.body || "عندك إشعار جديد",
      icon: "/football-app/mal3ab-icon-192.png",
      badge: "/football-app/mal3ab-icon-192.png",
      data: { url: data.url || "/football-app/" }
    })
  );
});




self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  event.waitUntil(clients.openWindow(event.notification.data?.url || "/football-app/"));
});
