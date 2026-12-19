import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

class SupportPage extends StatefulWidget {
  const SupportPage({super.key});
  @override
  State<SupportPage> createState() => _SupportPageState();
}

class _SupportPageState extends State<SupportPage> {
  final subject = TextEditingController(), message = TextEditingController();
  final form = GlobalKey<FormState>();
  bool busy = false;
  String? pendingId, pendingSubject, pendingMessage;
  @override
  void dispose() {
    subject.dispose();
    message.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (!form.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      final currentSubject = subject.text.trim(),
          currentMessage = message.text.trim();
      if (pendingId == null ||
          pendingSubject != currentSubject ||
          pendingMessage != currentMessage) {
        pendingId = FirebaseFirestore.instance
            .collection('support_tickets')
            .doc()
            .id;
        pendingSubject = currentSubject;
        pendingMessage = currentMessage;
      }
      await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('submitSupportTicket')
          .call({
            'requestId': pendingId,
            'subject': currentSubject,
            'message': currentMessage,
          });
      if (!mounted) return;
      subject.clear();
      message.clear();
      pendingId = null;
      pendingSubject = null;
      pendingMessage = null;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Sandbox support request saved. No live support team was contacted.',
          ),
        ),
      );
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message ?? 'Could not submit your request.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Support · sandbox')),
    body: SafeArea(
      child: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'How can we help?',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 8),
            const Text(
              'Test requests only. A real support team is not connected.',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 15),
            TextFormField(
              controller: subject,
              maxLength: 100,
              decoration: const InputDecoration(
                labelText: 'Subject',
                border: OutlineInputBorder(),
              ),
              validator: (v) => (v ?? '').trim().length < 3
                  ? 'Enter at least 3 characters.'
                  : null,
            ),
            TextFormField(
              controller: message,
              maxLength: 1000,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Message',
                border: OutlineInputBorder(),
              ),
              validator: (v) => (v ?? '').trim().length < 5
                  ? 'Enter at least 5 characters.'
                  : null,
            ),
            FilledButton(
              onPressed: busy ? null : submit,
              child: Text(busy ? 'Sending…' : 'Submit test request'),
            ),
            const SizedBox(height: 24),
            const Text(
              'Your requests',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('support_tickets')
                  .where(
                    'userId',
                    isEqualTo: FirebaseAuth.instance.currentUser!.uid,
                  )
                  .limit(50)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Text('Could not load requests.');
                }
                if (!snapshot.hasData) return const LinearProgressIndicator();
                if (snapshot.data!.docs.isEmpty) {
                  return const Text('No requests yet.');
                }
                return Column(
                  children: snapshot.data!.docs
                      .map(
                        (doc) => Card(
                          child: ListTile(
                            title: Text(doc.data()['subject'] as String),
                            subtitle: Text('Status: ${doc.data()['status']}'),
                          ),
                        ),
                      )
                      .toList(),
                );
              },
            ),
          ],
        ),
      ),
    ),
  );
}
