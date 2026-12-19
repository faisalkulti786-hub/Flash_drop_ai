import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';

class SupportConsole extends StatefulWidget {
  const SupportConsole({
    super.key,
    this.embedded = false,
    this.isAdmin = false,
  });

  final bool embedded;
  final bool isAdmin;

  @override
  State<SupportConsole> createState() => _SupportConsoleState();
}

class _SupportConsoleState extends State<SupportConsole> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String _statusFilter = 'all';
  int _streamNonce = 0;
  late Stream<QuerySnapshot<Map<String, dynamic>>> _ticketsStream;

  @override
  void initState() {
    super.initState();
    _ticketsStream = _createTicketsStream();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> _createTicketsStream() {
    return FirebaseFirestore.instance
        .collection('support_tickets')
        .limit(80)
        .snapshots();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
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

  void _openTicket(String ticketId, Map<String, dynamic> initialData) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _TicketThreadView(
          ticketId: ticketId,
          initialData: initialData,
          isAdmin: widget.isAdmin,
        ),
      ),
    );
  }

  Widget _buildBody() {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      key: ValueKey<String>('support-tickets-$_streamNonce'),
      stream: _ticketsStream,
      builder: (context, snapshot) {
        final streamError = snapshot.error;
        if (streamError != null) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: ErrorStateCard(
              message: _errorMessage(
                streamError,
                'Could not load support tickets. Check your support or admin access.',
              ),
              onRetry: () => setState(() {
                _streamNonce++;
                _ticketsStream = _createTicketsStream();
              }),
            ),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final docs = (snapshot.data?.docs ??
                const <QueryDocumentSnapshot<Map<String, dynamic>>>[])
            .toList();

        docs.sort((a, b) {
          final aTime = readTimestamp(a.data()['updatedAt']) ??
              readTimestamp(a.data()['createdAt']);
          final bTime = readTimestamp(b.data()['updatedAt']) ??
              readTimestamp(b.data()['createdAt']);
          if (aTime == null && bTime == null) return 0;
          if (aTime == null) return 1;
          if (bTime == null) return -1;
          return bTime.compareTo(aTime);
        });

        var openCount = 0;
        var inProgressCount = 0;
        var escalatedCount = 0;
        var closedCount = 0;

        for (final doc in docs) {
          switch (readString(doc.data()['status']).toLowerCase()) {
            case 'open':
              openCount++;
            case 'in_progress':
              inProgressCount++;
            case 'escalated':
              escalatedCount++;
            case 'closed':
              closedCount++;
          }
        }

        final needle = _query.trim().toLowerCase();
        final filtered = docs.where((doc) {
          final data = doc.data();
          final status = readString(data['status']).toLowerCase();
          if (_statusFilter != 'all' && status != _statusFilter) return false;
          if (needle.isEmpty) return true;
          final subject = readString(data['subject']).toLowerCase();
          final userId = readString(data['userId']).toLowerCase();
          final orderId = readString(data['orderId']).toLowerCase();
          return doc.id.toLowerCase().contains(needle) ||
              subject.contains(needle) ||
              userId.contains(needle) ||
              orderId.contains(needle);
        }).toList();

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            Row(
              children: [
                Expanded(
                  child: KpiTile(
                    label: 'Open',
                    value: '$openCount',
                    icon: Icons.mark_email_unread_outlined,
                    accent: AppColors.amber,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KpiTile(
                    label: 'In Progress',
                    value: '$inProgressCount',
                    icon: Icons.pending_actions_outlined,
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
                    label: 'Escalated',
                    value: '$escalatedCount',
                    icon: Icons.priority_high_rounded,
                    accent: AppColors.coral,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KpiTile(
                    label: 'Closed',
                    value: '$closedCount',
                    icon: Icons.task_alt_rounded,
                    accent: AppColors.emerald,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _searchController,
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                hintText: 'Search ticket ID, subject, user ID, or order ID',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                        icon: const Icon(Icons.close_rounded),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _filterChip('all', 'All (${docs.length})'),
                  const SizedBox(width: 8),
                  _filterChip('open', 'Open ($openCount)'),
                  const SizedBox(width: 8),
                  _filterChip('in_progress', 'In Progress ($inProgressCount)'),
                  const SizedBox(width: 8),
                  _filterChip('escalated', 'Escalated ($escalatedCount)'),
                  const SizedBox(width: 8),
                  _filterChip('closed', 'Closed ($closedCount)'),
                ],
              ),
            ),
            const SizedBox(height: 14),
            const SectionHeader(title: 'Ticket Queue'),
            const SizedBox(height: 8),
            if (filtered.isEmpty)
              EmptyStateCard(
                icon: Icons.support_agent_outlined,
                title: docs.isEmpty
                    ? 'No support tickets yet'
                    : 'No matching tickets',
                subtitle: docs.isEmpty
                    ? 'Customer requests will appear here in real time.'
                    : 'Try clearing your search or choosing another status filter.',
              )
            else
              for (final doc in filtered) _buildTicketCard(doc),
          ],
        );
      },
    );
  }

  Widget _filterChip(String value, String label) {
    return ChoiceChip(
      label: Text(label),
      selected: _statusFilter == value,
      onSelected: (_) => setState(() => _statusFilter = value),
    );
  }

  Widget _buildTicketCard(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    final status = readString(data['status'], 'open').toLowerCase();
    final subject = readString(data['subject'], 'Support request');
    final message = readString(data['message']);
    final userId = readString(data['userId']);
    final orderId = readString(data['orderId']);
    final updatedAt = readTimestamp(data['updatedAt']) ??
        readTimestamp(data['createdAt']);

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _openTicket(doc.id, data),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '#${_idTail(doc.id)}',
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 8),
                  StatusPill(
                    label: _ticketStatusLabel(status),
                    color: _ticketStatusColor(status),
                  ),
                  const Spacer(),
                  if (updatedAt != null)
                    Text(
                      formatShortDateTime(updatedAt),
                      style: const TextStyle(
                        color: AppColors.textSubtle,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                subject,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (message.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 13,
                    height: 1.35,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (userId.isNotEmpty)
                    StatusPill(
                      label: 'User ${_shortUid(userId)}',
                      color: AppColors.purple,
                      icon: Icons.person_outline_rounded,
                    ),
                  if (orderId.isNotEmpty)
                    StatusPill(
                      label: 'Order #${_idTail(orderId)}',
                      color: AppColors.blue,
                      icon: Icons.receipt_long_outlined,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = _buildBody();
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(title: const Text('Support Console')),
      body: SafeArea(child: body),
    );
  }
}

class _TicketThreadView extends StatefulWidget {
  const _TicketThreadView({
    required this.ticketId,
    required this.initialData,
    required this.isAdmin,
  });

  final String ticketId;
  final Map<String, dynamic> initialData;
  final bool isAdmin;

  @override
  State<_TicketThreadView> createState() => _TicketThreadViewState();
}

class _TicketThreadViewState extends State<_TicketThreadView> {
  final FirebaseFunctions _functions = FirebaseFunctions.instanceFor(
    region: 'us-central1',
  );
  final TextEditingController _replyController = TextEditingController();

  bool _sending = false;
  bool _actionBusy = false;
  int _ticketNonce = 0;
  int _messagesNonce = 0;
  late Stream<DocumentSnapshot<Map<String, dynamic>>> _ticketStream;
  late Stream<QuerySnapshot<Map<String, dynamic>>> _messagesStream;

  @override
  void initState() {
    super.initState();
    _ticketStream = _createTicketStream();
    _messagesStream = _createMessagesStream();
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> _createTicketStream() {
    return FirebaseFirestore.instance
        .collection('support_tickets')
        .doc(widget.ticketId)
        .snapshots();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> _createMessagesStream() {
    return FirebaseFirestore.instance
        .collection('support_tickets')
        .doc(widget.ticketId)
        .collection('messages')
        .orderBy('createdAt', descending: false)
        .snapshots();
  }

  @override
  void dispose() {
    _replyController.dispose();
    super.dispose();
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

  int? _parseRupeesToPaise(String input) {
    final trimmed = input.trim();
    if (!RegExp(r'^\d{1,3}(\.\d{1,2})?$').hasMatch(trimmed)) return null;
    final parts = trimmed.split('.');
    final rupees = int.tryParse(parts[0]);
    if (rupees == null) return null;
    final paisePart = parts.length == 2
        ? int.tryParse(parts[1].padRight(2, '0'))
        : 0;
    if (paisePart == null) return null;
    final total = rupees * 100 + paisePart;
    if (total < 100 || total > 20000) return null;
    return total;
  }

  Future<void> _sendReply() async {
    final text = _replyController.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await _functions.httpsCallable('replySupportTicket').call({
        'ticketId': widget.ticketId,
        'message': text,
      });
      if (!mounted) return;
      _replyController.clear();
      _showSnack('Reply sent.');
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        _errorMessage(error, 'Could not send reply.'),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _changeStatus(String nextStatus) async {
    if (_actionBusy) return;
    final result = await showSafeFieldsDialog(
      context,
      title: 'Set status: ${_ticketStatusLabel(nextStatus)}',
      subtitle: 'Add an optional internal or resolution note for this update.',
      confirmLabel: 'Update Status',
      fields: [
        DialogFieldSpec(
          label: 'Note (optional)',
          hint: 'e.g. Contacted merchant, awaiting update',
          maxLines: 3,
          maxLength: 300,
          presets: nextStatus == 'closed'
              ? const <String>[
                  'Resolved with customer',
                  'Goodwill credit issued',
                  'Duplicate request',
                ]
              : const <String>[],
        ),
      ],
    );
    if (result == null || !mounted) return;
    setState(() => _actionBusy = true);
    try {
      await _functions.httpsCallable('updateSupportTicketStatus').call({
        'ticketId': widget.ticketId,
        'status': nextStatus,
        'note': result[0].trim(),
      });
      if (!mounted) return;
      _showSnack('Ticket updated to ${_ticketStatusLabel(nextStatus)}.');
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        _errorMessage(error, 'Could not update ticket status.'),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _adminCloseQuick() async {
    if (_actionBusy) return;
    setState(() => _actionBusy = true);
    try {
      await _functions.httpsCallable('closeSupportTicket').call({
        'ticketId': widget.ticketId,
      });
      if (!mounted) return;
      _showSnack('Ticket closed.');
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        _errorMessage(error, 'Could not close ticket.'),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _issueCredit(String userId) async {
    if (_actionBusy) return;
    final result = await showSafeFieldsDialog(
      context,
      title: 'Issue Goodwill Credit',
      subtitle: 'Credit between ₹1 and ₹200 to customer ${_shortUid(userId)}.',
      confirmLabel: 'Issue Credit',
      fields: [
        DialogFieldSpec(
          label: 'Amount (₹)',
          hint: '1 to 200',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          presets: const <String>['25', '50', '100', '200'],
          validator: (value) {
            if (_parseRupeesToPaise(value ?? '') == null) {
              return 'Enter an amount between ₹1 and ₹200.';
            }
            return null;
          },
        ),
        DialogFieldSpec(
          label: 'Reason',
          hint: 'Why is this credit being issued?',
          maxLines: 2,
          maxLength: 200,
          presets: const <String>[
            'Late delivery apology',
            'Missing item refund credit',
            'Damaged item goodwill credit',
            'Substitution inconvenience',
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
    final amountPaise = _parseRupeesToPaise(result[0]);
    if (amountPaise == null) return;
    setState(() => _actionBusy = true);
    try {
      await _functions.httpsCallable('issueSupportCredit').call({
        'ticketId': widget.ticketId,
        'userId': userId,
        'amountPaise': amountPaise,
        'reason': result[1].trim(),
      });
      if (!mounted) return;
      _showSnack('Issued ${formatPaise(amountPaise)} goodwill credit.');
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        _errorMessage(error, 'Could not issue goodwill credit.'),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _inspectOrder(String orderId) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _OrderSummarySheet(orderId: orderId),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Ticket #${_idTail(widget.ticketId)}'),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Ticket metadata stream (sibling, never wrapping messages stream)
            StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              key: ValueKey<String>('ticket-${widget.ticketId}-$_ticketNonce'),
              stream: _ticketStream,
              builder: (context, snapshot) {
                final streamError = snapshot.error;
                if (streamError != null) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: ErrorStateCard(
                      message: _errorMessage(
                        streamError,
                        'Could not refresh ticket metadata.',
                      ),
                      onRetry: () => setState(() {
                        _ticketNonce++;
                        _ticketStream = _createTicketStream();
                      }),
                    ),
                  );
                }

                final data = snapshot.data?.data() ?? widget.initialData;
                final status = readString(data['status'], 'open').toLowerCase();
                final subject = readString(data['subject'], 'Support request');
                final message = readString(data['message']);
                final userId = readString(data['userId']);
                final orderId = readString(data['orderId']);
                final createdAt = readTimestamp(data['createdAt']);

                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.card,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            StatusPill(
                              label: _ticketStatusLabel(status),
                              color: _ticketStatusColor(status),
                            ),
                            const Spacer(),
                            if (createdAt != null)
                              Text(
                                formatShortDateTime(createdAt),
                                style: const TextStyle(
                                  color: AppColors.textSubtle,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          subject,
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (message.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            message,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 13,
                              height: 1.4,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (userId.isNotEmpty)
                              StatusPill(
                                label: 'UID: ${_shortUid(userId)}',
                                color: AppColors.purple,
                                icon: Icons.person_outline_rounded,
                              ),
                            if (orderId.isNotEmpty)
                              ActionChip(
                                avatar: const Icon(
                                  Icons.receipt_long_outlined,
                                  size: 16,
                                  color: AppColors.blue,
                                ),
                                label: Text('Inspect Order #${_idTail(orderId)}'),
                                onPressed: () => _inspectOrder(orderId),
                              ),
                            if (userId.isNotEmpty)
                              ActionChip(
                                avatar: const Icon(
                                  Icons.card_giftcard_rounded,
                                  size: 16,
                                  color: AppColors.emerald,
                                ),
                                label: const Text('Issue Goodwill Credit'),
                                onPressed: _actionBusy
                                    ? null
                                    : () => _issueCredit(userId),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final target in const <String>[
                                'open',
                                'in_progress',
                                'escalated',
                                'closed',
                              ]) ...[
                                OutlinedButton(
                                  onPressed: _actionBusy || status == target
                                      ? null
                                      : () => _changeStatus(target),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    side: BorderSide(
                                      color: status == target
                                          ? _ticketStatusColor(target)
                                          : AppColors.border,
                                    ),
                                  ),
                                  child: Text(
                                    _ticketStatusLabel(target),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: status == target
                                          ? _ticketStatusColor(target)
                                          : AppColors.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              if (widget.isAdmin && status == 'open')
                                OutlinedButton.icon(
                                  onPressed:
                                      _actionBusy ? null : _adminCloseQuick,
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    foregroundColor: AppColors.emerald,
                                    side: BorderSide(
                                      color: AppColors.emerald
                                          .withValues(alpha: 0.45),
                                    ),
                                  ),
                                  icon: const Icon(
                                    Icons.done_all_rounded,
                                    size: 16,
                                  ),
                                  label: const Text(
                                    'Quick Close',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const Divider(height: 1),
            // Messages thread stream (sibling)
            Expanded(
              child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                key: ValueKey<String>(
                  'ticket-messages-${widget.ticketId}-$_messagesNonce',
                ),
                stream: _messagesStream,
                builder: (context, snapshot) {
                  final streamError = snapshot.error;
                  if (streamError != null) {
                    return Padding(
                      padding: const EdgeInsets.all(16),
                      child: ErrorStateCard(
                        message: _errorMessage(
                          streamError,
                          'Could not load ticket conversation.',
                        ),
                        onRetry: () => setState(() {
                          _messagesNonce++;
                          _messagesStream = _createMessagesStream();
                        }),
                      ),
                    );
                  }
                  if (snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  final docs = snapshot.data?.docs ??
                      const <QueryDocumentSnapshot<Map<String, dynamic>>>[];

                  if (docs.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.all(16),
                      child: EmptyStateCard(
                        icon: Icons.chat_bubble_outline_rounded,
                        title: 'No replies yet',
                        subtitle:
                            'Send the first reply below to update the customer.',
                      ),
                    );
                  }

                  return ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    itemCount: docs.length,
                    itemBuilder: (context, index) =>
                        _buildMessageBubble(docs[index].data()),
                  );
                },
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _replyController,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 1000,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendReply(),
                      decoration: const InputDecoration(
                        hintText: 'Write a reply to the customer…',
                        counterText: '',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _sending ? null : _sendReply,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                    ),
                    child: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send_rounded, size: 19),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageBubble(Map<String, dynamic> data) {
    final senderRole = readString(data['senderRole']).toLowerCase();
    final isStaff = senderRole == 'support' ||
        senderRole == 'admin' ||
        senderRole == 'staff' ||
        readBool(data['isStaff']);
    final text = readString(data['message'], readString(data['body']));
    final createdAt = readTimestamp(data['createdAt']);
    final roleLabel = senderRole.isNotEmpty
        ? '${senderRole[0].toUpperCase()}${senderRole.substring(1)}'
        : (isStaff ? 'Support' : 'Customer');

    return Align(
      alignment: isStaff ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 320),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          color: isStaff ? AppColors.limeMuted : AppColors.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isStaff
                ? AppColors.lime.withValues(alpha: 0.45)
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
                  roleLabel,
                  style: TextStyle(
                    color: isStaff ? AppColors.lime : AppColors.purple,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (createdAt != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    formatShortDateTime(createdAt),
                    style: const TextStyle(
                      color: AppColors.textSubtle,
                      fontSize: 10,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 5),
            Text(
              text,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrderSummarySheet extends StatefulWidget {
  const _OrderSummarySheet({required this.orderId});

  final String orderId;

  @override
  State<_OrderSummarySheet> createState() => _OrderSummarySheetState();
}

class _OrderSummarySheetState extends State<_OrderSummarySheet> {
  late Future<DocumentSnapshot<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _fetch();
  }

  Future<DocumentSnapshot<Map<String, dynamic>>> _fetch() {
    return FirebaseFirestore.instance
        .collection('orders')
        .doc(widget.orderId)
        .get();
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.55,
      minChildSize: 0.35,
      maxChildSize: 0.85,
      builder: (context, controller) {
        return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Padding(
                padding: const EdgeInsets.all(20),
                child: ErrorStateCard(
                  message: 'Could not read order #${_idTail(widget.orderId)}.',
                  onRetry: () => setState(() => _future = _fetch()),
                ),
              );
            }
            final doc = snapshot.data;
            if (doc == null || !doc.exists) {
              return Padding(
                padding: const EdgeInsets.all(20),
                child: EmptyStateCard(
                  icon: Icons.receipt_long_outlined,
                  title: 'Order not found',
                  subtitle: 'No order document exists for #${_idTail(widget.orderId)}.',
                ),
              );
            }

            final data = doc.data() ?? <String, dynamic>{};
            final status = readString(data['status']).toLowerCase();
            final storeName = readString(
              data['storeName'],
              readString(data['merchantStoreName'], 'Store order'),
            );
            final customerName = readString(
              data['recipient'],
              readString(data['customerName'], 'Customer'),
            );
            final paymentMethod = readString(
              data['paymentMethod'],
              readString(data['payment'], 'Unknown'),
            );
            final totalPaise = data['totalPaise'] != null
                ? readInt(data['totalPaise'])
                : readInt(data['total']) * 100;
            final items = readList(data['items']);
            final groupProductName = readString(data['productName']);
            final bagCode = readString(data['bagCode']);
            final riderId = readString(data['riderId']);
            final createdAt = readTimestamp(data['createdAt']);

            return ListView(
              controller: controller,
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Order #${_idTail(widget.orderId)}',
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 19,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    StatusPill(
                      label: orderStatusLabel(status),
                      color: orderStatusColor(status),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _summaryRow('Store', storeName),
                _summaryRow('Customer', customerName),
                _summaryRow('Payment', paymentMethod),
                _summaryRow('Total', formatPaise(totalPaise)),
                if (createdAt != null)
                  _summaryRow('Placed', formatShortDateTime(createdAt)),
                if (bagCode.isNotEmpty) _summaryRow('Bag Code', bagCode),
                if (riderId.isNotEmpty) _summaryRow('Rider', _shortUid(riderId)),
                if (items.isNotEmpty || groupProductName.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const SectionHeader(title: 'Items'),
                  const SizedBox(height: 8),
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '1× $groupProductName',
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            formatPaise(totalPaise),
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    for (final raw in items)
                    Builder(
                      builder: (_) {
                        final item = readMap(raw);
                        final name = readString(item['name'], 'Item');
                        final qty = readInt(item['quantity'], 1);
                        final linePaise = readInt(
                          item['totalPaise'],
                          readInt(item['pricePaise']) * qty,
                        );
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '$qty× $name',
                                  style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Text(
                                formatPaise(linePaise),
                                style: const TextStyle(
                                  color: AppColors.textMuted,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ],
            );
          },
        );
      },
    );
  }

  Widget _summaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 90,
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.textMuted,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _idTail(String id) {
  final upper = id.trim().toUpperCase();
  if (upper.length <= 6) return upper;
  return upper.substring(upper.length - 6);
}

String _shortUid(String uid) {
  final trimmed = uid.trim();
  if (trimmed.length <= 10) return trimmed;
  return '${trimmed.substring(0, 6)}…';
}

String _ticketStatusLabel(String status) {
  switch (status.trim().toLowerCase()) {
    case 'open':
      return 'Open';
    case 'in_progress':
      return 'In Progress';
    case 'escalated':
      return 'Escalated';
    case 'closed':
      return 'Closed';
    default:
      final clean = status.trim().replaceAll('_', ' ');
      if (clean.isEmpty) return 'Open';
      return '${clean[0].toUpperCase()}${clean.substring(1)}';
  }
}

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
