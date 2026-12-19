import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'app_state.dart';
import 'app_theme.dart';
import 'role_dashboard_router.dart';
import 'support_console.dart';

FirebaseFunctions get _functions =>
    FirebaseFunctions.instanceFor(region: 'us-central1');

int? _parseRupeesToPaise(String input, {bool allowZero = true}) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) return allowZero ? 0 : null;
  if (!RegExp(r'^\d{1,6}(\.\d{1,2})?$').hasMatch(trimmed)) return null;
  final parsed = double.tryParse(trimmed);
  if (parsed == null || !parsed.isFinite) return null;
  final paise = (parsed * 100).round();
  if (paise < 0 || (!allowZero && paise == 0)) return null;
  return paise;
}

String _paiseToRupeeInput(int paise) {
  if (paise <= 0) return '0';
  final whole = paise ~/ 100;
  final rem = paise % 100;
  if (rem == 0) return '$whole';
  return (paise / 100).toStringAsFixed(2);
}

Color _accountStatusColor(String status) {
  switch (status.toLowerCase()) {
    case 'approved':
    case 'active':
    case 'completed':
      return AppColors.emerald;
    case 'pending':
      return AppColors.amber;
    case 'rejected':
    case 'suspended':
    case 'revoked':
      return AppColors.coral;
    default:
      return AppColors.textMuted;
  }
}

class AdminStudio extends StatelessWidget {
  const AdminStudio({super.key, this.embedded = false});

  final bool embedded;

  Widget _wrap({required Widget child}) {
    if (embedded) return child;
    return Scaffold(
      appBar: AppBar(title: const Text('Admin Console')),
      body: child,
    );
  }

  void _returnToShop(BuildContext context) {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return _wrap(
        child: RoleAccessDeniedView(
          role: AppRole.admin,
          message: 'Sign in with an active admin account to access this console.',
          onReturnToShop: () => _returnToShop(context),
        ),
      );
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('admin_accounts')
          .doc(user.uid)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _wrap(
            child: const Padding(
              padding: EdgeInsets.all(20),
              child: ErrorStateCard(
                message: 'Could not verify admin privileges.',
              ),
            ),
          );
        }
        if (!snapshot.hasData) {
          return _wrap(
            child: const Center(child: CircularProgressIndicator()),
          );
        }
        final doc = snapshot.data!;
        final status = doc.exists ? readString(doc.data()?['status']) : '';
        if (!doc.exists || status != 'active') {
          return _wrap(
            child: RoleAccessDeniedView(
              role: AppRole.admin,
              status: status.isEmpty ? null : status,
              onReturnToShop: () => _returnToShop(context),
            ),
          );
        }
        return _AdminConsoleShell(currentUid: user.uid, embedded: embedded);
      },
    );
  }
}

class _AdminConsoleShell extends StatelessWidget {
  const _AdminConsoleShell({
    required this.currentUid,
    required this.embedded,
  });

  final String currentUid;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    const tabBar = TabBar(
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      indicatorColor: AppColors.lime,
      labelColor: AppColors.lime,
      unselectedLabelColor: AppColors.textMuted,
      tabs: [
        Tab(text: 'Overview'),
        Tab(text: 'Approvals'),
        Tab(text: 'Staff RBAC'),
        Tab(text: 'Config'),
        Tab(text: 'Orders'),
        Tab(text: 'Deletions'),
        Tab(text: 'Audit'),
      ],
    );

    final body = Column(
      children: [
        tabBar,
        const Divider(height: 1),
        Expanded(
          child: TabBarView(
            children: [
              const _OverviewTab(),
              const _ApprovalsTab(),
              _StaffRbacTab(currentUid: currentUid),
              const _ConfigAndCouponsTab(),
              const _OrdersModerationTab(),
              const _DeletionsTab(),
              const _AuditTab(),
            ],
          ),
        ),
      ],
    );

    return DefaultTabController(
      length: 7,
      child: embedded
          ? body
          : Scaffold(
              appBar: AppBar(
                title: const Text('Admin Console'),
                actions: [
                  IconButton(
                    tooltip: 'Support Console',
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const SupportConsole(isAdmin: true),
                      ),
                    ),
                    icon: const Icon(Icons.support_agent_outlined),
                  ),
                ],
              ),
              body: body,
            ),
    );
  }
}

class _OverviewTab extends StatefulWidget {
  const _OverviewTab();

  @override
  State<_OverviewTab> createState() => _OverviewTabState();
}

