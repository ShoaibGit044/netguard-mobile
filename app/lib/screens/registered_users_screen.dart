import 'package:flutter/material.dart';

import '../models/app_user.dart';
import '../services/app_services.dart';

// Owner-only list of every registered user.
// The Firestore rules also refuse this read for anyone else.
class RegisteredUsersScreen extends StatelessWidget {
  const RegisteredUsersScreen({super.key});

  String formatDate(DateTime? date) {
    if (date == null) return '-';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)} ${two(date.hour)}:${two(date.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Registered users')),
      body: StreamBuilder<List<AppUser>>(
        stream: AppServices.users.watchAllUsers(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Could not load users. Only the Owner may open this screen.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          List<AppUser> users = snapshot.data!;
          if (users.isEmpty) return const Center(child: Text('No users yet'));

          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: users.length,
            separatorBuilder: (context, index) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              AppUser user = users[index];
              return Card(
                child: ListTile(
                  leading: CircleAvatar(
                    child: Text(user.displayName.isEmpty ? '?' : user.displayName[0].toUpperCase()),
                  ),
                  title: Text(user.displayName.isEmpty ? user.email : user.displayName),
                  subtitle: Text('${user.email}\nJoined ${formatDate(user.createdAt)}'),
                  isThreeLine: true,
                  trailing: user.isOwner
                      ? const Chip(label: Text('Owner'))
                      : const Text('user'),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
