import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

class AdminStudio extends StatelessWidget {
  const AdminStudio({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Admin review · sandbox')),
    body: Padding(
      padding: const EdgeInsets.all(20),
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('merchant_accounts')
            .where('status', isEqualTo: 'pending')
            .limit(50)
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('Could not load applications.'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView(
            children: [
              const Text(
                'Pending merchant applications',
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              if (snapshot.data!.docs.isEmpty)
                const Text('No pending merchant applications.'),
              ...snapshot.data!.docs.map(
                (doc) => _ApplicationCard(application: doc),
              ),
              const SizedBox(height: 24),
              const Text(
                'Account deletion requests',
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Manual review only; no data is automatically deleted.',
                style: TextStyle(color: Colors.white70),
              ),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance
                    .collection('deletion_requests')
                    .where('status', isEqualTo: 'pending')
                    .limit(50)
                    .snapshots(),
                builder: (context, requests) {
                  if (requests.hasError) {
                    return const Text('Could not load requests.');
                  }
                  if (!requests.hasData) return const LinearProgressIndicator();
                  if (requests.data!.docs.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: Text('No pending requests.'),
                    );
                  }
                  return Column(
                    children: requests.data!.docs
                        .map(
                          (doc) => Card(
                            child: ListTile(
                              title: const Text('Deletion requested'),
                              subtitle: Text('Account ID: ${doc.id}'),
                            ),
                          ),
                        )
                        .toList(),
                  );
                },
              ),
              const SizedBox(height: 24),
              const Text(
                'Support requests',
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
              ),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance
                    .collection('support_tickets')
                    .where('status', isEqualTo: 'open')
                    .limit(50)
                    .snapshots(),
                builder: (context, tickets) {
                  if (tickets.hasError) {
                    return const Text('Could not load support requests.');
                  }
                  if (!tickets.hasData) return const LinearProgressIndicator();
                  if (tickets.data!.docs.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: Text('No open requests.'),
                    );
                  }
                  return Column(
                    children: tickets.data!.docs
                        .map((doc) => _SupportCard(ticket: doc))
                        .toList(),
                  );
                },
              ),
            ],
          );
        },
      ),
    ),
  );
}

class _SupportCard extends StatefulWidget {
  const _SupportCard({required this.ticket});
  final QueryDocumentSnapshot<Map<String, dynamic>> ticket;
  @override
  State<_SupportCard> createState() => _SupportCardState();
}

class _SupportCardState extends State<_SupportCard> {
  bool busy = false;
  Future<void> close() async {
    setState(() => busy = true);
    try {
      await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('closeSupportTicket')
          .call({'ticketId': widget.ticket.id});
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not close the request.')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      title: Text(
        widget.ticket.data()['subject'] as String? ?? 'Support request',
      ),
      subtitle: Text(widget.ticket.data()['message'] as String? ?? ''),
      trailing: TextButton(
        onPressed: busy ? null : close,
        child: const Text('Mark closed'),
      ),
    ),
  );
}

class _ApplicationCard extends StatefulWidget {
  const _ApplicationCard({required this.application});
  final QueryDocumentSnapshot<Map<String, dynamic>> application;
  @override
  State<_ApplicationCard> createState() => _ApplicationCardState();
}

class _ApplicationCardState extends State<_ApplicationCard> {
  bool busy = false;
  Future<void> decide(String decision) async {
    setState(() => busy = true);
    try {
      await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('reviewMerchantApplication')
          .call({'merchantId': widget.application.id, 'decision': decision});
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message ?? 'Could not update the application.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.application.data()['storeName'] as String? ??
                'Unnamed store',
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          const Text(
            'Sandbox review only. Identity and business verification are not configured.',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: busy ? null : () => decide('approved'),
                child: const Text('Approve'),
              ),
              OutlinedButton(
                onPressed: busy ? null : () => decide('rejected'),
                child: const Text('Reject'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