class _OverviewTabState extends State<_OverviewTab>
    with AutomaticKeepAliveClientMixin {
  Map<String, dynamic> _overview = <String, dynamic>{};
  bool _loading = true;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadOverview();
  }

  Future<void> _loadOverview() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await _functions.httpsCallable('getAdminOverview').call();
      if (!mounted) return;
      setState(() {
        _overview = readMap(res.data);
        _loading = false;
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message ?? 'Could not load overview metrics.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load overview metrics.';
      });
    }
  }

  int _metric(String key, [String? altKey]) {
    if (_overview.containsKey(key)) return readInt(_overview[key]);
    if (altKey != null && _overview.containsKey(altKey)) {
      return readInt(_overview[altKey]);
    }
    final nested = readMap(_overview['counts']);
    if (nested.containsKey(key)) return readInt(nested[key]);
    if (altKey != null && nested.containsKey(altKey)) {
      return readInt(nested[altKey]);
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading && _overview.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _overview.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: ErrorStateCard(message: _error!, onRetry: _loadOverview),
      );
    }

    final tiles = <Widget>[
      KpiTile(
        label: 'Total GMV',
        value: formatPaise(_metric('totalGmvPaise', 'gmvPaise')),
        icon: Icons.payments_outlined,
        accent: AppColors.lime,
      ),
      KpiTile(
        label: 'Total Orders',
        value: '${_metric('totalOrders', 'orderCount')}',
        icon: Icons.receipt_long_outlined,
        accent: AppColors.blue,
      ),
      KpiTile(
        label: 'Pending Merchants',
        value: '${_metric('pendingMerchants')}',
        icon: Icons.storefront_outlined,
        accent: AppColors.amber,
      ),
      KpiTile(
        label: 'Approved Merchants',
        value: '${_metric('approvedMerchants')}',
        icon: Icons.verified_outlined,
        accent: AppColors.emerald,
      ),
      KpiTile(
        label: 'Pending Riders',
        value: '${_metric('pendingRiders')}',
        icon: Icons.delivery_dining_outlined,
        accent: AppColors.amber,
      ),
      KpiTile(
        label: 'Approved Riders',
        value: '${_metric('approvedRiders')}',
        icon: Icons.electric_moped_outlined,
        accent: AppColors.emerald,
      ),
      KpiTile(
        label: 'Open Tickets',
        value: '${_metric('openTickets')}',
        icon: Icons.support_agent_outlined,
        accent: AppColors.purple,
      ),
      KpiTile(
        label: 'Pending Deletions',
        value: '${_metric('pendingDeletions')}',
        icon: Icons.delete_outline_rounded,
        accent: AppColors.coral,
      ),
      KpiTile(
        label: 'Refund Pending',
        value: '${_metric('refundPendingOrders', 'refundPending')}',
        icon: Icons.currency_rupee_rounded,
        accent: AppColors.amber,
      ),
      KpiTile(
        label: 'Flagged Quotes',
        value: '${_metric('flaggedQuotes')}',
        icon: Icons.flag_outlined,
        accent: AppColors.coral,
      ),
    ];

    return RefreshIndicator(
      onRefresh: _loadOverview,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              const Expanded(
                child: SectionHeader(title: 'Platform overview'),
              ),
              IconButton(
                tooltip: 'Refresh metrics',
                onPressed: _loading ? null : _loadOverview,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 6),
            Text(
              _error!,
              style: const TextStyle(color: AppColors.coral, fontSize: 12),
            ),
          ],
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 700 ? 3 : 2;
              const spacing = 10.0;
              final tileWidth =
                  (constraints.maxWidth - (spacing * (columns - 1))) / columns;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: tiles
                    .map((tile) => SizedBox(width: tileWidth, child: tile))
                    .toList(),
              );
            },
          ),
          const SizedBox(height: 20),
          const SectionHeader(title: 'Quick actions'),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const SupportConsole(isAdmin: true),
                  ),
                ),
                icon: const Icon(Icons.support_agent_outlined, size: 18),
                label: const Text('Open Support Console'),
              ),
              OutlinedButton.icon(
                onPressed: _loading ? null : _loadOverview,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Refresh overview'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ApprovalsTab extends StatefulWidget {
  const _ApprovalsTab();

  @override
  State<_ApprovalsTab> createState() => _ApprovalsTabState();
}

class _ApprovalsTabState extends State<_ApprovalsTab>
    with AutomaticKeepAliveClientMixin {
  String _statusFilter = 'pending';

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: ['pending', 'approved', 'rejected', 'suspended']
                .map((status) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(
                          '${status[0].toUpperCase()}${status.substring(1)}',
                        ),
                        selected: _statusFilter == status,
                        onSelected: (_) =>
                            setState(() => _statusFilter = status),
                      ),
                    ))
                .toList(),
          ),
        ),
        const SizedBox(height: 16),
        const SectionHeader(title: 'Merchant accounts'),
        const SizedBox(height: 8),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('merchant_accounts')
              .where('status', isEqualTo: _statusFilter)
              .limit(50)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const ErrorStateCard(
                message: 'Could not load merchant accounts.',
              );
            }
            if (!snapshot.hasData) {
              return const LinearProgressIndicator(minHeight: 2);
            }
            final docs = snapshot.data!.docs;
            if (docs.isEmpty) {
              return EmptyStateCard(
                icon: Icons.storefront_outlined,
                title: 'No $_statusFilter merchants',
                subtitle: 'Merchant applications with this status appear here.',
              );
            }
            return Column(
              children: docs
                  .map((doc) => _MerchantApprovalCard(application: doc))
                  .toList(),
            );
          },
        ),
        const SizedBox(height: 20),
        const SectionHeader(title: 'Rider accounts'),
        const SizedBox(height: 8),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('rider_accounts')
              .where('status', isEqualTo: _statusFilter)
              .limit(50)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const ErrorStateCard(
                message: 'Could not load rider accounts.',
              );
            }
            if (!snapshot.hasData) {
              return const LinearProgressIndicator(minHeight: 2);
            }
            final docs = snapshot.data!.docs;
            if (docs.isEmpty) {
              return EmptyStateCard(
                icon: Icons.delivery_dining_outlined,
                title: 'No $_statusFilter riders',
                subtitle: 'Rider applications with this status appear here.',
              );
            }
            return Column(
              children: docs
                  .map((doc) => _RiderApprovalCard(application: doc))
                  .toList(),
            );
          },
        ),
      ],
    );
  }
}

class _MerchantApprovalCard extends StatefulWidget {
  const _MerchantApprovalCard({required this.application});

  final QueryDocumentSnapshot<Map<String, dynamic>> application;

  @override
  State<_MerchantApprovalCard> createState() => _MerchantApprovalCardState();
}

class _MerchantApprovalCardState extends State<_MerchantApprovalCard> {
  bool _busy = false;

