import 'package:flutter/material.dart';

import '../../../core/layout/adaptive_layout.dart';
import '../../../core/realtime/realtime_scope.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/app_formatters.dart';
import '../../../widgets/initials_avatar.dart';
import '../../../models/received_inquiry.dart';
import '../../../models/seller_activity.dart';
import '../../../models/seller_dashboard.dart';
import '../../../repositories/inquiry_repository.dart';
import '../../../repositories/seller_activity_repository.dart';
import '../../../widgets/paged_list_state_views.dart';
import '../../inquiries/state/received_inquiries_controller.dart';
import '../../inquiries/state/received_inquiries_state.dart';
import '../state/seller_activity_controller.dart';
import '../state/seller_dashboard_controller.dart';
import '../state/seller_dashboard_scope.dart';
import '../state/seller_dashboard_state.dart';
import '../widgets/seller_activity_tile.dart';

/// The seller dashboard shown on Seller Home.
///
/// Every value comes from real seller-scoped endpoints:
/// `GET /seller/dashboard` for the summary, and — when a repository is supplied
/// — `GET /seller/inquiries` for the attention list and
/// `GET /seller/activities` for recent activity. Loading, empty, error,
/// refresh and zero-count states are rendered from those responses; nothing is
/// estimated.
///
/// The attention and activity sections are previews: they show at most
/// [attentionPreviewLimit] and [activityPreviewLimit] rows. The full lists live
/// behind View all / See All, and the counts are never derived from a preview.
class SellerDashboardView extends StatefulWidget {
  const SellerDashboardView({
    required this.onOpenListings,
    required this.onOpenInquiries,
    required this.onOpenTransactions,
    required this.onAddListing,
    this.inquiriesRepository,
    this.activityRepository,
    this.onOpenOffer,
    this.onOpenTransaction,
    this.onSeeAllActivities,
    super.key,
  });

  /// At most this many actionable inquiries are previewed.
  static const int attentionPreviewLimit = 2;

  /// At most this many recent events are previewed.
  static const int activityPreviewLimit = 3;

  /// At or above this content width the four metrics sit in one row.
  static const double wideMetricsBreakpoint = 520;

  final VoidCallback onOpenListings;
  final VoidCallback onOpenInquiries;
  final VoidCallback onOpenTransactions;

  /// Opens the existing create-listing form; the dashboard refreshes when the
  /// returned future completes.
  final Future<void> Function() onAddListing;

  /// Optional so the view can be mounted without the inquiry scope (tests, or
  /// a future host that does not show attention items). When null the section
  /// is omitted rather than showing invented rows.
  final InquiryRepository? inquiriesRepository;

  /// Optional seller activity repository; the section is omitted when null.
  final SellerActivityRepository? activityRepository;

  /// Opens the existing buyer conversation for an offer event. The second
  /// argument is the transaction id when the offer was accepted.
  final void Function(int buyerId, int? transactionId)? onOpenOffer;

  /// Opens the existing transaction detail screen.
  final ValueChanged<int>? onOpenTransaction;

  /// Opens the All Activities screen; the section's heading shows See All only
  /// when this is supplied.
  final VoidCallback? onSeeAllActivities;

  @override
  State<SellerDashboardView> createState() => _SellerDashboardViewState();
}

class _SellerDashboardViewState extends State<SellerDashboardView> {
  late final SellerDashboardController _controller;
  ReceivedInquiriesController? _attention;
  SellerActivityController? _activity;

  @override
  void initState() {
    super.initState();
    final realtime = RealtimeScope.maybeOf(context);
    _controller = SellerDashboardController(
      SellerDashboardScope.readOf(context),
      realtimeEvents: realtime?.events,
      connection: realtime?.connected,
    );
    _controller.loadInitial();

    final InquiryRepository? repository = widget.inquiriesRepository;
    if (repository != null) {
      _attention = ReceivedInquiriesController(
        repository,
        realtimeEvents: realtime?.events,
        connection: realtime?.connected,
      )..loadInitial();
    }

    final SellerActivityRepository? activities = widget.activityRepository;
    if (activities != null) {
      _activity = SellerActivityController(activities)..load();
    }
  }

  @override
  void dispose() {
    _activity?.dispose();
    _attention?.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    await Future.wait<void>(<Future<void>>[
      _controller.refresh(),
      if (_attention != null) _attention!.refresh(),
      if (_activity != null) _activity!.refresh(),
    ]);
  }

