import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      case TargetPlatform.macOS:
        return macos;
      case TargetPlatform.windows:
        return windows;
      case TargetPlatform.linux:
        throw UnsupportedError('Linux platform is not configured.');
      default:
        throw UnsupportedError('Unknown platform.');
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyCxLqrYsgRfYX5_jFduESvwvzELZGdFtbg',
    appId: '1:150717006819:android:99f01b978b8ca9b075d6d6',
    messagingSenderId: '150717006819',
    projectId: 'weapon-detection-system-ad934',
    storageBucket: 'weapon-detection-system-ad934.firebasestorage.app',
  );

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyAMz0LEg6HTt6XnnP2upHLXIAvthUObz3Y',
    appId: '1:150717006819:web:6450e2299087c88475d6d6',
    messagingSenderId: '150717006819',
    projectId: 'weapon-detection-system-ad934',
    authDomain: 'weapon-detection-system-ad934.firebaseapp.com',
    storageBucket: 'weapon-detection-system-ad934.firebasestorage.app',
  );

  static const FirebaseOptions macos = FirebaseOptions(
    apiKey: 'AIzaSyCSqXkI1wo26W1UPoYT7uH7qYnWvVXOzAI',
    appId: '1:422344433483:ios:8eda160e8d4dfd69a212ce',
    messagingSenderId: '422344433483',
    projectId: 'weapon-detection-system-f5f12',
    storageBucket: 'weapon-detection-system-f5f12.firebasestorage.app',
    iosBundleId: 'com.example.weaponDetectionApp',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyCSqXkI1wo26W1UPoYT7uH7qYnWvVXOzAI',
    appId: '1:422344433483:ios:8eda160e8d4dfd69a212ce',
    messagingSenderId: '422344433483',
    projectId: 'weapon-detection-system-f5f12',
    storageBucket: 'weapon-detection-system-f5f12.firebasestorage.app',
    iosBundleId: 'com.example.weaponDetectionApp',
  );

  static const FirebaseOptions windows = FirebaseOptions(
    apiKey: 'AIzaSyAMz0LEg6HTt6XnnP2upHLXIAvthUObz3Y',
    appId: '1:150717006819:web:98788bebf343d51e75d6d6',
    messagingSenderId: '150717006819',
    projectId: 'weapon-detection-system-ad934',
    authDomain: 'weapon-detection-system-ad934.firebaseapp.com',
    storageBucket: 'weapon-detection-system-ad934.firebasestorage.app',
  );

}