  Future<void> _decide(String decision, {bool promptReason = false}) async {
    String reason = '';
    if (promptReason) {
      final values = await showSafeFieldsDialog(
        context,
        title: decision == 'suspended' ? 'Suspend merchant' : 'Reject merchant',
        confirmLabel: decision == 'suspended' ? 'Suspend' : 'Reject',
        fields: const [
          DialogFieldSpec(
            label: 'Reason (optional)',
            maxLines: 2,
            maxLength: 240,
          ),
        ],
      );
      if (values == null || !mounted) return;
      reason = values.first;
    }
    setState(() => _busy = true);
    try {
      await _functions.httpsCallable('reviewMerchantApplication').call({
        'merchantId': widget.application.id,
        'decision': decision,
        if (reason.isNotEmpty) 'reason': reason,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Merchant marked $decision.')),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message ?? 'Could not update merchant account.'),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update merchant account.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.application.data();
    final status = readString(data['status'], 'pending');
    final storeName = readString(
      data['storeName'],
      readString(data['businessName'], 'Unnamed store'),
    );
    final submittedAt = readTimestamp(data['submittedAt']);
    final reviewReason = readString(
      data['reviewReason'],
      readString(data['reason'], readString(data['reviewNote'])),
    );
    final hours = readString(data['openingHours']);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    storeName,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                StatusPill(
                  label: status.toUpperCase(),
                  color: _accountStatusColor(status),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'UID: ${widget.application.id}',
              style: const TextStyle(color: AppColors.textSubtle, fontSize: 11),
            ),
            if (submittedAt != null || hours.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  [
                    if (submittedAt != null)
                      'Submitted ${formatShortDateTime(submittedAt)}',
                    if (hours.isNotEmpty) hours,
                  ].join(' · '),
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                  ),
                ),
              ),
            if (reviewReason.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Note: $reviewReason',
                  style: const TextStyle(color: AppColors.amber, fontSize: 12),
                ),
              ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (status == 'pending') ...[
                  FilledButton(
                    onPressed: _busy ? null : () => _decide('approved'),
                    child: const Text('Approve'),
                  ),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _decide('rejected', promptReason: true),
                    child: const Text('Reject'),
                  ),
                ] else if (status == 'approved') ...[
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _decide('suspended', promptReason: true),
                    child: const Text('Suspend'),
                  ),
                ] else if (status == 'rejected') ...[
                  const Text(
                    'Rejected — awaits reapplication.',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                  ),
                ] else if (status == 'suspended') ...[
                  FilledButton(
                    onPressed: _busy ? null : () => _decide('approved'),
                    child: const Text('Reinstate'),
                  ),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _decide('rejected', promptReason: true),
                    child: const Text('Reject'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RiderApprovalCard extends StatefulWidget {
  const _RiderApprovalCard({required this.application});

  final QueryDocumentSnapshot<Map<String, dynamic>> application;

  @override
  State<_RiderApprovalCard> createState() => _RiderApprovalCardState();
}

class _RiderApprovalCardState extends State<_RiderApprovalCard> {
  bool _busy = false;

  Future<void> _decide(String decision, {bool promptReason = false}) async {
    String reason = '';
    if (promptReason) {
      final values = await showSafeFieldsDialog(
        context,
        title: decision == 'suspended' ? 'Suspend rider' : 'Reject rider',
        confirmLabel: decision == 'suspended' ? 'Suspend' : 'Reject',
        fields: const [
          DialogFieldSpec(
            label: 'Reason (optional)',
            maxLines: 2,
            maxLength: 240,
          ),
        ],
      );
      if (values == null || !mounted) return;
      reason = values.first;
    }
    setState(() => _busy = true);
    try {
      await _functions.httpsCallable('reviewRiderApplication').call({
        'riderId': widget.application.id,
        'decision': decision,
        if (reason.isNotEmpty) 'reason': reason,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Rider marked $decision.')),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not update rider account.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update rider account.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.application.data();
    final status = readString(data['status'], 'pending');
    final fullName = readString(data['fullName'], 'Unnamed rider');
    final phone = readString(data['phone']);
    final vehicleType = readString(data['vehicleType']);
    final vehicleNumber = readString(data['vehicleNumber']);
    final isOnline = readBool(data['online']) || readBool(data['isOnline']);
    final submittedAt = readTimestamp(data['submittedAt']);
    final reviewReason = readString(
      data['reviewReason'],
      readString(data['reason'], readString(data['reviewNote'])),
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    fullName,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (status == 'approved') ...[
                  StatusPill(
                    label: isOnline ? 'Online' : 'Offline',
                    color: isOnline ? AppColors.emerald : AppColors.textMuted,
                  ),
                  const SizedBox(width: 6),
                ],
                StatusPill(
                  label: status.toUpperCase(),
                  color: _accountStatusColor(status),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'UID: ${widget.application.id}',
              style: const TextStyle(color: AppColors.textSubtle, fontSize: 11),
            ),
            const SizedBox(height: 4),
            Text(
              [
                if (phone.isNotEmpty) phone,
                if (vehicleType.isNotEmpty) vehicleType.toUpperCase(),
                if (vehicleNumber.isNotEmpty) vehicleNumber,
              ].join(' · '),
              style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
            if (submittedAt != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  'Submitted ${formatShortDateTime(submittedAt)}',
                  style: const TextStyle(
                    color: AppColors.textSubtle,
                    fontSize: 11,
                  ),
                ),
              ),
            if (reviewReason.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Note: $reviewReason',
                  style: const TextStyle(color: AppColors.amber, fontSize: 12),
                ),
              ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (status == 'pending') ...[
                  FilledButton(
                    onPressed: _busy ? null : () => _decide('approved'),
                    child: const Text('Approve'),
                  ),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _decide('rejected', promptReason: true),
                    child: const Text('Reject'),
                  ),
                ] else if (status == 'approved') ...[
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _decide('suspended', promptReason: true),
                    child: const Text('Suspend'),
                  ),
                ] else if (status == 'rejected') ...[
                  const Text(
                    'Rejected — awaits reapplication.',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                  ),
                ] else if (status == 'suspended') ...[
                  FilledButton(
                    onPressed: _busy ? null : () => _decide('approved'),
                    child: const Text('Reinstate'),
                  ),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _decide('rejected', promptReason: true),
                    child: const Text('Reject'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StaffRbacTab extends StatefulWidget {
  const _StaffRbacTab({required this.currentUid});

  final String currentUid;

  @override
  State<_StaffRbacTab> createState() => _StaffRbacTabState();
}

class _StaffRbacTabState extends State<_StaffRbacTab>
    with AutomaticKeepAliveClientMixin {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _targetUid = TextEditingController();
  final TextEditingController _merchantId = TextEditingController();
  final TextEditingController _displayName = TextEditingController();
  String _role = 'picker';
  bool _enabled = true;
  bool _submitting = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _targetUid.dispose();
    _merchantId.dispose();
    _displayName.dispose();
    super.dispose();
  }

  Future<void> _submitRole() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final target = _targetUid.text.trim();
    if (_role == 'admin' && !_enabled && target == widget.currentUid) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Revoke your own admin role?'),
          content: const Text(
            'You will immediately lose access to the Admin Console.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: const Text('Revoke'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _submitting = true);
    try {
      await _functions.httpsCallable('setStaffRole').call({
        'targetUid': target,
        'role': _role,
        'enabled': _enabled,
        if (_role == 'picker' && _merchantId.text.trim().isNotEmpty)
          'merchantId': _merchantId.text.trim(),
        if (_displayName.text.trim().isNotEmpty)
          'displayName': _displayName.text.trim(),
      });
      if (!mounted) return;
      _targetUid.clear();
      _merchantId.clear();
      _displayName.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _enabled ? 'Granted $_role role.' : 'Revoked $_role role.',
          ),
        ),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not update role.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update role.')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _quickRevoke(String targetUid, String role) async {
    if (role == 'admin' && targetUid == widget.currentUid) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Revoke your own admin role?'),
          content: const Text(
            'You will lose access to this console immediately.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: const Text('Revoke'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    try {
      await _functions.httpsCallable('setStaffRole').call({
        'targetUid': targetUid,
        'role': role,
        'enabled': false,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Revoked $role access for $targetUid.')),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not revoke role.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not revoke role.')),
      );
    }
  }

  Widget _buildDirectory(String title, String collection, String role) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(title: title),
        const SizedBox(height: 8),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection(collection)
              .limit(50)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return ErrorStateCard(message: 'Could not load $collection.');
            }
            if (!snapshot.hasData) {
              return const LinearProgressIndicator(minHeight: 2);
            }
            final docs = snapshot.data!.docs;
            if (docs.isEmpty) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'No $role accounts found.',
                  style: const TextStyle(color: AppColors.textMuted),
                ),
              );
            }
            return Column(
              children: docs.map((doc) {
                final data = doc.data();
                final status = readString(data['status'], 'inactive');
                final displayName = readString(data['displayName']);
                final merchantId = readString(data['merchantId']);
                final isActive = status == 'active';
                return Card(
                  child: ListTile(
                    title: Text(
                      displayName.isNotEmpty ? displayName : doc.id,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      [
                        if (displayName.isNotEmpty) doc.id,
                        if (merchantId.isNotEmpty) 'Store: $merchantId',
                      ].join('\n'),
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StatusPill(
                          label: status.toUpperCase(),
                          color: _accountStatusColor(status),
                        ),
                        if (isActive) ...[
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: () => _quickRevoke(doc.id, role),
                            child: const Text(
                              'Revoke',
                              style: TextStyle(color: AppColors.coral),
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
        const SizedBox(height: 16),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Grant or revoke staff role',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _targetUid,
                    decoration: const InputDecoration(
                      labelText: 'Target user UID',
                    ),
                    validator: (v) {
                      final trimmed = (v ?? '').trim();
                      if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(trimmed)) {
                        return 'Enter a valid UID.';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: ['picker', 'support', 'admin'].map((r) {
                      return ChoiceChip(
                        label: Text('${r[0].toUpperCase()}${r.substring(1)}'),
                        selected: _role == r,
                        onSelected: (_) => setState(() => _role = r),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_enabled ? 'Enable role' : 'Revoke role'),
                    value: _enabled,
                    activeThumbColor: AppColors.lime,
                    onChanged: (value) => setState(() => _enabled = value),
                  ),
                  if (_role == 'picker' && _enabled) ...[
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _merchantId,
                      decoration: const InputDecoration(
                        labelText: 'Merchant ID (for picker)',
                      ),
                      validator: (v) {
                        if (_role != 'picker' || !_enabled) return null;
                        final trimmed = (v ?? '').trim();
                        if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$')
                            .hasMatch(trimmed)) {
                          return 'Enter a valid merchant ID.';
                        }
                        return null;
                      },
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _displayName,
                    maxLength: 80,
                    decoration: const InputDecoration(
                      labelText: 'Display name (optional)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _submitting ? null : _submitRole,
                      child: Text(
                        _submitting
                            ? 'Updating…'
                            : (_enabled ? 'Grant role' : 'Revoke role'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        _buildDirectory('Pickers', 'picker_accounts', 'picker'),
        _buildDirectory('Support agents', 'support_accounts', 'support'),
        _buildDirectory('Admins', 'admin_accounts', 'admin'),
      ],
    );
  }
}

class _ConfigAndCouponsTab extends StatefulWidget {
  const _ConfigAndCouponsTab();

  @override
  State<_ConfigAndCouponsTab> createState() => _ConfigAndCouponsTabState();
}

class _ConfigAndCouponsTabState extends State<_ConfigAndCouponsTab>
    with AutomaticKeepAliveClientMixin {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _defaultDeliveryFee = TextEditingController();
  final TextEditingController _freeDeliveryThreshold = TextEditingController();
  final TextEditingController _handlingFee = TextEditingController();
  final TextEditingController _smallCartThreshold = TextEditingController();
  final TextEditingController _smallCartFee = TextEditingController();
  final TextEditingController _surgeFee = TextEditingController();
  final TextEditingController _surgeReason = TextEditingController();
  final TextEditingController _basePrepMinutes = TextEditingController();
  final TextEditingController _bannerMessage = TextEditingController();

  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  @override
  void dispose() {
    _defaultDeliveryFee.dispose();
    _freeDeliveryThreshold.dispose();
    _handlingFee.dispose();
    _smallCartThreshold.dispose();
    _smallCartFee.dispose();
    _surgeFee.dispose();
    _surgeReason.dispose();
    _basePrepMinutes.dispose();
    _bannerMessage.dispose();
    super.dispose();
  }

  Future<void> _loadConfig() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final snap = await FirebaseFirestore.instance
          .collection('platform_config')
          .doc('default')
          .get();
      if (!mounted) return;
      final data = readMap(snap.data());
      _defaultDeliveryFee.text = _paiseToRupeeInput(
        readInt(data['defaultDeliveryFeePaise'], 3500),
      );
      _freeDeliveryThreshold.text = _paiseToRupeeInput(
        readInt(data['freeDeliveryThresholdPaise'], 49900),
      );
      _handlingFee.text = _paiseToRupeeInput(
        readInt(data['handlingFeePaise'], 0),
      );
      _smallCartThreshold.text = _paiseToRupeeInput(
        readInt(data['smallCartThresholdPaise'], 0),
      );
      _smallCartFee.text = _paiseToRupeeInput(
        readInt(data['smallCartFeePaise'], 0),
      );
      _surgeFee.text = _paiseToRupeeInput(readInt(data['surgeFeePaise'], 0));
      _surgeReason.text = readString(data['surgeReason']);
      _basePrepMinutes.text = '${readInt(data['basePrepMinutes'], 6)}';
      _bannerMessage.text = readString(data['bannerMessage']);
      setState(() => _loading = false);
    } on FirebaseException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message ?? 'Could not load platform configuration.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load platform configuration.';
      });
    }
  }

  Future<void> _saveConfig() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    try {
      await _functions.httpsCallable('updatePlatformConfig').call({
        'defaultDeliveryFeePaise': _parseRupeesToPaise(
          _defaultDeliveryFee.text,
        )!,
        'freeDeliveryThresholdPaise': _parseRupeesToPaise(
          _freeDeliveryThreshold.text,
        )!,
        'handlingFeePaise': _parseRupeesToPaise(_handlingFee.text)!,
        'smallCartThresholdPaise': _parseRupeesToPaise(
          _smallCartThreshold.text,
        )!,
        'smallCartFeePaise': _parseRupeesToPaise(_smallCartFee.text)!,
        'surgeFeePaise': _parseRupeesToPaise(_surgeFee.text)!,
        'surgeReason': _surgeReason.text.trim(),
        'basePrepMinutes': int.parse(_basePrepMinutes.text.trim()),
        'bannerMessage': _bannerMessage.text.trim(),
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Platform config saved.')),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not save config.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save config.')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openCouponDialog([
    QueryDocumentSnapshot<Map<String, dynamic>>? coupon,
  ]) async {
    final payload = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CouponEditorDialog(coupon: coupon),
    );
    if (payload == null || !mounted) return;
    try {
      await _functions.httpsCallable('upsertCoupon').call(payload);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            coupon == null ? 'Coupon created.' : 'Coupon updated.',
          ),
        ),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not save coupon.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save coupon.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            const Expanded(
              child: SectionHeader(title: 'Platform pricing config'),
            ),
            IconButton(
              tooltip: 'Reload config',
              onPressed: _loading ? null : _loadConfig,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_loading)
          const LinearProgressIndicator(minHeight: 2)
        else if (_error != null)
          ErrorStateCard(message: _error!, onRetry: _loadConfig)
        else
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _formKey,
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _defaultDeliveryFee,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Delivery fee (₹)',
                            ),
                            validator: (v) =>
                                _parseRupeesToPaise(v ?? '') == null
                                    ? 'Invalid'
                                    : null,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextFormField(
                            controller: _freeDeliveryThreshold,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Free delivery above (₹)',
                            ),
                            validator: (v) =>
                                _parseRupeesToPaise(v ?? '') == null
                                    ? 'Invalid'
                                    : null,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _handlingFee,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Handling fee (₹)',
                            ),
                            validator: (v) =>
                                _parseRupeesToPaise(v ?? '') == null
                                    ? 'Invalid'
                                    : null,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextFormField(
                            controller: _basePrepMinutes,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Base prep (mins)',
                            ),
                            validator: (v) {
                              final n = int.tryParse((v ?? '').trim());
                              return n == null || n < 1 || n > 45
                                  ? '1–45'
                                  : null;
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _smallCartThreshold,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Small cart below (₹)',
                            ),
                            validator: (v) =>
                                _parseRupeesToPaise(v ?? '') == null
                                    ? 'Invalid'
                                    : null,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextFormField(
                            controller: _smallCartFee,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Small cart fee (₹)',
                            ),
                            validator: (v) =>
                                _parseRupeesToPaise(v ?? '') == null
                                    ? 'Invalid'
                                    : null,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _surgeFee,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Surge fee (₹)',
                            ),
                            validator: (v) =>
                                _parseRupeesToPaise(v ?? '') == null
                                    ? 'Invalid'
                                    : null,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextFormField(
                            controller: _surgeReason,
                            maxLength: 120,
                            decoration: const InputDecoration(
                              labelText: 'Surge reason',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _bannerMessage,
                      maxLength: 200,
                      decoration: const InputDecoration(
                        labelText: 'Banner message',
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _saving ? null : _saveConfig,
                        child: Text(_saving ? 'Saving…' : 'Save configuration'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        const SizedBox(height: 22),
        Row(
          children: [
            const Expanded(child: SectionHeader(title: 'Coupons')),
            FilledButton.icon(
              onPressed: () => _openCouponDialog(),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('coupons')
              .limit(50)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const ErrorStateCard(message: 'Could not load coupons.');
            }
            if (!snapshot.hasData) {
              return const LinearProgressIndicator(minHeight: 2);
            }
            final docs = snapshot.data!.docs;
            if (docs.isEmpty) {
              return const EmptyStateCard(
                icon: Icons.confirmation_number_outlined,
                title: 'No coupons yet',
                subtitle: 'Create a flat, percent, or free delivery promo code.',
              );
            }
            return Column(
              children: docs
                  .map(
                    (doc) => _CouponCard(
                      coupon: doc,
                      onEdit: () => _openCouponDialog(doc),
                    ),
                  )
                  .toList(),
            );
          },
        ),
      ],
    );
  }
}

class _CouponCard extends StatefulWidget {
  const _CouponCard({required this.coupon, required this.onEdit});

  final QueryDocumentSnapshot<Map<String, dynamic>> coupon;
  final VoidCallback onEdit;

  @override
  State<_CouponCard> createState() => _CouponCardState();
}

class _CouponCardState extends State<_CouponCard> {
  bool _toggling = false;

  Future<void> _toggleActive(bool active) async {
    setState(() => _toggling = true);
    final data = widget.coupon.data();
    final code = readString(data['code'], widget.coupon.id).toUpperCase();
    final type = readString(data['type'], 'flat');
    final minOrderPaise = readInt(data['minOrderPaise']);
    final maxDiscountPaise = readInt(data['maxDiscountPaise']);
    final usageLimit = readInt(data['usageLimit']);
    final dynamic rawValue =
        type == 'percent' ? readDouble(data['value']) : readInt(data['value']);
    try {
      await _functions.httpsCallable('upsertCoupon').call({
        'code': code,
        'type': type,
        'value': type == 'free_delivery' ? 0 : rawValue,
        'active': active,
        if (minOrderPaise > 0) 'minOrderPaise': minOrderPaise,
        if (maxDiscountPaise > 0) 'maxDiscountPaise': maxDiscountPaise,
        if (usageLimit > 0) 'usageLimit': usageLimit,
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not update coupon.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update coupon.')),
      );
    } finally {
      if (mounted) setState(() => _toggling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.coupon.data();
    final code = readString(data['code'], widget.coupon.id);
    final type = readString(data['type'], 'flat');
    final active = readBool(data['active'], false);
    final usedCount = readInt(data['usedCount']);
    final usageLimit = readInt(data['usageLimit']);
    final minOrderPaise = readInt(data['minOrderPaise']);
    final summary = switch (type) {
      'flat' => '${formatPaise(readInt(data['value']))} off',
      'percent' => '${readDouble(data['value']).toStringAsFixed(0)}% off',
      'free_delivery' => 'Free delivery',
      _ => type,
    };

    return Card(
      child: ListTile(
        onTap: widget.onEdit,
        title: Row(
          children: [
            Text(
              code,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(width: 8),
            StatusPill(
              label: summary,
              color: active ? AppColors.lime : AppColors.textMuted,
            ),
          ],
        ),
        subtitle: Text(
          [
            if (minOrderPaise > 0) 'Min ${formatPaise(minOrderPaise)}',
            usageLimit > 0
                ? 'Used $usedCount / $usageLimit'
                : 'Used $usedCount',
          ].join(' · '),
          style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
        ),
        trailing: Switch(
          value: active,
          activeThumbColor: AppColors.lime,
          onChanged: _toggling ? null : _toggleActive,
        ),
      ),
    );
  }
}

class _CouponEditorDialog extends StatefulWidget {
  const _CouponEditorDialog({this.coupon});

  final QueryDocumentSnapshot<Map<String, dynamic>>? coupon;

  @override
  State<_CouponEditorDialog> createState() => _CouponEditorDialogState();
}

class _CouponEditorDialogState extends State<_CouponEditorDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _code;
  late final TextEditingController _value;
  late final TextEditingController _minOrder;
  late final TextEditingController _maxDiscount;
  late final TextEditingController _usageLimit;
  late String _type;
  late bool _active;

  @override
  void initState() {
    super.initState();
    final data = widget.coupon?.data();
    _code = TextEditingController(
      text: readString(data?['code'], widget.coupon?.id ?? ''),
    );
    _type = readString(data?['type'], 'flat');
    if (_type != 'flat' && _type != 'percent' && _type != 'free_delivery') {
      _type = 'flat';
    }
    _value = TextEditingController(
      text: _type == 'flat'
          ? _paiseToRupeeInput(readInt(data?['value'], 0))
          : (_type == 'percent'
              ? '${readDouble(data?['value'], 10)}'
              : '0'),
    );
    final minPaise = readInt(data?['minOrderPaise']);
    _minOrder = TextEditingController(
      text: minPaise > 0 ? _paiseToRupeeInput(minPaise) : '',
    );
    final maxPaise = readInt(data?['maxDiscountPaise']);
    _maxDiscount = TextEditingController(
      text: maxPaise > 0 ? _paiseToRupeeInput(maxPaise) : '',
    );
    final limit = readInt(data?['usageLimit']);
    _usageLimit = TextEditingController(text: limit > 0 ? '$limit' : '');
    _active = readBool(data?['active'], true);
  }

  @override
  void dispose() {
    _code.dispose();
    _value.dispose();
    _minOrder.dispose();
    _maxDiscount.dispose();
    _usageLimit.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final dynamic val = _type == 'flat'
        ? _parseRupeesToPaise(_value.text, allowZero: false)!
        : (_type == 'percent' ? double.parse(_value.text.trim()) : 0);
    final minPaise = _minOrder.text.trim().isEmpty
        ? 0
        : (_parseRupeesToPaise(_minOrder.text) ?? 0);
    final maxPaise = _maxDiscount.text.trim().isEmpty
        ? 0
        : (_parseRupeesToPaise(_maxDiscount.text) ?? 0);
    final usageLimit = int.tryParse(_usageLimit.text.trim()) ?? 0;

    Navigator.of(context).pop(<String, dynamic>{
      'code': _code.text.trim().toUpperCase(),
      'type': _type,
      'value': val,
      'active': _active,
      if (minPaise > 0) 'minOrderPaise': minPaise,
      if (maxPaise > 0) 'maxDiscountPaise': maxPaise,
      if (usageLimit > 0) 'usageLimit': usageLimit,
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.coupon == null ? 'Add coupon' : 'Edit coupon'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _code,
                enabled: widget.coupon == null,
                textCapitalization: TextCapitalization.characters,
                maxLength: 24,
                decoration: const InputDecoration(labelText: 'Code'),
                validator: (v) {
                  final s = (v ?? '').trim().toUpperCase();
                  return RegExp(r'^[A-Z0-9_-]{3,24}$').hasMatch(s)
                      ? null
                      : 'Use 3–24 letters, digits, _ or -.';
                },
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                key: ValueKey<String>(_type),
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Discount type'),
                items: const [
                  DropdownMenuItem(value: 'flat', child: Text('Flat (₹)')),
                  DropdownMenuItem(value: 'percent', child: Text('Percent (%)')),
                  DropdownMenuItem(
                    value: 'free_delivery',
                    child: Text('Free delivery'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _type = value);
                },
              ),
              if (_type != 'free_delivery') ...[
                const SizedBox(height: 8),
                TextFormField(
                  controller: _value,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: _type == 'flat'
                        ? 'Discount amount (₹)'
                        : 'Discount percent (1–100)',
                  ),
                  validator: (v) {
                    if (_type == 'flat') {
                      final p = _parseRupeesToPaise(v ?? '', allowZero: false);
                      return p == null || p <= 0 ? 'Enter amount > 0.' : null;
                    }
                    final d = double.tryParse((v ?? '').trim());
                    return d == null || !d.isFinite || d <= 0 || d > 100
                        ? 'Enter 1 to 100.'
                        : null;
                  },
                ),
              ],
              const SizedBox(height: 8),
              TextFormField(
                controller: _minOrder,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Min order ₹ (opt)',
                ),
                validator: (v) => (v ?? '').trim().isEmpty
                    ? null
                    : (_parseRupeesToPaise(v ?? '') == null
                        ? 'Invalid amount.'
                        : null),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _maxDiscount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Max discount ₹ (opt)',
                ),
                validator: (v) => (v ?? '').trim().isEmpty
                    ? null
                    : (_parseRupeesToPaise(v ?? '') == null
                        ? 'Invalid amount.'
                        : null),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _usageLimit,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Usage limit (opt)',
                ),
                validator: (v) {
                  final s = (v ?? '').trim();
                  if (s.isEmpty) return null;
                  final n = int.tryParse(s);
                  return n == null || n < 1 ? 'Enter >= 1.' : null;
                },
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Active'),
                value: _active,
                activeThumbColor: AppColors.lime,
                onChanged: (v) => setState(() => _active = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}

class _OrdersModerationTab extends StatefulWidget {
  const _OrdersModerationTab();

  @override
  State<_OrdersModerationTab> createState() => _OrdersModerationTabState();
}

class _OrdersModerationTabState extends State<_OrdersModerationTab>
    with AutomaticKeepAliveClientMixin {
  String _orderFilter = 'All';

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final baseQuery = FirebaseFirestore.instance.collection('orders');
    final ordersQuery = _orderFilter == 'All'
        ? baseQuery.orderBy('createdAt', descending: true).limit(50)
        : baseQuery
            .where('status', isEqualTo: _orderFilter)
            .orderBy('createdAt', descending: true)
            .limit(50);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SectionHeader(title: 'Orders & refunds'),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: ['refund_pending', 'failed_delivery', 'All'].map((f) {
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(f == 'All' ? 'All' : orderStatusLabel(f)),
                  selected: _orderFilter == f,
                  onSelected: (_) => setState(() => _orderFilter = f),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 8),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: ordersQuery.snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const ErrorStateCard(message: 'Could not load orders.');
            }
            if (!snapshot.hasData) {
              return const LinearProgressIndicator(minHeight: 2);
            }
            final docs = snapshot.data!.docs;
            if (docs.isEmpty) {
              return const EmptyStateCard(
                icon: Icons.receipt_long_outlined,
                title: 'No orders found',
                subtitle: 'No orders match the selected filter.',
              );
            }
            return Column(
              children: docs
                  .map((doc) => _AdminOrderCard(order: doc))
                  .toList(),
            );
          },
        ),
        const SizedBox(height: 22),
        const SectionHeader(title: 'Product moderation'),
        const SizedBox(height: 8),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('products')
              .limit(50)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const ErrorStateCard(message: 'Could not load products.');
            }
            if (!snapshot.hasData) {
              return const LinearProgressIndicator(minHeight: 2);
            }
            final docs = snapshot.data!.docs;
            if (docs.isEmpty) {
              return const Text(
                'No products found.',
                style: TextStyle(color: AppColors.textMuted),
              );
            }
            return Column(
              children: docs
                  .map((doc) => _AdminProductCard(product: doc))
                  .toList(),
            );
          },
        ),
        const SizedBox(height: 22),
        const SectionHeader(title: 'Open group offers'),
        const SizedBox(height: 8),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('group_offers')
              .where('status', isEqualTo: 'open')
              .orderBy('createdAt', descending: true)
              .limit(30)
              .snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const ErrorStateCard(
                message: 'Could not load group offers.',
              );
            }
            if (!snapshot.hasData) {
              return const LinearProgressIndicator(minHeight: 2);
            }
            final docs = snapshot.data!.docs;
            if (docs.isEmpty) {
              return const Text(
                'No open group offers.',
                style: TextStyle(color: AppColors.textMuted),
              );
            }
            return Column(
              children: docs
                  .map((doc) => _AdminOfferCard(offer: doc))
                  .toList(),
            );
          },
        ),
      ],
    );
  }
}

