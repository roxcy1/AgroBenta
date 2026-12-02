import 'package:agrobenta_mobile/core/theme/app_theme.dart';
import 'package:agrobenta_mobile/features/home/widgets/home_header.dart';
import 'package:agrobenta_mobile/features/notifications/state/notifications_controller.dart';
import 'package:agrobenta_mobile/features/notifications/state/notifications_scope.dart';
import 'package:agrobenta_mobile/repositories/notification_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/auth_fakes.dart';
import '../../support/notification_fakes.dart';

void main() {
  Future<void> pumpHeader(
    WidgetTester tester, {
    required String eyebrow,
    IconData? eyebrowIcon,
    Size size = const Size(400, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final NotificationRepository repository = buildNotificationRepository(
      FakeTokenStore('token'),
      (RecordedRequest request) async => unreadCountResponse(),
    );
    final NotificationsController controller = NotificationsController(
      repository,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      NotificationsScope(
        repository: repository,
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: HomeHeader(
              user: fixtureUser(name: 'Juan Dela Cruz Santos Reyes Villanueva'),
              eyebrow: eyebrow,
              eyebrowIcon: eyebrowIcon,
              onOpenProfile: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Seller Home shows the mode as an icon badge', (
    WidgetTester tester,
  ) async {
    await pumpHeader(
      tester,
      eyebrow: 'Seller Mode',
      eyebrowIcon: Icons.storefront_outlined,
    );

    expect(find.text('Seller Mode'), findsOneWidget);
    expect(find.byIcon(Icons.storefront_outlined), findsOneWidget);
    expect(find.byTooltip('Notifications'), findsOneWidget);
    expect(find.byTooltip('Profile'), findsOneWidget);
  });

  testWidgets('without an icon the eyebrow stays a plain line (Buyer Home)', (
    WidgetTester tester,
  ) async {
    await pumpHeader(tester, eyebrow: 'Buying near Trinidad, Bohol');

    expect(find.text('Buying near Trinidad, Bohol'), findsOneWidget);
    expect(find.byIcon(Icons.storefront_outlined), findsNothing);
  });

  testWidgets('a long name on a small phone does not overflow', (
    WidgetTester tester,
  ) async {
    await pumpHeader(
      tester,
      eyebrow: 'Seller Mode',
      eyebrowIcon: Icons.storefront_outlined,
      size: const Size(320, 568),
    );

    expect(tester.takeException(), isNull);
  });
}
