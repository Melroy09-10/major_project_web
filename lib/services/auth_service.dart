import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/app_user.dart';

class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  Future<AppUser> signIn(String email, String password) async {
    final credential = await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password.trim(),
    );

    final uid = credential.user!.uid;
    final doc = await _firestore.collection('users').doc(uid).get();

    if (!doc.exists) {
      await _auth.signOut();
      throw Exception('User record not found. Contact administrator.');
    }

    final role = doc.data()!['role'] as String?;
    if (role == null || (role != 'admin' && role != 'security_guard')) {
      await _auth.signOut();
      throw Exception('Invalid role assigned. Contact administrator.');
    }

    return AppUser(uid: uid, email: email, role: role);
  }

  Future<void> signOut() async {
    await _auth.signOut();
  }
}
