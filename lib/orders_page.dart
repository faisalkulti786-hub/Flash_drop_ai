import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

class OrdersPage extends StatelessWidget {
  final List<Map<String, dynamic>> demoOrders;
  const OrdersPage({super.key, required this.demoOrders});
  @override
  Widget build(BuildContext context) {
    final user = Firebase.apps.isNotEmpty
        ? FirebaseAuth.instance.currentUser
        : null;
    if (user == null) return _orders(context, demoOrders, isDemo: true);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('order_previews')
          .orderBy('createdAt', descending: true)
          .limit(50)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(
            child: Text('Could not load orders. Check your connection.'),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return _orders(
          context,
          snapshot.data!.docs
              .map((doc) => {...doc.data(), 'id': doc.id})
              .toList(),
        );
      },
    );
  }

  Widget _orders(
    BuildContext context,
    List<Map<String, dynamic>> orders, {
    bool isDemo = false,
  }) {
    if (orders.isEmpty) {
      return Center(
        child: Text(
          isDemo
              ? 'No sample orders yet. Sign in to save them across devices.'
              : 'No order previews yet. Your checkout previews will appear here.',
          textAlign: TextAlign.center,
        ),
      );
    }
    return ListView(
      children: [
        const Text(
          'Order previews',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 5),
        const Text(
          'No payment or delivery is created for preview orders.',
          style: TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 16),
        ...orders.map((order) {
          final items = (order['items'] as List<dynamic>? ?? [])
              .whereType<Map>()
              .toList();
          final timestamp = order['createdAt'];
          final date = timestamp is Timestamp ? timestamp.toDate() : null;
          return Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: ExpansionTile(
              title: Text(
                'Preview · ₹${order['total'] ?? 0}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                date == null
                    ? 'Sample order · no payment'
                    : 'Sample order · ${date.day}/${date.month}/${date.year}',
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                ...items.map(
                  (item) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text('${item['name']} × ${item['quantity']}'),
                    trailing: Text(
                      '₹${(item['price'] as num? ?? 0) * (item['quantity'] as num? ?? 0)}',
                    ),
                  ),
                ),
                const Divider(),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Recipient: ${order['recipient'] ?? ''}\nAddress: ${order['address'] ?? ''}\nPayment preference: ${order['payment'] ?? ''}\nStatus: preview only',
                    style: const TextStyle(color: Colors.white70, height: 1.5),
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}