  Future<void> _addListing() async {
    await widget.onAddListing();
    if (mounted) {
      await _controller.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListenableBuilder(
        listenable: Listenable.merge(
          <Listenable?>[
            _controller,
            _attention,
            _activity,
          ].whereType<Listenable>().toList(growable: false),
        ),
        builder: (BuildContext context, Widget? child) {
          return _buildBody(context, _controller.state);
        },
      ),
    );
  }

  Widget _buildBody(BuildContext context, SellerDashboardState state) {
    final SellerDashboard? dashboard = state.dashboard;

    // Keyed by phase only: a background refresh keeps the 'content' key, so
    // data updates swap in place with no fade and no layout jump.
    final Widget child;
    if (state.status == SellerDashboardStatus.failed) {
      child = KeyedSubtree(
        key: const ValueKey<String>('dashboard-error'),
        child: _scroll(
          child: _DashboardErrorCard(
            message: state.errorMessage ?? 'Could not load your dashboard.',
            onRetry: _controller.retry,
          ),
        ),
      );
    } else if (dashboard == null) {
      child = KeyedSubtree(
        key: const ValueKey<String>('dashboard-loading'),
        child: _scroll(
          child: _DashboardSkeleton(
            showAttention: _attention != null,
            showActivity: _activity != null,
          ),
        ),
      );
    } else {
      child = KeyedSubtree(
        key: const ValueKey<String>('dashboard-content'),
        child: _scroll(child: _content(state, dashboard)),
      );
    }

    return AnimatedSwitcher(
      duration: _fadeDuration(context),
      // Top-aligned like the scroll view it wraps: the host gives loose
      // constraints, and the default centring would float a short dashboard.
      layoutBuilder: (Widget? current, List<Widget> previous) => Stack(
        alignment: Alignment.topCenter,
        children: <Widget>[...previous, ?current],
      ),
      child: child,
    );
  }

  Widget _content(SellerDashboardState state, SellerDashboard dashboard) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (state.refreshErrorMessage != null) ...<Widget>[
          PagedListRefreshNotice(
            message: state.refreshErrorMessage!,
            onRetry: _controller.refresh,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        const _SectionHeader(title: 'Business Overview'),
        const SizedBox(height: AppSpacing.xxs),
        _MetricGrid(
          dashboard: dashboard,
          onOpenListings: widget.onOpenListings,
          onOpenInquiries: widget.onOpenInquiries,
          onOpenTransactions: widget.onOpenTransactions,
        ),
        const SizedBox(height: AppSpacing.md),
        _AddListingCard(
          onTap: _addListing,
          isFirstListing: !dashboard.hasActivity,
        ),
        ..._pairedSections(
          attention: _attention == null
              ? null
              : _AttentionSection(
                  controller: _attention!,
                  onOpenInquiries: widget.onOpenInquiries,
                ),
          activity: _activity == null
              ? null
              : _RecentActivitySection(
                  controller: _activity!,
                  onOpenInquiries: widget.onOpenInquiries,
                  onOpenListings: widget.onOpenListings,
                  onOpenTransactions: widget.onOpenTransactions,
                  onOpenOffer: widget.onOpenOffer,
                  onOpenTransaction: widget.onOpenTransaction,
                  onSeeAll: widget.onSeeAllActivities,
                ),
        ),
      ],
    );
  }

  Widget _scroll({required Widget child}) {
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenGutter,
        AppSpacing.md,
        AppSpacing.screenGutter,
        AppSpacing.xl,
      ),
      child: child,
    );
  }
}

/// Needs Your Attention and Recent Activity, below the action card: stacked on
/// a phone as before, side by side on a canvas wide enough for two readable
/// columns. Used by the content and its skeleton, so both share one layout.
List<Widget> _pairedSections({Widget? attention, Widget? activity}) {
  if (attention != null && activity != null) {
    return <Widget>[
      const SizedBox(height: AppSpacing.lg),
      AdaptivePair(
        first: attention,
        second: activity,
        stackedGap: AppSpacing.lg,
      ),
    ];
  }
  return <Widget>[
    for (final Widget section in <Widget?>[
      attention,
      activity,
    ].whereType<Widget>()) ...<Widget>[
      const SizedBox(height: AppSpacing.lg),
      section,
    ],
  ];
}

