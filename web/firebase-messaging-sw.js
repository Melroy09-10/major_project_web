importScripts("https://www.gstatic.com/firebasejs/10.7.0/firebase-app-compat.js");
importScripts("https://www.gstatic.com/firebasejs/10.7.0/firebase-messaging-compat.js");

firebase.initializeApp({
  apiKey:            "AIzaSyAMz0LEg6HTt6XnnP2upHLXIAvthUObz3Y",
  authDomain:        "weapon-detection-system-ad934.firebaseapp.com",
  projectId:         "weapon-detection-system-ad934",
  storageBucket:     "weapon-detection-system-ad934.firebasestorage.app",
  messagingSenderId: "150717006819",
  appId:             "1:150717006819:web:6450e2299087c88475d6d6",
});

const messaging = firebase.messaging();

// Show notification when app is in the background
messaging.onBackgroundMessage((payload) => {
  const { title, body } = payload.notification ?? {};
  if (title) {
    self.registration.showNotification(title, {
      body:  body ?? "",
      icon:  "/icons/Icon-192.png",
      badge: "/icons/Icon-192.png",
    });
  }
});
