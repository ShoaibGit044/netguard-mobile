import 'package:firebase_auth/firebase_auth.dart';

// Login, registration and the Firebase ID token used to open the WebSocket.
class AuthService {
  FirebaseAuth get _auth => FirebaseAuth.instance;

  Stream<User?> get authChanges => _auth.authStateChanges();

  User? get currentUser => _auth.currentUser;

  Future<void> login(String email, String password) async {
    await _auth.signInWithEmailAndPassword(email: email.trim(), password: password);
  }

  Future<User> register(String name, String email, String password) async {
    UserCredential credential = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    User user = credential.user!;
    await user.updateDisplayName(name.trim());
    return user;
  }

  Future<void> logout() async {
    await _auth.signOut();
  }

  // Firebase ID tokens expire after about an hour. getIdToken() hands back a
  // fresh one when needed; forceRefresh asks for a new one right now.
  Future<String?> getIdToken({bool forceRefresh = false}) async {
    User? user = _auth.currentUser;
    if (user == null) return null;
    return user.getIdToken(forceRefresh);
  }

  // Turns Firebase error codes into short messages a user can read.
  static String friendlyError(Object error) {
    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'invalid-email':
          return 'That email address is not valid.';
        case 'user-not-found':
        case 'wrong-password':
        case 'invalid-credential':
          return 'Wrong email or password.';
        case 'email-already-in-use':
          return 'An account with this email already exists.';
        case 'weak-password':
          return 'Password is too weak (use at least 6 characters).';
        case 'network-request-failed':
          return 'No internet connection.';
        case 'too-many-requests':
          return 'Too many attempts. Try again later.';
      }
      return error.message ?? 'Login failed (${error.code}).';
    }
    return 'Something went wrong: $error';
  }
}
