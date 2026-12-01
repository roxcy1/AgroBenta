import 'package:agrobenta_mobile/models/app_notification.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/notification_fakes.dart';

void main() {
  group('NotificationType', () {
    test('every stored type the backend writes parses to a known value', () {
      // The `data.type` values the real notification classes store.
      expect(
        NotificationType.fromValue('transactions'),
        NotificationType.transactions,
      );
      expect(NotificationType.fromValue('inquiry'), NotificationType.inquiry);
      expect(NotificationType.fromValue('listing'), NotificationType.listing);
      expect(
        NotificationType.fromValue('seller_verification'),
        NotificationType.sellerVerification,
      );
      expect(NotificationType.fromValue('system'), NotificationType.system);
      expect(NotificationType.fromValue(null), NotificationType.unknown);
      expect(NotificationType.fromValue('new_kind'), NotificationType.unknown);
    });

    test('chipLabel matches the server category of each type', () {
      // Mirrors IndexNotificationRequest::CATEGORY_TYPES.
      const Map<NotificationType, String?> expected =
          <NotificationType, String?>{
            NotificationType.transactions: 'Transactions',
            NotificationType.inquiries: 'Inquiries',
            NotificationType.inquiry: 'Inquiries',
            NotificationType.listings: 'Listings',
            NotificationType.listing: 'Listings',
            NotificationType.verification: 'System',
            NotificationType.sellerVerification: 'System',
            NotificationType.system: 'System',
            NotificationType.unknown: null,
          };

      expect(expected.keys.toSet(), NotificationType.values.toSet());
      for (final MapEntry<NotificationType, String?> entry
          in expected.entries) {
        expect(entry.key.chipLabel, entry.value, reason: '${entry.key}');
      }
    });
  });

  test('AppNotification reads the resource the backend sends', () {
    final AppNotification notification = AppNotification.fromJson(
      notificationJson(type: 'inquiry', action: 'inquiry', actionId: 7),
    );

    expect(notification.type, NotificationType.inquiry);
    expect(notification.action, NotificationAction.inquiry);
    expect(notification.actionId, 7);
  });
}
