import 'package:flutter/material.dart';

import '../../../core/layout/adaptive_layout.dart';
import '../../../core/constants/api_constants.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../models/app_notification.dart';
import '../../../models/conversation.dart';
import '../../../models/listing.dart';
import '../../auth/state/auth_scope.dart';
import '../../messaging/state/messaging_scope.dart';
import '../../messaging/state/messaging_state.dart';
import '../../messaging/view/chat_screen.dart';
import '../../seller_listings/state/seller_listing_scope.dart';
import '../../seller_listings/view/seller_listing_detail_screen.dart';
import '../../seller_listings/view/seller_listings_screen.dart';
import '../../seller_verification/view/seller_verification_screen.dart';
import '../../transactions/views/transaction_detail_screen.dart';
import '../state/notifications_controller.dart';
import '../state/notifications_scope.dart';
import '../state/notifications_state.dart';
import '../widgets/notification_filter_bar.dart';
import '../widgets/notification_tile.dart';

/// The caller's notification inbox.
///
/// Pushed from the bell icon on the Home AppBar. Reads the session-scoped
/// [NotificationsController] so the bell badge and this screen share state.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  late final NotificationsController _controller;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _controller = NotificationsScope.readOf(context);
    // Ensure the first page is loaded even if the badge-only call has been
    // the only network activity so far. Deferred to after the first frame:
    // `load()` notifies synchronously, and the Home bell listening to the same
    // controller must not be marked dirty while this route is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _controller.load();
      }
    });
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) {
      return;
    }
    final ScrollPosition position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 240) {
      _controller.loadMore();
    }
  }

  /// Whether a tap is already opening a target, from the first tap until the
  /// opened screen is popped.
  bool _opening = false;

  /// Taps a notification: mark it read optimistically, then open what it is
  /// about. A notification with no target, or one this client does not know,
  /// is only marked read and the screen stays put.
  Future<void> _onTap(AppNotification notification) async {
    unawaited(_controller.markRead(notification.id));
    await _openOnce(() => _openTarget(notification));
  }

  /// Runs [open] unless a target is already opening; a second tap is ignored
  /// until the first destination has been popped. The same guard as the
  /// Profile screen's, but one for the whole list: a tap on another
  /// notification during a slow chat lookup must not stack a second screen
  /// either.
  Future<void> _openOnce(Future<void> Function() open) async {
    if (_opening) {
      return;
    }
    _opening = true;
    try {
      await open();
    } finally {
      _opening = false;
    }
  }

  Future<void> _openTarget(AppNotification notification) async {
    final int? targetId = notification.actionId;
    switch (notification.action) {
      case NotificationAction.inquiry:
        if (targetId != null) {
          await _openConversation(targetId, notification.listingId);
        }
      case NotificationAction.transaction:
        if (targetId != null) {
          await _push(TransactionDetailScreen(transactionId: targetId));
        }
      case NotificationAction.listing:
        if (targetId != null) {
          await _openListing(targetId);
        }
      case NotificationAction.verification:
        await _push(
          SellerVerificationScreen(
            accountName: AuthScope.maybeOf(context)?.state.user?.name,
          ),
        );
      case NotificationAction.none:
        break;
    }
  }

  /// Pushes [screen] and completes when it is popped.
  Future<void> _push(Widget screen) {
    return Navigator.of(
      context,
    ).push<void>(MaterialPageRoute<void>(builder: (BuildContext _) => screen));
  }

  /// Opens the thread with [counterpartId], the inquirer.
  ///
  /// The chat needs the counterpart's name and the thread's listing, which the
  /// inbox already serves, so the inbox is re-read first: a notification can
  /// be newer than the copy in memory. The thread about [listingId] is
  /// preferred; any thread with the counterpart is the fallback, which is also
  /// what an older notification without a `listing_id` opens. When the re-read
  /// fails, a thread already in memory still opens; otherwise the message says
  /// the inbox could not be loaded rather than that the thread is gone.
  Future<void> _openConversation(int counterpartId, int? listingId) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final int? currentUserId = AuthScope.maybeOf(context)?.state.user?.id;
    final conversations = MessagingScope.readOf(context);
    if (currentUserId == null) {
      return;
    }

    await conversations.refresh();
    if (!mounted) {
      return;
    }

    final ConversationsState state = conversations.state;
    Conversation? match;
    for (final Conversation conversation in state.conversations) {
      if (conversation.counterpart.id != counterpartId) {
        continue;
      }
      if (listingId != null && conversation.listingId == listingId) {
        match = conversation;
        break;
      }
      match ??= conversation;
    }

    if (match == null) {
      final bool refreshFailed =
          state.status == ConversationsStatus.failed ||
          state.refreshErrorMessage != null;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            refreshFailed
                ? 'Could not load your conversations. Check your connection '
                      'and try again.'
                : 'This conversation is no longer available.',
          ),
        ),
      );
      return;
    }

    final Conversation conversation = match;
    await _push(
      ChatScreen(
        counterpart: conversation.counterpart,
        currentUserId: currentUserId,
        listingTitle: conversation.listingTitle,
        listingPrice: conversation.listingPrice,
        // As in Messages: the offer action belongs to the seller's side only,
        // and the server has already said which inquiry is eligible.
        offerInquiry: conversation.roles.contains('seller')
            ? conversation.eligibleInquiry
            : null,
        counterpartRole: conversation.counterpartRole,
      ),
    );
  }

  /// Opens the seller's own listing. There is no seller-facing detail
  /// endpoint, so the detail screen needs the listing from My Listings; when it
  /// is not in the loaded page, My Listings itself opens instead.
  Future<void> _openListing(int listingId) {
    Listing? listing;
    for (final Listing candidate in SellerListingScope.readOf(
      context,
    ).state.listings) {
      if (candidate.id == listingId) {
        listing = candidate;
        break;
      }
    }
    return _push(
      listing == null
          ? const SellerListingsScreen()
          : SellerListingDetailScreen(listing: listing),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: <Widget>[
          ListenableBuilder(
            listenable: _controller,
            builder: (BuildContext context, Widget? child) {
              final bool hasUnread = _controller.state.unreadCount > 0;
              return TextButton(
                onPressed: hasUnread ? _controller.markAllRead : null,
                child: const Text('Mark all read'),
              );
            },
          ),
        ],
      ),
      // Side insets only (a landscape notch): the app bar owns the top.
      body: SafeArea(
        top: false,
        bottom: false,
        child: AdaptiveContent(
          maxWidth: ContentWidth.list,
          child: ListenableBuilder(
            listenable: _controller,
            builder: (BuildContext context, Widget? child) {
              final NotificationsState state = _controller.state;

              return Column(
                children: <Widget>[
                  NotificationFilterBar(
                    filters: NotificationEndpoints.filterTypes,
                    selected: state.activeFilter,
                    onSelected: _controller.applyFilter,
                  ),
                  if (state.loadMoreErrorMessage != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.screenGutter,
                      ),
                      child: Text(
                        state.loadMoreErrorMessage!,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  Expanded(
                    child: switch (state.status) {
                      NotificationsStatus.initial ||
                      NotificationsStatus.loading => const Center(
                        child: CircularProgressIndicator(),
                      ),
                      NotificationsStatus.failed => _ErrorState(
                        message: state.errorMessage ?? 'Something went wrong.',
                        onRetry: _controller.refresh,
                      ),
                      _ =>
                        state.isEmpty
                            ? const _EmptyState()
                            : RefreshIndicator(
                                onRefresh: _controller.refresh,
                                child: _NotificationList(
                                  state: state,
                                  scrollController: _scrollController,
                                  onTap: _onTap,
                                ),
                              ),
                    },
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

// Local helper so the file does not import dart:async.
void unawaited(Future<void> future) {
  future.ignore();
}

class _NotificationList extends StatelessWidget {
  const _NotificationList({
    required this.state,
    required this.scrollController,
    required this.onTap,
  });

  final NotificationsState state;
  final ScrollController scrollController;
  final ValueChanged<AppNotification> onTap;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      controller: scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: state.notifications.length + 1,
      separatorBuilder: (BuildContext context, int index) =>
          const Divider(height: 1, indent: 68),
      itemBuilder: (BuildContext context, int index) {
        if (index == state.notifications.length) {
          return _ListFooter(state: state);
        }
        final AppNotification notification = state.notifications[index];
        return NotificationTile(
          notification: notification,
          onTap: () => onTap(notification),
        );
      },
    );
  }
}

class _ListFooter extends StatelessWidget {
  const _ListFooter({required this.state});

  final NotificationsState state;

  @override
  Widget build(BuildContext context) {
    if (state.isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return const SizedBox(height: AppSpacing.md);
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: <Widget>[
        // At least this tall, so the message sits mid-screen, but free to grow
        // on a short landscape screen or with a large font instead of
        // overflowing.
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: MediaQuery.sizeOf(context).height * 0.45,
          ),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.screenGutter),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Icon(
                    Icons.notifications_none_outlined,
                    size: 48,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text('No notifications', style: theme.textTheme.titleMedium),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Updates about your listings, inquiries, and account will appear here.',
                    style: theme.textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.screenGutter),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.error_outline, size: 48),
            const SizedBox(height: AppSpacing.sm),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: AppSpacing.md),
            FilledButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}
