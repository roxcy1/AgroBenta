import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:agrobenta_mobile/features/seller_listings/state/seller_listing_controller.dart';
import 'package:agrobenta_mobile/features/seller_listings/state/seller_listing_scope.dart';
import 'package:agrobenta_mobile/features/seller_listings/view/seller_listing_detail_screen.dart';
import 'package:agrobenta_mobile/repositories/seller_listing_repository.dart';
import 'package:agrobenta_mobile/models/listing.dart';

import '../../support/seller_listing_fakes.dart';
import '../../support/responsive_viewports.dart';

/// Pumps the detail screen over a mock transport, with the given listing as the
/// snapshot. `loadInitial()` runs after the first frame, so the handler should
/// answer `GET /seller/listings` with the listing present.
Future<void> pumpDetailScreen(
  WidgetTester tester, {
  required Listing listing,
  required Future<http.Response> Function(RecordedRequest request) handler,
}) async {
  final SellerListingRepository repository = buildSellerListingRepository(
    FakeTokenStore('1|test-mobile-token'),
    handler,
  );
  final SellerListingController controller = SellerListingController(
    repository,
  );
  addTearDown(controller.dispose);

  await tester.pumpWidget(
    SellerListingScope(
      repository: repository,
      controller: controller,
      child: MaterialApp(
        theme: ThemeData.light(),
        home: SellerListingDetailScreen(listing: listing),
      ),
    ),
  );

  // Let `loadInitial()` run its post-frame callback and settle.
  for (int frame = 0; frame < 8; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// A `GET /seller/listings` response containing exactly one listing.
http.Response sellerListingSingleResponse({
  required Listing listing,
  int statusCode = 200,
}) => http.Response(
  jsonEncode(<String, dynamic>{
    'success': true,
    'message': null,
    'data': <String, dynamic>{
      'listings': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': listing.id,
          'seller': <String, dynamic>{
            'id': listing.seller.id,
            'name': listing.seller.name,
          },
          'livestock_type': listing.livestockType,
          'breed': listing.breed,
          'age_value': listing.ageValue,
          'age_unit': listing.ageUnit,
          'age_information': listing.ageInformation,
          'gender': listing.gender,
          'weight_value': listing.weightValue,
          'weight_unit': listing.weightUnit,
          'weight_information': listing.weightInformation,
          'quantity': listing.quantity,
          'asking_price': listing.askingPrice,
          'location': listing.location,
          'health_status': listing.healthStatus,
          'vaccination': listing.vaccination,
          'short_description': listing.shortDescription,
          'additional_notes': listing.additionalNotes,
          'photos': <Object?>[],
          'status': listing.status.value,
          'created_at': listing.createdAt?.toIso8601String(),
          'updated_at': listing.updatedAt?.toIso8601String(),
        },
      ],
      'pagination': <String, dynamic>{
        'current_page': 1,
        'last_page': 1,
        'per_page': 15,
        'total': 1,
      },
    },
  }),
  statusCode,
  headers: <String, String>{'content-type': 'application/json'},
);

/// Build a [Listing] from [listingJson] fixture with an optional status.
Listing fixtureListing({int id = 1, String status = 'active'}) =>
    Listing.fromJson(listingJson(id: id, status: status));

