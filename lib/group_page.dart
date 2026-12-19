import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';

class GroupPage extends StatefulWidget {
  const GroupPage({super.key});

  @override
  State<GroupPage> createState() => _GroupPageState();
}

class _GroupPageState extends State<GroupPage> {
  bool _creating = false;
  final Set<String> _busyGroupIds = <String>{};
  Stream<QuerySnapshot<Map<String, dynamic>>>? _groupsStream;

  Stream<QuerySnapshot<Map<String, dynamic>>> _stream() {
    return _groupsStream ??= FirebaseFirestore.instance
        .collection('groups')
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots();
  }

  void _retry() {
    setState(() {
      _groupsStream = FirebaseFirestore.instance
          .collection('groups')
          .orderBy('createdAt', descending: true)
          .limit(50)
          .snapshots();
    });
  }

  Future<void> _createGroup() async {
    final user = Firebase.apps.isNotEmpty
        ? FirebaseAuth.instance.currentUser
        : null;
    if (user == null || _creating) return;

    final values = await showSafeFieldsDialog(
      context,
      title: 'Start a group',
      subtitle:
          'Invite neighbours to coordinate a purchase. Creating a group does not place an order or lock a price.',
      confirmLabel: 'Create group',
      fields: [
        DialogFieldSpec(
          label: 'What are you buying?',
          hint: 'e.g. Organic mangoes 5 kg box',
          maxLength: 80,
          textCapitalization: TextCapitalization.sentences,
          validator: (value) {
            final trimmed = (value ?? '').trim();
            return trimmed.length < 3 ? 'Enter at least 3 characters.' : null;
          },
        ),
        DialogFieldSpec(
          label: 'Target shoppers (2–100)',
          initialValue: '10',
          keyboardType: TextInputType.number,
          presets: const <String>['5', '10', '20'],
          validator: (value) {
            final n = int.tryParse((value ?? '').trim());
            return n == null || n < 2 || n > 100
                ? 'Enter a number from 2 to 100.'
                : null;
          },
        ),
      ],
    );
    if (values == null || values.length < 2 || !mounted) return;
    final groupName = values[0].trim();
    final target = int.tryParse(values[1].trim());
    if (groupName.length < 3 || target == null || target < 2 || target > 100) {
      return;
    }

    setState(() => _creating = true);
    try {
      final doc = FirebaseFirestore.instance.collection('groups').doc();
      final batch = FirebaseFirestore.instance.batch();
      batch.set(doc, <String, dynamic>{
        'name': groupName,
        'target': target,
        'ownerId': user.uid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      batch.set(doc.collection('members').doc(user.uid), <String, dynamic>{
        'joinedAt': FieldValue.serverTimestamp(),
      });
      await batch.commit();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Group "$groupName" created.')),
        );
      }
    } on FirebaseException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? 'Could not create the group.')),
        );
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _toggleMembership(
    DocumentReference<Map<String, dynamic>> groupRef,
    String uid,
    bool joined,
  ) async {
    if (_busyGroupIds.contains(groupRef.id)) return;
    setState(() => _busyGroupIds.add(groupRef.id));
    final memberDoc = groupRef.collection('members').doc(uid);
    try {
      if (joined) {
        await memberDoc.delete();
      } else {
        await memberDoc.set(<String, dynamic>{
          'joinedAt': FieldValue.serverTimestamp(),
        });
      }
    } on FirebaseException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message ?? 'Could not update membership.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyGroupIds.remove(groupRef.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = Firebase.apps.isNotEmpty
        ? FirebaseAuth.instance.currentUser
        : null;
    if (user == null) {
      return const EmptyStateCard(
        icon: Icons.groups_outlined,
        title: 'Sign in to join group buys',
        subtitle: 'Create neighbourhood groups and coordinate shared purchases.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Join neighbours and build a group together.',
          style: TextStyle(color: AppColors.textMuted, fontSize: 13),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _creating ? null : _createGroup,
            icon: _creating
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.bg,
                    ),
                  )
                : const Icon(Icons.add_rounded),
            label: Text(_creating ? 'Creating…' : 'Start a group'),
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Groups coordinate interest; orders and discounts are not yet connected.',
          style: TextStyle(color: AppColors.textSubtle, fontSize: 12),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _stream(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return ErrorStateCard(
                  message:
                      'Could not load groups. Check your connection and try again.',
                  onRetry: _retry,
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final docs = snapshot.data!.docs;
              if (docs.isEmpty) {
                return EmptyStateCard(
                  icon: Icons.groups_outlined,
                  title: 'No groups yet',
                  subtitle:
                      'Start the first neighbourhood group and invite others to join.',
                  action: OutlinedButton.icon(
                    onPressed: _creating ? null : _createGroup,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Start a group'),
                  ),
                );
              }
              return ListView.builder(
                padding: const EdgeInsets.only(bottom: 24),
                itemCount: docs.length,
                itemBuilder: (context, index) =>
                    _buildGroupCard(docs[index], user.uid),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildGroupCard(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
    String uid,
  ) {
    final data = readMap(doc.data());
    final name = readString(data['name'], 'Group buy');
    final rawTarget = readInt(data['target'], 10);
    final target = rawTarget > 0 ? rawTarget : 1;
    final created = formatShortDateTime(readTimestamp(data['createdAt']));
    final members = doc.reference.collection('members');
    final isBusy = _busyGroupIds.contains(doc.id);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: members.snapshots(),
          builder: (context, state) {
            if (state.hasError) {
              return const Text(
                'Could not load group members.',
                style: TextStyle(color: AppColors.coral, fontSize: 13),
              );
            }
            if (!state.hasData) {
              return const LinearProgressIndicator(
                color: AppColors.lime,
                backgroundColor: AppColors.cardElevated,
              );
            }
            final count = state.data!.size;
            final joined = state.data!.docs.any((m) => m.id == uid);
            final reached = count >= target;
            final progress = (count / target).clamp(0.0, 1.0);
            final remaining = (target - count).clamp(0, target);

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: reached
                            ? AppColors.emerald.withValues(alpha: 0.14)
                            : AppColors.limeMuted,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        reached
                            ? Icons.check_circle_outline_rounded
                            : Icons.groups_outlined,
                        color: reached ? AppColors.emerald : AppColors.lime,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (created.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              'Created $created',
                              style: const TextStyle(
                                color: AppColors.textSubtle,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusPill(
                      label: reached ? 'Target met' : 'Open',
                      color: reached ? AppColors.emerald : AppColors.lime,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text(
                      '$count / $target shoppers',
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      reached ? 'Ready!' : '$remaining more needed',
                      style: TextStyle(
                        color: reached
                            ? AppColors.emerald
                            : AppColors.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 8,
                    color: reached ? AppColors.emerald : AppColors.lime,
                    backgroundColor: AppColors.cardElevated,
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: joined
                      ? OutlinedButton.icon(
                          onPressed: isBusy
                              ? null
                              : () => _toggleMembership(
                                  doc.reference,
                                  uid,
                                  true,
                                ),
                          icon: const Icon(Icons.logout_rounded, size: 18),
                          label: Text(isBusy ? 'Updating…' : 'Leave group'),
                        )
                      : FilledButton.icon(
                          onPressed: isBusy
                              ? null
                              : () => _toggleMembership(
                                  doc.reference,
                                  uid,
                                  false,
                                ),
                          icon: const Icon(Icons.group_add_outlined, size: 18),
                          label: Text(isBusy ? 'Updating…' : 'Join group'),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
