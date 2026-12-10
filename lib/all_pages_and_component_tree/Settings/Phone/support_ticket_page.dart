import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../Common/add_support.dart';
import '../Common/support_card.dart';

/// Phone support page: lists the signed-in user's support tickets with
/// realtime updates, pagination and soft-delete. Mirrors the web settings
/// "Support" tab but rendered as a full-screen page.
class SupportTicketPage extends StatefulWidget {
  const SupportTicketPage({super.key});

  @override
  State<SupportTicketPage> createState() => _SupportTicketPageState();
}

class _SupportTicketPageState extends State<SupportTicketPage> {
  final SupabaseClient _supa = Supabase.instance.client;

  // Ticket history
  final List<Map<String, dynamic>> _tickets = [];
  bool _loadingTickets = true;
  bool _hasMoreTickets = true;
  int _ticketOffset = 0;
  static const int _pageSize = 20;
  RealtimeChannel? _ticketChannel;
  late final ScrollController _scrollController;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController()..addListener(_onScroll);
    _fetchTickets();
    _subscribeToTickets();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _ticketChannel?.unsubscribe();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 100 &&
        !_loadingTickets &&
        _hasMoreTickets) {
      _fetchTickets();
    }
  }

  void _subscribeToTickets() {
    final userId = _supa.auth.currentUser?.id;
    if (userId == null) return;

    _ticketChannel = _supa
        .channel('support_tickets_realtime_phone')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'support_tickets',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final newRow = payload.newRecord;
            if (newRow.isNotEmpty) {
              setState(() {
                _tickets.insert(0, newRow);
                _ticketOffset++;
              });
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'support_tickets',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final updatedRow = payload.newRecord;
            if (updatedRow.isNotEmpty) {
              final id = updatedRow['id'] as String?;
              if (id != null) {
                setState(() {
                  final idx = _tickets.indexWhere((t) => t['id'] == id);
                  if (idx != -1) {
                    _tickets[idx] = updatedRow;
                  }
                });
              }
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'support_tickets',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final oldRow = payload.oldRecord;
            if (oldRow.isNotEmpty) {
              final id = oldRow['id'] as String?;
              if (id != null) {
                setState(() {
                  _tickets.removeWhere((t) => t['id'] == id);
                  _ticketOffset--;
                });
              }
            }
          },
        )
        .subscribe();
  }

  Future<void> _deleteTicket(String ticketId) async {
    try {
      await _supa
          .from('support_tickets')
          .update({'row_deleted': true})
          .eq('id', ticketId);
      if (mounted) {
        setState(() {
          _tickets.removeWhere((t) => t['id'] == ticketId);
        });
      }
    } catch (_) {}
  }

  Future<void> _fetchTickets() async {
    if (!_hasMoreTickets) return;
    final userId = _supa.auth.currentUser?.id;
    if (userId == null) {
      if (mounted) setState(() => _loadingTickets = false);
      return;
    }

    try {
      final data = await _supa
          .from('support_tickets')
          .select()
          .eq('user_id', userId)
          .eq('row_deleted', false)
          .order('created_at', ascending: false)
          .range(_ticketOffset, _ticketOffset + _pageSize - 1);

      if (mounted) {
        setState(() {
          _tickets.addAll(List<Map<String, dynamic>>.from(data));
          _ticketOffset += data.length;
          _hasMoreTickets = data.length == _pageSize;
          _loadingTickets = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loadingTickets = false);
    }
  }

  Future<void> _openNewTicketDialog() async {
    await AddSupportDialog.show(context, asBottomSheet: true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Support',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: ListView(
        controller: _scrollController,
        // Bottom padding leaves room for the floating action button.
        padding: const EdgeInsets.only(
          left: 20,
          right: 20,
          top: 16,
          bottom: 96,
        ),
        children: [
          // ── Section header ──
          _sectionLabel(textTheme, colorScheme, 'SUPPORT TICKETS'),

          const SizedBox(height: 12),

          // ── Ticket History ──
          _buildTicketList(colorScheme, textTheme),
        ],
      ),
      floatingActionButton: MediaQuery.of(context).viewInsets.bottom > 0
          ? null
          : FloatingActionButton.extended(
              onPressed: _openNewTicketDialog,
              backgroundColor: colorScheme.primary,
              foregroundColor: colorScheme.onPrimary,
              icon: const Icon(Icons.add_rounded),
              label: const Text('New Ticket'),
            ),
    );
  }

  Widget _buildTicketList(ColorScheme colorScheme, TextTheme textTheme) {
    if (_loadingTickets && _tickets.isEmpty) {
      return Container(
        height: 180,
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.2)),
        ),
        child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    if (_tickets.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 48),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.2)),
        ),
        child: Column(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.4,
                ),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.support_agent_rounded,
                size: 30,
                color: colorScheme.onSurface.withValues(alpha: 0.2),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'No support tickets yet',
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.45),
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Submit a ticket and we\'ll get back to you',
              style: textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.3),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < _tickets.length; i++)
          SupportCard(
            ticket: _tickets[i],
            index: i,
            onDelete: () => _deleteTicket(_tickets[i]['id'] as String),
          ),
        // Loading-more indicator at the bottom while paginating.
        if (_loadingTickets)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
      ],
    );
  }

  Widget _sectionLabel(
    TextTheme textTheme,
    ColorScheme colorScheme,
    String title,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 0, left: 4),
      child: Text(
        title,
        style: textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
          color: colorScheme.onSurface.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}
