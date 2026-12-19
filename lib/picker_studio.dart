import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';

class PickerStudio extends StatefulWidget {
  const PickerStudio({
    super.key,
    required this.merchantId,
    this.embedded = false,
  });

  final String merchantId;
  final bool embedded;

  @override
  State<PickerStudio> createState() => _PickerStudioState();
}

class _PickerStudioState extends State<PickerStudio> {
  static const Set<String> _queueStatuses = <String>{
    'accepted',
    'picking',
    'ready_for_pickup',
  };

  final FirebaseFunctions _functions = FirebaseFunctions.instanceFor(
    region: 'us-central1',
  );
  final Set<String> _busyKeys = <String>{};

  String _filter = 'active';
  int _streamNonce = 0;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _ordersStream;
  String _subscribedMerchantId = '';
  int _subscribedNonce = -1;

  Stream<QuerySnapshot<Map<String, dynamic>>> _ordersStreamFor(
    String merchantId,
  ) {
    if (_ordersStream == null ||
        _subscribedMerchantId != merchantId ||
        _subscribedNonce != _streamNonce) {
      _subscribedMerchantId = merchantId;
      _subscribedNonce = _streamNonce;
      _ordersStream = FirebaseFirestore.instance
          .collection('orders')
          .where('merchantId', isEqualTo: merchantId)
          .limit(60)
          .snapshots();
    }
    return _ordersStream!;
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.coral.withValues(alpha: 0.92) : null,
      ),
    );
  }

  String _errorMessage(Object error, String fallback) {
    if (error is FirebaseFunctionsException) {
      final msg = error.message?.trim() ?? '';
      if (msg.isNotEmpty) return msg;
    }
    if (error is FirebaseException) {
      final msg = error.message?.trim() ?? '';
      if (msg.isNotEmpty) return msg;
    }
    return fallback;
  }

  Future<void> _runPickerAction({
    required String busyKey,
    required Map<String, dynamic> payload,
    required String successMessage,
  }) async {
    if (_busyKeys.contains(busyKey)) return;
    setState(() => _busyKeys.add(busyKey));
    try {
      await _functions.httpsCallable('pickerOrderAction').call(payload);
      if (!mounted) return;
      _showSnack(successMessage);
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        _errorMessage(error, 'Could not update the order. Please try again.'),
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _busyKeys.remove(busyKey));
      }
    }
  }

  Future<void> _startPicking(String orderId) async {
    await _runPickerAction(
      busyKey: 'order:$orderId',
      payload: <String, dynamic>{
        'orderId': orderId,
        'action': 'start_pick',
      },
      successMessage: 'Order moved to picking.',
    );
  }

  Future<void> _toggleItem({
    required String orderId,
    required String productId,
    required bool packed,
  }) async {
    await _runPickerAction(
      busyKey: 'item:$orderId:$productId',
      payload: <String, dynamic>{
        'orderId': orderId,
        'action': 'toggle_item',
        'productId': productId,
        'packed': packed,
      },
      successMessage: packed ? 'Item marked packed.' : 'Item unpacked.',
    );
  }

  Future<void> _flagSubstitution({
    required String orderId,
    required List<_PickerLineItem> items,
    String initialProductId = '',
  }) async {
    final presets = <String>{
      for (final item in items)
        if (item.productId.isNotEmpty) item.productId,
    }.take(6).toList(growable: false);
    final result = await showSafeFieldsDialog(
      context,
      title: 'Flag Substitution',
      subtitle: 'Record the item ID and substitution or out-of-stock note.',
      confirmLabel: 'Save Note',
      fields: [
        DialogFieldSpec(
          label: 'Product ID',
          initialValue: initialProductId.isNotEmpty
              ? initialProductId
              : (presets.isNotEmpty ? presets.first : ''),
          hint: 'Select or enter product ID',
          maxLength: 120,
          presets: presets,
          validator: (value) {
            if ((value ?? '').trim().isEmpty) {
              return 'Enter a product ID.';
            }
            return null;
          },
        ),
        DialogFieldSpec(
          label: 'Substitution note',
          hint: 'e.g. Brand out of stock, packed similar variant',
          maxLines: 3,
          maxLength: 300,
          presets: const <String>[
            'Out of stock — packed similar brand',
            'Pack size updated with same value',
            'Short qty — inform customer',
          ],
          validator: (value) {
            if ((value ?? '').trim().length < 3) {
              return 'Enter at least 3 characters.';
            }
            return null;
          },
        ),
      ],
    );
    if (result == null || !mounted) return;
    final productId = result[0].trim();
    final note = result[1].trim();
    await _runPickerAction(
      busyKey: 'order:$orderId',
      payload: <String, dynamic>{
        'orderId': orderId,
        'action': 'flag_substitution',
        'productId': productId,
        'note': note,
      },
      successMessage: 'Substitution note saved.',
    );
  }

  Future<void> _completePack(String orderId, int unpackedCount) async {
    final subtitle = unpackedCount > 0
        ? '$unpackedCount item(s) are still unchecked. Enter an optional bag code to seal and mark ready for rider pickup.'
        : 'All items checked. Enter an optional bag code to seal the bag for rider pickup.';
    final result = await showSafeFieldsDialog(
      context,
      title: 'Seal Bag & Mark Ready',
      subtitle: subtitle,
      confirmLabel: 'Mark Ready',
      fields: const [
        DialogFieldSpec(
          label: 'Bag code (optional)',
          hint: 'e.g. BAG-104',
          maxLength: 32,
          textCapitalization: TextCapitalization.characters,
        ),
      ],
    );
    if (result == null || !mounted) return;
    final bagCode = result[0].trim();
    await _runPickerAction(
      busyKey: 'order:$orderId',
      payload: <String, dynamic>{
        'orderId': orderId,
        'action': 'complete_pack',
        'bagCode': bagCode,
      },
      successMessage: 'Bag sealed and ready for pickup.',
    );
  }

  List<_PickerLineItem> _extractOrderItems(Map<String, dynamic> data) {
    final rawItems = readList(data['items']);
    final packedMap = data['packedItems'] is Map
        ? readMap(data['packedItems'])
        : <String, dynamic>{};
    final packedList = <String>{
      if (data['packedItems'] is List)
        for (final entry in readList(data['packedItems']))
          if (entry is String && entry.trim().isNotEmpty) entry.trim(),
      for (final entry in readList(data['packedProductIds']))
        if (entry is String && entry.trim().isNotEmpty) entry.trim(),
    };

    final items = <_PickerLineItem>[];
    if (rawItems.isNotEmpty) {
      for (var i = 0; i < rawItems.length; i++) {
        final itemMap = readMap(rawItems[i]);
        final productId = readString(
          itemMap['productId'],
          readString(itemMap['id'], 'item-$i'),
        );
        final name = readString(
          itemMap['name'],
          readString(itemMap['productName'], 'Order item'),
        );
        final unit = readString(itemMap['unit']);
        final quantity = readInt(itemMap['quantity'], 1);
        final packed = packedMap.containsKey(productId)
            ? readBool(packedMap[productId])
            : packedList.contains(productId) || readBool(itemMap['packed']);
        items.add(
          _PickerLineItem(
            productId: productId,
            name: name,
            unit: unit,
            quantity: quantity > 0 ? quantity : 1,
            packed: packed,
          ),
        );
      }
      return items;
    }

    final groupProductName = readString(data['productName']);
    final groupProductId = readString(data['productId']);
    if (groupProductName.isNotEmpty || groupProductId.isNotEmpty) {
      final productId = groupProductId.isNotEmpty ? groupProductId : 'group-item';
      final packed = packedMap.containsKey(productId)
          ? readBool(packedMap[productId])
          : packedList.contains(productId) || readBool(data['packed']);
      items.add(
        _PickerLineItem(
          productId: productId,
          name: groupProductName.isNotEmpty ? groupProductName : 'Group deal item',
          unit: readString(data['unit']),
          quantity: 1,
          packed: packed,
        ),
      );
    }
    return items;
  }

  List<_SubNote> _extractSubstitutionNotes(Object? raw) {
    final notes = <_SubNote>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is String && entry.trim().isNotEmpty) {
          notes.add(_SubNote(productId: '', note: entry.trim()));
        } else if (entry is Map) {
          final map = readMap(entry);
          final note = readString(map['note'], readString(map['message'])).trim();
          if (note.isEmpty) continue;
          notes.add(
            _SubNote(
              productId: readString(map['productId']),
              note: note,
              createdAt: readTimestamp(map['createdAt']),
            ),
          );
        }
      }
    } else if (raw is Map) {
      final map = readMap(raw);
      for (final entry in map.entries) {
        if (entry.value is String) {
          final text = (entry.value as String).trim();
          if (text.isNotEmpty) {
            notes.add(_SubNote(productId: entry.key, note: text));
          }
        } else if (entry.value is Map) {
          final inner = readMap(entry.value);
          final text = readString(inner['note'], readString(inner['message'])).trim();
          if (text.isNotEmpty) {
            notes.add(
              _SubNote(
                productId: entry.key,
                note: text,
                createdAt: readTimestamp(inner['createdAt']),
              ),
            );
          }
        }
      }
    }
    return notes;
  }

  String _orderTail(String id) {
    final upper = id.trim().toUpperCase();
    if (upper.length <= 6) return upper;
    return upper.substring(upper.length - 6);
  }

  Widget _buildBody() {
    final merchantId = widget.merchantId.trim();
    if (merchantId.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: EmptyStateCard(
          icon: Icons.storefront_outlined,
          title: 'No store assigned',
          subtitle:
              'Your picker account is not linked to an active store yet. Contact your store owner or admin.',
        ),
      );
    }

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      key: ValueKey<String>('picker-$merchantId-$_streamNonce'),
      stream: _ordersStreamFor(merchantId),
      builder: (context, snapshot) {
        final streamError = snapshot.error;
        if (streamError != null) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: ErrorStateCard(
              message: _errorMessage(
                streamError,
                'Could not load the picking queue. Check your picker permissions and try again.',
              ),
              onRetry: () => setState(() => _streamNonce++),
            ),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final docs = snapshot.data?.docs ??
            const <QueryDocumentSnapshot<Map<String, dynamic>>>[];

        final queueDocs = docs.where((doc) {
          final status = readString(doc.data()['status']).toLowerCase();
          return _queueStatuses.contains(status);
        }).toList();

        // FIFO sorting so oldest (most SLA-urgent) orders appear first.
        queueDocs.sort((a, b) {
          final aTime = readTimestamp(a.data()['createdAt']);
          final bTime = readTimestamp(b.data()['createdAt']);
          if (aTime == null && bTime == null) return 0;
          if (aTime == null) return 1;
          if (bTime == null) return -1;
          return aTime.compareTo(bTime);
        });

        var toPickCount = 0;
        var pickingCount = 0;
        var readyCount = 0;
        var totalItems = 0;

        for (final doc in queueDocs) {
          final data = doc.data();
          final status = readString(data['status']).toLowerCase();
          if (status == 'accepted') toPickCount++;
          if (status == 'picking') pickingCount++;
          if (status == 'ready_for_pickup') readyCount++;
          final items = _extractOrderItems(data);
          for (final item in items) {
            totalItems += item.quantity;
          }
        }

        final filteredDocs = queueDocs.where((doc) {
          if (_filter == 'active') return true;
          return readString(doc.data()['status']).toLowerCase() == _filter;
        }).toList();

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            Row(
              children: [
                Expanded(
                  child: KpiTile(
                    label: 'To Pick',
                    value: '$toPickCount',
                    icon: Icons.inbox_outlined,
                    accent: AppColors.amber,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KpiTile(
                    label: 'Picking',
                    value: '$pickingCount',
                    icon: Icons.checklist_rounded,
                    accent: AppColors.blue,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: KpiTile(
                    label: 'Ready',
                    value: '$readyCount',
                    icon: Icons.shopping_bag_outlined,
                    accent: AppColors.emerald,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KpiTile(
                    label: 'Total Items',
                    value: '$totalItems',
                    icon: Icons.inventory_2_outlined,
                    accent: AppColors.lime,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ChoiceChip(
                    label: Text('Active Queue (${queueDocs.length})'),
                    selected: _filter == 'active',
                    onSelected: (_) => setState(() => _filter = 'active'),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text('Picking ($pickingCount)'),
                    selected: _filter == 'picking',
                    onSelected: (_) => setState(() => _filter = 'picking'),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text('Ready for Pickup ($readyCount)'),
                    selected: _filter == 'ready_for_pickup',
                    onSelected: (_) =>
                        setState(() => _filter = 'ready_for_pickup'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            const SectionHeader(title: 'FIFO Pick Queue'),
            const SizedBox(height: 8),
            if (filteredDocs.isEmpty)
              EmptyStateCard(
                icon: Icons.inventory_2_outlined,
                title: _filter == 'active'
                    ? 'Queue is clear'
                    : 'No orders in this filter',
                subtitle: _filter == 'active'
                    ? 'Accepted store orders will appear here automatically in FIFO order.'
                    : 'Switch back to Active Queue to view other orders.',
              )
            else
              for (final doc in filteredDocs) _buildOrderCard(doc),
          ],
        );
      },
    );
  }

  Widget _buildOrderCard(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final orderId = doc.id;
    final data = doc.data();
    final status = readString(data['status']).toLowerCase();
    final createdAt = readTimestamp(data['createdAt']);
    final bagCode = readString(data['bagCode']);
    final recipient = readString(
      data['recipient'],
      readString(data['customerName']),
    );
    final items = _extractOrderItems(data);
    final notes = _extractSubstitutionNotes(data['substitutionNotes']);
    final packedCount = items.where((item) => item.packed).length;
    final unpackedCount = items.length - packedCount;
    final progress = items.isEmpty ? 0.0 : packedCount / items.length;
    final isOrderBusy = _busyKeys.contains('order:$orderId');
    final canEditItems = status == 'accepted' || status == 'picking';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '#${_orderTail(orderId)}',
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.3,
                            ),
                          ),
                          StatusPill(
                            label: orderStatusLabel(status),
                            color: orderStatusColor(status),
                          ),
                          _ElapsedSlaBadge(createdAt: createdAt),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        recipient.isNotEmpty
                            ? '$recipient · ${items.length} line item(s)'
                            : '${items.length} line item(s)',
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                if (bagCode.isNotEmpty)
                  StatusPill(
                    label: bagCode,
                    color: AppColors.purple,
                    icon: Icons.shopping_bag_outlined,
                  ),
              ],
            ),
            if (status == 'ready_for_pickup') ...[
              const SizedBox(height: 12),
              _PickupCodeBadge(orderId: orderId),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 6,
                      backgroundColor: AppColors.cardElevated,
                      color: packedCount == items.length && items.isNotEmpty
                          ? AppColors.emerald
                          : AppColors.lime,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '$packedCount/${items.length} packed',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: items.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        'No line items found on this order.',
                        style: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12,
                        ),
                      ),
                    )
                  : Column(
                      children: [
                        for (var i = 0; i < items.length; i++) ...[
                          _buildItemRow(
                            orderId: orderId,
                            items: items,
                            item: items[i],
                            enabled: canEditItems && !isOrderBusy,
                          ),
                          if (i < items.length - 1) const Divider(height: 1),
                        ],
                      ],
                    ),
            ),
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.amber.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.amber.withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(
                          Icons.swap_horiz_rounded,
                          size: 14,
                          color: AppColors.amber,
                        ),
                        SizedBox(width: 5),
                        Text(
                          'Substitution Notes',
                          style: TextStyle(
                            color: AppColors.amber,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    for (final note in notes)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(
                          note.productId.isNotEmpty
                              ? '• [${note.productId}] ${note.note}'
                              : '• ${note.note}',
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (canEditItems) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (status == 'accepted')
                    FilledButton.icon(
                      onPressed: isOrderBusy ? null : () => _startPicking(orderId),
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text(isOrderBusy ? 'Working…' : 'Start Picking'),
                    ),
                  OutlinedButton.icon(
                    onPressed: isOrderBusy
                        ? null
                        : () => _flagSubstitution(
                              orderId: orderId,
                              items: items,
                            ),
                    icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                    label: const Text('Flag Substitution'),
                  ),
                  FilledButton.icon(
                    onPressed: isOrderBusy
                        ? null
                        : () => _completePack(orderId, unpackedCount),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.emerald,
                      foregroundColor: AppColors.bg,
                    ),
                    icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                    label: const Text('Seal Bag & Ready'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildItemRow({
    required String orderId,
    required List<_PickerLineItem> items,
    required _PickerLineItem item,
    required bool enabled,
  }) {
    final itemBusy = _busyKeys.contains('item:$orderId:${item.productId}');
    final subtitleParts = <String>[
      if (item.unit.isNotEmpty) item.unit,
      'Qty ${item.quantity}',
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(
        children: [
          if (itemBusy)
            const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            Checkbox(
              value: item.packed,
              onChanged: enabled
                  ? (checked) => _toggleItem(
                        orderId: orderId,
                        productId: item.productId,
                        packed: checked ?? false,
                      )
                  : null,
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  style: TextStyle(
                    color: item.packed
                        ? AppColors.textMuted
                        : AppColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    decoration:
                        item.packed ? TextDecoration.lineThrough : null,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitleParts.join(' · '),
                  style: const TextStyle(
                    color: AppColors.textSubtle,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          if (enabled)
            IconButton(
              tooltip: 'Flag substitution for this item',
              onPressed: itemBusy
                  ? null
                  : () => _flagSubstitution(
                        orderId: orderId,
                        items: items,
                        initialProductId: item.productId,
                      ),
              icon: const Icon(
                Icons.swap_horiz_rounded,
                size: 18,
                color: AppColors.amber,
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = _buildBody();
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(title: const Text('Picker Workbench')),
      body: SafeArea(child: body),
    );
  }
}

class _ElapsedSlaBadge extends StatefulWidget {
  const _ElapsedSlaBadge({required this.createdAt});

  final DateTime? createdAt;

  @override
  State<_ElapsedSlaBadge> createState() => _ElapsedSlaBadgeState();
}

class _ElapsedSlaBadgeState extends State<_ElapsedSlaBadge> {
  DateTime _now = DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _now = DateTime.now());
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _formatElapsed(DateTime? createdAt) {
    if (createdAt == null) return '--:--';
    final diff = _now.difference(createdAt);
    final totalSeconds = diff.inSeconds < 0 ? 0 : diff.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    if (hours > 0) {
      return '${hours}h ${minutes.toString().padLeft(2, '0')}m';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  Color _slaColor(DateTime? createdAt) {
    if (createdAt == null) return AppColors.textMuted;
    final minutes = _now.difference(createdAt).inMinutes;
    if (minutes < 3) return AppColors.emerald;
    if (minutes < 7) return AppColors.amber;
    return AppColors.coral;
  }

  @override
  Widget build(BuildContext context) {
    final tint = _slaColor(widget.createdAt);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tint.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.timer_outlined, size: 12, color: tint),
          const SizedBox(width: 4),
          Text(
            _formatElapsed(widget.createdAt),
            style: TextStyle(
              color: tint,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _PickupCodeBadge extends StatefulWidget {
  const _PickupCodeBadge({required this.orderId});

  final String orderId;

  @override
  State<_PickupCodeBadge> createState() => _PickupCodeBadgeState();
}

class _PickupCodeBadgeState extends State<_PickupCodeBadge> {
  late Stream<DocumentSnapshot<Map<String, dynamic>>> _codeStream;

  @override
  void initState() {
    super.initState();
    _codeStream = _buildStream(widget.orderId);
  }

  @override
  void didUpdateWidget(covariant _PickupCodeBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.orderId != widget.orderId) {
      _codeStream = _buildStream(widget.orderId);
    }
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> _buildStream(String orderId) {
    return FirebaseFirestore.instance
        .collection('order_pickup_codes')
        .doc(orderId)
        .snapshots();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _codeStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.coral.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppColors.coral.withValues(alpha: 0.35),
              ),
            ),
            child: const Row(
              children: [
                Icon(Icons.error_outline_rounded, size: 16, color: AppColors.coral),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Pickup code unavailable (permission error).',
                    style: TextStyle(
                      color: AppColors.coral,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        final data = snapshot.data?.data();
        final code = readString(data?['pickupCode'], readString(data?['code']));
        final loading = snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData;

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.limeMuted,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.lime.withValues(alpha: 0.5)),
          ),
          child: Row(
            children: [
              const Icon(Icons.pin_outlined, color: AppColors.lime, size: 22),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Rider Pickup Code',
                      style: TextStyle(
                        color: AppColors.lime,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Share with the assigned rider at handoff',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                loading ? '····' : (code.isNotEmpty ? code : '----'),
                style: const TextStyle(
                  color: AppColors.lime,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 4,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PickerLineItem {
  const _PickerLineItem({
    required this.productId,
    required this.name,
    required this.unit,
    required this.quantity,
    required this.packed,
  });

  final String productId;
  final String name;
  final String unit;
  final int quantity;
  final bool packed;
}

class _SubNote {
  const _SubNote({
    required this.productId,
    required this.note,
    this.createdAt,
  });

  final String productId;
  final String note;
  final DateTime? createdAt;
}
