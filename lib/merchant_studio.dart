import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';

import 'product_image.dart';

int? _paise(String input) {
  if (!RegExp(r'^\d{1,5}(\.\d{1,2})?$').hasMatch(input.trim())) return null;
  final parts = input.trim().split('.');
  return int.parse(parts[0]) * 100 +
      int.parse(parts.length == 2 ? parts[1].padRight(2, '0') : '0');
}

class MerchantStudio extends StatelessWidget {
  const MerchantStudio({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Merchant studio · sandbox')),
    body: _MerchantProducts(),
  );
}

class _MerchantProducts extends StatelessWidget {
  final functions = FirebaseFunctions.instanceFor(region: 'us-central1');
  final user = FirebaseAuth.instance.currentUser!;
  _MerchantProducts();
  Future<void> uploadImage(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> product,
  ) async {
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null || !context.mounted) return;
      final type = file.mimeType ?? '';
      final extension = {
        'image/jpeg': 'jpg',
        'image/png': 'png',
        'image/webp': 'webp',
      }[type];
      final length = await file.length();
      if (extension == null || length < 1 || length > 5 * 1024 * 1024) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Choose a JPEG, PNG or WebP image under 5 MB.'),
            ),
          );
        }
        return;
      }
      final id = FirebaseFirestore.instance.collection('_ids').doc().id;
      final path = 'merchant_images/${user.uid}/$id.$extension';
      await FirebaseStorage.instance
          .ref(path)
          .putData(
            await file.readAsBytes(),
            SettableMetadata(contentType: type),
          );
      await functions.httpsCallable('setSandboxProductImage').call({
        'productId': product.id,
        'imagePath': path,
      });
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Product image saved.')));
      }
    } on FirebaseException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not upload the image.')),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not choose or upload that image.'),
          ),
        );
      }
    }
  }

  Future<void> productDialog(
    BuildContext context, [
    QueryDocumentSnapshot<Map<String, dynamic>>? product,
  ]) async {
    final data = product?.data();
    final name = TextEditingController(text: data?['name'] as String? ?? ''),
        unit = TextEditingController(text: data?['unit'] as String? ?? ''),
        category = TextEditingController(
          text: data?['category'] as String? ?? '',
        ),
        description = TextEditingController(
          text: data?['description'] as String? ?? '',
        ),
        price = TextEditingController(
          text: data == null
              ? ''
              : ((data['pricePaise'] as num) / 100).toStringAsFixed(2),
        ),
        stock = TextEditingController(
          text: data == null ? '' : '${data['availableStock']}',
        );
    final form = GlobalKey<FormState>();
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(product == null ? 'Add product' : 'Edit product'),
        content: Form(
          key: form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: name,
                  maxLength: 100,
                  decoration: const InputDecoration(labelText: 'Name'),
                  validator: (v) =>
                      (v ?? '').trim().length < 2 ? 'Enter a name.' : null,
                ),
                TextFormField(
                  controller: category,
                  maxLength: 60,
                  decoration: const InputDecoration(labelText: 'Category'),
                  validator: (v) =>
                      (v ?? '').trim().length < 2 ? 'Enter a category.' : null,
                ),
                TextFormField(
                  controller: unit,
                  maxLength: 50,
                  decoration: const InputDecoration(
                    labelText: 'Unit, e.g. 1 kg',
                  ),
                  validator: (v) =>
                      (v ?? '').trim().isEmpty ? 'Enter a unit.' : null,
                ),
                TextFormField(
                  controller: description,
                  maxLength: 1000,
                  decoration: const InputDecoration(labelText: 'Description'),
                ),
                TextFormField(
                  controller: price,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Price in ₹ (tax included)',
                  ),
                  validator: (v) =>
                      _paise(v ?? '') == null || _paise(v ?? '') == 0
                      ? 'Enter a valid price.'
                      : null,
                ),
                TextFormField(
                  controller: stock,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Available stock (excludes reserved)',
                  ),
                  validator: (v) {
                    final n = int.tryParse(v ?? '');
                    return n == null || n < 0 || n > 100000
                        ? 'Enter valid stock.'
                        : null;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(dialog, {
                  'name': name.text.trim(),
                  'category': category.text.trim(),
                  'unit': unit.text.trim(),
                  'description': description.text.trim(),
                  'pricePaise': _paise(price.text),
                  'availableStock': int.parse(stock.text),
                  'status': data?['status'] ?? 'active',
                  if (product != null) 'productId': product.id,
                });
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    name.dispose();
    unit.dispose();
    category.dispose();
    description.dispose();
    price.dispose();
    stock.dispose();
    if (result == null || !context.mounted) return;
    try {
      await functions.httpsCallable('saveMerchantProduct').call(result);
    } on FirebaseFunctionsException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not save product.')),
        );
      }
    }
  }

  Future<void> offerDialog(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> product,
  ) async {
    final price = TextEditingController(),
        target = TextEditingController(text: '2'),
        hours = TextEditingController(text: '24'),
        terms = TextEditingController();
    final form = GlobalKey<FormState>();
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Create group offer'),
        content: Form(
          key: form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Product: ${product.data()['name']}'),
                TextFormField(
                  controller: price,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Group price in ₹ (tax included)',
                  ),
                  validator: (v) {
                    final amount = _paise(v ?? '');
                    return amount == null ||
                            amount <= 0 ||
                            amount >= (product.data()['pricePaise'] as int)
                        ? 'Enter a price below the regular price.'
                        : null;
                  },
                ),
                TextFormField(
                  controller: target,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Target shoppers (2–30)',
                  ),
                  validator: (v) {
                    final n = int.tryParse(v ?? '');
                    return n == null || n < 2 || n > 30
                        ? 'Enter 2 to 30.'
                        : null;
                  },
                ),
                TextFormField(
                  controller: hours,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Closes in hours (1–720)',
                  ),
                  validator: (v) {
                    final n = int.tryParse(v ?? '');
                    return n == null || n < 1 || n > 720
                        ? 'Enter 1 to 720.'
                        : null;
                  },
                ),
                TextFormField(
                  controller: terms,
                  maxLength: 500,
                  decoration: const InputDecoration(labelText: 'Offer terms'),
                  validator: (v) => (v ?? '').trim().length < 5
                      ? 'Enter at least 5 characters.'
                      : null,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(dialog, {
                  'productId': product.id,
                  'requestId': FirebaseFirestore.instance
                      .collection('group_offers')
                      .doc()
                      .id,
                  'groupPricePaise': _paise(price.text),
                  'target': int.parse(target.text),
                  'deadlineMillis': DateTime.now()
                      .add(Duration(hours: int.parse(hours.text)))
                      .millisecondsSinceEpoch,
                  'terms': terms.text.trim(),
                });
              }
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
    price.dispose();
    target.dispose();
    hours.dispose();
    terms.dispose();
    if (result == null || !context.mounted) return;
    try {
      await functions.httpsCallable('createGroupOffer').call(result);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Offer created.')));
      }
    } on FirebaseFunctionsException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not create offer.')),
        );
      }
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('products')
        .where('merchantId', isEqualTo: user.uid)
        .snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Center(child: Text('Could not load your products.'));
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Products and stock',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 8),
          const Text(
            'Test data only. Prices include tax. Group offers reserve stock.',
            style: TextStyle(color: Colors.white70),
          ),
          const Text(
            'Upload only images you have permission to use.',
            style: TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () => productDialog(context),
            icon: const Icon(Icons.add),
            label: const Text('Add product'),
          ),
          if (snapshot.data!.docs.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text('No products yet.'),
            ),
          ...snapshot.data!.docs.map((doc) {
            final p = doc.data();
            return Card(
              child: ListTile(
                leading: ProductImage(path: p['imagePath'] as String?),
                title: Text(p['name'] as String),
                subtitle: Text(
                  '₹${((p['pricePaise'] as num) / 100).toStringAsFixed(2)} · available ${p['availableStock']} · reserved ${p['reservedStock']}',
                ),
                onTap: () => productDialog(context, doc),
                trailing: PopupMenuButton<String>(
                  onSelected: (choice) {
                    if (choice == 'image') {
                      uploadImage(context, doc);
                    } else {
                      offerDialog(context, doc);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'image',
                      child: Text('Upload product image'),
                    ),
                    if (p['status'] == 'active')
                      const PopupMenuItem(
                        value: 'offer',
                        child: Text('Create group offer'),
                      ),
                  ],
                ),
              ),
            );
          }),
          const SizedBox(height: 24),
          const Text(
            'Incoming orders',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 10),
          _MerchantOrders(merchantId: user.uid),
        ],
      );
    },
  );
}