class _AdminOrderCard extends StatefulWidget {
  const _AdminOrderCard({required this.order});

  final QueryDocumentSnapshot<Map<String, dynamic>> order;

  @override
  State<_AdminOrderCard> createState() => _AdminOrderCardState();
}

class _AdminOrderCardState extends State<_AdminOrderCard> {
  bool _busy = false;

  Future<void> _refund() async {
    final values = await showSafeFieldsDialog(
      context,
      title: 'Process refund',
      subtitle: 'Record a refund decision for order ${widget.order.id}.',
      confirmLabel: 'Process Refund',
      fields: const [
        DialogFieldSpec(
          label: 'Note (optional)',
          maxLines: 2,
          maxLength: 240,
        ),
      ],
    );
    if (values == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await _functions.httpsCallable('adminProcessRefund').call({
        'orderId': widget.order.id,
        if (values.first.isNotEmpty) 'note': values.first,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Refund processed.')),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not process refund.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not process refund.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.order.data();
    final status = readString(data['status'], 'unknown');
    final paymentMethod = readString(data['paymentMethod']);
    final paymentStatus = readString(data['paymentStatus'], 'unknown');
    final total = readInt(data['totalPaise']);
    final createdAt = readTimestamp(data['createdAt']);
    final isOnline =
        paymentMethod == 'demo_online' || paymentMethod == 'razorpay_test';
    final alreadyRefunded = paymentStatus == 'simulated_refund' ||
        paymentStatus == 'test_refunded' ||
        paymentStatus == 'test_refunded_simulated';
    final canRefund = isOnline &&
        !alreadyRefunded &&
        (status == 'refund_pending' ||
            paymentStatus == 'refund_pending' ||
            status == 'failed_delivery');

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    readString(data['productName'], 'Order'),
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                StatusPill(
                  label: orderStatusLabel(status),
                  color: orderStatusColor(status),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              [
                'ID: ${widget.order.id}',
                formatPaise(total),
                if (paymentMethod.isNotEmpty) paymentMethod,
                paymentStatus,
              ].join(' · '),
              style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
            if (createdAt != null)
              Text(
                formatShortDateTime(createdAt),
                style: const TextStyle(
                  color: AppColors.textSubtle,
                  fontSize: 11,
                ),
              ),
            if (canRefund) ...[
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _busy ? null : _refund,
                icon: const Icon(Icons.currency_rupee_rounded, size: 17),
                label: const Text('Process Refund'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AdminProductCard extends StatefulWidget {
  const _AdminProductCard({required this.product});

  final QueryDocumentSnapshot<Map<String, dynamic>> product;

  @override
  State<_AdminProductCard> createState() => _AdminProductCardState();
}

class _AdminProductCardState extends State<_AdminProductCard> {
  bool _busy = false;

  Future<void> _setStatus(String next) async {
    setState(() => _busy = true);
    try {
      await _functions.httpsCallable('adminSetProductStatus').call({
        'productId': widget.product.id,
        'status': next,
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not update product.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update product.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.product.data();
    final isActive = readString(data['status']) == 'active';
    return Card(
      child: ListTile(
        title: Text(
          readString(data['name'], 'Product'),
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          '${formatPaise(readInt(data['pricePaise']))} · Stock ${readInt(data['availableStock'])} · Store ${readString(data['merchantId'])}',
          style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
        ),
        trailing: OutlinedButton(
          onPressed: _busy ? null : () => _setStatus(isActive ? 'paused' : 'active'),
          child: Text(isActive ? 'Pause' : 'Activate'),
        ),
      ),
    );
  }
}

class _AdminOfferCard extends StatefulWidget {
  const _AdminOfferCard({required this.offer});

  final QueryDocumentSnapshot<Map<String, dynamic>> offer;

  @override
  State<_AdminOfferCard> createState() => _AdminOfferCardState();
}

class _AdminOfferCardState extends State<_AdminOfferCard> {
  bool _busy = false;

  Future<void> _forceCancel() async {
    final values = await showSafeFieldsDialog(
      context,
      title: 'Force-cancel offer',
      subtitle: 'Cancels the group offer and releases reserved stock.',
      confirmLabel: 'Cancel Offer',
      fields: const [
        DialogFieldSpec(
          label: 'Reason',
          maxLines: 2,
          maxLength: 200,
          presets: ['Policy violation', 'Merchant request', 'Stock issue'],
        ),
      ],
    );
    if (values == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await _functions.httpsCallable('cancelMerchantGroupOffer').call({
        'offerId': widget.offer.id,
        'reason': values.first,
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not cancel offer.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not cancel offer.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.offer.data();
    return Card(
      child: ListTile(
        title: Text(
          readString(data['productName'], 'Offer'),
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          '${readInt(data['count'])} / ${readInt(data['target'])} joined · ${formatPaise(readInt(data['groupPricePaise']))}',
          style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
        ),
        trailing: OutlinedButton(
          onPressed: _busy ? null : _forceCancel,
          child: const Text('Force Cancel'),
        ),
      ),
    );
  }
}

class _DeletionsTab extends StatefulWidget {
  const _DeletionsTab();

  @override
  State<_DeletionsTab> createState() => _DeletionsTabState();
}

class _DeletionsTabState extends State<_DeletionsTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('deletion_requests')
          .limit(50)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: ErrorStateCard(
              message: 'Could not load deletion requests.',
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snapshot.data!.docs;
        if (docs.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: EmptyStateCard(
              icon: Icons.delete_outline_rounded,
              title: 'No deletion requests',
              subtitle: 'Customer account deletion requests appear here.',
            ),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: docs.length,
          itemBuilder: (context, index) =>
              _DeletionRequestCard(request: docs[index]),
        );
      },
    );
  }
}

class _DeletionRequestCard extends StatefulWidget {
  const _DeletionRequestCard({required this.request});

  final QueryDocumentSnapshot<Map<String, dynamic>> request;

  @override
  State<_DeletionRequestCard> createState() => _DeletionRequestCardState();
}

class _DeletionRequestCardState extends State<_DeletionRequestCard> {
  bool _busy = false;

  Future<void> _process(String decision) async {
    final isComplete = decision == 'completed';
    final values = await showSafeFieldsDialog(
      context,
      title: isComplete
          ? 'Process account deletion?'
          : 'Reject deletion request?',
      subtitle: isComplete
          ? 'This marks the request completed for account ${widget.request.id}.'
          : 'Record why this deletion request is being rejected.',
      confirmLabel: isComplete ? 'Process Deletion' : 'Reject',
      fields: const [
        DialogFieldSpec(
          label: 'Resolution note (optional)',
          maxLines: 2,
          maxLength: 240,
        ),
      ],
    );
    if (values == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await _functions.httpsCallable('processAccountDeletion').call({
        'userId': widget.request.id,
        'decision': decision,
        if (values.first.isNotEmpty) 'note': values.first,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isComplete
                ? 'Deletion request processed.'
                : 'Deletion request rejected.',
          ),
        ),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message ?? 'Could not process deletion request.'),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not process deletion request.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.request.data();
    final status = readString(data['status'], 'pending');
    final requestedAt = readTimestamp(data['requestedAt']);
    final processedAt = readTimestamp(data['processedAt']);
    final note = readString(data['note'], readString(data['reason']));

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.request.id,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                StatusPill(
                  label: status.toUpperCase(),
                  color: _accountStatusColor(status),
                ),
              ],
            ),
            if (requestedAt != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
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
                'Processed ${formatShortDateTime(processedAt)}',
                style: const TextStyle(
                  color: AppColors.textSubtle,
                  fontSize: 11,
                ),
              ),
            if (note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Note: $note',
                  style: const TextStyle(color: AppColors.amber, fontSize: 12),
                ),
              ),
            if (status == 'pending') ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: _busy ? null : () => _process('completed'),
                    child: const Text('Process Deletion'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _process('rejected'),
                    child: const Text('Reject'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AuditTab extends StatefulWidget {
  const _AuditTab();

  @override
  State<_AuditTab> createState() => _AuditTabState();
}

class _AuditTabState extends State<_AuditTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('audit_logs')
          .orderBy('createdAt', descending: true)
          .limit(60)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: ErrorStateCard(message: 'Could not load audit logs.'),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snapshot.data!.docs;
        if (docs.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: EmptyStateCard(
              icon: Icons.history_rounded,
              title: 'No audit events yet',
              subtitle: 'Privileged actions will be recorded here automatically.',
            ),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final data = docs[index].data();
            final actorRole = readString(data['actorRole'], 'system');
            final actorId = readString(data['actorId']);
            final action = readString(data['action'], 'event');
            final targetType = readString(data['targetType']);
            final targetId = readString(data['targetId']);
            final details = readMap(data['details']);
            final createdAt = readTimestamp(data['createdAt']);
            final detailSummary = details.entries
                .map((e) => '${e.key}: ${e.value}')
                .join(' · ');

            return Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        StatusPill(
                          label: actorRole.toUpperCase(),
                          color: switch (actorRole) {
                            'admin' => AppColors.coral,
                            'support' => AppColors.purple,
                            'merchant' => AppColors.amber,
                            'picker' => AppColors.blue,
                            'rider' => AppColors.emerald,
                            _ => AppColors.textMuted,
                          },
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            action,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      [
                        if (actorId.isNotEmpty) 'By: $actorId',
                        if (targetType.isNotEmpty || targetId.isNotEmpty)
                          'Target: $targetType/$targetId',
                      ].join(' · '),
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                    if (detailSummary.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          detailSummary,
                          style: const TextStyle(
                            color: AppColors.textSubtle,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    if (createdAt != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          formatShortDateTime(createdAt),
                          style: const TextStyle(
                            color: AppColors.textSubtle,
                            fontSize: 11,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
