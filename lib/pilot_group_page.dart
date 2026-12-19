import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

/// Trusted offers are only enabled for the local pilot emulator at present.
class PilotGroupPage extends StatelessWidget {
  const PilotGroupPage({super.key});
  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const Center(child: Text('Sign in to browse group offers.'));
    }
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('group_offers')
          .orderBy('createdAt', descending: true)
          .limit(50)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(
            child: Text('Could not load group offers. Please try again.'),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.data!.docs.isEmpty) {
          return const Center(
            child: Text('No merchant group offers are available yet.'),
          );
        }
        return ListView(
          children: [
            const Text(
              'Prices include applicable taxes. Delivery is quoted before checkout.',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 8),
            const Text(
              'Each group needs different shoppers. When its target is reached, find your checkout in Orders; you have 24 hours to complete it.',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            ...snapshot.data!.docs.map(
              (doc) => _OfferCard(offer: doc, userId: user.uid),
            ),
          ],
        );
      },
    );
  }
}

class _OfferCard extends StatefulWidget {
  final QueryDocumentSnapshot<Map<String, dynamic>> offer;
  final String userId;
  const _OfferCard({required this.offer, required this.userId});
  @override
  State<_OfferCard> createState() => _OfferCardState();
}

class _OfferCardState extends State<_OfferCard> {
  bool busy = false;
  Future<void> action(bool joined) async {
    setState(() => busy = true);
    try {
      final functions = FirebaseFunctions.instanceFor(region: 'us-central1');
      await functions
          .httpsCallable(joined ? 'leaveGroupOffer' : 'joinGroupOffer')
          .call({'offerId': widget.offer.id});
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Unable to update the group.')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.offer.data();
    final target = (data['target'] as num).toInt(),
        count = (data['count'] as num).toInt();
    final status = data['status'] as String;
    final deadline = (data['deadline'] as Timestamp).toDate().toLocal();
    final groupPrice = (data['groupPricePaise'] as num) / 100,
        regularPrice = (data['regularPricePaise'] as num) / 100;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: widget.offer.reference
              .collection('members')
              .doc(widget.userId)
              .snapshots(),
          builder: (context, membership) {
            final joined = membership.data?.exists ?? false;
            final open = status == 'open' && deadline.isAfter(DateTime.now());
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  data['productName'] as String? ?? 'Group offer',
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  data['productUnit'] as String? ?? '',
                  style: const TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text(
                      '₹${groupPrice.toStringAsFixed(2)}',
                      style: const TextStyle(
                        color: Color(0xffd6ff3f),
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '₹${regularPrice.toStringAsFixed(2)}',
                      style: const TextStyle(
                        color: Colors.white54,
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text('$count / $target shoppers · $status'),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: (count / target).clamp(0, 1)),
                const SizedBox(height: 8),
                Text(
                  'Closes ${deadline.day}/${deadline.month}/${deadline.year} ${deadline.hour.toString().padLeft(2, '0')}:${deadline.minute.toString().padLeft(2, '0')}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 5),
                Text(
                  data['terms'] as String? ?? '',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 10),
                if (membership.hasError)
                  const Text(
                    'Could not check your membership. Please try again.',
                    style: TextStyle(color: Colors.orangeAccent),
                  ),
                if (joined && open)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      'You joined. Waiting for other shoppers.',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                if (joined && status == 'succeeded')
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Group succeeded! Open Orders to complete checkout.',
                      style: TextStyle(color: Color(0xffd6ff3f)),
                    ),
                  ),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: open && membership.hasData && !busy
                        ? () => action(joined)
                        : null,
                    child: Text(
                      busy
                          ? 'Updating…'
                          : joined && open
                          ? 'Leave group'
                          : open
                          ? 'Join group'
                          : status == 'succeeded' && joined
                          ? 'Group succeeded · checkout pending'
                          : 'Offer closed',
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
