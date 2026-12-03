import 'package:agrobenta_mobile/features/seller_listings/view/seller_listing_detail_screen.dart';
import 'package:agrobenta_mobile/features/seller_listings/view/seller_listing_form_screen.dart';
import 'package:agrobenta_mobile/features/seller_listings/view/seller_listing_views.dart';
import 'package:agrobenta_mobile/features/seller_listings/widgets/seller_listing_card.dart';
import 'package:agrobenta_mobile/core/layout/adaptive_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/seller_listing_fakes.dart';
import '../../support/seller_listings_app_harness.dart';
import '../../support/responsive_viewports.dart';

/// These tests exercise the screen against a real controller and fake HTTP, so
/// the status chips and the empty state are driven by the same published state
/// the app uses. The action-row rules themselves are the controller's and are
/// covered by the controller tests.
void main() {
  testWidgets('shows the empty state for a seller with no listings', (
    WidgetTester tester,
  ) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async => sellerListingListResponse(
        listings: <Map<String, dynamic>>[],
        total: 0,
      ),
    );

    expect(
      find.text('No listings yet — Create your first listing'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(FilledButton, 'Create a listing'),
      findsOneWidget,
    );
  });

  testWidgets('renders one card per listing with its status', (
    WidgetTester tester,
  ) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async => sellerListingListResponse(
        listings: <Map<String, dynamic>>[
          listingJson(id: 1, livestockType: 'Cattle', status: 'draft'),
          listingJson(id: 2, livestockType: 'Goat', status: 'pending'),
          listingJson(id: 3, livestockType: 'Poultry', status: 'active'),
        ],
        total: 3,
      ),
    );

    // Scoped to the cards: the status words also appear as filter chips in the
    // header, so an unscoped finder would count both and report doubles.
    Finder inCards(String text) => find.descendant(
      of: find.byWidgetPredicate(
        (Widget widget) => widget.runtimeType.toString() == 'SellerListingCard',
      ),
      matching: find.text(text),
    );

    expect(
      find.descendant(
        of: find.byWidgetPredicate(
          (Widget widget) =>
              widget.runtimeType.toString() == 'SellerListingCard',
        ),
        matching: find.textContaining('Cattle'),
      ),
      findsOneWidget,
    );
    expect(inCards('Draft'), findsOneWidget);
    expect(inCards('Pending review'), findsOneWidget);

    // The third card is built lazily; a short drag makes it appear. `last` is
    // the vertical list — the status filter row above it is horizontal and
    // comes earlier in the tree.
    await tester.drag(find.byType(ListView).last, const Offset(0, -200));
    await sellerListingsSettle(tester);

    expect(inCards('Active'), findsOneWidget);
  });

  testWidgets(
    'a seller without a match is told the query is empty, not the account',
    (WidgetTester tester) async {
      await SellerListingsHarness.pump(
        tester,
        handler: (RecordedRequest request) async => sellerListingListResponse(
          listings: <Map<String, dynamic>>[],
          total: 0,
        ),
      );
      await tester.enterText(find.byType(TextField).first, 'Cattle');
      await sellerListingsSettle(tester, frames: 20);

      expect(find.text('No listings match'), findsOneWidget);
      expect(
        find.text('No listings yet — Create your first listing'),
        findsNothing,
      );
    },
  );

  testWidgets('the create button opens the form', (WidgetTester tester) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async => sellerListingListResponse(
        listings: <Map<String, dynamic>>[],
        total: 0,
      ),
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Create a listing'));
    await sellerListingsSettle(tester);

    expect(find.byType(SellerListingFormScreen), findsOneWidget);
  });

  testWidgets(
    'offers All, Drafts, Pending, Active, Sold and Inactive filters',
    (WidgetTester tester) async {
      final harness = await SellerListingsHarness.pump(
        tester,
        handler: (_) async => sellerListingListResponse(
          listings: <Map<String, dynamic>>[
            listingJson(id: 1, status: 'active'),
          ],
        ),
      );

      for (final String label in <String>[
        'All',
        'Drafts',
        'Pending review',
        'Active',
        'Sold',
        'Inactive',
      ]) {
        expect(find.text(label), findsWidgets, reason: 'missing $label chip');
      }

      await tester.tap(find.text('Inactive'));
      await tester.pumpAndSettle();
      expect(harness.recorded.last.query['status'], 'inactive');

      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(harness.recorded.last.query.containsKey('status'), isFalse);
    },
  );

  testWidgets('compact actions fit a narrow screen without overflow', (
    WidgetTester tester,
  ) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (_) async => sellerListingListResponse(
        listings: <Map<String, dynamic>>[
          listingJson(id: 1, status: 'active'),
          listingJson(id: 2, status: 'pending'),
          listingJson(id: 3, status: 'sold'),
        ],
        total: 3,
      ),
    );

    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpAndSettle();

    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Mark sold'), findsOneWidget);
    expect(find.text('View'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a card opens its detail', (WidgetTester tester) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async => sellerListingListResponse(
        listings: <Map<String, dynamic>>[
          listingJson(id: 1, livestockType: 'Cattle', status: 'draft'),
        ],
        total: 1,
      ),
    );

    await tester.tap(find.textContaining('Cattle').first);
    await sellerListingsSettle(tester);

    expect(find.byType(SellerListingDetailScreen), findsOneWidget);
  });

  testWidgets('a draft without photos cannot be submitted from the list', (
    WidgetTester tester,
  ) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async => sellerListingListResponse(
        listings: <Map<String, dynamic>>[
          listingJson(id: 1, livestockType: 'Cattle', status: 'draft'),
        ],
        total: 1,
      ),
    );

    expect(find.text(listingPhotoRequirementMessage), findsOneWidget);
    final TextButton submit = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Submit'),
    );
    expect(submit.onPressed, isNull);
  });

  testWidgets('a draft with a stored photo offers submission', (
    WidgetTester tester,
  ) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async => sellerListingListResponse(
        listings: <Map<String, dynamic>>[
          listingJson(
            id: 1,
            livestockType: 'Cattle',
            status: 'draft',
            photos: <Object?>['https://api.test/storage/listings/a.jpg'],
          ),
        ],
        total: 1,
      ),
    );

    expect(find.text(listingPhotoRequirementMessage), findsNothing);
    final TextButton submit = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Submit'),
    );
    expect(submit.onPressed, isNotNull);
  });

  testWidgets(
    'submit confirmation actions stay horizontal on a narrow screen and Cancel does not submit',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final SellerListingsHarness harness = await SellerListingsHarness.pump(
        tester,
        handler: (RecordedRequest request) async => sellerListingListResponse(
          listings: <Map<String, dynamic>>[
            listingJson(
              id: 1,
              livestockType: 'Cattle',
              status: 'draft',
              photos: <Object?>['https://api.test/storage/listings/a.jpg'],
            ),
          ],
          total: 1,
        ),
      );

      await tester.tap(find.widgetWithText(TextButton, 'Submit'));
      await sellerListingsSettle(tester);

      expect(find.text('Submit for review?'), findsOneWidget);
      expect(
        find.text(
          'An administrator will review this listing. Once submitted you cannot '
          'change or resubmit it yourself.',
        ),
        findsOneWidget,
      );

      final Finder submitButton = find.byKey(
        const ValueKey<String>('submit-for-review-confirm'),
      );
      final Finder cancelButton = find.byKey(
        const ValueKey<String>('cancel-submit-for-review'),
      );
      expect(submitButton, findsOneWidget);
      expect(cancelButton, findsOneWidget);
      expect(
        tester.getCenter(submitButton).dx,
        lessThan(tester.getCenter(cancelButton).dx),
      );
      expect(
        tester.getRect(submitButton).height,
        tester.getRect(cancelButton).height,
      );
      expect(
        tester.getRect(submitButton).width,
        greaterThan(tester.getRect(cancelButton).width),
      );
      expect(tester.takeException(), isNull);

      final int requestCount = harness.recorded.length;
      await tester.tap(cancelButton);
      await sellerListingsSettle(tester);

      expect(find.byType(AlertDialog), findsNothing);
      expect(harness.recorded.length, requestCount);
      expect(
        harness.recorded.where(
          (RecordedRequest request) =>
              request.apiPath.endsWith('/submit') && request.method == 'POST',
        ),
        isEmpty,
      );
    },
  );

  testWidgets('Submit for review still invokes the existing submission flow', (
    WidgetTester tester,
  ) async {
    final SellerListingsHarness harness = await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/1/submit') {
          return sellerListingResponse(
            listing: listingJson(
              id: 1,
              livestockType: 'Cattle',
              status: 'pending',
              photos: <Object?>['https://api.test/storage/listings/a.jpg'],
            ),
          );
        }

        return sellerListingListResponse(
          listings: <Map<String, dynamic>>[
            listingJson(
              id: 1,
              livestockType: 'Cattle',
              status: 'draft',
              photos: <Object?>['https://api.test/storage/listings/a.jpg'],
            ),
          ],
          total: 1,
        );
      },
    );

    await tester.tap(find.widgetWithText(TextButton, 'Submit'));
    await sellerListingsSettle(tester);
    await tester.tap(
      find.byKey(const ValueKey<String>('submit-for-review-confirm')),
    );
    await sellerListingsSettle(tester);

    expect(
      harness.recorded.where(
        (RecordedRequest request) =>
            request.method == 'POST' &&
            request.apiPath == '/seller/listings/1/submit',
      ),
      hasLength(1),
    );
    expect(find.text('Pending review'), findsWidgets);
  });

  testWidgets('the detail screen blocks submit for a draft without photos', (
    WidgetTester tester,
  ) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async => sellerListingListResponse(
        listings: <Map<String, dynamic>>[
          listingJson(id: 1, livestockType: 'Cattle', status: 'draft'),
        ],
        total: 1,
      ),
    );

    await tester.tap(find.textContaining('Cattle').first);
    await sellerListingsSettle(tester);

    expect(find.text(listingPhotoRequirementMessage), findsOneWidget);
    final FilledButton submit = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Submit for review'),
    );
    expect(submit.onPressed, isNull);
  });

  testWidgets('an active listing offers Mark as sold from the list', (
    WidgetTester tester,
  ) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async => sellerListingListResponse(
        listings: <Map<String, dynamic>>[
          listingJson(id: 1, livestockType: 'Cattle', status: 'active'),
        ],
        total: 1,
      ),
    );

    expect(find.text('Mark sold'), findsOneWidget);
  });

  testWidgets(
    'unreconciled active inventory hides Mark sold but permits deactivation',
    (WidgetTester tester) async {
      final Map<String, dynamic> listing = listingJson(
        id: 1,
        livestockType: 'Cattle',
        status: 'active',
      )..['inventory_reconciliation_required'] = true;
      await SellerListingsHarness.pump(
        tester,
        handler: (RecordedRequest request) async => sellerListingListResponse(
          listings: <Map<String, dynamic>>[listing],
          total: 1,
        ),
      );

      expect(find.text('Mark sold'), findsNothing);
      expect(find.text('Deactivate'), findsOneWidget);
    },
  );

  testWidgets('a pending listing does not offer Mark as sold', (
    WidgetTester tester,
  ) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async => sellerListingListResponse(
        listings: <Map<String, dynamic>>[
          listingJson(id: 1, livestockType: 'Cattle', status: 'pending'),
        ],
        total: 1,
      ),
    );

    expect(find.text('Mark sold'), findsNothing);
  });

  testWidgets('confirming Mark as sold shows sold status', (
    WidgetTester tester,
  ) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async {
        if (request.apiPath.endsWith('/mark-sold')) {
          return sellerListingResponse(
            listing: listingJson(id: 1, status: 'sold'),
          );
        }
        return sellerListingListResponse(
          listings: <Map<String, dynamic>>[
            listingJson(id: 1, livestockType: 'Cattle', status: 'active'),
          ],
          total: 1,
        );
      },
    );

    await tester.tap(find.text('Mark sold'));
    await sellerListingsSettle(tester);

    // Confirmation dialog appears.
    expect(find.text('Mark this listing as sold?'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Mark as sold'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Mark as sold'));
    await sellerListingsSettle(tester);

    // The sold listing is reflected in the list.
    expect(find.text('Sold'), findsWidgets);
  });

  testWidgets('deactivation requires confirmation and refreshes the listing', (
    WidgetTester tester,
  ) async {
    int listRequests = 0;
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async {
        if (request.apiPath.endsWith('/deactivate')) {
          return sellerListingResponse(
            listing: listingJson(id: 1, status: 'inactive'),
          );
        }
        final Map<String, dynamic> inactive = listingJson(
          id: 1,
          livestockType: 'Cattle',
          status: 'inactive',
        )..['seller_can_reactivate'] = true;
        listRequests++;
        return sellerListingListResponse(
          listings: <Map<String, dynamic>>[
            listRequests == 1
                ? listingJson(id: 1, livestockType: 'Cattle', status: 'active')
                : inactive,
          ],
          total: 1,
        );
      },
    );

    await tester.tap(find.text('Deactivate'));
    await sellerListingsSettle(tester);
    expect(find.text('Deactivate this listing?'), findsOneWidget);
    expect(find.textContaining('Existing reservations'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Deactivate'));
    await sellerListingsSettle(tester);

    expect(find.text('Inactive'), findsWidgets);
    expect(
      tester.takeException(),
      isNull,
      reason: 'a successful status change refreshes the existing list screen',
    );
  });

  testWidgets('only an eligible inactive listing offers Reactivate', (
    WidgetTester tester,
  ) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async {
        if (request.apiPath.endsWith('/reactivate')) {
          return sellerListingResponse(
            listing: listingJson(
              id: 1,
              livestockType: 'Cattle',
              status: 'active',
            ),
          );
        }
        final Map<String, dynamic> inactive =
            listingJson(id: 1, livestockType: 'Cattle', status: 'inactive')
              ..['seller_can_reactivate'] = true
              ..['seller_can_delete'] = false;
        return sellerListingListResponse(
          listings: <Map<String, dynamic>>[inactive],
          total: 1,
        );
      },
    );

    expect(find.text('Reactivate'), findsOneWidget);
    await tester.tap(find.text('Reactivate'));
    await sellerListingsSettle(tester);
    expect(find.text('Reactivate this listing?'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Reactivate'));
    await sellerListingsSettle(tester);

    expect(find.text('Active'), findsWidgets);
    expect(
      find.text('Delete'),
      findsNothing,
      reason:
          'the server explicitly reports that transaction history blocks deletion',
    );
  });

  testWidgets(
    'inactive actions hidden when the server says neither is allowed',
    (WidgetTester tester) async {
      final Map<String, dynamic> restricted =
          listingJson(id: 1, livestockType: 'Cattle', status: 'inactive')
            ..['seller_can_reactivate'] = false
            ..['seller_can_delete'] = false;
      await SellerListingsHarness.pump(
        tester,
        handler: (RecordedRequest request) async => sellerListingListResponse(
          listings: <Map<String, dynamic>>[restricted],
          total: 1,
        ),
      );

      expect(find.text('Reactivate'), findsNothing);
      expect(find.text('Delete'), findsNothing);
    },
  );

  testWidgets('the list lays out on every phone and tablet size', (
    WidgetTester tester,
  ) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async => sellerListingListResponse(
        listings: <Map<String, dynamic>>[
          listingJson(id: 1, livestockType: 'Cattle', status: 'draft'),
          listingJson(id: 2, livestockType: 'Goat', status: 'pending'),
          listingJson(id: 3, livestockType: 'Poultry', status: 'active'),
          listingJson(id: 4, livestockType: 'Swine', status: 'sold'),
          listingJson(id: 5, livestockType: 'Carabao', status: 'inactive'),
        ],
        total: 5,
      ),
    );

    await expectLaysOutAcrossViewports(
      tester,
      settle: () => sellerListingsSettle(tester),
    );
  });

  testWidgets('cards share a row on a tablet and stack on a phone', (
    WidgetTester tester,
  ) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async => sellerListingListResponse(
        listings: <Map<String, dynamic>>[
          listingJson(id: 1, status: 'draft'),
          listingJson(id: 2, status: 'active'),
        ],
        total: 2,
      ),
    );
    Offset card(int i) =>
        tester.getTopLeft(find.byType(SellerListingCard).at(i));

    tester.view.physicalSize = const Size(1180, 820);
    tester.view.devicePixelRatio = 1;
    await sellerListingsSettle(tester);
    expect(card(1).dy, card(0).dy, reason: 'one row on a tablet');

    tester.view.physicalSize = const Size(390, 844);
    await sellerListingsSettle(tester);
    expect(card(1).dy, greaterThan(card(0).dy), reason: 'stacked on a phone');
  });

  testWidgets('the empty state keeps its button form-width on a tablet', (
    WidgetTester tester,
  ) async {
    await SellerListingsHarness.pump(
      tester,
      handler: (RecordedRequest request) async => sellerListingListResponse(
        listings: <Map<String, dynamic>>[],
        total: 0,
      ),
    );
    tester.view.physicalSize = const Size(1180, 820);
    tester.view.devicePixelRatio = 1;
    await sellerListingsSettle(tester);

    expect(
      tester
          .getSize(find.widgetWithText(FilledButton, 'Create a listing'))
          .width,
      lessThanOrEqualTo(ContentWidth.form),
    );
  });
}

Future<void> sellerListingsSettle(
  WidgetTester tester, {
  int frames = 12,
}) async {
  for (int frame = 0; frame < frames; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}
