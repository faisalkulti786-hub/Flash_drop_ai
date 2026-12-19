import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';

class SavedAddressesPage extends StatelessWidget {
  const SavedAddressesPage({super.key});

  static const List<String> _labelPresets = <String>[
    'Home',
    'Work',
    'Parents',
    'Other',
  ];

  CollectionReference<Map<String, dynamic>>? _collectionOrNull() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;
    return FirebaseFirestore.instance
        .collection('customer_profiles')
        .doc(user.uid)
        .collection('addresses');
  }

  IconData _labelIcon(String label) {
    final lower = label.trim().toLowerCase();
    if (lower.contains('home')) return Icons.home_outlined;
    if (lower.contains('work') || lower.contains('office')) {
      return Icons.work_outline_rounded;
    }
    if (lower.contains('parent') || lower.contains('family')) {
      return Icons.family_restroom_outlined;
    }
    return Icons.location_on_outlined;
  }

  Future<void> _editAddress(
    BuildContext context,
    CollectionReference<Map<String, dynamic>> collection, [
    QueryDocumentSnapshot<Map<String, dynamic>>? doc,
  ]) async {
    final data = readMap(doc?.data());
    final values = await showSafeFieldsDialog(
      context,
      title: doc == null ? 'Add address' : 'Edit address',
      subtitle: 'Pick a quick label or type your own.',
      confirmLabel: 'Save',
      fields: [
        DialogFieldSpec(
          label: 'Label, e.g. Home',
          initialValue: readString(data['label']),
          maxLength: 50,
          textCapitalization: TextCapitalization.words,
          presets: _labelPresets,
          validator: (v) => (v ?? '').trim().isEmpty ? 'Enter a label.' : null,
        ),
        DialogFieldSpec(
          label: 'Full address',
          hint: 'House, street, area, city and PIN',
          initialValue: readString(data['address']),
          maxLength: 500,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          validator: (v) => (v ?? '').trim().length < 12
              ? 'Enter the full address.'
              : null,
        ),
        DialogFieldSpec(
          label: 'Instructions (optional)',
          hint: 'Landmark, gate code, or drop-off note',
          initialValue: readString(data['instructions']),
          maxLength: 300,
          maxLines: 2,
          textCapitalization: TextCapitalization.sentences,
        ),
      ],
    );
    if (values == null || values.length < 3 || !context.mounted) return;
    try {
      await (doc?.reference ?? collection.doc()).set({
        'label': values[0],
        'address': values[1],
        'instructions': values[2],
        'updatedAt': FieldValue.serverTimestamp(),
      });
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              doc == null ? 'Address saved.' : 'Address updated.',
            ),
          ),
        );
      }
    } on FirebaseException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not save address.')),
        );
      }
    }
  }

  Future<void> _deleteAddress(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
    String label,
  ) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Delete "$label"?'),
        content: const Text('This address will be removed from your account.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.coral,
              foregroundColor: AppColors.bg,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await doc.reference.delete();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Address deleted.')),
        );
      }
    } on FirebaseException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not delete address.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final collection = _collectionOrNull();
    return Scaffold(
      appBar: AppBar(title: const Text('Saved addresses')),
      body: collection == null
          ? const Padding(
              padding: EdgeInsets.all(20),
              child: EmptyStateCard(
                icon: Icons.person_outline_rounded,
                title: 'Sign in required',
                subtitle: 'Sign in to view and manage your saved addresses.',
              ),
            )
          : Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => _editAddress(context, collection),
                      icon: const Icon(Icons.add_location_alt_outlined),
                      label: const Text('Add address'),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                      stream: collection.limit(20).snapshots(),
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return const ErrorStateCard(
                            message: 'Could not load saved addresses.',
                          );
                        }
                        if (!snapshot.hasData) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }
                        final docs = snapshot.data!.docs;
                        if (docs.isEmpty) {
                          return EmptyStateCard(
                            icon: Icons.location_off_outlined,
                            title: 'No saved addresses yet',
                            subtitle:
                                'Save Home, Work, or Parents for faster one-tap checkout.',
                            action: OutlinedButton.icon(
                              onPressed: () => _editAddress(context, collection),
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text('Add your first address'),
                            ),
                          );
                        }
                        return ListView.separated(
                          itemCount: docs.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final doc = docs[index];
                            final data = readMap(doc.data());
                            final label = readString(data['label'], 'Saved');
                            final addr = readString(data['address']);
                            final notes = readString(data['instructions']);
                            return Card(
                              margin: EdgeInsets.zero,
                              child: ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                leading: Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: AppColors.limeMuted,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: AppColors.lime.withValues(
                                        alpha: 0.3,
                                      ),
                                    ),
                                  ),
                                  child: Icon(
                                    _labelIcon(label),
                                    color: AppColors.lime,
                                    size: 21,
                                  ),
                                ),
                                title: Text(
                                  label,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SizedBox(height: 3),
                                    Text(
                                      addr,
                                      style: const TextStyle(
                                        color: AppColors.textMuted,
                                        height: 1.35,
                                      ),
                                    ),
                                    if (notes.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        'Note: $notes',
                                        style: const TextStyle(
                                          color: AppColors.textSubtle,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                onTap: () =>
                                    _editAddress(context, collection, doc),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Edit address',
                                      icon: const Icon(
                                        Icons.edit_outlined,
                                        size: 20,
                                      ),
                                      onPressed: () =>
                                          _editAddress(context, collection, doc),
                                    ),
                                    IconButton(
                                      tooltip: 'Delete address',
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        color: AppColors.coral,
                                        size: 20,
                                      ),
                                      onPressed: () =>
                                          _deleteAddress(context, doc, label),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
