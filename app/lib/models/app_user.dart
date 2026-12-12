import '../utils/json_read.dart';

// A user profile stored in the Firestore "users" collection.
class AppUser {
  final String uid;
  final String email;
  final String displayName;
  final DateTime? createdAt;
  final String role; // "owner" or "user"

  const AppUser({
    required this.uid,
    required this.email,
    required this.displayName,
    required this.createdAt,
    required this.role,
  });

  bool get isOwner => role == 'owner';

  // createdAt may be missing for a moment right after registration
  // (the server fills the time in), so it is allowed to be null.
  factory AppUser.fromMap(Map<String, dynamic> data, DateTime? createdAt) {
    return AppUser(
      uid: readString(data['uid']),
      email: readString(data['email']),
      displayName: readString(data['displayName']),
      createdAt: createdAt,
      role: readString(data['role'], 'user'),
    );
  }
}
