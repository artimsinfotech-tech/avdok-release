// Import and configure the Firebase SDK
// These scripts are essentially the entry point for the service worker.
importScripts("https://www.gstatic.com/firebasejs/9.10.0/firebase-app-compat.js");
importScripts("https://www.gstatic.com/firebasejs/9.10.0/firebase-messaging-compat.js");

firebase.initializeApp({
  apiKey: "__QODART_SECRET_f0dbf6155d64d5f3__",
  authDomain: "advok-kyitna.firebaseapp.com",
  projectId: "advok-kyitna",
  storageBucket: "advok-kyitna.firebasestorage.app",
  messagingSenderId: "475575659705",
  appId: "1:475575659705:web:4897bcae796218ac4a3f68"
});

const messaging = firebase.messaging();

// Handle background messages
messaging.onBackgroundMessage((payload) => {
  console.log('[firebase-messaging-sw.js] Received background message ', payload);
  const notificationTitle = payload.notification.title;
  const notificationOptions = {
    body: payload.notification.body,
    icon: '/icons/Icon-192.png'
  };

  self.registration.showNotification(notificationTitle, notificationOptions);
});

// Handle notification click: just open/focus the app (no deep-link routing).
self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  event.waitUntil(
    clients
      .matchAll({ type: 'window', includeUncontrolled: true })
      .then((clientList) => {
        for (const client of clientList) {
          if ('focus' in client) {
            return client.focus();
          }
        }
        if (clients.openWindow) {
          return clients.openWindow('/');
        }
      })
  );
});
