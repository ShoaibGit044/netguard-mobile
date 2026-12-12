import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/session.dart';

// Firestore CRUD for saved sessions: users/{uid}/sessions/{id} (Lecture 17).
// The rules (firebase/firestore.rules) only let a user touch their own sessions.
class SessionRepository {
  CollectionReference<Map<String, dynamic>> _sessions(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid).collection('sessions');

  // Create
  Future<String> add(String uid, Session session) async {
    Map<String, dynamic> data = session.toMap();
    data['startedAt'] = Timestamp.fromDate(session.startedAt);
    data['endedAt'] = Timestamp.fromDate(session.endedAt);
    data['createdAt'] = FieldValue.serverTimestamp();
    data['updatedAt'] = FieldValue.serverTimestamp();
    DocumentReference<Map<String, dynamic>> ref = await _sessions(uid).add(data);
    return ref.id;
  }

  // Read: live list, newest first (StreamBuilder on the Sessions page)
  Stream<List<Session>> watchAll(String uid) {
    return _sessions(uid)
        .orderBy('startedAt', descending: true)
        .snapshots()
        .map((snapshot) => [for (var doc in snapshot.docs) _fromDoc(doc)]);
  }

  // Read: one session, live (the details page)
  Stream<Session?> watchOne(String uid, String id) {
    return _sessions(uid).doc(id).snapshots().map((doc) => doc.exists ? _fromDoc(doc) : null);
  }

  // Update: only the name and the note can change after saving
  Future<void> update(String uid, String id, {required String name, required String note}) {
    return _sessions(uid).doc(id).update({
      'name': name.trim(),
      'note': note.trim(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  // Delete
  Future<void> delete(String uid, String id) => _sessions(uid).doc(id).delete();

  Session _fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    Map<String, dynamic> data = doc.data() ?? {};
    DateTime date(Object? value) => value is Timestamp ? value.toDate() : DateTime.fromMillisecondsSinceEpoch(0);
    return Session.fromMap(doc.id, data, startedAt: date(data['startedAt']), endedAt: date(data['endedAt']));
  }
}