/// A short fade between loading, error and content; none with reduced motion.
Duration _fadeDuration(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false
    ? Duration.zero
    : const Duration(milliseconds: 180);

/// A section title with an optional count and an optional link on one line.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    this.count,
    this.countLabel,
    this.actionLabel,
    this.onAction,
  });

  final String title;

  /// Displayed beside the title, e.g. "2" or "15+".
  final String? count;

  /// What [count] means, for screen readers.
  final String? countLabel;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    // Every heading row is at least one touch target tall, with or without a
    // link, so the skeleton's heading rows match and nothing shifts.
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppSizes.minTouchTarget),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Row(
              children: <Widget>[
                Flexible(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (count != null) ...<Widget>[
                  const SizedBox(width: AppSpacing.xs),
                  Semantics(
                    label: countLabel,
                    excludeSemantics: countLabel != null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs,
                        vertical: AppSpacing.xxxs,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primarySurface,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        count!,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(onPressed: onAction, child: Text(actionLabel!)),
        ],
      ),
    );
  }
}

/// Active Listings, Inquiries, Ongoing Transactions and Completed Sales as four
/// separate cards: two per row on a phone, all four in one row when the
/// content is wide enough (tablet, web). Each card opens the screen behind its
/// number.
class _MetricGrid extends StatelessWidget {
  const _MetricGrid({
    required this.dashboard,
    required this.onOpenListings,
    required this.onOpenInquiries,
    required this.onOpenTransactions,
  });

  final SellerDashboard dashboard;
  final VoidCallback onOpenListings;
  final VoidCallback onOpenInquiries;
  final VoidCallback onOpenTransactions;

  @override
  Widget build(BuildContext context) {
    final List<Widget> cards = <Widget>[
      _MetricCard(
        icon: Icons.storefront_outlined,
        label: 'Active Listings',
        value: dashboard.listings.active,
        onTap: onOpenListings,
      ),
      _MetricCard(
        icon: Icons.mark_email_unread_outlined,
        label: 'Inquiries',
        value: dashboard.inquiries.total,
        onTap: onOpenInquiries,
      ),
      _MetricCard(
        icon: Icons.pending_actions_outlined,
        label: 'Ongoing Transactions',
        value: dashboard.transactions.pending,
        onTap: onOpenTransactions,
      ),
      _MetricCard(
        icon: Icons.task_alt_outlined,
        label: 'Completed Sales',
        value: dashboard.transactions.completed,
        onTap: onOpenTransactions,
      ),
    ];

    return _MetricLayout(cards: cards);
  }
}

/// Lays four equal-height cells out as 2×2, or 1×4 when wide. Shared by the
/// metrics and their skeleton so loading never shifts the layout.
class _MetricLayout extends StatelessWidget {
  const _MetricLayout({required this.cards});

  final List<Widget> cards;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final int perRow =
            constraints.maxWidth >= SellerDashboardView.wideMetricsBreakpoint
            ? cards.length
            : 2;
        final List<Widget> rows = <Widget>[];
        for (int start = 0; start < cards.length; start += perRow) {
          final List<Widget> rowCards = cards.sublist(
            start,
            (start + perRow).clamp(0, cards.length),
          );
          if (rows.isNotEmpty) {
            rows.add(const SizedBox(height: AppSpacing.sm));
          }
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  for (int i = 0; i < rowCards.length; i++) ...<Widget>[
                    if (i > 0) const SizedBox(width: AppSpacing.sm),
                    Expanded(child: rowCards[i]),
                  ],
                ],
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        );
      },
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final int value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: MergeSemantics(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _IconTile(icon: icon),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  '$value',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                  maxLines: 1,
                ),
                const SizedBox(height: AppSpacing.xxxs),
                Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The 32dp pale-green icon square used by the metric cards.
class _IconTile extends StatelessWidget {
  const _IconTile({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: AppColors.primarySurface,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Icon(icon, size: 18, color: AppColors.primary),
    );
  }
}

/// The primary action: opens the existing create-listing form, which keeps its
/// own rules (a draft first, submitted for review separately).
class _AddListingCard extends StatelessWidget {
  const _AddListingCard({required this.onTap, required this.isFirstListing});

