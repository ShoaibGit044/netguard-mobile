import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/app_user.dart';

// Reads and writes the Firestore "users" collection.
// The security rules (firebase/firestore.rules) decide who may read what.
class UserRepository {
  CollectionReference<Map<String, dynamic>> get _users =>
      FirebaseFirestore.instance.collection('users');

  // Returns the user's profile. If it does not exist yet (first login after
  // registration) it is created now, always with role "user".
  Future<AppUser> getOrCreateProfile(User user, {String? name}) async {
    DocumentReference<Map<String, dynamic>> ref = _users.doc(user.uid);
    DocumentSnapshot<Map<String, dynamic>> doc = await ref.get();

    if (!doc.exists) {
      String email = user.email ?? '';
      String displayName = name ?? user.displayName ?? '';
      if (displayName.isEmpty) displayName = email.split('@').first;
      try {
        await ref.set({
          'uid': user.uid,
          'email': email,
          'displayName': displayName,
          'createdAt': FieldValue.serverTimestamp(),
          'role': 'user', // the rules refuse any other value
        });
      } on FirebaseException {
        // Another call may have created it a moment ago. Read it below.
      }
      doc = await ref.get();
    }
    return _fromDoc(doc);
  }

  // Live list of every registered user. Only the Owner is allowed to do this.
  Stream<List<AppUser>> watchAllUsers() {
    return _users.orderBy('createdAt').snapshots().map(
          (snapshot) => [for (var doc in snapshot.docs) _fromDoc(doc)],
        );
  }

  AppUser _fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    Map<String, dynamic> data = doc.data() ?? {};
    Object? created = data['createdAt'];
    DateTime? createdAt = created is Timestamp ? created.toDate() : null;
    return AppUser.fromMap(data, createdAt);
  }
}
