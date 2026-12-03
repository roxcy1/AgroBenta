import 'package:agrobenta_mobile/core/layout/adaptive_layout.dart';
import 'package:agrobenta_mobile/core/theme/app_theme.dart';
import 'package:agrobenta_mobile/features/messaging/widgets/message_bubble.dart';
import 'package:agrobenta_mobile/models/message.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/messaging_fakes.dart';
import '../../support/responsive_viewports.dart';

void main() {
  Future<void> pumpBubble(
    WidgetTester tester, {
    required Map<String, dynamic> message,
    bool isMine = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: MessageBubble(
            message: Message.fromJson(message),
            isMine: isMine,
            isPlaceholder: false,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('the inquiry opener renders as a structured card, not prose', (
    WidgetTester tester,
  ) async {
    await pumpBubble(
      tester,
      message: messageJson(
        inquiry: inquiryCardJson(
          title: 'Holstein Heifer',
          askingPrice: '50000.00',
          paymentMethod: 'gcash',
          collectionMethod: 'farm_pickup',
          preferredSchedule: '2026-11-10',
          message: 'Still available? I can pick it up.',
        ),
      ),
    );

    expect(find.text('Inquiry'), findsOneWidget);
    expect(find.text('Holstein Heifer'), findsOneWidget);
    expect(find.textContaining('50,000'), findsOneWidget);
    expect(find.text('Preferred date'), findsOneWidget);
    expect(find.text('Still available? I can pick it up.'), findsOneWidget);

    // Human labels, never raw enum values.
    expect(find.text('GCash'), findsOneWidget);
    expect(find.text('Pick up from the seller\'s farm'), findsOneWidget);
    expect(find.text('gcash'), findsNothing);
    expect(find.text('farm_pickup'), findsNothing);
  });

  testWidgets('a missing listing photo falls back to the livestock glyph', (
    WidgetTester tester,
  ) async {
    await pumpBubble(
      tester,
      message: messageJson(inquiry: inquiryCardJson(photoUrl: null)),
    );

    expect(find.byIcon(Icons.pets_outlined), findsOneWidget);
  });

  testWidgets('a normal message stays a plain bubble', (
    WidgetTester tester,
  ) async {
    await pumpBubble(
      tester,
      message: messageJson(body: 'Yes, still available.'),
    );

    expect(find.text('Yes, still available.'), findsOneWidget);
    expect(find.text('Inquiry'), findsNothing);
  });

  testWidgets('the card and a long bubble lay out on every size', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          // A thread scrolls, as the chat's message list does.
          body: ListView(
            children: <Widget>[
              MessageBubble(
                message: Message.fromJson(
                  messageJson(
                    inquiry: inquiryCardJson(
                      title: 'Brahman Bull, Two Years Old, Vaccinated',
                      askingPrice: '1250000.00',
                      requestedQuantity: 12,
                      collectionMethod: 'buyer_arranged_transportation',
                      message:
                          'Good day! Is this still available, and can we '
                          'arrange a pickup this weekend at the farm?',
                    ),
                  ),
                ),
                isMine: false,
                isPlaceholder: false,
              ),
              MessageBubble(
                message: Message.fromJson(
                  messageJson(
                    id: 2,
                    body:
                        'Yes, it is still available. The farm is open from '
                        'seven in the morning until five in the afternoon, '
                        'and the road is passable for a truck.',
                  ),
                ),
                isMine: true,
                isPlaceholder: false,
              ),
            ],
          ),
        ),
      ),
    );

    await expectLaysOutAcrossViewports(tester);

    // The last viewport is a landscape iPad: a bubble takes its share of the
    // chat column, which stops at the list width, not of the whole screen.
    expect(
      tester.getSize(find.textContaining('Yes, it is still available')).width,
      lessThanOrEqualTo(ContentWidth.list * 0.75),
    );
  });
}
