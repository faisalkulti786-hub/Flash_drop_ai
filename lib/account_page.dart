import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'admin_studio.dart';
import 'app_state.dart';
import 'app_theme.dart';
import 'merchant_studio.dart';
import 'notifications_page.dart';
import 'picker_studio.dart';
import 'rider_studio.dart';
import 'saved_addresses_page.dart';
import 'support_console.dart';
import 'support_page.dart';

/// Customer-owned contact information. Privileged roles are never stored here.
class AccountPage extends StatefulWidget {
  const AccountPage({
    super.key,
    required this.useSandbox,
    required this.onLogout,
    this.onOpenOrders,
    this.onOrders,
    this.roleSession,
    this.onSelectRole,
  });

  final bool useSandbox;
  final VoidCallback onLogout;
  final VoidCallback? onOpenOrders;
  final VoidCallback? onOrders;
  final RoleSession? roleSession;
  final ValueChanged<AppRole>? onSelectRole;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _address = TextEditingController();
  final TextEditingController _instructions = TextEditingController();

  bool _loading = true;
  bool _saving = false;
  String? _error;

  final List<StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>>
  _roleSubs = <StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>>[];

  bool _isAdmin = false;
  bool _isSupport = false;
  String? _merchantStatus;
  String _merchantStoreName = '';
  String _merchantReason = '';
  String? _pickerStatus;
  String _pickerMerchantId = '';
  String? _riderStatus;
  String _riderReason = '';
  bool _riderOnline = false;
  final Map<String, String> _roleErrors = <String, String>{};

  FirebaseFunctions get _functions =>
      FirebaseFunctions.instanceFor(region: 'us-central1');

  User? get _currentUser => FirebaseAuth.instance.currentUser;

  VoidCallback? get _effectiveOnOrders => widget.onOpenOrders ?? widget.onOrders;

  DocumentReference<Map<String, dynamic>>? get _profileRef {
    final user = _currentUser;
    if (user == null) return null;
    return FirebaseFirestore.instance
        .collection('customer_profiles')
        .doc(user.uid);
  }

  @override
  void initState() {
    super.initState();
    _seedFromRoleSession(widget.roleSession);
    if (widget.useSandbox) {
      _loadProfile();
      _subscribeRoleDocs();
    } else {
      _name.text = _currentUser?.displayName ?? '';
      _loading = false;
    }
  }

