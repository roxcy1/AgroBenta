import 'dart:async';

import 'package:agrobenta_mobile/core/constants/api_constants.dart';
import 'package:agrobenta_mobile/core/realtime/realtime_event.dart';
import 'package:agrobenta_mobile/features/notifications/state/notifications_controller.dart';
import 'package:agrobenta_mobile/features/notifications/state/notifications_state.dart';
import 'package:agrobenta_mobile/repositories/notification_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/auth_fakes.dart';
import '../../support/notification_fakes.dart';

void main() {
  group('NotificationsController.load', () {
    test('the first load fetches page 1 and becomes ready', () async {
      final List<RecordedRequest> recorded = <RecordedRequest>[];
      final NotificationRepository repository = buildNotificationRepository(
        FakeTokenStore('token'),
        (RecordedRequest request) async => notificationsPageResponse(
          notifications: <Map<String, dynamic>>[notificationJson()],
          unreadCount: 1,
        ),
        recorded: recorded,
      );
      final NotificationsController controller = NotificationsController(
        repository,
      );
      addTearDown(controller.dispose);

      // Regression: a guard on `isInitialLoad` (true for `initial` as well as
      // `loading`) made this first call return at once, so the screen showed
      // its spinner forever and no list request was ever sent.
      await controller.load();

      expect(
        recorded.where((r) => r.apiPath == '/notifications'),
        hasLength(1),
      );
      expect(controller.state.status, NotificationsStatus.ready);
      expect(controller.state.notifications, hasLength(1));
      expect(controller.state.unreadCount, 1);
    });

    test(
      'a second call while one is in flight sends no second request',
      () async {
        final List<RecordedRequest> recorded = <RecordedRequest>[];
        final Completer<http.Response> gate = Completer<http.Response>();
        final NotificationRepository repository = buildNotificationRepository(
          FakeTokenStore('token'),
          (RecordedRequest request) => gate.future,
          recorded: recorded,
        );
        final NotificationsController controller = NotificationsController(
          repository,
        );
        addTearDown(controller.dispose);

        final Future<void> first = controller.load();
        await Future<void>.delayed(Duration.zero);
        await controller.load();

        expect(controller.state.status, NotificationsStatus.loading);
        expect(
          recorded.where((r) => r.apiPath == '/notifications'),
          hasLength(1),
        );

        gate.complete(notificationsPageResponse());
        await first;
        expect(controller.state.status, NotificationsStatus.ready);
      },
    );
  });

  group('NotificationsController category filters', () {
    // What the real NewInquiry and TransactionCreated classes store.
    final Map<String, dynamic> inquiry = notificationJson(
      id: 'inquiry-1',
      title: 'New inquiry',
      type: 'inquiry',
    );
    final Map<String, dynamic> transaction = notificationJson(
      id: 'transaction-1',
      title: 'New transaction',
      type: 'transactions',
    );

    test('each chip sends its category as `type`; All sends none', () async {
      final List<RecordedRequest> recorded = <RecordedRequest>[];
      final NotificationsController controller = NotificationsController(
        buildNotificationRepository(
          FakeTokenStore('token'),
          (RecordedRequest request) async => notificationsPageResponse(),
          recorded: recorded,
        ),
      );
      addTearDown(controller.dispose);

      for (final String category in NotificationEndpoints.filterTypes) {
        await controller.applyFilter(category);
        expect(recorded.last.query['type'], category);
        expect(recorded.last.query['page'], '1');
        expect(controller.state.activeFilter, category);
      }

      await controller.applyFilter(null);
      expect(recorded.last.query.containsKey('type'), isFalse);
      expect(controller.state.activeFilter, isNull);
      expect(NotificationEndpoints.filterTypes, <String>[
        'transactions',
        'inquiries',
        'listings',
        'system',
      ]);
    });

    test(
      'Inquiries shows the singular `inquiry` rows the server returns',
      () async {
        final NotificationsController controller = NotificationsController(
          buildNotificationRepository(
            FakeTokenStore('token'),
            (RecordedRequest request) async => notificationsPageResponse(
              notifications: request.query['type'] == 'inquiries'
                  ? <Map<String, dynamic>>[inquiry]
                  : <Map<String, dynamic>>[inquiry, transaction],
              unreadCount: 2,
            ),
          ),
        );
        addTearDown(controller.dispose);

        await controller.applyFilter('inquiries');

        expect(controller.state.status, NotificationsStatus.ready);
        expect(controller.state.notifications.map((n) => n.id), <String>[
          'inquiry-1',
        ]);
        expect(
          controller.state.notifications.single.type.chipLabel,
          'Inquiries',
        );
        // The badge stays the global unread count, not the filtered one.
        expect(controller.state.unreadCount, 2);
      },
    );

    test(
      'a slow response for the previous chip never replaces the new one',
      () async {
        final Completer<http.Response> slowTransactions =
            Completer<http.Response>();
        final NotificationsController controller = NotificationsController(
          buildNotificationRepository(
            FakeTokenStore('token'),
            (RecordedRequest request) => request.query['type'] == 'transactions'
                ? slowTransactions.future
                : Future<http.Response>.value(
                    notificationsPageResponse(
                      notifications: <Map<String, dynamic>>[inquiry],
                    ),
                  ),
          ),
        );
        addTearDown(controller.dispose);

        final Future<void> first = controller.applyFilter('transactions');
        await controller.applyFilter('inquiries');
        slowTransactions.complete(
          notificationsPageResponse(
            notifications: <Map<String, dynamic>>[transaction],
          ),
        );
        await first;

        expect(controller.state.activeFilter, 'inquiries');
        expect(controller.state.notifications.map((n) => n.id), <String>[
          'inquiry-1',
        ]);
      },
    );

    test(
      'a next page for the previous chip is dropped after a switch',
      () async {
        final List<RecordedRequest> recorded = <RecordedRequest>[];
        final Completer<http.Response> slowPage2 = Completer<http.Response>();
        final NotificationsController controller = NotificationsController(
          buildNotificationRepository(FakeTokenStore('token'), (
            RecordedRequest request,
          ) {
            if (request.query['type'] == 'transactions') {
              return request.query['page'] == '2'
                  ? slowPage2.future
                  : Future<http.Response>.value(
                      notificationsPageResponse(
                        notifications: <Map<String, dynamic>>[transaction],
                        total: 2,
                        lastPage: 2,
                      ),
                    );
            }
            return Future<http.Response>.value(
              notificationsPageResponse(
                notifications: <Map<String, dynamic>>[inquiry],
              ),
            );
          }, recorded: recorded),
        );
        addTearDown(controller.dispose);

        await controller.applyFilter('transactions');
        final Future<void> more = controller.loadMore();
        await Future<void>.delayed(Duration.zero);
        await controller.applyFilter('inquiries');
        slowPage2.complete(
          notificationsPageResponse(
            notifications: <Map<String, dynamic>>[
              notificationJson(id: 'transaction-2', type: 'transactions'),
            ],
            currentPage: 2,
            lastPage: 2,
          ),
        );
        await more;

        expect(recorded.where((r) => r.query['page'] == '2'), hasLength(1));
        expect(controller.state.activeFilter, 'inquiries');
        expect(controller.state.status, NotificationsStatus.ready);
        expect(controller.state.currentPage, 1);
        expect(controller.state.notifications.map((n) => n.id), <String>[
          'inquiry-1',
        ]);
      },
    );

    test('a next page still appends when no switch happened', () async {
      final NotificationsController controller = NotificationsController(
        buildNotificationRepository(
          FakeTokenStore('token'),
          (RecordedRequest request) async => request.query['page'] == '2'
              ? notificationsPageResponse(
                  notifications: <Map<String, dynamic>>[
                    notificationJson(id: 'inquiry-2', type: 'inquiry'),
                  ],
                  total: 2,
                  currentPage: 2,
                  lastPage: 2,
                )
              : notificationsPageResponse(
                  notifications: <Map<String, dynamic>>[inquiry],
                  total: 2,
                  lastPage: 2,
                ),
        ),
      );
      addTearDown(controller.dispose);

      await controller.applyFilter('inquiries');
      await controller.loadMore();

      expect(controller.state.notifications.map((n) => n.id), <String>[
        'inquiry-1',
        'inquiry-2',
      ]);
      expect(controller.state.currentPage, 2);
    });

    test('a real-time notification refreshes the active chip only', () async {
      final List<RecordedRequest> recorded = <RecordedRequest>[];
      final StreamController<RealtimeEvent> events =
          StreamController<RealtimeEvent>.broadcast();
      addTearDown(events.close);
      List<Map<String, dynamic>> inquiries = <Map<String, dynamic>>[];
      final NotificationsController controller = NotificationsController(
        buildNotificationRepository(FakeTokenStore('token'), (
          RecordedRequest request,
        ) async {
          if (request.apiPath == '/notifications/unread-count') {
            return unreadCountResponse(count: inquiries.length);
          }
          return notificationsPageResponse(
            notifications: request.query['type'] == 'inquiries'
                ? inquiries
                : <Map<String, dynamic>>[transaction],
            unreadCount: inquiries.length,
          );
        }, recorded: recorded),
        realtimeEvents: events.stream,
      );
      addTearDown(controller.dispose);

      await controller.applyFilter('inquiries');
      expect(controller.state.notifications, isEmpty);
      recorded.clear();

      inquiries = <Map<String, dynamic>>[inquiry];
      events.add(
        const RealtimeEvent(
          name: 'notification.created',
          data: <String, dynamic>{'type': 'inquiry'},
        ),
      );
      await pumpEventQueue();

      final List<RecordedRequest> listRequests = recorded
          .where((r) => r.apiPath == '/notifications')
          .toList();
      expect(listRequests, hasLength(1));
      expect(listRequests.single.query['type'], 'inquiries');
      expect(controller.state.activeFilter, 'inquiries');
      expect(controller.state.notifications.map((n) => n.id), <String>[
        'inquiry-1',
      ]);
      expect(controller.state.unreadCount, 1);
    });
  });
}
