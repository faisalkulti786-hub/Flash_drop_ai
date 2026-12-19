import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  bool _markingAll = false;

  FirebaseFunctions get _functions =>
      FirebaseFunctions.instanceFor(region: 'us-central1');

  String _resolveCategory(Map<String, dynamic> data) {
    final explicit = readString(
      data['category'],
      readString(data['type']),
    ).trim().toLowerCase();
    if (explicit.isNotEmpty) return explicit;
    final haystack =
        '${readString(data['title'])} ${readString(data['body'])}'
            .toLowerCase();
    if (haystack.contains('group') || haystack.contains('drop')) return 'group';
    if (haystack.contains('rider') ||
        haystack.contains('deliver') ||
        haystack.contains('out for')) {
      return 'delivery';
    }
    if (haystack.contains('order') || haystack.contains('payment')) {
      return 'order';
    }
    if (haystack.contains('ticket') || haystack.contains('support')) {
      return 'support';
    }
    if (haystack.contains('account') ||
        haystack.contains('merchant') ||
        haystack.contains('approved') ||
        haystack.contains('deletion')) {
      return 'account';
    }
    return 'general';
  }

  IconData _categoryIcon(String category) {
    switch (category) {
      case 'group':
        return Icons.groups_outlined;
      case 'order':
        return Icons.receipt_long_outlined;
      case 'support':
        return Icons.support_agent_outlined;
      case 'account':
        return Icons.verified_user_outlined;
      case 'delivery':
        return Icons.delivery_dining_outlined;
      default:
        return Icons.notifications_outlined;
    }
  }

  Color _categoryColor(String category) {
    switch (category) {
      case 'group':
        return AppColors.purple;
      case 'order':
        return AppColors.lime;
      case 'support':
        return AppColors.blue;
      case 'account':
        return AppColors.amber;
      case 'delivery':
        return AppColors.emerald;
      default:
        return AppColors.lime;
    }
  }

  Future<void> _markOneRead(String notificationId) async {
    try {
      await _functions.httpsCallable('markNotificationRead').call({
        'notificationId': notificationId,
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not mark update as read.')),
      );
    }
  }

  Future<void> _markAllRead(List<String> unreadIds) async {
    if (_markingAll || unreadIds.isEmpty) return;
    setState(() => _markingAll = true);
    try {
      await _functions.httpsCallable('markAllNotificationsRead').call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('All updates marked as read.')),
      );
    } on FirebaseFunctionsException catch (e) {
      if (e.code == 'unimplemented' || e.code == 'not-found') {
        var failed = 0;
        for (final id in unreadIds) {
          try {
            await _functions.httpsCallable('markNotificationRead').call({
              'notificationId': id,
            });
          } on FirebaseFunctionsException {
            failed++;
          }
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              failed == 0
                  ? 'All updates marked as read.'
                  : 'Marked ${unreadIds.length - failed} read ($failed failed).',
            ),
          ),
        );
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message ?? 'Could not mark all updates as read.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Updates')),
        body: const Padding(
          padding: EdgeInsets.all(20),
          child: EmptyStateCard(
            icon: Icons.notifications_off_outlined,
            title: 'Sign in required',
            subtitle: 'Sign in to view your order and account updates.',
          ),
        ),
      );
    }

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('notifications')
          .orderBy('createdAt', descending: true)
          .limit(50)
          .snapshots(),
      builder: (context, snapshot) {
        final docs = snapshot.data?.docs ?? const [];
        final unreadIds = docs
            .where((doc) => !readBool(readMap(doc.data())['read']))
            .map((doc) => doc.id)
            .toList();

        return Scaffold(
          appBar: AppBar(
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Updates'),
                if (unreadIds.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  StatusPill(
                    label: '${unreadIds.length} new',
                    color: AppColors.lime,
                  ),
                ],
              ],
            ),
            actions: [
              if (unreadIds.isNotEmpty)
                TextButton.icon(
                  onPressed: _markingAll ? null : () => _markAllRead(unreadIds),
                  icon: _markingAll
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.done_all_rounded, size: 18),
                  label: const Text('Mark all read'),
                ),
            ],
          ),
          body: Builder(
            builder: (context) {
              if (snapshot.hasError) {
                return const Padding(
                  padding: EdgeInsets.all(20),
                  child: ErrorStateCard(message: 'Could not load updates.'),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              if (docs.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(20),
                  child: EmptyStateCard(
                    icon: Icons.notifications_none_rounded,
                    title: 'No updates yet',
                    subtitle:
                        'Order alerts, group drop status, and support replies will appear here.',
                  ),
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                itemCount: docs.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final doc = docs[index];
                  final data = readMap(doc.data());
                  final isRead = readBool(data['read']);
                  final category = _resolveCategory(data);
                  final accent = _categoryColor(category);
                  final title = readString(data['title'], 'Update');
                  final body = readString(data['body']);
                  final createdAt = formatShortDateTime(
                    readTimestamp(data['createdAt']),
                  );

                  return Card(
                    margin: EdgeInsets.zero,
                    color: isRead ? AppColors.surface : AppColors.card,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(
                        color: isRead
                            ? AppColors.border
                            : accent.withValues(alpha: 0.45),
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: isRead ? null : () => _markOneRead(doc.id),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: accent.withValues(
                                  alpha: isRead ? 0.08 : 0.16,
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                _categoryIcon(category),
                                color: isRead ? AppColors.textSubtle : accent,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          title,
                                          style: TextStyle(
                                            color: isRead
                                                ? AppColors.textMuted
                                                : AppColors.textPrimary,
                                            fontWeight: isRead
                                                ? FontWeight.w600
                                                : FontWeight.w800,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ),
                                      if (!isRead)
                                        Container(
                                          width: 8,
                                          height: 8,
                                          margin: const EdgeInsets.only(
                                            left: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: accent,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                    ],
                                  ),
                                  if (body.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      body,
                                      style: const TextStyle(
                                        color: AppColors.textMuted,
                                        fontSize: 13,
                                        height: 1.35,
                                      ),
                                    ),
                                  ],
                                  if (createdAt.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      createdAt,
                                      style: const TextStyle(
                                        color: AppColors.textSubtle,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        );
      },
    );
  }
}
