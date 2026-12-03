import 'dart:convert';

import 'package:agrobenta_mobile/core/theme/app_theme.dart';
import 'package:agrobenta_mobile/features/auth/state/auth_controller.dart';
import 'package:agrobenta_mobile/features/auth/state/auth_scope.dart';
import 'package:agrobenta_mobile/features/inquiries/state/inquiry_scope.dart';
import 'package:agrobenta_mobile/features/messaging/state/conversations_controller.dart';
import 'package:agrobenta_mobile/features/messaging/state/messaging_scope.dart';
import 'package:agrobenta_mobile/features/messaging/view/chat_screen.dart';
import 'package:agrobenta_mobile/features/messaging/widgets/chat_input_bar.dart';
import 'package:agrobenta_mobile/features/offers/state/offer_scope.dart';
import 'package:agrobenta_mobile/features/transactions/state/transaction_scope.dart';
import 'package:agrobenta_mobile/features/user_reports/state/user_report_scope.dart';
import 'package:agrobenta_mobile/features/user_reports/view/report_user_screen.dart';
import 'package:agrobenta_mobile/models/message.dart';
import 'package:agrobenta_mobile/repositories/inquiry_repository.dart';
import 'package:agrobenta_mobile/repositories/messaging_repository.dart';
import 'package:agrobenta_mobile/repositories/offer_repository.dart';
import 'package:agrobenta_mobile/repositories/transaction_repository.dart';
import 'package:agrobenta_mobile/repositories/user_report_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/auth_fakes.dart';
import '../../support/inquiry_fakes.dart';
import '../../support/messaging_fakes.dart';
import '../../support/offer_fakes.dart';
import '../../support/transaction_fakes.dart';
import '../../support/user_report_fakes.dart';
import '../../support/responsive_viewports.dart';