class _MerchantOrders extends StatelessWidget {
  const _MerchantOrders({required this.merchantId});
  final String merchantId;
  @override
  Widget build(BuildContext context) =>
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('orders')
            .where('merchantId', isEqualTo: merchantId)
            .limit(50)
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Text('Could not load merchant orders.');
          }
          if (!snapshot.hasData) return const LinearProgressIndicator();
          if (snapshot.data!.docs.isEmpty) {
            return const Text(
              'No incoming test orders.',
              style: TextStyle(color: Colors.white70),
            );
          }
          return Column(
            children: snapshot.data!.docs
                .map((doc) => _MerchantOrderCard(order: doc))
                .toList(),
          );
        },
      );
}

class _MerchantOrderCard extends StatefulWidget {
  const _MerchantOrderCard({required this.order});
  final QueryDocumentSnapshot<Map<String, dynamic>> order;
  @override
  State<_MerchantOrderCard> createState() => _MerchantOrderCardState();
}

class _MerchantOrderCardState extends State<_MerchantOrderCard> {
  bool busy = false;
  Future<void> action(String action) async {
    setState(() => busy = true);
    try {
      await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('merchantOrderAction')
          .call({'orderId': widget.order.id, 'action': action});
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not update the order.')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.order.data();
    final status = data['status'] as String? ?? 'unknown';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              data['productName'] as String? ?? 'Order',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              'Status: $status · Total ₹${((data['totalPaise'] as num) / 100).toStringAsFixed(2)}\nPayment: ${data['paymentStatus']}\nRecipient: ${data['recipient']}\nDelivery: ${data['address']}',
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: [
                if (status == 'pending_merchant') ...[
                  FilledButton(
                    onPressed: busy ? null : () => action('accept'),
                    child: const Text('Accept'),
                  ),
                  OutlinedButton(
                    onPressed: busy ? null : () => action('reject'),
                    child: const Text('Reject'),
                  ),
                ],
                if (status == 'accepted')
                  FilledButton(
                    onPressed: busy ? null : () => action('pack'),
                    child: const Text('Mark packed'),
                  ),
              ],
            ),
            if (status == 'ready_for_pickup')
              const Text(
                'Awaiting delivery-provider integration.',
                style: TextStyle(color: Colors.white70),
              ),
          ],
        ),
      ),
    );
  }
}
