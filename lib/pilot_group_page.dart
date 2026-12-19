import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'product_image.dart';

/// Trusted merchant-backed group offers for the pilot sandbox.
class PilotGroupPage extends StatefulWidget {
  const PilotGroupPage({super.key, this.onOpenOrders});

  final VoidCallback? onOpenOrders;

  @override
  State<PilotGroupPage> createState() => _PilotGroupPageState();
}

class _PilotGroupPageState extends State<PilotGroupPage> {
  String _filter = 'All';
  DateTime _now = DateTime.now();
  Timer? _clockTimer;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _offersSub;
  final Map<String, StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>>
  _memberSubs =
      <String, StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>>{};
  final Map<String, bool> _joinedMap = <String, bool>{};
  final Map<String, bool> _membershipLoaded = <String, bool>{};
  final Map<String, bool> _membershipError = <String, bool>{};
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _offers =
      <QueryDocumentSnapshot<Map<String, dynamic>>>[];
  bool _loading = true;
  String? _error;
  final Set<String> _busyIds = <String>{};

  static const List<String> _filters = <String>[
    'All',
    'Open',
    'Joined',
    'Succeeded',
  ];

  @override
  void initState() {
    super.initState();
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) {
        setState(() => _now = DateTime.now());
      }
    });
    _subscribeOffers();
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _offersSub?.cancel();
    for (final sub in _memberSubs.values) {
      sub.cancel();
    }
    _memberSubs.clear();
    super.dispose();
  }

  void _subscribeOffers() {
    final user = Firebase.apps.isNotEmpty
        ? FirebaseAuth.instance.currentUser
        : null;
    if (user == null) {
      setState(() {
        _loading = false;
        _error = null;
        _offers = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
      });
      return;
    }

    _offersSub?.cancel();
    setState(() {
      _loading = true;
      _error = null;
    });

    _offersSub = FirebaseFirestore.instance
        .collection('group_offers')
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots()
        .listen(
          (snapshot) {
            if (!mounted) return;
            final docs = snapshot.docs;
            _reconcileMembershipSubs(docs, user.uid);
            setState(() {
              _offers = docs;
              _loading = false;
              _error = null;
            });
          },
          onError: (Object _) {
            if (!mounted) return;
            setState(() {
              _loading = false;
              _error = 'Could not load group offers. Please try again.';
            });
          },
        );
  }

  void _reconcileMembershipSubs(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    String uid,
  ) {
    final activeIds = docs.map((d) => d.id).toSet();
    final staleIds = _memberSubs.keys
        .where((id) => !activeIds.contains(id))
        .toList();
    for (final id in staleIds) {
      _memberSubs.remove(id)?.cancel();
      _joinedMap.remove(id);
      _membershipLoaded.remove(id);
      _membershipError.remove(id);
    }

    for (final doc in docs) {
      if (_memberSubs.containsKey(doc.id)) continue;
      _memberSubs[doc.id] = doc.reference
          .collection('members')
          .doc(uid)
          .snapshots()
          .listen(
            (snap) {
              if (!mounted) return;
              setState(() {
                _joinedMap[doc.id] = snap.exists;
                _membershipLoaded[doc.id] = true;
                _membershipError[doc.id] = false;
              });
            },
            onError: (Object _) {
              if (!mounted) return;
              setState(() {
                _membershipLoaded[doc.id] = false;
                _membershipError[doc.id] = true;
              });
            },
          );
    }
  }

  Future<void> _toggleJoin(String offerId, bool joined) async {
    if (_busyIds.contains(offerId)) return;
    setState(() => _busyIds.add(offerId));
    try {
      final functions = FirebaseFunctions.instanceFor(region: 'us-central1');
      await functions
          .httpsCallable(joined ? 'leaveGroupOffer' : 'joinGroupOffer')
          .call(<String, dynamic>{'offerId': offerId});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              joined
                  ? 'You left this group offer.'
                  : 'Joined! Watch the countdown for checkout.',
            ),
          ),
        );
      }
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message ?? 'Unable to update the group.'),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to update the group right now.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(offerId));
    }
  }

  bool _isOfferOpen(Map<String, dynamic> data) {
    final status = readString(data['status']);
    final deadline = readTimestamp(data['deadline']);
    return status == 'open' && deadline != null && deadline.isAfter(_now);
  }

  int _filterCount(String filter) {
    switch (filter) {
      case 'Open':
        return _offers.where((d) => _isOfferOpen(readMap(d.data()))).length;
      case 'Joined':
        return _offers.where((d) => _joinedMap[d.id] == true).length;
      case 'Succeeded':
        return _offers
            .where((d) => readString(readMap(d.data())['status']) == 'succeeded')
            .length;
      default:
        return _offers.length;
    }
  }

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _filteredOffers() {
    return _offers.where((doc) {
      final data = readMap(doc.data());
      switch (_filter) {
        case 'Open':
          return _isOfferOpen(data);
        case 'Joined':
          return _joinedMap[doc.id] == true;
        case 'Succeeded':
          return readString(data['status']) == 'succeeded';
        default:
          return true;
      }
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final user = Firebase.apps.isNotEmpty
        ? FirebaseAuth.instance.currentUser
        : null;
    if (user == null) {
      return const EmptyStateCard(
        icon: Icons.groups_outlined,
        title: 'Sign in for group deals',
        subtitle:
            'Unlock lower prices when you shop together with neighbours.',
      );
    }
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return ErrorStateCard(message: _error!, onRetry: _subscribeOffers);
    }
    if (_offers.isEmpty) {
      return const EmptyStateCard(
        icon: Icons.local_offer_outlined,
        title: 'No group offers yet',
        subtitle:
            'Approved merchants will publish group savings here when drops go live.',
      );
    }

    final filtered = _filteredOffers();

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.bolt_rounded, color: AppColors.lime, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Prices include applicable taxes. When a group reaches its target, open Orders within 24 hours to complete checkout.',
                  style: TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _filters.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final f = _filters[index];
              final selected = _filter == f;
              final count = _filterCount(f);
              return ChoiceChip(
                label: Text('$f ($count)'),
                selected: selected,
                onSelected: (_) => setState(() => _filter = f),
                selectedColor: AppColors.limeMuted,
                side: BorderSide(
                  color: selected ? AppColors.lime : AppColors.border,
                ),
                labelStyle: TextStyle(
                  color: selected ? AppColors.lime : AppColors.textPrimary,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  fontSize: 12,
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 14),
        if (filtered.isEmpty)
          EmptyStateCard(
            icon: Icons.filter_list_off_rounded,
            title: 'No ${_filter.toLowerCase()} offers',
            subtitle: _filter == 'Joined'
                ? 'Join an open group drop to track its progress here.'
                : 'Try switching to All to see every merchant offer.',
            action: OutlinedButton(
              onPressed: () => setState(() => _filter = 'All'),
              child: const Text('Show all offers'),
            ),
          )
        else
          for (final doc in filtered) _buildOfferCard(doc),
      ],
    );
  }

  Widget _buildOfferCard(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final data = readMap(doc.data());
    final productName = readString(data['productName'], 'Group offer');
    final productUnit = readString(data['productUnit']);
    final category = readString(data['category']);
    final terms = readString(data['terms']);
    final status = readString(data['status'], 'closed');
    final target = readInt(data['target']);
    final count = readInt(data['count']);
    final groupPricePaise = readInt(data['groupPricePaise']);
    final regularPricePaise = readInt(data['regularPricePaise']);
    final savingsPct = discountPercent(groupPricePaise, regularPricePaise);
    final deadline = readTimestamp(data['deadline']);
    final open = _isOfferOpen(data);
    final timeLeft = formatDurationLeft(deadline, _now);
    final progress = target > 0 ? (count / target).clamp(0.0, 1.0) : 0.0;
    final joined = _joinedMap[doc.id] == true;
    final hasMembership = _membershipLoaded[doc.id] == true;
    final hasMembershipErr = _membershipError[doc.id] == true;
    final isBusy = _busyIds.contains(doc.id);
    final imagePath = readString(data['imagePath']);
    final sampleAsset = readString(data['sampleAsset']);
    final sampleIcon = readString(data['sampleIcon']);
    final isSucceeded = status == 'succeeded';

    final Color statusColor = switch (status) {
      'open' => open ? AppColors.lime : AppColors.textMuted,
      'succeeded' => AppColors.emerald,
      'expired' => AppColors.coral,
      _ => AppColors.textMuted,
    };
    final String statusLabel = switch (status) {
      'open' => open ? 'Open' : 'Ended',
      'succeeded' => 'Succeeded',
      'expired' => 'Expired',
      _ => status.isEmpty
          ? 'Closed'
          : '${status[0].toUpperCase()}${status.substring(1)}',
    };

    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: isSucceeded && joined
              ? AppColors.emerald.withValues(alpha: 0.6)
              : joined && open
              ? AppColors.lime.withValues(alpha: 0.45)
              : AppColors.border,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Stack(
                  children: [
                    ProductImage(
                      path: imagePath.isEmpty ? null : imagePath,
                      sampleAsset: sampleAsset.isEmpty ? null : sampleAsset,
                      sampleIcon: sampleIcon.isEmpty ? null : sampleIcon,
                      size: 76,
                      borderRadius: 14,
                      semanticLabel: productName,
                    ),
                    if (savingsPct > 0)
                      Positioned(
                        top: 4,
                        left: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.emerald,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '$savingsPct% OFF',
                            style: const TextStyle(
                              color: AppColors.bg,
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          StatusPill(label: statusLabel, color: statusColor),
                          if (joined)
                            const StatusPill(
                              label: 'Joined',
                              color: AppColors.blue,
                              icon: Icons.check_rounded,
                            ),
                          if (category.isNotEmpty)
                            StatusPill(
                              label: shortCategoryLabel(category),
                              color: AppColors.textMuted,
                              icon: categoryIcon(category),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        productName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      if (productUnit.isNotEmpty)
                        Text(
                          productUnit,
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Text(
                            formatPaise(groupPricePaise),
                            style: const TextStyle(
                              color: AppColors.lime,
                              fontSize: 19,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          if (regularPricePaise > groupPricePaise) ...[
                            const SizedBox(width: 8),
                            Text(
                              formatPaise(regularPricePaise),
                              style: const TextStyle(
                                color: AppColors.textSubtle,
                                fontSize: 13,
                                decoration: TextDecoration.lineThrough,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Text(
                  target > 0
                      ? '$count / $target shoppers'
                      : '$count shoppers',
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                if (deadline != null && timeLeft.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.timer_outlined,
                        size: 14,
                        color: open ? AppColors.amber : AppColors.textSubtle,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        open ? '$timeLeft left' : timeLeft,
                        style: TextStyle(
                          color: open ? AppColors.amber : AppColors.textSubtle,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                color: isSucceeded ? AppColors.emerald : AppColors.lime,
                backgroundColor: AppColors.cardElevated,
              ),
            ),
            if (deadline != null) ...[
              const SizedBox(height: 6),
              Text(
                'Closes ${formatShortDateTime(deadline)}',
                style: const TextStyle(
                  color: AppColors.textSubtle,
                  fontSize: 11,
                ),
              ),
            ],
            if (terms.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                terms,
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ],
            if (hasMembershipErr) ...[
              const SizedBox(height: 8),
              const Text(
                'Could not check your membership. Please try again.',
                style: TextStyle(color: AppColors.amber, fontSize: 12),
              ),
            ],
            if (joined && open) ...[
              const SizedBox(height: 8),
              const Text(
                'You joined. Waiting for other shoppers to unlock the group price.',
                style: TextStyle(color: AppColors.textMuted, fontSize: 12),
              ),
            ],
            if (isSucceeded && joined) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.emerald.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.emerald.withValues(alpha: 0.4),
                  ),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.celebration_outlined,
                      size: 18,
                      color: AppColors.emerald,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Group succeeded! Open Orders to complete checkout.',
                        style: TextStyle(
                          color: AppColors.emerald,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (isSucceeded && widget.onOpenOrders != null)
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: widget.onOpenOrders,
                  icon: const Icon(Icons.shopping_cart_checkout_rounded, size: 18),
                  label: const Text('Open checkout'),
                ),
              )
            else
              SizedBox(
                width: double.infinity,
                child: joined && open
                    ? OutlinedButton(
                        onPressed: hasMembership && !isBusy
                            ? () => _toggleJoin(doc.id, true)
                            : null,
                        child: Text(isBusy ? 'Updating…' : 'Leave group'),
                      )
                    : FilledButton(
                        onPressed: open && hasMembership && !isBusy
                            ? () => _toggleJoin(doc.id, joined)
                            : null,
                        child: Text(
                          isBusy
                              ? 'Updating…'
                              : open
                              ? 'Join group'
                              : isSucceeded
                              ? 'Group succeeded'
                              : 'Offer closed',
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}