/// Accepting an offer creates a real pending transaction in one request, so the
/// buyer is asked to confirm first, as they are for Decline and Withdraw. A
/// mis-tap on "Accept offer" must not create anything.
void main() {
  late FakeTokenStore tokenStore;
  late List<RecordedRequest> recorded;

  setUp(() {
    tokenStore = FakeTokenStore('1|mobile-token');
    recorded = <RecordedRequest>[];
  });

  Future<void> settle(WidgetTester tester) async {
    for (int frame = 0; frame < 16; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// The buyer (user 7) in a thread with the seller (user 3) who has a pending
  /// offer for them.
  Future<void> pumpBuyerChat(
    WidgetTester tester, {
    bool counterpartVerified = false,
    Size surface = const Size(800, 1600),
  }) async {
    Future<http.Response> handler(RecordedRequest request) async {
      if (request.apiPath == '/offers' && request.method == 'GET') {
        return offersResponse(
          offers: <Map<String, dynamic>>[
            offerJson(id: 1, sellerId: 3, buyerId: 7, status: 'pending'),
          ],
        );
      }
      if (request.apiPath == '/offers/1/accept' && request.method == 'POST') {
        return offerAcceptedResponse();
      }
      if (request.method == 'POST') {
        return threadReadResponse();
      }
      return messageThreadResponse();
    }

    final MessagingRepository messaging = buildMessagingRepository(
      tokenStore,
      handler,
      recorded: recorded,
    );
    final ConversationsController conversations = ConversationsController(
      messaging,
    );
    addTearDown(conversations.dispose);
    final OfferRepository offers = buildOfferRepository(
      tokenStore,
      handler,
      recorded: recorded,
    );
    final InquiryRepository inquiries = buildInquiryRepository(
      tokenStore,
      handler,
      recorded: recorded,
    );
    final TransactionRepository transactions = buildTransactionRepository(
      tokenStore,
      handler,
      recorded: recorded,
    );

    final AuthController auth = AuthController(
      buildAuthRepository(
        tokenStore,
        (_) async => http.Response(
          jsonEncode(successEnvelope(data: userJson(id: 7))),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        ),
      ),
    );
    addTearDown(auth.dispose);
    tokenStore.token = 'stored-token';
    await auth.restoreSession();

    tester.view.physicalSize = surface;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UserReportScope(
        repository: UserReportRepository(
          buildUserReportService(
            tokenStore,
            (_) async => userReportCreatedResponse(),
          ),
        ),
        child: MessagingScope(
          repository: messaging,
          conversationsController: conversations,
          child: OfferScope(
            repository: offers,
            child: InquiryScope(
              repository: inquiries,
              child: TransactionScope(
                repository: transactions,
                child: AuthScope(
                  controller: auth,
                  child: MaterialApp(
                    theme: AppTheme.light(),
                    home: ChatScreen(
                      counterpart: ChatUser(
                        id: 3,
                        name: 'Rizal Farms',
                        avatarUrl: null,
                        isVerified: counterpartVerified,
                      ),
                      currentUserId: 7,
                      counterpartRole: 'Seller',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  int acceptCalls() => recorded
      .where(
        (RecordedRequest r) =>
            r.method == 'POST' && r.apiPath == '/offers/1/accept',
      )
      .length;

  final Finder panelAccept = find.widgetWithText(FilledButton, 'Accept offer');
  final Finder dialog = find.byType(AlertDialog);
  final Finder dialogAccept = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.text('Accept offer'),
  );

  testWidgets('chat header shows only the server-provided seller badge', (
    WidgetTester tester,
  ) async {
    await pumpBuyerChat(tester, counterpartVerified: true);

    expect(find.text('Rizal Farms'), findsOneWidget);
    expect(find.text('Verified'), findsOneWidget);
  });

  testWidgets(
    'chat header badge fits a narrow screen and stays hidden for buyers',
    (WidgetTester tester) async {
      await pumpBuyerChat(
        tester,
        counterpartVerified: false,
        surface: const Size(320, 800),
      );

      expect(find.text('Verified'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tapping Accept offer asks first and creates nothing yet', (
    WidgetTester tester,
  ) async {
    await pumpBuyerChat(tester);
    expect(panelAccept, findsOneWidget);

    await tester.tap(panelAccept);
    await settle(tester);

    expect(dialog, findsOneWidget);
    expect(find.text('Accept this offer?'), findsOneWidget);
    expect(
      find.textContaining('creates a pending transaction'),
      findsOneWidget,
    );
    expect(
      find.textContaining('directly between you and the seller'),
      findsOneWidget,
    );
    expect(acceptCalls(), 0, reason: 'nothing is sent before the buyer agrees');
    expect(find.text('Offer accepted'), findsNothing);
  });

  testWidgets('"Not yet" closes the question and sends nothing', (
    WidgetTester tester,
  ) async {
    await pumpBuyerChat(tester);

    await tester.tap(panelAccept);
    await settle(tester);
    await tester.tap(find.text('Not yet'));
    await settle(tester);

    expect(dialog, findsNothing);
    expect(acceptCalls(), 0);
    expect(panelAccept, findsOneWidget, reason: 'the offer is still pending');
  });

  testWidgets('dismissing the question outside the dialog sends nothing', (
    WidgetTester tester,
  ) async {
    await pumpBuyerChat(tester);

    await tester.tap(panelAccept);
    await settle(tester);
    await tester.tapAt(const Offset(4, 4));
    await settle(tester);

    expect(dialog, findsNothing);
    expect(acceptCalls(), 0);
    expect(panelAccept, findsOneWidget);
  });

  testWidgets('confirming accepts the offer once and then reports it', (
    WidgetTester tester,
  ) async {
    await pumpBuyerChat(tester);

    await tester.tap(panelAccept);
    await settle(tester);
    await tester.tap(dialogAccept);
    await settle(tester);

    expect(acceptCalls(), 1);
    expect(find.text('Offer accepted'), findsOneWidget);
    expect(find.text('Accept this offer?'), findsNothing);
  });

  testWidgets('the conversation menu opens the shared report form', (
    WidgetTester tester,
  ) async {
    await pumpBuyerChat(tester);

    await tester.tap(find.byTooltip('Conversation options'));
    await settle(tester);
    expect(find.text('Report User'), findsOneWidget);

    await tester.tap(find.text('Report User'));
    await settle(tester);

    expect(find.byType(ReportUserScreen), findsOneWidget);
    expect(find.text('Reported user'), findsOneWidget);
    expect(find.text('Rizal Farms'), findsWidgets);
  });

  testWidgets('the chat lays out on every phone and tablet size', (
    WidgetTester tester,
  ) async {
    await pumpBuyerChat(tester, counterpartVerified: true);

    await expectLaysOutAcrossViewports(tester, settle: () => settle(tester));
  });

  testWidgets('the input bar stays on the bottom edge, keyboard or not', (
    WidgetTester tester,
  ) async {
    // The thread takes every pixel the offer panel leaves: no gap opens
    // under the input bar, and the keyboard never pushes it off screen.
    await pumpBuyerChat(tester, counterpartVerified: true);
    await useAppFont(tester);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.devicePixelRatio = 1;

    for (final ResponsiveViewport viewport in responsiveViewports) {
      tester.view.physicalSize = viewport.size;
      tester.view.viewInsets = FakeViewPadding(bottom: viewport.keyboardHeight);
      tester.platformDispatcher.textScaleFactorTestValue = viewport.textScale;
      await settle(tester);

      expect(
        tester.getBottomLeft(find.byType(ChatInputBar)).dy,
        moreOrLessEquals(viewport.size.height - viewport.keyboardHeight),
        reason: '$viewport',
      );
      expect(tester.takeException(), isNull, reason: '$viewport');
    }
  });

  testWidgets('the counterpart sheet lays out on every phone and tablet size', (
    WidgetTester tester,
  ) async {
    await pumpBuyerChat(tester, counterpartVerified: true);
    await tester.tap(find.text('Rizal Farms'));
    await settle(tester);
    expect(find.byType(BottomSheet), findsOneWidget);

    await expectLaysOutAcrossViewports(tester, settle: () => settle(tester));
  });
}
