import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

class GroupPage extends StatefulWidget {
  const GroupPage({super.key});
  @override
  State<GroupPage> createState() => _GroupPageState();
}

class _GroupPageState extends State<GroupPage> {
  bool creating = false;
  Future<void> createGroup() async {
    final name = TextEditingController();
    final goal = TextEditingController(text: '10');
    final form = GlobalKey<FormState>();
    final values = await showDialog<(String, int)>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Start a group'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Invite neighbours to coordinate a purchase. Creating a group does not place an order or lock a price.',
              ),
              const SizedBox(height: 15),
              TextFormField(
                controller: name,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: 'What are you buying?',
                ),
                validator: (value) => value == null || value.trim().length < 3
                    ? 'Enter at least 3 characters.'
                    : null,
              ),
              TextFormField(
                controller: goal,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Target shoppers (2–100)',
                ),
                validator: (value) {
                  final n = int.tryParse(value ?? '');
                  return n == null || n < 2 || n > 100
                      ? 'Enter a number from 2 to 100.'
                      : null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, (
                  name.text.trim(),
                  int.parse(goal.text),
                ));
              }
            },
            child: const Text('Create group'),
          ),
        ],
      ),
    );
    name.dispose();
    goal.dispose();
    if (values == null || !mounted) return;
    setState(() => creating = true);
    try {
      final user = FirebaseAuth.instance.currentUser!;
      final doc = FirebaseFirestore.instance.collection('groups').doc();
      final batch = FirebaseFirestore.instance.batch();
      batch.set(doc, {
        'name': values.$1,
        'target': values.$2,
        'ownerId': user.uid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      batch.set(doc.collection('members').doc(user.uid), {
        'joinedAt': FieldValue.serverTimestamp(),
      });
      await batch.commit();
    } on FirebaseException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not create the group.')),
        );
      }
    } finally {
      if (mounted) setState(() => creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const Center(
        child: Text('Sign in to create and join group buys.'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Join neighbours and build a group together.',
          style: TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: creating ? null : createGroup,
            icon: const Icon(Icons.add),
            label: Text(creating ? 'Creating…' : 'Start a group'),
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Groups coordinate interest; orders and discounts are not yet connected.',
          style: TextStyle(color: Colors.white60, fontSize: 12),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('groups')
                .orderBy('createdAt', descending: true)
                .limit(50)
                .snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(
                  child: Text(
                    'Could not load groups. Check your connection and try again.',
                  ),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final docs = snapshot.data!.docs;
              if (docs.isEmpty) {
                return const Center(
                  child: Text('No groups yet. Start the first one!'),
                );
              }
              return ListView.builder(
                itemCount: docs.length,
                itemBuilder: (context, index) {
                  final doc = docs[index];
                  final data = doc.data();
                  final target = (data['target'] as num?)?.toInt() ?? 10;
                  final members = doc.reference.collection('members');
                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                        stream: members.snapshots(),
                        builder: (context, state) {
                          if (state.hasError) {
                            return const Text('Could not load group members.');
                          }
                          if (!state.hasData) {
                            return const LinearProgressIndicator();
                          }
                          final count = state.data!.size;
                          final joined = state.data!.docs.any(
                            (m) => m.id == user.uid,
                          );
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                data['name'] as String? ?? 'Group buy',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '$count / $target shoppers · ${count >= target ? 'target reached' : 'open'}',
                                style: const TextStyle(color: Colors.white70),
                              ),
                              const SizedBox(height: 9),
                              LinearProgressIndicator(
                                value: (count / target).clamp(0.0, 1.0),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                count >= target
                                    ? 'Group target reached'
                                    : '${target - count} more shoppers needed',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton(
                                  onPressed: () async {
                                    try {
                                      if (joined) {
                                        await members.doc(user.uid).delete();
                                      } else {
                                        await members.doc(user.uid).set({
                                          'joinedAt':
                                              FieldValue.serverTimestamp(),
                                        });
                                      }
                                    } on FirebaseException catch (e) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  e.message ?? 'Could not update membership.',
                                                ),
                                              ),
                                            );
                                      }
                                    }
                                  },
                                  child: Text(
                                    joined ? 'Leave group' : 'Join group',
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
