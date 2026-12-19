import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'merchant_studio.dart';
import 'admin_studio.dart';

import 'package:cloud_functions/cloud_functions.dart';

import 'notifications_page.dart';
import 'support_page.dart';
import 'saved_addresses_page.dart';

/// Customer-owned contact information. Privileged roles are never stored here.
class AccountPage extends StatefulWidget {
  const AccountPage({
    super.key,
    required this.onLogout,
    required this.onOrders,
    this.useSandbox = true,
  });
  final VoidCallback onLogout;
  final VoidCallback onOrders;
  final bool useSandbox;
  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(),
      phone = TextEditingController(),
      address = TextEditingController(),
      instructions = TextEditingController();
  bool loading = true, saving = false;
  String? error;
  DocumentReference<Map<String, dynamic>> get ref => FirebaseFirestore.instance
      .collection('customer_profiles')
      .doc(FirebaseAuth.instance.currentUser!.uid);

  @override
  void initState() {
    super.initState();
    if (widget.useSandbox) {
      load();
    } else {
      name.text = FirebaseAuth.instance.currentUser?.displayName ?? '';
      loading = false;
    }
  }

  Future<void> load() async {
    try {
      final data = (await ref.get()).data();
      if (!mounted) return;
      name.text = data?['name'] as String? ?? '';
      phone.text = data?['phone'] as String? ?? '';
      address.text = data?['address'] as String? ?? '';
      instructions.text = data?['instructions'] as String? ?? '';
      setState(() {
        loading = false;
        error = null;
      });
    } on FirebaseException {
      if (mounted) {
        setState(() {
          loading = false;
          error = 'Could not load your profile. Check your connection and try again.';
        });
      }
    }
  }

  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    setState(() => saving = true);
    try {
      if (!widget.useSandbox) {
        await FirebaseAuth.instance.currentUser!.updateDisplayName(
          name.text.trim(),
        );
      } else {
        await ref.set({
          'name': name.text.trim(),
          'phone': phone.text.trim(),
          'address': address.text.trim(),
          'instructions': instructions.text.trim(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Profile saved.')));
      }
    } on FirebaseException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save your profile. Please try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> applyMerchant() async {
    final storeName = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Apply as a merchant'),
        content: TextField(
          controller: storeName,
          maxLength: 100,
          decoration: const InputDecoration(labelText: 'Store name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, storeName.text.trim()),
            child: const Text('Submit'),
          ),
        ],
      ),
    );
    storeName.dispose();
    if (value == null || !mounted) return;
    try {
      await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('applyForMerchant')
          .call({'storeName': value});
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message ?? 'Could not submit the application.'),
          ),
        );
      }
    }
  }

  Future<void> requestDeletion() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Request account deletion?'),
        content: const Text(
          'This records a request for manual review. Your account and data will not be deleted automatically. Do not use real personal information in the sandbox.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Submit request'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('requestAccountDeletion')
          .call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Deletion request recorded for manual review. No data has been deleted.',
            ),
          ),
        );
      }
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message ?? 'Could not submit your request.'),
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    address.dispose();
    instructions.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(error!, textAlign: TextAlign.center),
            TextButton(
              onPressed: () {
                setState(() => loading = true);
                load();
              },
              child: const Text('Try again'),
            ),
          ],
        ),
      );
    }
    return Form(
      key: form,
      child: ListView(
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: const Color(0xffd6ff3f),
                child: Text(
                  name.text.trim().isEmpty
                      ? 'F'
                      : name.text.trim()[0].toUpperCase(),
                  style: const TextStyle(
                    color: Color(0xff111313),
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 15),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name.text.trim().isEmpty
                          ? 'Your profile'
                          : name.text.trim(),
                      style: const TextStyle(
                        fontSize: 25,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      phone.text.trim().isEmpty
                          ? (FirebaseAuth.instance.currentUser?.email ?? '')
                          : phone.text.trim(),
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: accountShortcut(
                  Icons.receipt_long_outlined,
                  'Orders',
                  widget.onOrders,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: accountShortcut(
                  Icons.support_agent_outlined,
                  'Support',
                  () => openAccountFeature(const SupportPage()),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: accountShortcut(
                  Icons.location_on_outlined,
                  'Addresses',
                  () => openAccountFeature(const SavedAddressesPage()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          const Text(
            'YOUR INFORMATION',
            style: TextStyle(
              color: Colors.white54,
              fontSize: 12,
              letterSpacing: 1.2,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          ListTile(
            leading: const CircleAvatar(
              child: Icon(Icons.receipt_long_outlined),
            ),
            title: const Text('Your orders'),
            trailing: const Icon(Icons.chevron_right),
            onTap: widget.onOrders,
          ),
          ListTile(
            leading: const CircleAvatar(
              child: Icon(Icons.location_on_outlined),
            ),
            title: const Text('Address book'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openAccountFeature(const SavedAddressesPage()),
          ),
          ListTile(
            leading: const CircleAvatar(
              child: Icon(Icons.notifications_outlined),
            ),
            title: const Text('Order and group updates'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openAccountFeature(const NotificationsPage()),
          ),
          const SizedBox(height: 12),
          const Text(
            'ACCOUNT & SUPPORT',
            style: TextStyle(
              color: Colors.white54,
              fontSize: 12,
              letterSpacing: 1.2,
              fontWeight: FontWeight.bold,
            ),
          ),
          ListTile(
            leading: const CircleAvatar(
              child: Icon(Icons.support_agent_outlined),
            ),
            title: const Text('Help and support'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openAccountFeature(const SupportPage()),
          ),
          const SizedBox(height: 8),
          if (widget.useSandbox)
            StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('admin_accounts')
                  .doc(FirebaseAuth.instance.currentUser!.uid)
                  .snapshots(),
              builder: (context, snapshot) =>
                  snapshot.data?.data()?['status'] == 'active'
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const AdminStudio(),
                          ),
                        ),
                        icon: const Icon(Icons.admin_panel_settings),
                        label: const Text('Open admin review'),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          if (widget.useSandbox)
            StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('merchant_accounts')
                  .doc(FirebaseAuth.instance.currentUser!.uid)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError || !snapshot.hasData) {
                  return const SizedBox.shrink();
                }
                final status = snapshot.data?.data()?['status'];
                if (status == null) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: OutlinedButton(
                      onPressed: applyMerchant,
                      child: const Text('Apply as a merchant'),
                    ),
                  );
                }
                if (status != 'approved') {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Merchant application: $status',
                      style: const TextStyle(color: Colors.white70),
                    ),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: 15),
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const MerchantStudio()),
                    ),
                    icon: const Icon(Icons.storefront),
                    label: const Text('Open merchant studio'),
                  ),
                );
              },
            ),
          ExpansionTile(
            leading: const CircleAvatar(child: Icon(Icons.person_outline)),
            title: const Text('Edit profile'),
            childrenPadding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              Text(
                FirebaseAuth.instance.currentUser?.email ?? '',
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: name,
                maxLength: 100,
                decoration: const InputDecoration(
                  labelText: 'Full name',
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                    (v ?? '').trim().length < 2 ? 'Enter your name.' : null,
              ),
              const SizedBox(height: 8),
              if (widget.useSandbox)
                TextFormField(
                  controller: phone,
                  maxLength: 30,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Phone number',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) =>
                      (v ?? '').replaceAll(RegExp(r'[^0-9]'), '').length < 10
                      ? 'Enter a valid phone number.'
                      : null,
                ),
              const SizedBox(height: 8),
              if (widget.useSandbox)
                TextFormField(
                  controller: address,
                  maxLength: 500,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Saved address',
                    hintText: 'House, street, area, city and PIN',
                    border: OutlineInputBorder(),
                  ),
                ),
              const SizedBox(height: 8),
              if (widget.useSandbox)
                TextFormField(
                  controller: instructions,
                  maxLength: 300,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Delivery instructions (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: saving ? null : save,
                child: Text(saving ? 'Saving…' : 'Save profile'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: widget.onLogout,
            icon: const Icon(Icons.logout),
            label: const Text('Sign out'),
          ),
          const SizedBox(height: 14),
          if (widget.useSandbox) ...[
            OutlinedButton(
              onPressed: requestDeletion,
              child: const Text('Request account deletion'),
            ),
            const Text(
              'Requests require manual review; this sandbox does not automatically delete data.',
              style: TextStyle(color: Colors.white70),
            ),
          ],
        ],
      ),
    );
  }

  void openAccountFeature(Widget page) {
    if (widget.useSandbox) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This feature is available in the local demo.'),
        ),
      );
    }
  }

  Widget accountShortcut(IconData icon, String label, VoidCallback onTap) =>
      InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          height: 96,
          decoration: BoxDecoration(
            color: const Color(0xff1d231f),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xff39433b)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: const Color(0xffd6ff3f)),
              const SizedBox(height: 8),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      );
}
