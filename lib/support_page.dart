import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';

FirebaseFunctions get _functions =>
    FirebaseFunctions.instanceFor(region: 'us-central1');

Color _ticketStatusColor(String status) {
  switch (status.trim().toLowerCase()) {
    case 'open':
      return AppColors.amber;
    case 'in_progress':
      return AppColors.blue;
    case 'escalated':
      return AppColors.coral;
    case 'closed':
      return AppColors.emerald;
    default:
      return AppColors.textMuted;
  }
}

String _ticketStatusLabel(String status) {
  switch (status.trim().toLowerCase()) {
    case 'open':
      return 'Open';
    case 'in_progress':
      return 'In progress';
    case 'escalated':
      return 'Escalated';
    case 'closed':
      return 'Closed';
    default:
      final clean = status.trim().replaceAll('_', ' ');
      if (clean.isEmpty) return 'Unknown';
      return '${clean[0].toUpperCase()}${clean.substring(1)}';
  }
}

class SupportPage extends StatefulWidget {
  const SupportPage({super.key});

  @override
  State<SupportPage> createState() => _SupportPageState();
}

class _SupportPageState extends State<SupportPage> {
  final TextEditingController _subject = TextEditingController();
  final TextEditingController _message = TextEditingController();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  bool _busy = false;
  String? _selectedOrderId;
  String? _pendingId;
  String? _pendingSubject;
  String? _pendingMessage;
  String? _pendingOrderId;