void main() {
  testWidgets('a draft detail screen offers Delete and Submit for review', (
    WidgetTester tester,
  ) async {
    final Listing draft = fixtureListing(id: 1, status: 'draft');

    await pumpDetailScreen(
      tester,
      listing: draft,
      handler: (RecordedRequest request) async {
        if (request.apiPath == '/seller/listings') {
          return sellerListingSingleResponse(listing: draft);
        }
        return http.Response(
          jsonEncode(<String, dynamic>{
            'success': true,
            'message': null,
            'data': null,
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      },
    );

    // Delete is present for drafts.
    expect(
      find.widgetWithText(OutlinedButton, 'Delete listing'),
      findsOneWidget,
    );

    // Submit for review is present for drafts.
    expect(
      find.widgetWithText(FilledButton, 'Submit for review'),
      findsOneWidget,
    );
  });

  testWidgets('an incomplete draft shows Not set for price and location', (
    WidgetTester tester,
  ) async {
    final Listing draft = Listing.fromJson(
      listingJson(
        id: 2,
        status: 'draft',
        askingPrice: null,
        location: null,
      ),
    );

    await pumpDetailScreen(
      tester,
      listing: draft,
      handler: (RecordedRequest request) async {
        if (request.apiPath == '/seller/listings') {
          return sellerListingSingleResponse(listing: draft);
        }
        return http.Response(
          jsonEncode(<String, dynamic>{
            'success': true,
            'message': null,
            'data': null,
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      },
    );

    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();

    expect(find.text('Price not set'), findsOneWidget);
    expect(find.text('Location not set'), findsOneWidget);
    expect(find.text('₱0.00'), findsNothing);
  });

  testWidgets('submission errors name the missing publication fields', (
    WidgetTester tester,
  ) async {
    final Listing draft = Listing.fromJson(
      listingJson(
        id: 3,
        status: 'draft',
        askingPrice: null,
        location: null,
        photos: <Object?>['https://api.test/storage/listings/a.jpg'],
      ),
    );

    await pumpDetailScreen(
      tester,
      listing: draft,
      handler: (RecordedRequest request) async {
        if (request.apiPath == '/seller/listings') {
          return sellerListingListResponse(
            listings: <Map<String, dynamic>>[
              listingJson(
                id: 3,
                status: 'draft',
                askingPrice: null,
                location: null,
                photos: <Object?>['https://api.test/storage/listings/a.jpg'],
              ),
            ],
            total: 1,
          );
        }
        if (request.apiPath == '/seller/listings/3/submit') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'success': false,
              'message': 'The asking price field is required.',
              'errors': <String, dynamic>{
                'asking_price': <String>[
                  'The asking price field is required.',
                ],
                'location': <String>['The location field is required.'],
              },
            }),
            422,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        return http.Response('Not found', 404);
      },
    );

    await tester.tap(
      find.widgetWithText(FilledButton, 'Submit for review'),
    );
    for (int frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(
      find.textContaining('asking price field is required'),
      findsOneWidget,
    );
  });

  testWidgets('shows per-head pricing and the informational listing total', (
    WidgetTester tester,
  ) async {
    final Listing active = fixtureListing(id: 6, status: 'active');

    await pumpDetailScreen(
      tester,
      listing: active,
      handler: (RecordedRequest request) async {
        if (request.apiPath == '/seller/listings') {
          return sellerListingSingleResponse(listing: active);
        }
        return http.Response(
          jsonEncode(<String, dynamic>{
            'success': true,
            'message': null,
            'data': null,
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      },
    );

    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();

    expect(find.text('Asking Price (₱) — Per Head'), findsOneWidget);
    expect(find.text('Total animals listed'), findsOneWidget);
    expect(find.text('Total listing value'), findsOneWidget);
    expect(find.text('₱170,000.00 (informational only)'), findsOneWidget);
  });

  testWidgets('estimated measurements are clearly labelled for the seller', (
    WidgetTester tester,
  ) async {
    final Listing estimated = Listing.fromJson(
      listingJson(
        id: 7,
        status: 'active',
        ageInformation: 'estimated',
        weightInformation: 'estimated',
      ),
    );

    await pumpDetailScreen(
      tester,
      listing: estimated,
      handler: (RecordedRequest request) async {
        if (request.apiPath == '/seller/listings') {
          return sellerListingSingleResponse(listing: estimated);
        }
        return http.Response(
          jsonEncode(<String, dynamic>{
            'success': true,
            'message': null,
            'data': null,
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      },
    );

    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();

    expect(find.text('Estimated Age'), findsOneWidget);
    expect(find.text('Estimated Weight'), findsOneWidget);
    expect(
      find.text(
        'Estimated age or weight is provided by the seller and is not '
        'independently verified.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('listing attributes label gender as Sex', (
    WidgetTester tester,
  ) async {
    final Listing active = fixtureListing(id: 8, status: 'active');

    await pumpDetailScreen(
      tester,
      listing: active,
      handler: (RecordedRequest request) async {
        if (request.apiPath == '/seller/listings') {
          return sellerListingSingleResponse(listing: active);
        }
        return http.Response(
          jsonEncode(<String, dynamic>{
            'success': true,
            'message': null,
            'data': null,
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      },
    );

    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();

    expect(find.text('Sex'), findsOneWidget);
    expect(find.text('Gender'), findsNothing);
  });

  testWidgets('an active detail screen offers Mark as sold, not Delete', (
    WidgetTester tester,
  ) async {
    final Listing active = fixtureListing(id: 2, status: 'active');

    await pumpDetailScreen(
      tester,
      listing: active,
      handler: (RecordedRequest request) async {
        if (request.apiPath == '/seller/listings') {
          return sellerListingSingleResponse(listing: active);
        }
        return http.Response(
          jsonEncode(<String, dynamic>{
            'success': true,
            'message': null,
            'data': null,
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      },
    );

    expect(find.widgetWithText(FilledButton, 'Mark as sold'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Delete listing'), findsNothing);
  });

  testWidgets(
    'markSold on the detail screen requires confirmation before acting',
    (WidgetTester tester) async {
      final Listing active = fixtureListing(id: 3, status: 'active');

      await pumpDetailScreen(
        tester,
        listing: active,
        handler: (RecordedRequest request) async {
          if (request.apiPath == '/seller/listings') {
            return sellerListingSingleResponse(listing: active);
          }
          if (request.apiPath.endsWith('/mark-sold')) {
            return sellerListingResponse(
              listing: listingJson(id: 3, status: 'sold'),
            );
          }
          return http.Response(
            jsonEncode(<String, dynamic>{
              'success': true,
              'message': null,
              'data': null,
            }),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        },
      );

      // The bar's own button is filled too, so the dialog's confirm button is
      // looked up inside the dialog.
      final Finder dialogConfirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Mark as sold'),
      );

      // Tap Mark as sold — confirmation dialog must appear before any API call.
      expect(find.text('Mark this listing as sold?'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Mark as sold'));
      await tester.pumpAndSettle();

      // Dialog is shown with Cancel and Confirm.
      expect(find.text('Mark this listing as sold?'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget);
      expect(dialogConfirm, findsOneWidget);

      // Cancel closes the dialog without changing listing state.
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Mark this listing as sold?'), findsNothing);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Sold'), findsNothing);

      // Confirm closes the dialog.
      await tester.tap(find.widgetWithText(FilledButton, 'Mark as sold'));
      await tester.pumpAndSettle();
      await tester.tap(dialogConfirm);
      await tester.pumpAndSettle();
      expect(find.text('Mark this listing as sold?'), findsNothing);
    },
  );

  testWidgets('an inactive detail screen offers Delete only', (
    WidgetTester tester,
  ) async {
    final Listing inactive = fixtureListing(id: 4, status: 'inactive');

    await pumpDetailScreen(
      tester,
      listing: inactive,
      handler: (RecordedRequest request) async {
        if (request.apiPath == '/seller/listings') {
          return sellerListingSingleResponse(listing: inactive);
        }
        return http.Response(
          jsonEncode(<String, dynamic>{
            'success': true,
            'message': null,
            'data': null,
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      },
    );

    expect(
      find.widgetWithText(OutlinedButton, 'Delete listing'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(FilledButton, 'Submit for review'),
      findsNothing,
    );
    expect(find.widgetWithText(FilledButton, 'Mark as sold'), findsNothing);
  });

  testWidgets(
    'current listing action error survives refresh and clears when reopened',
    (WidgetTester tester) async {
      final Listing inactive = fixtureListing(id: 4, status: 'inactive');
      final List<RecordedRequest> recorded = <RecordedRequest>[];
      final SellerListingRepository repository = buildSellerListingRepository(
        FakeTokenStore('1|test-mobile-token'),
        (RecordedRequest request) async {
          if (request.method == 'DELETE') {
            return http.Response(
              jsonEncode(<String, dynamic>{'message': 'Database unavailable.'}),
              500,
              headers: <String, String>{'content-type': 'application/json'},
            );
          }
          return sellerListingListResponse(
            listings: <Map<String, dynamic>>[
              listingJson(id: 4, status: 'inactive')
                ..['seller_can_reactivate'] = true
                ..['seller_can_delete'] = true,
            ],
          );
        },
        recorded: recorded,
      );
      final SellerListingController controller = SellerListingController(
        repository,
      );
      addTearDown(controller.dispose);

      Widget detail({Key? key}) => SellerListingScope(
        repository: repository,
        controller: controller,
        child: MaterialApp(
          theme: ThemeData.light(),
          home: SellerListingDetailScreen(listing: inactive, key: key),
        ),
      );

      await tester.pumpWidget(detail());
      for (int frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      await controller.delete(inactive.id);
      await tester.pump();
      expect(find.text('Something went wrong on the server.'), findsOneWidget);
      expect(controller.state.actionFeedbackListingId, inactive.id);

      await controller.refresh();
      await tester.pump();
      expect(find.text('Something went wrong on the server.'), findsOneWidget);
      expect(controller.state.actionErrorMessage, isNotNull);

      await tester.pumpWidget(detail(key: UniqueKey()));
      for (int frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(controller.state.actionErrorMessage, isNull);
      expect(controller.state.actionFeedbackListingId, isNull);
      expect(find.text('Something went wrong on the server.'), findsNothing);
      expect(
        recorded.map((RecordedRequest request) => request.method),
        <String>['GET', 'DELETE', 'GET', 'GET'],
      );
    },
  );

  testWidgets('a delayed error is not attributed to a different listing', (
    WidgetTester tester,
  ) async {
    final Listing original = fixtureListing(id: 4, status: 'inactive');
    final Listing current = fixtureListing(id: 5, status: 'inactive');
    final Completer<http.Response> deleteResponse = Completer<http.Response>();
    final SellerListingRepository repository = buildSellerListingRepository(
      FakeTokenStore('1|test-mobile-token'),
      (RecordedRequest request) async {
        if (request.method == 'DELETE') return deleteResponse.future;
        return sellerListingListResponse(
          listings: <Map<String, dynamic>>[
            listingJson(id: 4, status: 'inactive')
              ..['seller_can_delete'] = true,
            listingJson(id: 5, status: 'inactive')
              ..['seller_can_delete'] = true,
          ],
        );
      },
    );
    final SellerListingController controller = SellerListingController(
      repository,
    );
    addTearDown(controller.dispose);

    await controller.loadInitial();
    final Future<bool> pendingDelete = controller.delete(original.id);

    await tester.pumpWidget(
      SellerListingScope(
        repository: repository,
        controller: controller,
        child: MaterialApp(
          theme: ThemeData.light(),
          home: SellerListingDetailScreen(
            listing: current,
            key: ValueKey<int>(current.id),
          ),
        ),
      ),
    );
    for (int frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    deleteResponse.complete(
      http.Response(
        jsonEncode(<String, dynamic>{'message': 'Database unavailable.'}),
        500,
        headers: <String, String>{'content-type': 'application/json'},
      ),
    );
    expect(await pendingDelete, isFalse);
    await tester.pump();

    expect(controller.state.actionErrorMessage, isNotNull);
    expect(controller.state.actionFeedbackListingId, original.id);
    expect(find.text('Something went wrong on the server.'), findsNothing);
    expect(find.text(current.title), findsAtLeastNWidgets(1));
  });

  for (final String status in <String>['pending', 'sold']) {
    testWidgets('a $status detail screen offers no action', (
      WidgetTester tester,
    ) async {
      final Listing listing = fixtureListing(id: 5, status: status);

      await pumpDetailScreen(
        tester,
        listing: listing,
        handler: (RecordedRequest request) async {
          if (request.apiPath == '/seller/listings') {
            return sellerListingSingleResponse(listing: listing);
          }
          return http.Response(
            jsonEncode(<String, dynamic>{
              'success': true,
              'message': null,
              'data': null,
            }),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        },
      );

      expect(
        find.widgetWithText(OutlinedButton, 'Delete listing'),
        findsNothing,
      );
      expect(
        find.widgetWithText(FilledButton, 'Submit for review'),
        findsNothing,
      );
      expect(find.widgetWithText(FilledButton, 'Mark as sold'), findsNothing);
    });
  }

  testWidgets('the detail lays out on every phone and tablet size', (
    WidgetTester tester,
  ) async {
    final Listing active = fixtureListing(id: 1);
    await pumpDetailScreen(
      tester,
      listing: active,
      handler: (_) async => sellerListingSingleResponse(listing: active),
    );

    await expectLaysOutAcrossViewports(tester);
  });

  testWidgets('a confirmation dialog stays readable on every size', (
    WidgetTester tester,
  ) async {
    final Listing active = fixtureListing(id: 3);
    await pumpDetailScreen(
      tester,
      listing: active,
      handler: (_) async => sellerListingSingleResponse(listing: active),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Mark as sold'));
    await tester.pumpAndSettle();
    expect(find.text('Mark this listing as sold?'), findsOneWidget);

    // Open through rotations, split screen, the keyboard and large text: the
    // message is never cut off, and both answers stay reachable.
    await expectLaysOutAcrossViewports(tester);
    final Finder cancel = find.widgetWithText(TextButton, 'Cancel');
    await tester.ensureVisible(cancel);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
