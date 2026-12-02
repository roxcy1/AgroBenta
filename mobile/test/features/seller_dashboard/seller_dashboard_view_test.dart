import 'dart:async';

import 'package:agrobenta_mobile/core/realtime/realtime_client.dart';
import 'package:agrobenta_mobile/core/realtime/realtime_controller.dart';
import 'package:agrobenta_mobile/core/realtime/realtime_event.dart';
import 'package:agrobenta_mobile/core/realtime/realtime_scope.dart';
import 'package:agrobenta_mobile/core/theme/app_theme.dart';
import 'package:agrobenta_mobile/features/seller_dashboard/state/seller_dashboard_scope.dart';
import 'package:agrobenta_mobile/features/seller_dashboard/view/seller_dashboard_view.dart';
import 'package:agrobenta_mobile/repositories/inquiry_repository.dart';
import 'package:agrobenta_mobile/repositories/seller_activity_repository.dart';
import 'package:agrobenta_mobile/repositories/seller_dashboard_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/auth_fakes.dart';
import '../../support/inquiry_fakes.dart';
import '../../support/seller_dashboard_fakes.dart';

void main() {
  late FakeTokenStore tokenStore;
  late List<RecordedRequest> recorded;

  setUp(() {
    tokenStore = FakeTokenStore('token');
    recorded = <RecordedRequest>[];
  });

  SellerDashboardRepository repository(
    Future<http.Response> Function(RecordedRequest request) handler,
  ) {
    return buildSellerDashboardRepository(
      tokenStore,
      handler,
      recorded: recorded,
    );
  }

  Future<void> pumpView(
    WidgetTester tester,
    SellerDashboardRepository dashboardRepository, {
    VoidCallback? onOpenListings,
    VoidCallback? onOpenInquiries,
    VoidCallback? onOpenTransactions,
    Future<void> Function()? onAddListing,
    InquiryRepository? inquiriesRepository,
    SellerActivityRepository? activityRepository,
    void Function(int buyerId, int? transactionId)? onOpenOffer,
    ValueChanged<int>? onOpenTransaction,
    VoidCallback? onSeeAllActivities,
    RealtimeController? realtime,
    bool reduceMotion = false,
    double textScale = 1,
  }) async {
    final Widget app = SellerDashboardScope(
      repository: dashboardRepository,
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (BuildContext context, Widget? child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduceMotion,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: Scaffold(
          body: SellerDashboardView(
            onOpenListings: onOpenListings ?? () {},
            onOpenInquiries: onOpenInquiries ?? () {},
            onOpenTransactions: onOpenTransactions ?? () {},
            onAddListing: onAddListing ?? () async {},
            inquiriesRepository: inquiriesRepository,
            activityRepository: activityRepository,
            onOpenOffer: onOpenOffer,
            onOpenTransaction: onOpenTransaction,
            onSeeAllActivities: onSeeAllActivities,
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      realtime == null ? app : RealtimeScope(controller: realtime, child: app),
    );
  }

  testWidgets('shows a loading state before the first response', (
    WidgetTester tester,
  ) async {
    final Completer<http.Response> response = Completer<http.Response>();
    await pumpView(tester, repository((_) => response.future));
    await tester.pump();

    // A skeleton in the final layout's shape, announced to screen readers.
    expect(find.bySemanticsLabel('Loading your dashboard...'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('skeleton-box')), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Active Listings'), findsNothing);

    response.complete(sellerDashboardResponse());
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('skeleton-box')), findsNothing);
    expect(find.text('Active Listings'), findsOneWidget);
  });

  testWidgets('shows the exact counts in the summary grid', (
    WidgetTester tester,
  ) async {
    await pumpView(tester, repository((_) async => sellerDashboardResponse()));
    await tester.pumpAndSettle();

    expect(find.text('Active Listings'), findsOneWidget);
    expect(
      find.text('2'),
      findsNWidgets(2),
      reason: 'active listings and ongoing transactions are both 2',
    );
    expect(find.text('Inquiries'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('Ongoing Transactions'), findsOneWidget);
    expect(find.text('Completed Sales'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(recorded.single.apiPath, '/seller/dashboard');
  });

  testWidgets('renders zero counts and the no-activity copy', (
    WidgetTester tester,
  ) async {
    await pumpView(
      tester,
      repository(
        (_) async => sellerDashboardResponse(
          dashboard: sellerDashboardJson(
            totalListings: 0,
            draft: 0,
            pendingListings: 0,
            active: 0,
            sold: 0,
            inactive: 0,
            totalInquiries: 0,
            totalTransactions: 0,
            pendingTransactions: 0,
            completedTransactions: 0,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The first-listing invitation now lives on the Add listing card.
    expect(
      find.text('Create your first listing to start receiving inquiries.'),
      findsOneWidget,
    );
    expect(find.text('0'), findsNWidgets(4));
  });

  testWidgets('a first-load failure offers retry and recovers', (
    WidgetTester tester,
  ) async {
    final List<http.Response Function()> responses = <http.Response Function()>[
      sellerDashboardServerErrorResponse,
      sellerDashboardResponse,
    ];
    await pumpView(tester, repository((_) async => responses.removeAt(0)()));
    await tester.pumpAndSettle();

    expect(find.text('Could not load your dashboard'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(find.text('Could not load your dashboard'), findsNothing);
    expect(find.text('Inquiries'), findsOneWidget);
  });

  testWidgets('a failed refresh keeps the dashboard and shows a notice', (
    WidgetTester tester,
  ) async {
    final List<http.Response Function()> responses = <http.Response Function()>[
      sellerDashboardResponse,
      sellerDashboardServerErrorResponse,
    ];
    await pumpView(tester, repository((_) async => responses.removeAt(0)()));
    await tester.pumpAndSettle();

    final Future<void> refresh = tester
        .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
        .show();
    await tester.pump();
    await tester.pumpAndSettle();
    await refresh;

    expect(find.text('Inquiries'), findsOneWidget);
    expect(find.text('Something went wrong on the server.'), findsOneWidget);
  });

  testWidgets('summary tiles navigate to their existing destinations', (
    WidgetTester tester,
  ) async {
    bool openedListings = false;
    bool openedInquiries = false;
    bool openedTransactions = false;
    await pumpView(
      tester,
      repository((_) async => sellerDashboardResponse()),
      onOpenListings: () => openedListings = true,
      onOpenInquiries: () => openedInquiries = true,
      onOpenTransactions: () => openedTransactions = true,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Active Listings'));
    await tester.tap(find.text('Inquiries'));
    await tester.tap(find.text('Ongoing Transactions'));
    await tester.tap(find.text('Completed Sales'));

    expect(openedListings, isTrue);
    expect(openedInquiries, isTrue);
    expect(openedTransactions, isTrue);
  });

  testWidgets('Add listing invokes the supplied action', (
    WidgetTester tester,
  ) async {
    int calls = 0;
    await pumpView(
      tester,
      repository((_) async => sellerDashboardResponse()),
      onAddListing: () async => calls++,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add listing'));
    await tester.pumpAndSettle();

    expect(calls, 1);
  });

  testWidgets('Needs Your Attention lists actionable inquiries only', (
    WidgetTester tester,
  ) async {
    final InquiryRepository inquiryRepository = buildInquiryRepository(
      tokenStore,
      (RecordedRequest request) async => sellerInquiryListResponse(
        inquiries: <Map<String, dynamic>>[
          sellerInquiryJson(
            buyer: inquiryBuyerJson(name: 'Maria Santos'),
            canMakeOffer: true,
          ),
          sellerInquiryJson(
            id: 6,
            buyer: inquiryBuyerJson(id: 10, name: 'Not Actionable'),
            canMakeOffer: false,
          ),
        ],
      ),
      recorded: recorded,
    );

    bool openedInquiries = false;
    await pumpView(
      tester,
      repository((_) async => sellerDashboardResponse()),
      inquiriesRepository: inquiryRepository,
      onOpenInquiries: () => openedInquiries = true,
    );
    await tester.pumpAndSettle();

    expect(find.text('Needs Your Attention'), findsOneWidget);
    expect(find.text('Maria Santos'), findsOneWidget);
    expect(find.text('Not Actionable'), findsNothing);
    expect(find.text('View all'), findsOneWidget);

    await tester.tap(find.text('Maria Santos'));
    await tester.pumpAndSettle();
    expect(openedInquiries, isTrue);

    expect(
      recorded.where((RecordedRequest r) => r.apiPath == '/seller/inquiries'),
      hasLength(1),
    );
  });

  testWidgets(
    'no actionable inquiry shows the caught-up state, not other rows',
    (WidgetTester tester) async {
      bool openedInquiries = false;
      final InquiryRepository inquiryRepository = buildInquiryRepository(
        tokenStore,
        (RecordedRequest request) async => sellerInquiryListResponse(
          inquiries: <Map<String, dynamic>>[
            sellerInquiryJson(
              buyer: inquiryBuyerJson(name: 'Ana Reyes'),
              canMakeOffer: false,
            ),
          ],
        ),
        recorded: recorded,
      );

      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        inquiriesRepository: inquiryRepository,
        onOpenInquiries: () => openedInquiries = true,
      );
      await tester.pumpAndSettle();

      expect(find.text("You're all caught up"), findsOneWidget);
      expect(find.text('Ana Reyes'), findsNothing);
      // The inbox still holds that inquiry, so View all stays available.
      await tester.tap(find.text('View all'));
      expect(openedInquiries, isTrue);
    },
  );

  SellerActivityRepository activityRepository(
    Future<http.Response> Function(RecordedRequest request) handler,
  ) {
    return buildSellerActivityRepository(
      tokenStore,
      handler,
      recorded: recorded,
    );
  }

  String ago(Duration duration) =>
      DateTime.now().toUtc().subtract(duration).toIso8601String();

  group('recent activity', () {
    testWidgets('See All opens the All Activities screen callback', (
      WidgetTester tester,
    ) async {
      bool opened = false;
      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        activityRepository: activityRepository(
          (_) async => sellerActivityResponse(),
        ),
        onSeeAllActivities: () => opened = true,
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('See All'));
      await tester.tap(find.text('See All'));
      await tester.pumpAndSettle();

      expect(opened, isTrue);
    });

    testWidgets('renders at most three events, newest first, with timestamps', (
      WidgetTester tester,
    ) async {
      final List<Map<String, dynamic>> activities = <Map<String, dynamic>>[
        for (int index = 1; index <= 6; index++)
          sellerActivityJson(
            id: index,
            action: 'inquiry_created',
            label: 'Inquiry $index',
            createdAt: ago(Duration(hours: index)),
          ),
      ];

      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        activityRepository: activityRepository(
          (_) async => sellerActivityResponse(activities: activities),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Recent Activity'), findsOneWidget);
      expect(find.text('Inquiry 1'), findsOneWidget);
      expect(find.text('Inquiry 3'), findsOneWidget);
      expect(find.text('Inquiry 4'), findsNothing, reason: 'capped at three');
      expect(find.text('Inquiry 6'), findsNothing);
      expect(find.text('1 hour ago'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Inquiry 1')).dy,
        lessThan(tester.getTopLeft(find.text('Inquiry 2')).dy),
      );
    });

    testWidgets('shows loading, then the ready rows', (
      WidgetTester tester,
    ) async {
      final Completer<http.Response> pending = Completer<http.Response>();
      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        activityRepository: activityRepository((_) => pending.future),
      );
      // The dashboard has loaded; only the activity request is still pending.
      await tester.pumpAndSettle();
      expect(find.text('Active Listings'), findsOneWidget);

      expect(
        find.bySemanticsLabel('Loading recent activity...'),
        findsOneWidget,
      );

      pending.complete(
        sellerActivityResponse(
          activities: <Map<String, dynamic>>[
            sellerActivityJson(label: 'Offer accepted'),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Offer accepted'), findsOneWidget);
    });

    testWidgets('shows the empty and error states, with retry', (
      WidgetTester tester,
    ) async {
      int calls = 0;
      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        activityRepository: activityRepository((_) async {
          calls++;
          if (calls == 1) {
            return sellerActivityResponse(statusCode: 500);
          }
          return sellerActivityResponse();
        }),
      );
      await tester.pumpAndSettle();

      expect(find.text('Something went wrong on the server.'), findsOneWidget);
      await tester.ensureVisible(find.text('Retry'));
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.text('No recent activity'), findsOneWidget);
      expect(
        find.text(
          'Updates on your listings, inquiries and sales will appear here.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('renders a context-less event from the real response shape', (
      WidgetTester tester,
    ) async {
      final Map<String, dynamic> sold = sellerActivityJson(
        action: 'listing_marked_sold',
        label: 'Listing marked as sold',
        buyerId: null,
        offerId: null,
        transactionId: null,
        inquiryId: null,
      );
      sold['context'] = <String, dynamic>{};

      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        activityRepository: activityRepository(
          (_) async => sellerActivityResponse(
            activities: <Map<String, dynamic>>[sold],
          ),
        ),
        onOpenListings: () {},
      );
      await tester.pumpAndSettle();

      expect(find.text('Listing marked as sold'), findsOneWidget);
      expect(find.textContaining('unexpected response shape'), findsNothing);
    });

    testWidgets('navigates each event to its existing destination', (
      WidgetTester tester,
    ) async {
      bool openedInquiries = false;
      bool openedListings = false;
      int? offerBuyer;
      int? offerTransaction;
      int? transactionId;

      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        activityRepository: activityRepository(
          (_) async => sellerActivityResponse(
            activities: <Map<String, dynamic>>[
              sellerActivityJson(
                action: 'inquiry_created',
                label: 'Inquiry created',
              ),
              sellerActivityJson(
                id: 2,
                action: 'offer_accepted',
                label: 'Offer accepted',
                buyerId: 7,
                transactionId: 31,
              ),
              sellerActivityJson(
                id: 4,
                action: 'transaction_cancelled',
                label: 'Transaction cancelled',
                buyerId: null,
                offerId: null,
                transactionId: 42,
              ),
            ],
          ),
        ),
        onOpenInquiries: () => openedInquiries = true,
        onOpenListings: () => openedListings = true,
        onOpenOffer: (int buyerId, int? id) {
          offerBuyer = buyerId;
          offerTransaction = id;
        },
        onOpenTransaction: (int id) => transactionId = id,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Inquiry created'));
      await tester.tap(find.text('Offer accepted'));
      await tester.tap(find.text('Transaction cancelled'));
      await tester.pumpAndSettle();

      expect(openedInquiries, isTrue);
      expect(openedListings, isFalse);
      expect(offerBuyer, 7);
      expect(offerTransaction, 31);
      expect(transactionId, 42);
    });

    testWidgets('a listing event opens My Listings', (
      WidgetTester tester,
    ) async {
      bool openedListings = false;
      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        activityRepository: activityRepository(
          (_) async => sellerActivityResponse(
            activities: <Map<String, dynamic>>[
              sellerActivityJson(
                action: 'listing_approved',
                label: 'Listing approved',
              ),
            ],
          ),
        ),
        onOpenListings: () => openedListings = true,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Listing approved'));
      expect(openedListings, isTrue);
    });

    testWidgets('raw status values and raw action labels read as words', (
      WidgetTester tester,
    ) async {
      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        activityRepository: activityRepository(
          (_) async => sellerActivityResponse(
            activities: <Map<String, dynamic>>[
              // What TransactionFulfillmentService stores today.
              sellerActivityJson(
                action: 'transaction_fulfillment_updated',
                label: 'Transaction fulfillment updated',
                description: 'Transaction #12 fulfillment moved to picked_up.',
              ),
              // The resource falls back to the raw action for an unknown one.
              sellerActivityJson(
                id: 2,
                action: 'listing_inventory_reconciled',
                label: 'listing_inventory_reconciled',
                description: 'Moved to some_new_stage.',
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Transaction #12 fulfillment moved to Picked Up.'),
        findsOneWidget,
      );
      expect(find.text('Listing inventory reconciled'), findsOneWidget);
      expect(find.text('Moved to some new stage.'), findsOneWidget);
      expect(find.textContaining('_'), findsNothing);
    });

    testWidgets('a refresh keeps the rows on screen, even when it fails', (
      WidgetTester tester,
    ) async {
      final List<Completer<http.Response>> responses =
          <Completer<http.Response>>[];
      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        activityRepository: activityRepository((_) {
          final Completer<http.Response> next = Completer<http.Response>();
          responses.add(next);
          return next.future;
        }),
      );
      await tester.pump();
      responses.single.complete(
        sellerActivityResponse(
          activities: <Map<String, dynamic>>[
            sellerActivityJson(label: 'Offer accepted'),
          ],
        ),
      );
      await tester.pumpAndSettle();

      final Future<void> refresh = tester
          .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
          .show();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // In flight: the row is still there and no skeleton replaced it.
      expect(responses, hasLength(2));
      expect(find.text('Offer accepted'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('skeleton-box')), findsNothing);

      responses.last.complete(sellerActivityResponse(statusCode: 500));
      await tester.pumpAndSettle();
      await refresh;

      expect(find.text('Offer accepted'), findsOneWidget);
      expect(find.text('Something went wrong on the server.'), findsNothing);
    });
    testWidgets('an offer without a buyer id falls back to the inbox', (
      WidgetTester tester,
    ) async {
      bool openedInquiries = false;
      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        activityRepository: activityRepository(
          (_) async => sellerActivityResponse(
            activities: <Map<String, dynamic>>[
              sellerActivityJson(
                action: 'offer_declined',
                label: 'Offer declined',
                buyerId: null,
              ),
            ],
          ),
        ),
        onOpenInquiries: () => openedInquiries = true,
        onOpenOffer: (_, _) => fail('no buyer id, so no direct chat'),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Offer declined'));
      await tester.pumpAndSettle();

      expect(openedInquiries, isTrue);
    });

    testWidgets('pull-to-refresh re-queries once and rebuilds do not', (
      WidgetTester tester,
    ) async {
      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        activityRepository: activityRepository(
          (_) async => sellerActivityResponse(),
        ),
      );
      await tester.pumpAndSettle();

      int count() => recorded
          .where((RecordedRequest r) => r.apiPath == '/seller/activities')
          .length;
      expect(count(), 1);

      await tester.pump();
      expect(count(), 1, reason: 'rebuilds must not re-request');

      final Future<void> refresh = tester
          .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
          .show();
      await tester.pump();
      await tester.pumpAndSettle();
      await refresh;

      expect(count(), 2);
      expect(
        recorded
            .where((RecordedRequest r) => r.apiPath == '/seller/activities')
            .first
            .query,
        <String, String>{'limit': '5'},
      );
    });
  });

  group('Needs Your Attention preview', () {
    InquiryRepository inquiries(
      List<Map<String, dynamic>> rows, {
      int lastPage = 1,
    }) {
      return buildInquiryRepository(
        tokenStore,
        (RecordedRequest request) async =>
            sellerInquiryListResponse(inquiries: rows, lastPage: lastPage),
        recorded: recorded,
      );
    }

    Map<String, dynamic> actionable(int id, String name) => sellerInquiryJson(
      id: id,
      buyer: inquiryBuyerJson(id: 100 + id, name: name),
      canMakeOffer: true,
    );

    testWidgets('shows at most two, with an exact count of all actionable', (
      WidgetTester tester,
    ) async {
      bool openedInquiries = false;
      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        inquiriesRepository: inquiries(<Map<String, dynamic>>[
          actionable(1, 'Buyer One'),
          actionable(2, 'Buyer Two'),
          actionable(3, 'Buyer Three'),
          sellerInquiryJson(
            id: 4,
            buyer: inquiryBuyerJson(id: 104, name: 'Already Offered'),
            canMakeOffer: false,
          ),
        ]),
        onOpenInquiries: () => openedInquiries = true,
      );
      await tester.pumpAndSettle();

      expect(find.text('Buyer One'), findsOneWidget);
      expect(find.text('Buyer Two'), findsOneWidget);
      expect(find.text('Buyer Three'), findsNothing, reason: 'capped at two');
      expect(find.text('Already Offered'), findsNothing);
      // The count is all three actionable inquiries, not the preview size.
      expect(find.text('3'), findsWidgets);
      expect(
        find.bySemanticsLabel('3 inquiries waiting for your offer'),
        findsOneWidget,
      );
      // The Inquiries metric is still the server's total, untouched.
      expect(find.text('Inquiries'), findsOneWidget);

      await tester.tap(find.text('View all'));
      expect(openedInquiries, isTrue);
    });

    testWidgets('a count from a partial first page is shown as a lower bound', (
      WidgetTester tester,
    ) async {
      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        inquiriesRepository: inquiries(<Map<String, dynamic>>[
          actionable(1, 'Buyer One'),
          actionable(2, 'Buyer Two'),
          actionable(3, 'Buyer Three'),
        ], lastPage: 2),
      );
      await tester.pumpAndSettle();

      expect(find.text('3+'), findsOneWidget);
    });

    testWidgets('a card shows the buyer, livestock, quantity and message', (
      WidgetTester tester,
    ) async {
      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        inquiriesRepository: inquiries(<Map<String, dynamic>>[
          sellerInquiryJson(
            buyer: inquiryBuyerJson(name: 'Maria Santos'),
            listing: inquiryListingJson(breed: 'Brahman'),
            requestedQuantity: 3,
            message: 'Can I see them on Saturday?',
          ),
        ]),
      );
      await tester.pumpAndSettle();

      expect(find.text('Maria Santos'), findsOneWidget);
      expect(find.text('Brahman · 3 animals'), findsOneWidget);
      expect(find.text('Can I see them on Saturday?'), findsOneWidget);
    });

    testWidgets('no inquiries at all: caught up, and no View all link', (
      WidgetTester tester,
    ) async {
      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        inquiriesRepository: inquiries(<Map<String, dynamic>>[]),
      );
      await tester.pumpAndSettle();

      expect(find.text("You're all caught up"), findsOneWidget);
      expect(find.text('View all'), findsNothing);
    });
  });

  group('real-time and motion', () {
    testWidgets('a real-time event updates the counts in place, no skeleton', (
      WidgetTester tester,
    ) async {
      final _FakeRealtimeClient client = _FakeRealtimeClient();
      addTearDown(client.close);
      final RealtimeController realtime = RealtimeController(client);
      int active = 2;
      await pumpView(
        tester,
        repository(
          (_) async => sellerDashboardResponse(
            dashboard: sellerDashboardJson(active: active),
          ),
        ),
        realtime: realtime,
      );
      await tester.pumpAndSettle();
      expect(find.text('7'), findsNothing);

      active = 7;
      client.emit(
        const RealtimeEvent(
          name: 'transaction.updated',
          data: <String, dynamic>{},
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('skeleton-box')), findsNothing);
      await tester.pumpAndSettle();

      expect(find.text('7'), findsOneWidget);
      expect(
        recorded.where((RecordedRequest r) => r.apiPath == '/seller/dashboard'),
        hasLength(2),
      );
    });

    testWidgets(
      'with reduced motion the content replaces the skeleton at once',
      (WidgetTester tester) async {
        final Completer<http.Response> response = Completer<http.Response>();
        await pumpView(
          tester,
          repository((_) => response.future),
          reduceMotion: true,
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('skeleton-box')),
          findsWidgets,
        );

        response.complete(sellerDashboardResponse());
        await tester.pump();
        await tester.pump();

        // No fade frames: the skeleton is gone without advancing the clock.
        expect(
          find.byKey(const ValueKey<String>('skeleton-box')),
          findsNothing,
        );
        expect(find.text('Active Listings'), findsOneWidget);
      },
    );
  });

  group('responsive layout', () {
    Future<void> pumpAt(
      WidgetTester tester,
      Size size, {
      double textScale = 1,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpView(
        tester,
        repository((_) async => sellerDashboardResponse()),
        textScale: textScale,
        inquiriesRepository: buildInquiryRepository(
          tokenStore,
          (RecordedRequest request) async => sellerInquiryListResponse(
            inquiries: <Map<String, dynamic>>[
              sellerInquiryJson(
                buyer: inquiryBuyerJson(
                  name: 'A Buyer With A Very Long Name For A Small Phone',
                ),
                message:
                    'A long message that has to stay on one line in '
                    'the preview without breaking the layout of the card.',
              ),
            ],
          ),
        ),
        activityRepository: activityRepository(
          (_) async => sellerActivityResponse(
            activities: <Map<String, dynamic>>[sellerActivityJson()],
          ),
        ),
        onSeeAllActivities: () {},
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a small phone at large text: two metrics a row, no overflow', (
      WidgetTester tester,
    ) async {
      await pumpAt(tester, const Size(320, 568), textScale: 1.3);

      expect(tester.takeException(), isNull);
      final double listings = tester
          .getTopLeft(find.text('Active Listings'))
          .dy;
      expect(tester.getTopLeft(find.text('Inquiries')).dy, listings);
      expect(
        tester.getTopLeft(find.text('Ongoing Transactions')).dy,
        greaterThan(listings),
      );
    });

    testWidgets('a large phone keeps the 2×2 metric grid', (
      WidgetTester tester,
    ) async {
      await pumpAt(tester, const Size(430, 932));

      expect(tester.takeException(), isNull);
      expect(
        tester.getTopLeft(find.text('Ongoing Transactions')).dy,
        greaterThan(tester.getTopLeft(find.text('Active Listings')).dy),
      );
    });

    testWidgets('a tablet or web width puts all four metrics in one row', (
      WidgetTester tester,
    ) async {
      await pumpAt(tester, const Size(1024, 768));

      expect(tester.takeException(), isNull);
      final double row = tester.getTopLeft(find.text('Active Listings')).dy;
      for (final String label in <String>[
        'Inquiries',
        'Ongoing Transactions',
        'Completed Sales',
      ]) {
        expect(tester.getTopLeft(find.text(label)).dy, row, reason: label);
      }
    });
  });
}

/// A [RealtimeClient] whose events the test pushes by hand.
class _FakeRealtimeClient implements RealtimeClient {
  final StreamController<RealtimeEvent> _events =
      StreamController<RealtimeEvent>.broadcast();
  final StreamController<bool> _connected = StreamController<bool>.broadcast();

  void emit(RealtimeEvent event) => _events.add(event);

  Future<void> close() async {
    await _events.close();
    await _connected.close();
  }

  @override
  Stream<RealtimeEvent> get events => _events.stream;

  @override
  Stream<bool> get connected => _connected.stream;

  @override
  Future<void> connect({required int userId}) async {}

  @override
  void disconnect() {}

  @override
  void checkConnection() {}
}
