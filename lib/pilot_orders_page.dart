import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import 'delivery_form.dart';
import 'product_image.dart';

class PilotOrdersPage extends StatefulWidget {
  const PilotOrdersPage({super.key, this.useSandbox = true});
  final bool useSandbox;
  @override
  State<PilotOrdersPage> createState() => _PilotOrdersPageState();
}

class _PilotOrdersPageState extends State<PilotOrdersPage> {
  late final Future<Map<String, Object>> sampleArt = rootBundle
      .loadString('assets/demo_catalog.json')
      .then(
        (source) => {
          for (final row in (jsonDecode(source) as List).cast<List>())
            row[0] as String: row[4] as Object,
        },
      );

  String? processing;
  String search = '';
  String orderStatus(Object? value) => switch (value) {
    'preview' => 'Order preview',
    'pending_merchant' => 'Waiting for merchant',
    'accepted' => 'Merchant accepted',
    'ready_for_pickup' => 'Packed for pickup',
    'rejected' => 'Rejected by merchant',
    'cancelled' => 'Cancelled',
    _ => 'Status unavailable',
  };
  Future<void> cancelOrder(String orderId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Cancel this test order?'),
        content: const Text(
          'The reserved item will return to available stock.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Keep order'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Cancel order'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => processing = orderId);
    try {
      await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('cancelPendingCodOrder')
          .call({'orderId': orderId});
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not cancel the order.')),
        );
      }
    } finally {
      if (mounted) setState(() => processing = null);
    }
  }

  Widget orderCard(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    final preview = data['status'] == 'preview';
    final totalPaise =
        data['totalPaise'] as num? ?? (data['total'] as num? ?? 0) * 100;
    final items = data['items'] is List
        ? (data['items'] as List)
              .whereType<Map>()
              .map(
                (item) => <String, dynamic>{
                  ...Map<String, dynamic>.from(item),
                  if (preview) 'pricePaise': (item['price'] as num? ?? 0) * 100,
                },
              )
              .toList()
        : <Map<String, dynamic>>[
            {
              'productId': data['productId'],
              'name': data['productName'],
              'quantity': data['quantity'],
              'pricePaise': data['unitPricePaise'],
            },
          ];
    final created = data['createdAt'] is Timestamp
        ? (data['createdAt'] as Timestamp).toDate().toLocal()
        : null;
    final date = created == null
        ? 'Recently placed'
        : '${created.day}/${created.month}/${created.year} · ${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}';
    final payment = preview
        ? (data['payment'] as String? ?? 'Sample order')
        : data['paymentMethod'] == 'razorpay_test'
        ? 'Razorpay test payment'
        : data['paymentMethod'] == 'demo_online'
        ? 'Simulated online payment'
        : 'Cash on delivery';
    final status = data['status'] as String? ?? '';
    final colour = status == 'cancelled' || status == 'rejected'
        ? const Color(0xffff9a82)
        : const Color(0xffd6ff3f);
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      color: const Color(0xff1d241f),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: colour.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    status == 'cancelled' || status == 'rejected'
                        ? Icons.close_rounded
                        : status == 'ready_for_pickup'
                        ? Icons.inventory_2_outlined
                        : Icons.schedule_rounded,
                    color: colour,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        orderStatus(status),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '₹${(totalPaise / 100).toStringAsFixed(2)}  ·  $date',
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(color: Color(0xff303a32)),
          SizedBox(
            height: 88,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final item = items[index], id = item['productId'];
                if (preview) {
                  return FutureBuilder<Map<String, Object>>(
                    future: sampleArt,
                    builder: (context, snapshot) {
                      final art = snapshot.data?[item['name']];
                      return ProductImage(
                        path: null,
                        size: 70,
                        sampleAsset: art is int
                            ? 'assets/products/$art.png'
                            : null,
                        sampleIcon: art is String ? art : null,
                      );
                    },
                  );
                }
                if (id is! String || id.isEmpty) {
                  return const ProductImage(path: null, size: 70);
                }
                return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance
                      .collection('products')
                      .doc(id)
                      .snapshots(),
                  builder: (context, snapshot) {
                    final product = snapshot.data?.data();
                    return ProductImage(
                      path: product?['imagePath'] as String?,
                      sampleAsset: product?['sampleAsset'] as String?,
                      sampleIcon: product?['sampleIcon'] as String?,
                      size: 70,
                    );
                  },
                );
              },
            ),
          ),
          ExpansionTile(
            title: const Text(
              'View order details',
              style: TextStyle(
                color: Color(0xffd6ff3f),
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
            subtitle: Text(
              preview ? '$payment · preview only' : '$payment · test only',
              style: const TextStyle(color: Colors.white60, fontSize: 12),
            ),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              ...items.map(
                (item) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    '${item['name'] ?? 'Product'} × ${item['quantity'] ?? 1}',
                  ),
                  trailing: item['pricePaise'] is num
                      ? Text(
                          '₹${(((item['pricePaise'] as num) * (item['quantity'] as num? ?? 1)) / 100).toStringAsFixed(2)}',
                        )
                      : null,
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Delivery fee: ₹${((data['deliveryFeePaise'] as num? ?? 0) / 100).toStringAsFixed(2)}\nRecipient: ${data['recipient']}\nAddress: ${data['address']}\nDemo order; no real delivery.',
                  style: const TextStyle(color: Colors.white70, height: 1.5),
                ),
              ),
            ],
          ),
          if (status == 'pending_merchant' &&
              data['paymentMethod'] != 'razorpay_test')
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: OutlinedButton(
                onPressed: processing == null
                    ? () => cancelOrder(doc.id)
                    : null,
                child: const Text('Cancel order'),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> checkout(String offerId) async {
    final details = await Navigator.push<DeliveryDetails>(
      context,
      MaterialPageRoute(builder: (_) => const DeliveryForm(pilotMode: true)),
    );
    if (!mounted || details == null) return;
    if (![
      'Cash on delivery',
      'Demo online payment',
    ].contains(details.payment)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Razorpay test payments are not configured yet.'),
        ),
      );
      return;
    }
    setState(() => processing = offerId);
    try {
      final functions = FirebaseFunctions.instanceFor(region: 'us-central1');
      final result = await functions
          .httpsCallable('requestSandboxDeliveryQuote')
          .call({
            'offerId': offerId,
            'recipient': details.name,
            'phone': details.phone,
            'address': details.address,
            'instructions': details.instructions,
            if (details.latitude != null) 'latitude': details.latitude,
            if (details.longitude != null) 'longitude': details.longitude,
          });
      if (!mounted) return;
      final quote = Map<String, dynamic>.from(result.data as Map);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Review sandbox order'),
          content: Text(
            'Test delivery fee: ₹${((quote['feePaise'] as num) / 100).toStringAsFixed(2)}\nTotal: ₹${((quote['totalPaise'] as num) / 100).toStringAsFixed(2)}\n\nDeliver to ${details.name}\n${details.address}\n\nTest only: no payment is collected and no delivery is dispatched.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Confirm test order'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await functions.httpsCallable('placeGroupCodOrder').call({
        'offerId': offerId,
        'quoteId': quote['quoteId'],
        'paymentMethod': details.payment == 'Demo online payment'
            ? 'demo_online'
            : 'cash_on_delivery',
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Test order placed. No real delivery or payment was created.',
            ),
          ),
        );
      }
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message ?? 'Could not complete the test checkout.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => processing = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const Center(child: Text('Sign in to view orders.'));
    }
    final db = FirebaseFirestore.instance;
    return ListView(
      children: [
        TextField(
          onChanged: (value) =>
              setState(() => search = value.trim().toLowerCase()),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: 'Search your orders',
            filled: true,
            fillColor: const Color(0xff202824),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: 22),
        if (widget.useSandbox) ...[
          const Text(
            'Group checkouts',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 5),
          const Text(
            'After the group succeeds, your reserved item appears here.',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 10),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: db
                .collection('users')
                .doc(user.uid)
                .collection('group_checkout_drafts')
                .snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Text('Could not load group checkouts.');
              }
              if (!snapshot.hasData) return const LinearProgressIndicator();
              if (snapshot.data!.docs.isEmpty) {
                return const Text(
                  'No group checkouts yet.',
                  style: TextStyle(color: Colors.white70),
                );
              }
              return Column(
                children: snapshot.data!.docs.map((doc) {
                  final data = doc.data(),
                      deadline = (data['checkoutDeadline'] as Timestamp)
                          .toDate()
                          .toLocal();
                  final status = data['status'] as String? ?? 'unavailable';
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            data['productName'] as String? ?? 'Group item',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '₹${((data['unitPricePaise'] as num) / 100).toStringAsFixed(2)} · $status\nCheckout by ${deadline.day}/${deadline.month} ${deadline.hour.toString().padLeft(2, '0')}:${deadline.minute.toString().padLeft(2, '0')}',
                            style: const TextStyle(color: Colors.white70),
                          ),
                          if (status == 'awaiting_checkout') ...[
                            const SizedBox(height: 8),
                            FilledButton(
                              onPressed:
                                  processing == null &&
                                      deadline.isAfter(DateTime.now())
                                  ? () => checkout(doc.id)
                                  : null,
                              child: Text(
                                processing == doc.id
                                    ? 'Preparing…'
                                    : 'Get test delivery quote',
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 24),
        ],
        const Text(
          'Orders',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 10),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: widget.useSandbox
              ? db
                    .collection('orders')
                    .where('customerId', isEqualTo: user.uid)
                    .limit(50)
                    .snapshots()
              : db
                    .collection('users')
                    .doc(user.uid)
                    .collection('order_previews')
                    .orderBy('createdAt', descending: true)
                    .limit(50)
                    .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) return const Text('Could not load orders.');
            if (!snapshot.hasData) return const LinearProgressIndicator();
            if (snapshot.data!.docs.isEmpty) {
              return const Text(
                'No orders yet.',
                style: TextStyle(color: Colors.white70),
              );
            }
            final docs = snapshot.data!.docs.where((doc) {
              final data = doc.data();
              final items = data['items'] is List
                  ? (data['items'] as List)
                        .whereType<Map>()
                        .map((item) => item['name'] ?? '')
                        .join(' ')
                  : '';
              return '${data['productName']} $items ${orderStatus(data['status'])}'
                  .toLowerCase()
                  .contains(search);
            }).toList();
            docs.sort((a, b) {
              final x = a.data()['createdAt'];
              final y = b.data()['createdAt'];
              return (y is Timestamp ? y.millisecondsSinceEpoch : 0).compareTo(
                x is Timestamp ? x.millisecondsSinceEpoch : 0,
              );
            });
            if (docs.isEmpty) {
              return const Text(
                'No matching orders.',
                style: TextStyle(color: Colors.white70),
              );
            }
            return Column(children: docs.map(orderCard).toList());
          },
        ),
      ],
    );
  }
}