  final VoidCallback onTap;

  /// No listing, inquiry or transaction yet: the copy invites a first listing.
  final bool isFirstListing;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Material(
      color: AppColors.primary,
      borderRadius: BorderRadius.circular(AppRadius.md),
      clipBehavior: Clip.antiAlias,
      child: MergeSemantics(
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: const Icon(Icons.add, color: Colors.white),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          'Add listing',
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xxxs),
                        Text(
                          isFirstListing
                              ? 'Create your first listing to start '
                                    'receiving inquiries.'
                              : 'Create a livestock listing and submit it '
                                    'for review.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Colors.white.withValues(alpha: 0.88),
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  const Icon(Icons.chevron_right, color: Colors.white),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Inquiries that still wait for the seller's offer (`can_make_offer`), the
/// only genuinely actionable item the mobile API exposes.
class _AttentionSection extends StatelessWidget {
  const _AttentionSection({
    required this.controller,
    required this.onOpenInquiries,
  });

  final ReceivedInquiriesController controller;
  final VoidCallback onOpenInquiries;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ReceivedInquiriesState state = controller.state;
    final bool loading =
        state.status == ReceivedInquiriesStatus.initial ||
        state.status == ReceivedInquiriesStatus.loading;
    final bool failed = state.status == ReceivedInquiriesStatus.failed;
    final List<ReceivedInquiry> actionable = state.inquiries
        .where((ReceivedInquiry inquiry) => inquiry.canMakeOffer)
        .toList(growable: false);

    // The count covers every loaded actionable inquiry, not just the preview.
    // With more pages on the server it is a lower bound, shown as "N+".
    String? count;
    if (!loading && !failed && actionable.isNotEmpty) {
      count = state.hasMorePages
          ? '${actionable.length}+'
          : '${actionable.length}';
    }

    final Widget body;
    if (failed) {
      body = Row(
        children: <Widget>[
          Expanded(
            child: Text(
              'Could not load inquiries.',
              style: theme.textTheme.bodySmall,
            ),
          ),
          TextButton(
            onPressed: controller.loadInitial,
            child: const Text('Retry'),
          ),
        ],
      );
    } else if (loading) {
      body = const _AttentionSkeleton();
    } else if (actionable.isEmpty) {
      body = const _EmptyState(
        icon: Icons.check_circle_outline,
        title: "You're all caught up",
        message: 'Inquiries waiting for your offer will appear here.',
      );
    } else {
      final List<ReceivedInquiry> shown = actionable
          .take(SellerDashboardView.attentionPreviewLimit)
          .toList(growable: false);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (int i = 0; i < shown.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: AppSpacing.xs),
            _AttentionCard(inquiry: shown[i], onTap: onOpenInquiries),
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _SectionHeader(
          title: 'Needs Your Attention',
          count: count,
          countLabel: count == null
              ? null
              : '$count ${count == '1' ? 'inquiry' : 'inquiries'} '
                    'waiting for your offer',
          actionLabel: 'View all',
          onAction: !loading && !failed && state.inquiries.isNotEmpty
              ? onOpenInquiries
              : null,
        ),
        const SizedBox(height: AppSpacing.xxs),
        body,
      ],
    );
  }
}

/// One inquiry waiting for an offer: who asked, about what, and what they said.
class _AttentionCard extends StatelessWidget {
  const _AttentionCard({required this.inquiry, required this.onTap});

