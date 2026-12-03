import 'package:flutter/material.dart';

import '../../../core/layout/adaptive_layout.dart';
import '../../../core/realtime/realtime_scope.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../models/transaction.dart';
import '../../../repositories/transaction_repository.dart';
import '../state/transaction_scope.dart';
import '../state/transactions_controller.dart';
import '../state/transactions_filter.dart';
import '../state/transactions_state.dart';
import '../widgets/transaction_filter_bar.dart';
import 'transaction_tab.dart';

/// The authenticated user's transactions, filtered by lifecycle state.
///
/// Buyer Mode passes [TransactionRole.buyer] and calls the screen **My
/// Purchases**; Seller Mode passes [TransactionRole.seller] and calls it **My
/// Sales**. Every query sends that role, so the two sides never mix. The server
/// derives the caller from the token; no user id is sent.
///
/// "All" is the default and sends no `status`; the three working filters send
/// the three statuses the backend persists. The design's extra "Pending" chip
/// is not shown — it is the same server state as "Ongoing" — see
/// [TransactionsFilter].
///
/// The Completed filter lists records completed by the buyer's receipt
/// confirmation after the seller reports pickup or delivery.
class TransactionsScreen extends StatefulWidget {
  const TransactionsScreen({
    required this.role,
    this.isActive = true,
    super.key,
  });

  /// The side of the caller's records this screen shows. Fixed for the
  /// screen's life because the shell selects it from the Account Mode.
  final TransactionRole role;

  /// Whether the shell currently shows this tab.
  ///
  /// The shell keeps the screen alive in an `IndexedStack`, so switching back
  /// to it does not rebuild the state. Flipping this from `false` to `true`
  /// refreshes whatever each filter has already loaded, which is how a
  /// transaction created in a chat appears without replacing the screen or
  /// forcing the user to pull down. The default is `true` so a standalone
  /// screen (Seller Home's pushed route) keeps its ordinary initial load.
  final bool isActive;

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen> {
  late final Map<TransactionsFilter, TransactionsController> _controllers;
  TransactionsFilter _filter = TransactionsFilter.all;

  @override
  void initState() {
    super.initState();
    // Read once: the repository identity never changes for the session.
    final TransactionRepository repository = TransactionScope.readOf(context);
    final realtime = RealtimeScope.maybeOf(context);
    _controllers = <TransactionsFilter, TransactionsController>{
      for (final TransactionsFilter filter in TransactionsFilter.values)
        filter: TransactionsController(
          repository,
          filter.status,
          role: widget.role,
          realtimeEvents: realtime?.events,
          connection: realtime?.connected,
        ),
    };
    _controllers[TransactionsFilter.all]!.loadInitial();
  }

  @override
  void didUpdateWidget(TransactionsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      // Refresh only the filters that have loaded something. An unopened
      // filter still has its initial load waiting for the first selection.
      for (final TransactionsController controller in _controllers.values) {
        if (controller.state.status != TransactionsStatus.initial) {
          controller.refresh();
        }
      }
    }
  }

  @override
  void dispose() {
    for (final TransactionsController controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _select(TransactionsFilter filter) {
    if (filter == _filter) {
      return;
    }
    setState(() => _filter = filter);

    final TransactionsController controller = _controllers[filter]!;
    // Load lazily, once. Re-selecting a filter keeps what it already loaded.
    if (controller.state.status == TransactionsStatus.initial) {
      controller.loadInitial();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String sectionTitle = widget.role == TransactionRole.seller
        ? 'My Sales'
        : 'My Purchases';

    return Scaffold(
      appBar: AppBar(title: const Text('Transactions')),
      body: SafeArea(
        child: AdaptiveContent(
          maxWidth: ContentWidth.wide,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenGutter,
                  AppSpacing.md,
                  AppSpacing.screenGutter,
                  AppSpacing.xs,
                ),
                child: Text(sectionTitle, style: theme.textTheme.titleLarge),
              ),
              TransactionFilterBar(selected: _filter, onSelected: _select),
              const SizedBox(height: AppSpacing.xs),
              Expanded(
                child: TransactionsTab(
                  // One live list at a time. The controllers keep the loaded
                  // pages, so switching back shows them immediately.
                  key: ValueKey<TransactionsFilter>(_filter),
                  controller: _controllers[_filter]!,
                  filter: _filter,
                  role: widget.role,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
