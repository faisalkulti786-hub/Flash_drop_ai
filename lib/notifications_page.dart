import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

class NotificationsPage extends StatelessWidget {
  const NotificationsPage({super.key});
  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    return Scaffold(
      appBar: AppBar(title: const Text('Updates · sandbox')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .collection('notifications')
            .orderBy('createdAt', descending: true)
            .limit(50)
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('Could not load updates.'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.data!.docs.isEmpty) {
            return const Center(child: Text('No updates yet.'));
          }
          return ListView.builder(
            itemCount: snapshot.data!.docs.length,
            itemBuilder: (context, index) {
              final doc = snapshot.data!.docs[index], data = doc.data();
              return ListTile(
                leading: Icon(
                  data['read'] == true
                      ? Icons.notifications_none
                      : Icons.notifications_active,
                  color: data['read'] == true
                      ? Colors.white54
                      : const Color(0xffd6ff3f),
                ),
                title: Text(data['title'] as String? ?? 'Update'),
                subtitle: Text(data['body'] as String? ?? ''),
                onTap: data['read'] == true
                    ? null
                    : () async {
                        try {
                          await FirebaseFunctions.instanceFor(
                                region: 'us-central1',
                              )
                              .httpsCallable('markNotificationRead')
                              .call({'notificationId': doc.id});
                        } on FirebaseFunctionsException catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  e.message ?? 'Could not mark update as read.',
                                ),
                              ),
                            );
                          }
                        }
                      },
              );
            },
          );
        },
      ),
    );
  }
}
