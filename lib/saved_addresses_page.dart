import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

class SavedAddressesPage extends StatelessWidget {
  const SavedAddressesPage({super.key});
  CollectionReference<Map<String, dynamic>> get collection => FirebaseFirestore
      .instance
      .collection('customer_profiles')
      .doc(FirebaseAuth.instance.currentUser!.uid)
      .collection('addresses');
  Future<void> edit(
    BuildContext context, [
    QueryDocumentSnapshot<Map<String, dynamic>>? doc,
  ]) async {
    final data = doc?.data(), form = GlobalKey<FormState>();
    final label = TextEditingController(text: data?['label'] as String? ?? ''),
        address = TextEditingController(
          text: data?['address'] as String? ?? '',
        ),
        instructions = TextEditingController(
          text: data?['instructions'] as String? ?? '',
        );
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(doc == null ? 'Add address' : 'Edit address'),
        content: Form(
          key: form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: label,
                  maxLength: 50,
                  decoration: const InputDecoration(
                    labelText: 'Label, e.g. Home',
                  ),
                  validator: (v) =>
                      (v ?? '').trim().isEmpty ? 'Enter a label.' : null,
                ),
                TextFormField(
                  controller: address,
                  maxLength: 500,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Full address'),
                  validator: (v) => (v ?? '').trim().length < 12
                      ? 'Enter the full address.'
                      : null,
                ),
                TextFormField(
                  controller: instructions,
                  maxLength: 300,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Instructions (optional)',
                  ),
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
                  'label': label.text.trim(),
                  'address': address.text.trim(),
                  'instructions': instructions.text.trim(),
                });
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    label.dispose();
    address.dispose();
    instructions.dispose();
    if (result == null || !context.mounted) return;
    try {
      await (doc?.reference ?? collection.doc()).set({
        ...result,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } on FirebaseException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not save address.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Saved addresses · sandbox')),
    body: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => edit(context),
              icon: const Icon(Icons.add),
              label: const Text('Add address'),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: collection.limit(20).snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(child: Text('Could not load addresses.'));
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.data!.docs.isEmpty) {
                  return const Center(child: Text('No saved addresses yet.'));
                }
                return ListView(
                  children: snapshot.data!.docs
                      .map(
                        (doc) => Card(
                          child: ListTile(
                            title: Text(doc.data()['label'] as String),
                            subtitle: Text(doc.data()['address'] as String),
                            onTap: () => edit(context, doc),
                            trailing: IconButton(
                              tooltip: 'Delete address',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                final confirm = await showDialog<bool>(
                                  context: context,
                                  builder: (dialog) => AlertDialog(
                                    title: const Text('Delete this address?'),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.pop(dialog, false),
                                        child: const Text('Cancel'),
                                      ),
                                      FilledButton(
                                        onPressed: () =>
                                            Navigator.pop(dialog, true),
                                        child: const Text('Delete'),
                                      ),
                                    ],
                                  ),
                                );
                                if (confirm != true) return;
                                try {
                                  await doc.reference.delete();
                                } on FirebaseException catch (e) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          e.message ??
                                              'Could not delete address.',
                                        ),
                                      ),
                                    );
                                  }
                                }
                              },
                            ),
                          ),
                        ),
                      )
                      .toList(),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