  final ReceivedInquiry inquiry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String buyer = inquiry.buyer?.name ?? 'Unknown buyer';
    final String listing =
        inquiry.listing?.title ?? 'Listing no longer available';
    final int quantity = inquiry.requestedQuantity;
    final String preview = inquiry.message.trim().isNotEmpty
        ? inquiry.message.trim()
        : (inquiry.subject ?? '').trim();
    final String time = AppFormatters.formatRelative(inquiry.createdAt);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: MergeSemantics(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.sm),
            child: Row(
              children: <Widget>[
                InitialsAvatar(name: buyer, radius: 20),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      LayoutBuilder(
                        builder:
                            (BuildContext context, BoxConstraints constraints) {
                              return Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      buyer,
                                      style: theme.textTheme.titleSmall,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (time.isNotEmpty) ...<Widget>[
                                    const SizedBox(width: AppSpacing.xs),
                                    // At most half the row, so a large
                                    // accessibility font ellipsizes the time
                                    // instead of overflowing the card.
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: constraints.maxWidth / 2,
                                      ),
                                      child: Text(
                                        time,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: AppColors.textSecondary,
                                            ),
                                      ),
                                    ),
                                  ],
                                ],
                              );
                            },
                      ),
                      const SizedBox(height: AppSpacing.xxxs),
                      Text(
                        '$listing · $quantity '
                        '${quantity == 1 ? 'animal' : 'animals'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.text,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (preview.isNotEmpty) ...<Widget>[
                        const SizedBox(height: AppSpacing.xxxs),
                        Text(
                          preview,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The latest genuine seller events, newest first, capped at
/// [SellerDashboardView.activityPreviewLimit]. The complete history is on
/// All Activities (See All).
///
/// Each row navigates only when its context identifies an existing record:
/// inquiry events open the inbox, offers open the buyer conversation (or the
/// inbox when the buyer id is missing), listing events open My Listings, and
/// transaction events open the transaction detail (or the Transactions tab when
/// the id is missing). No row is ever routed to a guessed record.
class _RecentActivitySection extends StatelessWidget {
  const _RecentActivitySection({
    required this.controller,
    required this.onOpenInquiries,
    required this.onOpenListings,
    required this.onOpenTransactions,
    required this.onOpenOffer,
    required this.onOpenTransaction,
    required this.onSeeAll,
  });

  final SellerActivityController controller;
  final VoidCallback onOpenInquiries;
  final VoidCallback onOpenListings;
  final VoidCallback onOpenTransactions;
  final void Function(int buyerId, int? transactionId)? onOpenOffer;
  final ValueChanged<int>? onOpenTransaction;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _SectionHeader(
          title: 'Recent Activity',
          actionLabel: 'See All',
          onAction: onSeeAll,
        ),
        const SizedBox(height: AppSpacing.xxs),
        _body(Theme.of(context)),
      ],
    );
  }

  Widget _body(ThemeData theme) {
    final SellerActivityState state = controller.state;

    switch (state.status) {
      case SellerActivityStatus.initial:
      case SellerActivityStatus.loading:
        return const _ActivitySkeleton();
      case SellerActivityStatus.failed:
        return Row(
          children: <Widget>[
            Expanded(
              child: Text(
                state.errorMessage ?? 'Could not load recent activity.',
                style: theme.textTheme.bodySmall,
              ),
            ),
            TextButton(onPressed: controller.retry, child: const Text('Retry')),
          ],
        );
      case SellerActivityStatus.empty:
        return const _EmptyState(
          icon: Icons.history,
          title: 'No recent activity',
          message:
              'Updates on your listings, inquiries and sales will appear here.',
        );
      case SellerActivityStatus.ready:
        final List<SellerActivity> shown = state.activities
            .take(SellerDashboardView.activityPreviewLimit)
            .toList(growable: false);
        // One bordered list with hairlines between the compact rows.
        return Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (int i = 0; i < shown.length; i++) ...<Widget>[
                if (i > 0) const Divider(height: 1),
                SellerActivityTile(
                  activity: shown[i],
                  onTap: _actionFor(shown[i]),
                  boxed: true,
                ),
              ],
            ],
          ),
        );
    }
  }

  VoidCallback? _actionFor(SellerActivity activity) {
    final String action = activity.action;

    if (action.startsWith('inquiry')) {
      return onOpenInquiries;
    }

    if (action.startsWith('offer')) {
      final int? buyerId = activity.buyerId;
      if (buyerId != null && onOpenOffer != null) {
        return () => onOpenOffer!(buyerId, activity.transactionId);
      }
      return onOpenInquiries;
    }

    if (action.startsWith('listing')) {
      return onOpenListings;
    }

    if (action.startsWith('transaction')) {
      final int? id = activity.transactionId ?? activity.targetId;
      if (id != null && onOpenTransaction != null) {
        return () => onOpenTransaction!(id);
      }
      return onOpenTransactions;
    }

    return null;
  }
}