  @override
  void didUpdateWidget(covariant AccountPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.roleSession != widget.roleSession) {
      _seedFromRoleSession(widget.roleSession);
    }
    if (oldWidget.useSandbox != widget.useSandbox) {
      _cancelRoleSubs();
      if (widget.useSandbox) {
        _subscribeRoleDocs();
      }
    }
  }

  void _seedFromRoleSession(RoleSession? session) {
    if (session == null) return;
    _isAdmin = session.isAdmin;
    _isSupport = session.isSupport;
    _merchantStatus = session.merchantStatus;
    _merchantStoreName = session.merchantStoreName;
    _pickerStatus = session.pickerStatus;
    _pickerMerchantId = session.pickerMerchantId ?? '';
    _riderStatus = session.riderStatus;
    _riderOnline = session.riderOnline;
  }

  void _subscribeRoleDocs() {
    final user = _currentUser;
    if (user == null) return;
    final db = FirebaseFirestore.instance;
    final uid = user.uid;

    void setRoleError(String key, String message) {
      if (!mounted) return;
      setState(() => _roleErrors[key] = message);
    }

    _roleSubs.add(
      db.collection('admin_accounts').doc(uid).snapshots().listen(
        (snap) {
          if (!mounted) return;
          setState(() {
            _roleErrors.remove('admin');
            _isAdmin =
                snap.exists && readString(snap.data()?['status']) == 'active';
          });
        },
        onError: (Object _) => setRoleError(
          'admin',
          'Could not check admin role status.',
        ),
      ),
    );

    _roleSubs.add(
      db.collection('support_accounts').doc(uid).snapshots().listen(
        (snap) {
          if (!mounted) return;
          setState(() {
            _roleErrors.remove('support');
            _isSupport =
                snap.exists && readString(snap.data()?['status']) == 'active';
          });
        },
        onError: (Object _) => setRoleError(
          'support',
          'Could not check support role status.',
        ),
      ),
    );

    _roleSubs.add(
      db.collection('merchant_accounts').doc(uid).snapshots().listen(
        (snap) {
          if (!mounted) return;
          final data = readMap(snap.data());
          final status = snap.exists ? readString(data['status']) : '';
          setState(() {
            _roleErrors.remove('merchant');
            _merchantStatus = status.isEmpty ? null : status;
            _merchantStoreName = snap.exists
                ? readString(
                    data['storeName'],
                    readString(data['businessName']),
                  )
                : '';
            _merchantReason = snap.exists
                ? readString(
                    data['reviewReason'],
                    readString(data['reason'], readString(data['reviewNote'])),
                  )
                : '';
          });
        },
        onError: (Object _) => setRoleError(
          'merchant',
          'Could not check merchant application status.',
        ),
      ),
    );

    _roleSubs.add(
      db.collection('picker_accounts').doc(uid).snapshots().listen(
        (snap) {
          if (!mounted) return;
          final data = readMap(snap.data());
          final status = snap.exists ? readString(data['status']) : '';
          setState(() {
            _roleErrors.remove('picker');
            _pickerStatus = status.isEmpty ? null : status;
            _pickerMerchantId = snap.exists ? readString(data['merchantId']) : '';
          });
        },
        onError: (Object _) => setRoleError(
          'picker',
          'Could not check picker role status.',
        ),
      ),
    );

    _roleSubs.add(
      db.collection('rider_accounts').doc(uid).snapshots().listen(
        (snap) {
          if (!mounted) return;
          final data = readMap(snap.data());
          final status = snap.exists ? readString(data['status']) : '';
          setState(() {
            _roleErrors.remove('rider');
            _riderStatus = status.isEmpty ? null : status;
            _riderReason = snap.exists
                ? readString(
                    data['reviewReason'],
                    readString(data['reason'], readString(data['reviewNote'])),
                  )
                : '';
            _riderOnline = snap.exists &&
                (readBool(data['online']) || readBool(data['isOnline']));
          });
        },
        onError: (Object _) => setRoleError(
          'rider',
          'Could not check rider application status.',
        ),
      ),
    );
  }

  void _cancelRoleSubs() {
    for (final sub in _roleSubs) {
      sub.cancel();
    }
    _roleSubs.clear();
  }

  Future<void> _loadProfile() async {
    final ref = _profileRef;
    if (ref == null) {
      setState(() {
        _loading = false;
        _error = 'Sign in to manage your account.';
      });
      return;
    }
    try {
      final data = readMap((await ref.get()).data());
      if (!mounted) return;
      _name.text = readString(data['name']);
      _phone.text = readString(data['phone']);
      _address.text = readString(data['address']);
      _instructions.text = readString(data['instructions']);
      setState(() {
        _loading = false;
        _error = null;
      });
    } on FirebaseException {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error =
            'Could not load your profile. Check your connection and try again.';
      });
    }
  }

  Future<void> _saveProfile() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final user = _currentUser;
    if (user == null) return;
    setState(() => _saving = true);
    try {
      if (!widget.useSandbox) {
        await user.updateDisplayName(_name.text.trim());
      } else {
        await _profileRef!.set({
          'name': _name.text.trim(),
          'phone': _phone.text.trim(),
          'address': _address.text.trim(),
          'instructions': _instructions.text.trim(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile saved.')),
      );
    } on FirebaseException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not save your profile. Please try again.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _applyMerchant({bool reapply = false}) async {
    final values = await showSafeFieldsDialog(
      context,
      title: reapply ? 'Reapply as a merchant' : 'Apply as a merchant',
      subtitle: 'Submit your store name for review.',
      confirmLabel: reapply ? 'Reapply' : 'Submit',
      fields: [
        DialogFieldSpec(
          label: 'Store name',
          initialValue: _merchantStoreName,
          maxLength: 100,
          validator: (v) =>
              (v ?? '').trim().length < 2 ? 'Enter a valid store name.' : null,
        ),
      ],
    );
    if (values == null || !mounted) return;
    try {
      await _functions.httpsCallable('applyForMerchant').call({
        'storeName': values.first,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            reapply
                ? 'Merchant reapplication submitted for review.'
                : 'Merchant application submitted for review.',
          ),
        ),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message ?? 'Could not submit the application.'),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not submit the application.')),
      );
    }
  }

  Future<void> _applyRider({bool reapply = false}) async {
    final values = await showSafeFieldsDialog(
      context,
      title: reapply ? 'Reapply as a rider' : 'Apply as a rider',
      subtitle: 'Provide your details and vehicle type for approval.',
      confirmLabel: reapply ? 'Reapply' : 'Submit',
      fields: [
        DialogFieldSpec(
          label: 'Full name',
          initialValue: _name.text.trim(),
          maxLength: 100,
          validator: (v) =>
              (v ?? '').trim().length < 2 ? 'Enter your full name.' : null,
        ),
        DialogFieldSpec(
          label: 'Phone number',
          initialValue: _phone.text.trim(),
          keyboardType: TextInputType.phone,
          maxLength: 30,
          validator: (v) =>
              (v ?? '').replaceAll(RegExp(r'[^0-9]'), '').length < 10
                  ? 'Enter a valid phone number.'
                  : null,
        ),
        DialogFieldSpec(
          label: 'Vehicle type',
          initialValue: 'ev',
          presets: const <String>['ev', 'scooter', 'bike', 'bicycle'],
          validator: (v) {
            final t = (v ?? '').trim().toLowerCase();
            if (t != 'ev' && t != 'scooter' && t != 'bike' && t != 'bicycle') {
              return 'Choose ev, scooter, bike, or bicycle.';
            }
            return null;
          },
        ),
        DialogFieldSpec(
          label: 'Vehicle number (required except bicycle)',
          hint: 'e.g. KA01AB1234',
          textCapitalization: TextCapitalization.characters,
          maxLength: 24,
          validator: (v) {
            final s = (v ?? '').trim().toUpperCase();
            if (s.isEmpty) return null;
            if (!RegExp(r'^[A-Z0-9 -]{2,24}$').hasMatch(s)) {
              return 'Use 2–24 letters, digits, space, or -.';
            }
            return null;
          },
        ),
      ],
    );
    if (values == null || !mounted) return;
    final vehicleType = values[2].toLowerCase();
    final vehicleNumber = values[3].toUpperCase();
    if (vehicleType != 'bicycle' && vehicleNumber.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a vehicle number for non-bicycle vehicles.'),
        ),
      );
      return;
    }
    try {
      await _functions.httpsCallable('applyForRider').call({
        'fullName': values[0],
        'phone': values[1],
        'vehicleType': vehicleType,
        'vehicleNumber': vehicleNumber,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            reapply
                ? 'Rider reapplication submitted for review.'
                : 'Rider application submitted for review.',
          ),
        ),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message ?? 'Could not submit rider application.'),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not submit rider application.')),
      );
    }
  }

  Future<void> _requestDeletion() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Request account deletion?'),
        content: const Text(
          'This records a request for manual review. Your account and data will not be deleted automatically. Do not use real personal information in the sandbox.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('Submit request'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _functions.httpsCallable('requestAccountDeletion').call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Deletion request recorded for manual review. No data has been deleted.',
          ),
        ),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not submit your request.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not submit your request.')),
      );
    }
  }

  @override
  void dispose() {
    _cancelRoleSubs();
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    _instructions.dispose();
    super.dispose();
  }

  List<AppRole> get _heldRoles {
    final roles = <AppRole>[AppRole.customer];
    if (_merchantStatus == 'approved') roles.add(AppRole.merchant);
    if (_pickerStatus == 'active' && _pickerMerchantId.isNotEmpty) {
      roles.add(AppRole.picker);
    }
    if (_riderStatus == 'approved') roles.add(AppRole.rider);
    if (_isSupport) roles.add(AppRole.support);
    if (_isAdmin) roles.add(AppRole.admin);
    return roles;
  }

  void _openAccountFeature(Widget page) {
    if (widget.useSandbox) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This feature is available in the local demo.'),
        ),
      );
    }
  }

  void _openOrdersTab() {
    final cb = _effectiveOnOrders;
    if (cb != null) {
      cb();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Open the Orders tab to view orders.')),
      );
    }
  }

  Widget _buildRoleBadgeStrip() {
    final roles = _heldRoles;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: roles.map((role) {
        final onTap = widget.onSelectRole;
        return InkWell(
          onTap: onTap == null ? null : () => onTap(role),
          borderRadius: BorderRadius.circular(999),
          child: StatusPill(
            label: role.label,
            color: role.color,
            icon: role.icon,
          ),
        );
      }).toList(),
    );
  }

  Widget _buildWorkspacesSection() {
    final hasApprovedMerchant = _merchantStatus == 'approved';
    final hasActivePicker =
        _pickerStatus == 'active' && _pickerMerchantId.isNotEmpty;
    final hasApprovedRider = _riderStatus == 'approved';

    final tiles = <Widget>[
      if (hasApprovedMerchant)
        _RoleLaunchTile(
          icon: Icons.storefront_outlined,
          title: 'Merchant Studio',
          subtitle: _merchantStoreName.isNotEmpty
              ? _merchantStoreName
              : 'Manage catalog & incoming orders',
          accent: AppColors.amber,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const MerchantStudio()),
          ),
        ),
      if (hasActivePicker)
        _RoleLaunchTile(
          icon: Icons.inventory_2_outlined,
          title: 'Picker Studio',
          subtitle: 'Pick & pack orders for store $_pickerMerchantId',
          accent: AppColors.blue,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PickerStudio(merchantId: _pickerMerchantId),
            ),
          ),
        ),
      if (hasApprovedRider)
        _RoleLaunchTile(
          icon: Icons.delivery_dining_outlined,
          title: 'Rider Studio',
          subtitle: _riderOnline ? 'Currently online' : 'Currently offline',
          accent: AppColors.emerald,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const RiderStudio()),
          ),
        ),
      if (_isSupport)
        _RoleLaunchTile(
          icon: Icons.support_agent_outlined,
          title: 'Support Console',
          subtitle: 'Respond to customer tickets',
          accent: AppColors.purple,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => const SupportConsole(isAdmin: false),
            ),
          ),
        ),
      if (_isAdmin) ...[
        _RoleLaunchTile(
          icon: Icons.admin_panel_settings_outlined,
          title: 'Admin Console',
          subtitle: 'Approvals, RBAC, config & audit logs',
          accent: AppColors.coral,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const AdminStudio()),
          ),
        ),
        _RoleLaunchTile(
          icon: Icons.headset_mic_outlined,
          title: 'Admin Support Console',
          subtitle: 'Manage escalated & open tickets',
          accent: AppColors.purple,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => const SupportConsole(isAdmin: true),
            ),
          ),
        ),
      ],
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_roleErrors.isNotEmpty) ...[
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.coral.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppColors.coral.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  color: AppColors.coral,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _roleErrors.values.join(' '),
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (tiles.isNotEmpty) ...[
          const Text(
            'YOUR WORKSPACES',
            style: TextStyle(
              color: AppColors.textSubtle,
              fontSize: 12,
              letterSpacing: 1.1,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          ...tiles,
          const SizedBox(height: 12),
        ],
        if (_merchantStatus != 'approved' || _riderStatus != 'approved') ...[
          const Text(
            'PARTNER APPLICATIONS',
            style: TextStyle(
              color: AppColors.textSubtle,
              fontSize: 12,
              letterSpacing: 1.1,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          if (_merchantStatus != 'approved')
            _buildApplicationCard(
              title: 'Merchant partner',
              icon: Icons.storefront_outlined,
              accent: AppColors.amber,
              status: _merchantStatus,
              reason: _merchantReason,
              applyLabel: 'Apply as a merchant',
              reapplyLabel: 'Reapply as a merchant',
              onApply: () => _applyMerchant(reapply: false),
              onReapply: () => _applyMerchant(reapply: true),
            ),
          if (_riderStatus != 'approved')
            _buildApplicationCard(
              title: 'Delivery rider',
              icon: Icons.delivery_dining_outlined,
              accent: AppColors.emerald,
              status: _riderStatus,
              reason: _riderReason,
              applyLabel: 'Apply as a rider',
              reapplyLabel: 'Reapply as a rider',
              onApply: () => _applyRider(reapply: false),
              onReapply: () => _applyRider(reapply: true),
            ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _buildApplicationCard({
    required String title,
    required IconData icon,
    required Color accent,
    required String? status,
    required String reason,
    required String applyLabel,
    required String reapplyLabel,
    required VoidCallback onApply,
    required VoidCallback onReapply,
  }) {
    final color = switch (status) {
      'pending' => AppColors.amber,
      'rejected' || 'suspended' => AppColors.coral,
      _ => accent,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (status != null)
                  StatusPill(label: status.toUpperCase(), color: color),
              ],
            ),
            if (reason.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                'Note: $reason',
                style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
              ),
            ],
            const SizedBox(height: 10),
            if (status == null)
              OutlinedButton.icon(
                onPressed: onApply,
                icon: Icon(icon, size: 17),
                label: Text(applyLabel),
              )
            else if (status == 'rejected')
              OutlinedButton.icon(
                onPressed: onReapply,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: Text(reapplyLabel),
              )
            else if (status == 'pending')
              const Text(
                'Your application is waiting for admin review.',
                style: TextStyle(color: AppColors.textMuted, fontSize: 12),
              )
            else
              const Text(
                'Contact support for account status details.',
                style: TextStyle(color: AppColors.textMuted, fontSize: 12),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeletionSection() {
    final user = _currentUser;
    if (user == null) return const SizedBox.shrink();

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('deletion_requests')
          .doc(user.uid)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Could not check account deletion status.',
                style: TextStyle(color: AppColors.coral, fontSize: 12),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _requestDeletion,
                child: const Text('Request account deletion'),
              ),
            ],
          );
        }
        final doc = snapshot.data;
        final exists = doc != null && doc.exists;
        final data = readMap(doc?.data());
        final status = exists ? readString(data['status'], 'pending') : '';
        final note = readString(data['note'], readString(data['reason']));
        final requestedAt = readTimestamp(data['requestedAt']);
        final processedAt = readTimestamp(data['processedAt']);
        final statusColor = switch (status) {
          'completed' => AppColors.emerald,
          'rejected' => AppColors.coral,
          _ => AppColors.amber,
        };

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (exists)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Account deletion request',
                              style: TextStyle(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          StatusPill(
                            label: status.toUpperCase(),
                            color: statusColor,
                          ),
                        ],
                      ),
                      if (requestedAt != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'Requested ${formatShortDateTime(requestedAt)}',
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      if (processedAt != null)
                        Text(
                          'Reviewed ${formatShortDateTime(processedAt)}',
                          style: const TextStyle(
                            color: AppColors.textSubtle,
                            fontSize: 11,
                          ),
                        ),
                      if (note.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'Note: $note',
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 12,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: status == 'pending' ? null : _requestDeletion,
                child: Text(
                  status == 'pending'
                      ? 'Deletion request pending review'
                      : 'Request account deletion',
                ),
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Requests require manual review; this sandbox does not automatically delete data.',
              style: TextStyle(color: AppColors.textSubtle, fontSize: 12),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return ErrorStateCard(
        message: _error!,
        onRetry: () {
          setState(() => _loading = true);
          _loadProfile();
        },
      );
    }

    final user = _currentUser;
    final userEmail = user?.email ?? '';
    final displayName = _name.text.trim();
    final phoneText = _phone.text.trim();

    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: AppColors.lime,
                child: Text(
                  displayName.isEmpty ? 'F' : displayName[0].toUpperCase(),
                  style: const TextStyle(
                    color: AppColors.bg,
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName.isEmpty ? 'Your profile' : displayName,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      phoneText.isEmpty ? (user?.email ?? '') : phoneText,
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildRoleBadgeStrip(),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _accountShortcut(
                  Icons.receipt_long_outlined,
                  'Orders',
                  _openOrdersTab,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _accountShortcut(
                  Icons.support_agent_outlined,
                  'Support',
                  () => _openAccountFeature(const SupportPage()),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _accountShortcut(
                  Icons.location_on_outlined,
                  'Addresses',
                  () => _openAccountFeature(const SavedAddressesPage()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          if (widget.useSandbox) _buildWorkspacesSection(),
          const Text(
            'YOUR INFORMATION',
            style: TextStyle(
              color: AppColors.textSubtle,
              fontSize: 12,
              letterSpacing: 1.1,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          ListTile(
            leading: const CircleAvatar(
              child: Icon(Icons.receipt_long_outlined),
            ),
            title: const Text('Your orders'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openOrdersTab,
          ),
          ListTile(
            leading: const CircleAvatar(
              child: Icon(Icons.location_on_outlined),
            ),
            title: const Text('Address book'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openAccountFeature(const SavedAddressesPage()),
          ),
          ListTile(
            leading: const CircleAvatar(
              child: Icon(Icons.notifications_outlined),
            ),
            title: const Text('Order and group updates'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openAccountFeature(const NotificationsPage()),
          ),
          const SizedBox(height: 12),
          const Text(
            'ACCOUNT & SUPPORT',
            style: TextStyle(
              color: AppColors.textSubtle,
              fontSize: 12,
              letterSpacing: 1.1,
              fontWeight: FontWeight.w800,
            ),
          ),
          ListTile(
            leading: const CircleAvatar(
              child: Icon(Icons.support_agent_outlined),
            ),
            title: const Text('Help and support'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openAccountFeature(const SupportPage()),
          ),
          ExpansionTile(
            leading: const CircleAvatar(child: Icon(Icons.person_outline)),
            title: const Text('Edit profile'),
            childrenPadding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
            children: [
              if (userEmail.isNotEmpty) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    userEmail,
                    style: const TextStyle(color: AppColors.textMuted),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                controller: _name,
                maxLength: 100,
                decoration: const InputDecoration(labelText: 'Full name'),
                validator: (v) =>
                    (v ?? '').trim().length < 2 ? 'Enter your name.' : null,
              ),
              if (widget.useSandbox) ...[
                const SizedBox(height: 10),
                TextFormField(
                  controller: _phone,
                  maxLength: 30,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Phone number'),
                  validator: (v) =>
                      (v ?? '').replaceAll(RegExp(r'[^0-9]'), '').length < 10
                          ? 'Enter a valid phone number.'
                          : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _address,
                  maxLength: 500,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Saved address',
                    hintText: 'House, street, area, city and PIN',
                  ),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _instructions,
                  maxLength: 300,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Delivery instructions (optional)',
                  ),
                ),
              ],
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _saving ? null : _saveProfile,
                  child: Text(_saving ? 'Saving…' : 'Save profile'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: widget.onLogout,
            icon: const Icon(Icons.logout),
            label: const Text('Sign out'),
          ),
          if (widget.useSandbox) ...[
            const SizedBox(height: 16),
            _buildDeletionSection(),
          ],
        ],
      ),
    );
  }

  Widget _accountShortcut(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        height: 92,
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: AppColors.lime),
            const SizedBox(height: 8),
            Text(
              label,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoleLaunchTile extends StatelessWidget {
  const _RoleLaunchTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        onTap: onTap,
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: accent.withValues(alpha: 0.35)),
          ),
          child: Icon(icon, color: accent, size: 22),
        ),
        title: Text(
          title,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w800,
          ),
        ),
        subtitle: Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
        ),
        trailing: const Icon(Icons.chevron_right, color: AppColors.textMuted),
      ),
    );
  }
}
