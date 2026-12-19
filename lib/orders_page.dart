import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';

class OrdersPage extends StatelessWidget {
  const OrdersPage({super.key, required this.demoOrders});

  final List<Map<String, dynamic>> demoOrders;

  @override
  Widget build(BuildContext context) {
    final user = Firebase.apps.isNotEmpty
        ? FirebaseAuth.instance.currentUser
        : null;
    if (user == null) {
      return _buildList(context, demoOrders, isDemo: true);
    }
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
          return const ErrorStateCard(
            message: 'Could not load orders. Check your connection and try again.',
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final rows = snapshot.data!.docs
            .map((doc) => <String, dynamic>{...doc.data(), 'id': doc.id})
            .toList();
        return _buildList(context, rows);
      },
    );
  }

  Widget _buildList(
    BuildContext context,
    List<Map<String, dynamic>> orders, {
    bool isDemo = false,
  }) {
    if (orders.isEmpty) {
      return EmptyStateCard(
        icon: Icons.receipt_long_outlined,
        title: isDemo ? 'No sample orders yet' : 'No order previews yet',
        subtitle: isDemo
            ? 'Browse the catalogue and confirm a preview order. Sign in to save previews across devices.'
            : 'Your checkout previews will appear here once you confirm one from the shop.',
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        const SectionHeader(title: 'Order previews'),
        const SizedBox(height: 4),
        const Text(
          'No payment or delivery is created for preview orders.',
          style: TextStyle(color: AppColors.textMuted, fontSize: 13),
        ),
        const SizedBox(height: 14),
        for (final order in orders) _buildOrderCard(order),
      ],
    );
  }

  Widget _buildOrderCard(Map<String, dynamic> order) {
    final items = readList(order['items']).map(readMap).toList();
    final total = readInt(order['total']);
    final createdAt = readTimestamp(order['createdAt']);
    final dateText = formatShortDateTime(createdAt);
    final recipient = readString(order['recipient']);
    final address = readString(order['address']);
    final payment = readString(order['payment'], 'Preview');
    final itemCount = items.fold<int>(
      0,
      (total, item) => total + readInt(item['quantity'], 1),
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: ThemeData(
          brightness: Brightness.dark,
          colorScheme: const ColorScheme.dark(
            primary: AppColors.lime,
            surface: AppColors.card,
          ),
          dividerColor: Colors.transparent,
        ),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          leading: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppColors.limeMuted,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppColors.lime.withValues(alpha: 0.35),
              ),
            ),
            child: const Icon(
              Icons.receipt_long_outlined,
              color: AppColors.lime,
              size: 22,
            ),
          ),
          title: Text(
            'Preview · ₹$total',
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w800,
              fontSize: 16,
            ),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const StatusPill(
                  label: 'Preview',
                  color: AppColors.textMuted,
                ),
                Text(
                  dateText.isEmpty
                      ? '$itemCount ${itemCount == 1 ? 'item' : 'items'} · no payment'
                      : '$dateText · $itemCount ${itemCount == 1 ? 'item' : 'items'}',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          children: [
            const Divider(color: AppColors.border),
            const SizedBox(height: 6),
            for (final item in items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${readString(item['name'], 'Item')} × ${readInt(item['quantity'], 1)}',
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '₹${readInt(item['price']) * readInt(item['quantity'], 1)}',
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            const Divider(color: AppColors.border),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (recipient.isNotEmpty)
                    _detailLine('Recipient', recipient),
                  if (address.isNotEmpty) _detailLine('Address', address),
                  _detailLine('Payment', payment),
                  _detailLine('Status', 'Preview only · no charge created'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detailLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 78,
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.textSubtle,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: AppColors.textMuted,
                fontSize: 12,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