/// A compact bordered empty state: icon, title, one supporting line.
class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: <Widget>[
            Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                color: AppColors.primarySurface,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 22, color: AppColors.primary),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(title, style: theme.textTheme.titleSmall),
                  const SizedBox(height: AppSpacing.xxxs),
                  Text(
                    message,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashboardErrorCard extends StatelessWidget {
  const _DashboardErrorCard({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          children: <Widget>[
            const Icon(
              Icons.cloud_off_outlined,
              size: 36,
              color: AppColors.error,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Could not load your dashboard',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Skeletons: static placeholder blocks in the final layout's shape, so the
// switch to real content does not move anything. No shimmer (DESIGN.md §15).
// ---------------------------------------------------------------------------

/// The whole dashboard before its first response.
class _DashboardSkeleton extends StatelessWidget {
  const _DashboardSkeleton({
    required this.showAttention,
    required this.showActivity,
  });

  final bool showAttention;
  final bool showActivity;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading your dashboard...',
      container: true,
      liveRegion: true,
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const _SkeletonHeader(),
            const SizedBox(height: AppSpacing.xxs),
            const _MetricLayout(
              cards: <Widget>[
                _MetricSkeleton(),
                _MetricSkeleton(),
                _MetricSkeleton(),
                _MetricSkeleton(),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            // About the action card's height with a one-line description.
            const _SkeletonBox(height: 66),
            ..._pairedSections(
              attention: showAttention
                  ? const Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _SkeletonHeader(),
                        SizedBox(height: AppSpacing.xxs),
                        _AttentionSkeleton(),
                      ],
                    )
                  : null,
              activity: showActivity
                  ? const Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _SkeletonHeader(),
                        SizedBox(height: AppSpacing.xxs),
                        _ActivitySkeleton(),
                      ],
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// A section heading's footprint (the heading row is a 48dp link row).
class _SkeletonHeader extends StatelessWidget {
  const _SkeletonHeader();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: AppSizes.minTouchTarget,
      child: Align(
        alignment: Alignment.centerLeft,
        child: _SkeletonBox(width: 150, height: 16),
      ),
    );
  }
}

class _MetricSkeleton extends StatelessWidget {
  const _MetricSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Card(
      child: Padding(
        padding: EdgeInsets.all(AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _SkeletonBox(width: 32, height: 32),
            SizedBox(height: AppSpacing.xs),
            _SkeletonBox(width: 36, height: 26),
            SizedBox(height: AppSpacing.xxs),
            _SkeletonBox(width: 88, height: 12),
          ],
        ),
      ),
    );
  }
}

/// Two inquiry-card placeholders, or a semantics-labelled loading region when
/// shown on its own inside a loaded dashboard.
class _AttentionSkeleton extends StatelessWidget {
  const _AttentionSkeleton();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading inquiries...',
      container: true,
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (int i = 0; i < SellerDashboardView.attentionPreviewLimit; i++)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : AppSpacing.xs),
                child: const Card(
                  child: Padding(
                    padding: EdgeInsets.all(AppSpacing.sm),
                    child: Row(
                      children: <Widget>[
                        _SkeletonBox(width: 40, height: 40, circle: true),
                        SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              _SkeletonBox(width: 120, height: 14),
                              SizedBox(height: AppSpacing.xxs),
                              _SkeletonBox(width: 180, height: 12),
                              SizedBox(height: AppSpacing.xxs),
                              _SkeletonBox(height: 12),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ActivitySkeleton extends StatelessWidget {
  const _ActivitySkeleton();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading recent activity...',
      container: true,
      child: ExcludeSemantics(
        child: Card(
          child: Column(
            children: <Widget>[
              for (
                int i = 0;
                i < SellerDashboardView.activityPreviewLimit;
                i++
              ) ...<Widget>[
                if (i > 0) const Divider(height: 1),
                const Padding(
                  padding: EdgeInsets.all(AppSpacing.sm),
                  child: Row(
                    children: <Widget>[
                      _SkeletonBox(width: 36, height: 36),
                      SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            _SkeletonBox(width: 140, height: 14),
                            SizedBox(height: AppSpacing.xxs),
                            _SkeletonBox(height: 12),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// One grey placeholder block. Width defaults to the available width.
class _SkeletonBox extends StatelessWidget {
  const _SkeletonBox({this.width, required this.height, this.circle = false});

  final double? width;
  final double height;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey<String>('skeleton-box'),
      width: width ?? double.infinity,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.border,
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circle ? null : BorderRadius.circular(6),
      ),
    );
  }
}