  @override
  void dispose() {
    _subject.dispose();
    _message.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _busy = true);
    try {
      final currentSubject = _subject.text.trim();
      final currentMessage = _message.text.trim();
      final currentOrderId =
          (_selectedOrderId != null && _selectedOrderId!.isNotEmpty)
              ? _selectedOrderId
              : null;

      if (_pendingId == null ||
          _pendingSubject != currentSubject ||
          _pendingMessage != currentMessage ||
          _pendingOrderId != currentOrderId) {
        _pendingId =
            FirebaseFirestore.instance.collection('support_tickets').doc().id;
        _pendingSubject = currentSubject;
        _pendingMessage = currentMessage;
        _pendingOrderId = currentOrderId;
      }

      await _functions.httpsCallable('submitSupportTicket').call({
        'requestId': _pendingId,
        'subject': currentSubject,
        'message': currentMessage,
        if (currentOrderId != null) 'orderId': currentOrderId,
      });

      if (!mounted) return;
      _subject.clear();
      _message.clear();
      setState(() {
        _selectedOrderId = null;
        _pendingId = null;
        _pendingSubject = null;
        _pendingMessage = null;
        _pendingOrderId = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Support request saved. Tap your ticket below to view replies.',
          ),
        ),
      );
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message ?? 'Could not submit your request.'),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not submit your request.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openThread(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _TicketThreadSheet(ticket: doc),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Support')),
        body: const Padding(
          padding: EdgeInsets.all(20),
          child: EmptyStateCard(
            icon: Icons.support_agent_outlined,
            title: 'Sign in required',
            subtitle: 'Sign in to submit and track support requests.',
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Support')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Text(
                'How can we help?',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Link an order if your request is about a delivery, item, or refund.',
                style: TextStyle(color: AppColors.textMuted, fontSize: 13),
              ),
              const SizedBox(height: 16),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance
                    .collection('orders')
                    .where('customerId', isEqualTo: user.uid)
                    .orderBy('createdAt', descending: true)
                    .limit(20)
                    .snapshots(),
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Padding(
                      padding: EdgeInsets.only(bottom: 10),
                      child: Text(
                        'Recent orders unavailable — you can still submit a general request.',
                        style: TextStyle(
                          color: AppColors.textSubtle,
                          fontSize: 12,
                        ),
                      ),
                    );
                  }
                  final docs = snapshot.data?.docs ??
                      const <QueryDocumentSnapshot<Map<String, dynamic>>>[];
                  final validIds = <String>{
                    '',
                    ...docs.map((d) => d.id),
                  };
                  final currentValue = validIds.contains(_selectedOrderId ?? '')
                      ? (_selectedOrderId ?? '')
                      : '';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: DropdownButtonFormField<String>(
                      key: ValueKey<String>('order_$currentValue'),
                      initialValue: currentValue,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Linked order (optional)',
                      ),
                      items: [
                        const DropdownMenuItem<String>(
                          value: '',
                          child: Text('No specific order'),
                        ),
                        ...docs.map((doc) {
                          final data = doc.data();
                          final label = readString(
                            data['productName'],
                            'Order',
                          );
                          final total = formatPaise(readInt(data['totalPaise']));
                          final shortId = doc.id.length > 6
                              ? doc.id.substring(doc.id.length - 6)
                              : doc.id;
                          return DropdownMenuItem<String>(
                            value: doc.id,
                            child: Text(
                              '#$shortId · $label · $total',
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }),
                      ],
                      onChanged: _busy
                          ? null
                          : (value) {
                              setState(() {
                                _selectedOrderId =
                                    (value == null || value.isEmpty)
                                        ? null
                                        : value;
                              });
                            },
                    ),
                  );
                },
              ),
              TextFormField(
                controller: _subject,
                maxLength: 100,
                decoration: const InputDecoration(labelText: 'Subject'),
                validator: (v) => (v ?? '').trim().length < 3
                    ? 'Enter at least 3 characters.'
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _message,
                maxLength: 1000,
                maxLines: 4,
                decoration: const InputDecoration(labelText: 'Message'),
                validator: (v) => (v ?? '').trim().length < 5
                    ? 'Enter at least 5 characters.'
                    : null,
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _submit,
                icon: const Icon(Icons.send_rounded, size: 18),
                label: Text(_busy ? 'Sending…' : 'Submit request'),
              ),
              const SizedBox(height: 28),
              const SectionHeader(title: 'Your requests'),
              const SizedBox(height: 10),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance
                    .collection('support_tickets')
                    .where('userId', isEqualTo: user.uid)
                    .orderBy('createdAt', descending: true)
                    .limit(50)
                    .snapshots(),
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const ErrorStateCard(
                      message: 'Could not load your support requests.',
                    );
                  }
                  if (!snapshot.hasData) {
                    return const LinearProgressIndicator(minHeight: 2);
                  }
                  final docs = snapshot.data!.docs;
                  if (docs.isEmpty) {
                    return const EmptyStateCard(
                      icon: Icons.chat_bubble_outline_rounded,
                      title: 'No requests yet',
                      subtitle: 'Submit a ticket above and track replies here.',
                    );
                  }
                  return Column(
                    children: docs.map((doc) {
                      final data = doc.data();
                      final subject = readString(
                        data['subject'],
                        'Support request',
                      );
                      final status = readString(data['status'], 'open');
                      final orderId = readString(data['orderId']);
                      final createdAt = readTimestamp(data['createdAt']);
                      return Card(
                        child: ListTile(
                          onTap: () => _openThread(doc),
                          title: Text(
                            subject,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          subtitle: Text(
                            [
                              if (orderId.isNotEmpty) 'Order #$orderId',
                              if (createdAt != null)
                                formatShortDateTime(createdAt),
                            ].join(' · '),
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 12,
                            ),
                          ),
                          trailing: StatusPill(
                            label: _ticketStatusLabel(status),
                            color: _ticketStatusColor(status),
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TicketThreadSheet extends StatefulWidget {
  const _TicketThreadSheet({required this.ticket});

  final QueryDocumentSnapshot<Map<String, dynamic>> ticket;

  @override
  State<_TicketThreadSheet> createState() => _TicketThreadSheetState();
}

class _TicketThreadSheetState extends State<_TicketThreadSheet> {
  final TextEditingController _reply = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _sendReply() async {
    final text = _reply.text.trim();
    if (text.length < 2 || _sending) return;
    setState(() => _sending = true);
    try {
      await _functions.httpsCallable('replySupportTicket').call({
        'ticketId': widget.ticket.id,
        'message': text,
      });
      if (!mounted) return;
      _reply.clear();
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Could not send reply.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not send reply.')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final data = widget.ticket.data();
    final subject = readString(data['subject'], 'Support request');
    final initialMessage = readString(data['message']);
    final status = readString(data['status'], 'open');
    final orderId = readString(data['orderId']);
    final createdAt = readTimestamp(data['createdAt']);
    final isClosed = status == 'closed';

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.78,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            subject,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              StatusPill(
                                label: _ticketStatusLabel(status),
                                color: _ticketStatusColor(status),
                              ),
                              if (orderId.isNotEmpty)
                                Text(
                                  'Order #$orderId',
                                  style: const TextStyle(
                                    color: AppColors.textMuted,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance
                      .collection('support_tickets')
                      .doc(widget.ticket.id)
                      .collection('messages')
                      .orderBy('createdAt', descending: false)
                      .limit(100)
                      .snapshots(),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: ErrorStateCard(
                          message: 'Could not load conversation replies.',
                        ),
                      );
                    }
                    final replyDocs = snapshot.data?.docs ??
                        const <QueryDocumentSnapshot<Map<String, dynamic>>>[];

                    return ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        if (initialMessage.isNotEmpty)
                          _MessageBubble(
                            senderLabel: 'You',
                            body: initialMessage,
                            timestamp: createdAt,
                            isCustomer: true,
                          ),
                        if (!snapshot.hasData)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: LinearProgressIndicator(minHeight: 2),
                          ),
                        for (final doc in replyDocs)
                          Builder(
                            builder: (_) {
                              final msg = doc.data();
                              final role = readString(
                                msg['senderRole'],
                                'customer',
                              ).toLowerCase();
                              final isCustomer =
                                  role == 'customer' || role == 'user';
                              final body = readString(
                                msg['message'],
                                readString(msg['body']),
                              );
                              return _MessageBubble(
                                senderLabel: isCustomer
                                    ? 'You'
                                    : (role == 'admin' ? 'Admin' : 'Support'),
                                body: body,
                                timestamp: readTimestamp(msg['createdAt']),
                                isCustomer: isCustomer,
                              );
                            },
                          ),
                      ],
                    );
                  },
                ),
              ),
              const Divider(height: 1),
              if (isClosed)
                const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text(
                    'This ticket is closed. Open a new request if you need further help.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _reply,
                          maxLength: 1000,
                          minLines: 1,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            hintText: 'Write a reply…',
                            counterText: '',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        onPressed: _sending ? null : _sendReply,
                        style: IconButton.styleFrom(
                          backgroundColor: AppColors.lime,
                          foregroundColor: AppColors.bg,
                        ),
                        icon: _sending
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.bg,
                                ),
                              )
                            : const Icon(Icons.send_rounded),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.senderLabel,
    required this.body,
    required this.timestamp,
    required this.isCustomer,
  });

  final String senderLabel;
  final String body;
  final DateTime? timestamp;
  final bool isCustomer;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: isCustomer ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 320),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isCustomer ? AppColors.limeMuted : AppColors.cardElevated,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isCustomer
                ? AppColors.lime.withValues(alpha: 0.4)
                : AppColors.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  senderLabel,
                  style: TextStyle(
                    color: isCustomer ? AppColors.lime : AppColors.purple,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (timestamp != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    formatShortDateTime(timestamp),
                    style: const TextStyle(
                      color: AppColors.textSubtle,
                      fontSize: 10,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            Text(
              body,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 13,
                height: 1.35,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
