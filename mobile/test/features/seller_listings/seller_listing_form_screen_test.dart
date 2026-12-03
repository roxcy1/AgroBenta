import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:agrobenta_mobile/core/theme/app_theme.dart';
import 'package:agrobenta_mobile/features/livestock_types/state/livestock_types_controller.dart';
import 'package:agrobenta_mobile/features/livestock_types/state/livestock_types_scope.dart';
import 'package:agrobenta_mobile/features/seller_listings/state/listing_photo_item.dart';
import 'package:agrobenta_mobile/features/seller_listings/state/seller_listing_controller.dart';
import 'package:agrobenta_mobile/features/seller_listings/state/seller_listing_scope.dart';
import 'package:agrobenta_mobile/features/seller_listings/view/seller_listing_form_screen.dart';
import 'package:agrobenta_mobile/models/listing.dart';
import 'package:agrobenta_mobile/repositories/seller_listing_repository.dart';
import 'package:agrobenta_mobile/widgets/local_image_preview.dart';
import 'package:agrobenta_mobile/widgets/trinidad_location_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import '../../support/livestock_type_fakes.dart';
import '../../support/seller_listing_fakes.dart';
import '../../support/seller_listings_app_harness.dart';
import '../../support/trinidad_location_fakes.dart';
import '../../support/responsive_viewports.dart';

/// A one-pixel PNG, so the composer preview has a real frame to decode.
final Uint8List _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

/// Widget-level behaviour of the listing form's validation and formatting.
///
/// The validators and formatters are unit-tested in
/// `seller_listing_validators_test.dart`; these tests cover the wiring the unit
/// tests cannot see — which field gets which rule, when an error becomes
/// visible, and which step opens when a save is refused.
void main() {
  Future<http.Response> emptyListHandler(RecordedRequest request) async {
    if (request.method == 'GET' && request.apiPath == '/seller/listings') {
      return sellerListingListResponse(
        listings: <Map<String, dynamic>>[],
        total: 0,
      );
    }
    return http.Response('Not found', 404);
  }

  /// Opens the create form from the empty My Listings screen.
  Future<SellerListingsHarness> openForm(
    WidgetTester tester, {
    required Future<http.Response> Function(RecordedRequest request) handler,
  }) async {
    final SellerListingsHarness harness = await SellerListingsHarness.pump(
      tester,
      handler: handler,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create a listing'));
    await settleSellerListings(tester);

    expect(find.byType(SellerListingFormScreen), findsOneWidget);
    return harness;
  }

  /// Mounts the form directly over a listing, for draft and non-draft cases.
  Future<List<RecordedRequest>> pumpEditForm(
    WidgetTester tester, {
    required Listing listing,
    required Future<http.Response> Function(RecordedRequest request) handler,
  }) async {
    final FakeTokenStore tokenStore = FakeTokenStore('1|test-mobile-token');
    final List<RecordedRequest> recorded = <RecordedRequest>[];
    final SellerListingRepository repository = buildSellerListingRepository(
      tokenStore,
      handler,
      recorded: recorded,
    );
    final SellerListingController controller = SellerListingController(
      repository,
    );
    final catalogRepository = buildLivestockTypeRepository(tokenStore);
    final LivestockTypesController catalog = LivestockTypesController(
      catalogRepository,
    );
    addTearDown(controller.dispose);
    addTearDown(catalog.dispose);
    await catalog.ensureLoaded();

    await tester.pumpWidget(
      TrinidadLocationTestScope(
        tokenStore: tokenStore,
        child: LivestockTypesScope(
          repository: catalogRepository,
          controller: catalog,
          child: SellerListingScope(
            repository: repository,
            controller: controller,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: SellerListingFormScreen(listing: listing),
            ),
          ),
        ),
      ),
    );
    await settleSellerListings(tester);
    return recorded;
  }

  Finder field(String label) => find.widgetWithText(TextFormField, label);

  String fieldText(WidgetTester tester, String label) =>
      tester.widget<TextFormField>(field(label)).controller!.text;

  Finder ageUnitDropdown() => find.ancestor(
    of: find.text('Age unit'),
    matching: find.byType(DropdownButtonFormField<String>),
  );

  Finder ageInformationDropdown() => find.ancestor(
    of: find.text('Age Information'),
    matching: find.byType(DropdownButtonFormField<String>),
  );

  Finder weightInformationDropdown() => find.ancestor(
    of: find.text('Weight Information'),
    matching: find.byType(DropdownButtonFormField<String>),
  );

  Finder livestockTypeDropdown() => find.ancestor(
    of: find.text('Type of livestock'),
    matching: find.byType(DropdownButtonFormField<String>),
  );

  Finder breedDropdown() => find.ancestor(
    of: find.text('Breed (optional)'),
    matching: find.byType(DropdownButtonFormField<String>),
  );

  Finder weightUnitDropdown() => find.ancestor(
    of: find.text('Weight unit'),
    matching: find.byType(DropdownButtonFormField<String>),
  );

  Finder locationBarangayDropdown() => find.byKey(trinidadBarangayFieldKey);

  Finder genderDropdown() => find.ancestor(
    of: find.text('Sex'),
    matching: find.byType(DropdownButtonFormField<String>),
  );

  Finder aiButton() => find.byKey(const ValueKey<String>('ai-suggest-price'));

  Future<void> tapAiButton(WidgetTester tester) async {
    await tester.ensureVisible(aiButton());
    await tester.pumpAndSettle();
    await tester.tap(aiButton());
    await tester.pumpAndSettle();
  }

  String? fieldError(WidgetTester tester, String label) {
    if (label == 'Type of livestock') {
      return tester
          .widget<DropdownButtonFormField<String>>(livestockTypeDropdown())
          .decoration
          .errorText;
    }
    final TextField input = tester.widget<TextField>(
      find.descendant(of: field(label), matching: find.byType(TextField)),
    );
    return input.decoration?.errorText;
  }

  Future<void> selectLivestockType(WidgetTester tester, String label) async {
    final Finder dropdown = livestockTypeDropdown();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> selectBreed(WidgetTester tester, String label) async {
    await tester.tap(breedDropdown());
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> selectOption(
    WidgetTester tester,
    Finder dropdown,
    String label,
  ) async {
    await tester.ensureVisible(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> selectListingLocation(
    WidgetTester tester, {
    required String barangay,
    String street = '',
  }) async {
    // The form is taller than the test viewport. Move the Details step up before
    // opening the barangay dropdown so its centre is reachable.
    await tester.drag(find.byType(Stepper), const Offset(0, -250));
    await tester.pumpAndSettle();
    await selectOption(tester, locationBarangayDropdown(), barangay);
    if (street.isNotEmpty) {
      final Finder streetField = field('Street / Purok (optional)');
      await tester.ensureVisible(streetField);
      await tester.enterText(streetField, street);
      await tester.pump();
    }
  }

  Future<void> selectAgeUnit(WidgetTester tester, String label) async {
    final Finder dropdown = ageUnitDropdown();
    await tester.ensureVisible(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> selectWeightUnit(WidgetTester tester, String label) async {
    final Finder dropdown = weightUnitDropdown();
    await tester.ensureVisible(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> selectGender(WidgetTester tester, String label) async {
    final Finder dropdown = genderDropdown();
    await tester.ensureVisible(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  /// Taps a form control, scrolling the Stepper to it first.
  ///
  /// Every step's controls exist in the Stepper's list, and the list builds
  /// lazily, so a finder has to be narrowed to what is actually on screen and
  /// scrolled into view when the step's content is taller than the viewport.
  Future<void> tapFormControl(WidgetTester tester, Finder finder) async {
    final Finder target = finder.hitTestable();
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        target,
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> tapContinue(WidgetTester tester) =>
      tapFormControl(tester, find.widgetWithText(FilledButton, 'Continue'));

  /// Fills the fields the AI action needs and moves to Details.
  Future<void> fillSuggestionInputs(
    WidgetTester tester, {
    String quantity = '1',
    String weight = '500',
    String weightUnit = 'Kilograms',
    String? askingPrice = '42500',
    String? barangay = 'Banlasan',
  }) async {
    await selectLivestockType(tester, 'Cattle');
    await selectBreed(tester, 'Brahman');
    await tester.enterText(field('Age'), '2');
    await selectAgeUnit(tester, 'Year');
    await selectGender(tester, 'Male');
    await tester.enterText(field('Weight'), weight);
    await selectWeightUnit(tester, weightUnit);
    await tester.pump();
    await tapContinue(tester);

    await tester.enterText(field('Total Animals in This Listing'), quantity);
    if (askingPrice != null) {
      await tester.enterText(field('Asking Price (₱) — Per Head'), askingPrice);
    }
    if (barangay != null) {
      await selectListingLocation(
        tester,
        barangay: barangay,
        street: 'Purok 3',
      );
    } else {
      // Bring the lower Details controls into view before opening AI guidance.
      await tester.drag(find.byType(Stepper), const Offset(0, -250));
      await tester.pumpAndSettle();
    }
    await tester.pump();
  }

  Future<void> tapSave(WidgetTester tester) => tapFormControl(
    tester,
    find.widgetWithText(FilledButton, 'Save as draft'),
  );

  /// Fills the required fields and walks to the Review step.
  Future<void> fillAndReview(WidgetTester tester) async {
    await selectLivestockType(tester, 'Cattle');
    await tester.enterText(field('Age'), '2');
    await selectAgeUnit(tester, 'Year');
    await selectGender(tester, 'Male');
    await tester.enterText(field('Weight'), '500');
    await selectWeightUnit(tester, 'Kilograms');
    await tester.pump();
    await tapContinue(tester);

    await tester.enterText(field('Total Animals in This Listing'), '2');
    await tester.enterText(field('Asking Price (₱) — Per Head'), '42500');
    await selectListingLocation(
      tester,
      barangay: 'Banlasan',
      street: 'Purok 3',
    );
    await tester.pump();
    await tapContinue(tester);
  }

  int currentStep(WidgetTester tester) =>
      tester.widget<Stepper>(find.byType(Stepper)).currentStep;

  testWidgets('wide screens keep the full Stepper step title', (
    WidgetTester tester,
  ) async {
    await openForm(tester, handler: emptyListHandler);

    expect(find.text('Information'), findsOneWidget);
    expect(find.text('Info'), findsNothing);
    expect(find.text('Details'), findsOneWidget);
    expect(find.text('Review'), findsOneWidget);
  });

  testWidgets('Information fields follow the requested sequence', (
    WidgetTester tester,
  ) async {
    await openForm(tester, handler: emptyListHandler);
    await selectLivestockType(tester, 'Cattle');
    await selectBreed(tester, 'Brahman');

    final List<Finder> orderedFields = <Finder>[
      livestockTypeDropdown(),
      breedDropdown(),
      genderDropdown(),
      field('Age'),
      ageInformationDropdown(),
      field('Weight'),
      weightInformationDropdown(),
      find.text('Photos'),
    ];
    final List<double> topPositions = orderedFields
        .map((Finder finder) => tester.getTopLeft(finder).dy)
        .toList(growable: false);

    for (int index = 1; index < topPositions.length; index++) {
      expect(topPositions[index], greaterThan(topPositions[index - 1]));
    }
  });

  testWidgets('Details sections are grouped in the requested order', (
    WidgetTester tester,
  ) async {
    await openForm(tester, handler: emptyListHandler);
    await selectLivestockType(tester, 'Cattle');
    await tester.enterText(field('Age'), '2');
    await selectAgeUnit(tester, 'Year');
    await selectGender(tester, 'Male');
    await tester.enterText(field('Weight'), '500');
    await selectWeightUnit(tester, 'Kilograms');
    await tapContinue(tester);

    final List<String> titles = <String>[
      'Pricing',
      'Livestock Location',
      'Health Information',
      'Additional Information',
    ];
    final List<double> topPositions = titles
        .map((String title) => tester.getTopLeft(find.text(title)).dy)
        .toList(growable: false);
    for (int index = 1; index < topPositions.length; index++) {
      expect(topPositions[index], greaterThan(topPositions[index - 1]));
    }
  });

  testWidgets('shows no validation errors before a field is touched', (
    WidgetTester tester,
  ) async {
    await openForm(tester, handler: emptyListHandler);

    expect(find.text('Enter the type of livestock.'), findsNothing);
    expect(find.text('Enter the location.'), findsNothing);
    expect(find.text('Enter how many head are available.'), findsNothing);
    expect(find.text('Enter the asking price.'), findsNothing);

    // Auto-validation is per field, so a field the seller has not reached stays
    // quiet. The Form itself must not auto-validate.
    final Form form = tester.widget<Form>(find.byType(Form));
    expect(form.autovalidateMode, AutovalidateMode.disabled);

    final Iterable<TextFormField> textFields = tester.widgetList<TextFormField>(
      find.byType(TextFormField),
    );
    expect(textFields, isNotEmpty);
    for (final TextFormField textField in textFields) {
      expect(textField.autovalidateMode, AutovalidateMode.onUserInteraction);
    }

    final Iterable<DropdownButtonFormField<String>> dropdowns = tester
        .widgetList<DropdownButtonFormField<String>>(
          find.byType(DropdownButtonFormField<String>),
        );
    expect(dropdowns, isNotEmpty);
    for (final DropdownButtonFormField<String> dropdown in dropdowns) {
      expect(dropdown.autovalidateMode, AutovalidateMode.onUserInteraction);
    }
  });

  testWidgets(
    'age and weight are required before leaving the information step',
    (WidgetTester tester) async {
      await openForm(tester, handler: emptyListHandler);

      await selectLivestockType(tester, 'Cattle');
      await tapContinue(tester);

      expect(currentStep(tester), 0);
      expect(find.text('Enter the age.'), findsOneWidget);
      expect(find.text('Choose a unit for the age.'), findsOneWidget);
      expect(find.text('Enter the weight.'), findsOneWidget);
      expect(find.text('Choose a unit for the weight.'), findsOneWidget);
    },
  );

  testWidgets('estimated age and weight are persisted and surfaced', (
    WidgetTester tester,
  ) async {
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 7, status: 'draft'),
            statusCode: 201,
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion') {
          return aiPriceSuggestionResponse();
        }
        return emptyListHandler(request);
      },
    );

    await selectLivestockType(tester, 'Cattle');
    await selectBreed(tester, 'Brahman');
    await tester.enterText(field('Age'), '2');
    await selectAgeUnit(tester, 'Year');
    await selectGender(tester, 'Male');
    await selectOption(tester, ageInformationDropdown(), 'Estimated');
    await tester.enterText(field('Weight'), '500');
    await selectWeightUnit(tester, 'Kilograms');
    await selectOption(tester, weightInformationDropdown(), 'Estimated');
    await tester.pump();
    await tapContinue(tester);

    await tester.enterText(field('Total Animals in This Listing'), '1');
    await tester.enterText(field('Asking Price (₱) — Per Head'), '42500');
    await selectListingLocation(tester, barangay: 'Banlasan');
    await tester.pump();

    await tapAiButton(tester);
    await settleSellerListings(tester, frames: 20);
    expect(find.text('AI Suggested Price'), findsOneWidget);
    await tester.ensureVisible(find.text('How is this price estimated?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('How is this price estimated?'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'Age or weight was entered as an estimate, so the comparison is only '
        'as precise as those values.',
      ),
      findsOneWidget,
    );

    await tapContinue(tester);
    expect(find.text('Estimated Age'), findsOneWidget);
    expect(find.text('Estimated Weight'), findsOneWidget);
    expect(
      find.text(
        'Estimated age or weight will be shown to buyers as seller-provided '
        'and not independently verified.',
      ),
      findsOneWidget,
    );

    await tapSave(tester);
    await settleSellerListings(tester);

    final RecordedRequest post = harness.recorded.singleWhere(
      (RecordedRequest request) =>
          request.method == 'POST' && request.apiPath == '/seller/listings',
    );
    expect(post.body['age_information'], 'estimated');
    expect(post.body['weight_information'], 'estimated');
  });

  testWidgets(
    'breed choices follow the selected category and reset on change',
    (WidgetTester tester) async {
      await openForm(tester, handler: emptyListHandler);

      await selectLivestockType(tester, 'Chicken');
      await selectBreed(tester, 'Broiler');
      expect(find.text('Broiler'), findsOneWidget);

      await selectLivestockType(tester, 'Goat');
      expect(find.text('No breed selected'), findsOneWidget);
      expect(find.text('Broiler'), findsNothing);
    },
  );

  testWidgets('rejects pasted text instead of stripping or rounding it', (
    WidgetTester tester,
  ) async {
    await openForm(tester, handler: emptyListHandler);

    await tester.enterText(field('Age'), '18 months');
    await tester.pump();
    expect(fieldText(tester, 'Age'), isEmpty);

    await tester.enterText(field('Age'), '18');
    await tester.pump();
    expect(fieldText(tester, 'Age'), '18');

    await tester.enterText(field('Weight'), '1,320');
    await tester.pump();
    expect(fieldText(tester, 'Weight'), isEmpty);

    await tester.enterText(field('Weight'), '320.50');
    await tester.pump();
    expect(fieldText(tester, 'Weight'), '320.50');

    // The third decimal is refused rather than truncated to `320.50`.
    await tester.enterText(field('Weight'), '320.505');
    await tester.pump();
    expect(fieldText(tester, 'Weight'), '320.50');

    // The third decimal is refused rather than rounded by the validator.
    expect(fieldError(tester, 'Weight'), isNull);
  });

  testWidgets('switching weight units preserves the physical weight', (
    WidgetTester tester,
  ) async {
    await openForm(tester, handler: emptyListHandler);

    await tester.enterText(field('Weight'), '500');
    await selectWeightUnit(tester, 'Kilograms');
    expect(fieldText(tester, 'Weight'), '500');

    await selectWeightUnit(tester, 'Pounds');
    expect(fieldText(tester, 'Weight'), '1102.31');

    await selectWeightUnit(tester, 'Kilograms');
    expect(fieldText(tester, 'Weight'), '500');

    // Repeating the switch must not accumulate rounding drift.
    await selectWeightUnit(tester, 'Pounds');
    expect(fieldText(tester, 'Weight'), '1102.31');
    await selectWeightUnit(tester, 'Kilograms');
    expect(fieldText(tester, 'Weight'), '500');
  });

  testWidgets('an lb draft reopens with its value and unit intact', (
    WidgetTester tester,
  ) async {
    final Listing draft = Listing.fromJson(
      listingJson(
        id: 42,
        status: 'draft',
        weightValue: '1102.31',
        weightUnit: 'lb',
      ),
    );

    await pumpEditForm(
      tester,
      listing: draft,
      handler: (_) async => sellerListingListResponse(),
    );

    expect(fieldText(tester, 'Weight'), '1102.31');
    expect(find.text('Pounds'), findsOneWidget);
  });

  testWidgets('editing a restored draft reviews and submits relocated Sex', (
    WidgetTester tester,
  ) async {
    final Listing draft = Listing.fromJson(
      listingJson(id: 42, status: 'draft', gender: 'female'),
    );
    final List<RecordedRequest> requests = await pumpEditForm(
      tester,
      listing: draft,
      handler: (RecordedRequest request) async {
        if (request.method == 'PATCH' &&
            request.apiPath == '/seller/listings/42') {
          return sellerListingResponse(
            listing: listingJson(id: 42, status: 'draft', gender: 'female'),
          );
        }
        return sellerListingListResponse();
      },
    );

    expect(find.text('Female'), findsOneWidget);
    await tapContinue(tester);
    await tapContinue(tester);
    expect(find.text('Female'), findsOneWidget);
    await tapFormControl(
      tester,
      find.widgetWithText(FilledButton, 'Save changes'),
    );
    await settleSellerListings(tester);

    final RecordedRequest patch = requests.singleWhere(
      (RecordedRequest request) => request.method == 'PATCH',
    );
    expect(patch.body['gender'], 'female');
  });

  testWidgets('offers Day and applies the 9,125-day age limit', (
    WidgetTester tester,
  ) async {
    await openForm(tester, handler: emptyListHandler);

    await selectAgeUnit(tester, 'Day');
    expect(find.text('Day'), findsOneWidget);

    await tester.enterText(field('Age'), '9126');
    await tester.pump();
    expect(fieldError(tester, 'Age'), 'Enter an age of at most 9,125 days.');

    await tester.enterText(field('Age'), '9125');
    await tester.pump();
    expect(fieldError(tester, 'Age'), isNull);
  });

  testWidgets('re-checks the typed age when its unit changes', (
    WidgetTester tester,
  ) async {
    await openForm(tester, handler: emptyListHandler);

    await tester.enterText(field('Age'), '300');
    await tester.pump();
    expect(fieldError(tester, 'Age'), isNull);

    // 300 months is inside the limit...
    await selectAgeUnit(tester, 'Month');
    expect(fieldError(tester, 'Age'), isNull);

    // ...but 300 years is not, and only the age field is re-checked.
    await selectAgeUnit(tester, 'Year');
    expect(fieldError(tester, 'Age'), 'Enter an age of at most 25 years.');
    expect(find.text('Enter the type of livestock.'), findsNothing);
  });

  testWidgets('Continue checks only the step being left', (
    WidgetTester tester,
  ) async {
    await openForm(tester, handler: emptyListHandler);

    // Step 1 is still empty. It must not block leaving step 0.
    await selectLivestockType(tester, 'Cattle');
    await tester.enterText(field('Age'), '2');
    await selectAgeUnit(tester, 'Year');
    await tester.enterText(field('Weight'), '500');
    await selectWeightUnit(tester, 'Kilograms');
    await tester.pump();
    await tapContinue(tester);

    expect(currentStep(tester), 1);
    expect(find.text('Enter how many head are available.'), findsNothing);
  });

  testWidgets('Review back arrow preserves values and makes no API request', (
    WidgetTester tester,
  ) async {
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: emptyListHandler,
    );
    harness.controller.addPickedPhotos(<XFile>[
      XFile.fromData(_pngBytes, path: 'review-photo.png'),
    ]);
    await tester.pump();

    await selectLivestockType(tester, 'Cattle');
    await selectBreed(tester, 'Brahman');
    await tester.enterText(field('Age'), '5');
    await selectAgeUnit(tester, 'Year');
    await selectOption(tester, genderDropdown(), 'Female');
    await tester.enterText(field('Weight'), '350');
    await selectOption(tester, weightUnitDropdown(), 'Kilograms');
    await tapContinue(tester);

    await tester.enterText(field('Total Animals in This Listing'), '2');
    await tester.enterText(field('Asking Price (₱) — Per Head'), '42500');
    await selectListingLocation(
      tester,
      barangay: 'Banlasan',
      street: 'Purok 3',
    );
    await tapContinue(tester);
    expect(currentStep(tester), 2);

    expect(find.text('Cattle'), findsOneWidget);
    expect(find.text('Brahman'), findsOneWidget);
    expect(find.text('5 year'), findsOneWidget);
    expect(find.text('Female'), findsOneWidget);
    expect(find.text('350 kg'), findsOneWidget);
    expect(find.text('2'), findsWidgets);
    expect(find.text('₱ 42500'), findsOneWidget);
    expect(
      find.text('Purok 3, Barangay Banlasan, Trinidad, Bohol'),
      findsOneWidget,
    );
    expect(harness.controller.photos, hasLength(1));

    final int requestsBeforeBack = harness.recorded.length;
    final Finder reviewBack = find.byKey(
      const ValueKey<String>('listing-review-back'),
    );
    final Finder saveDraft = find.widgetWithText(FilledButton, 'Save as draft');
    expect(reviewBack, findsOneWidget);
    expect(
      tester.getCenter(reviewBack).dx,
      lessThan(tester.getCenter(saveDraft).dx),
    );
    await tapFormControl(tester, reviewBack);

    expect(currentStep(tester), 1);
    expect(fieldText(tester, 'Total Animals in This Listing'), '2');
    expect(fieldText(tester, 'Asking Price (₱) — Per Head'), '42500');
    expect(
      tester
          .widget<TextFormField>(field('Street / Purok (optional)'))
          .controller!
          .text,
      'Purok 3',
    );
    expect(harness.recorded.length, requestsBeforeBack);
    expect(harness.controller.photos, hasLength(1));

    await tester.enterText(field('Asking Price (₱) — Per Head'), '50000');
    await selectListingLocation(tester, barangay: 'Bongbong');
    await tapFormControl(tester, find.widgetWithText(OutlinedButton, 'Back'));
    await selectOption(tester, genderDropdown(), 'Male');
    await tapContinue(tester);
    await tapContinue(tester);

    expect(currentStep(tester), 2);
    expect(find.text('Cattle'), findsOneWidget);
    expect(find.text('Brahman'), findsOneWidget);
    expect(find.text('5 year'), findsOneWidget);
    expect(find.text('Male'), findsOneWidget);
    expect(find.text('350 kg'), findsOneWidget);
    expect(find.text('₱ 50000'), findsOneWidget);
    expect(
      find.text('Purok 3, Barangay Bongbong, Trinidad, Bohol'),
      findsOneWidget,
    );
    expect(
      harness.recorded.where(
        (RecordedRequest request) =>
            request.method == 'POST' && request.apiPath == '/seller/listings',
      ),
      isEmpty,
    );
  });

  testWidgets('a valid form posts a create request and closes', (
    WidgetTester tester,
  ) async {
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 7, status: 'draft'),
            statusCode: 201,
          );
        }
        return emptyListHandler(request);
      },
    );

    await selectLivestockType(tester, 'Cattle');
    await tester.enterText(field('Age'), '2');
    await selectAgeUnit(tester, 'Year');
    await tester.enterText(field('Weight'), '500');
    await selectWeightUnit(tester, 'Kilograms');
    await tester.pump();
    await tapContinue(tester);

    await tester.enterText(field('Total Animals in This Listing'), '2');
    await tester.enterText(field('Asking Price (₱) — Per Head'), '42500');
    await selectListingLocation(tester, barangay: 'Banlasan');
    await tester.pump();
    await tapContinue(tester);

    await tapSave(tester);
    await settleSellerListings(tester);

    final List<RecordedRequest> posts = harness.recorded
        .where((RecordedRequest r) => r.method == 'POST')
        .toList();
    expect(posts, hasLength(1));
    expect(posts.single.body['livestock_type'], 'cattle');
    expect(posts.single.body['age_value'], 2);
    expect(posts.single.body['age_unit'], 'year');
    expect(posts.single.body['age_information'], 'known');
    expect(posts.single.body.containsKey('gender'), isFalse);
    expect(posts.single.body.containsKey('breed'), isFalse);
    expect(posts.single.body['weight_value'], '500');
    expect(posts.single.body['weight_unit'], 'kg');
    expect(posts.single.body['weight_information'], 'measured');
    expect(posts.single.body['total_quantity'], 2);
    expect(posts.single.body['asking_price'], '42500');
    expect(posts.single.body['location'], 'Barangay Banlasan, Trinidad, Bohol');
    // The client never sends a status; the server decides it.
    expect(posts.single.body.containsKey('status'), isFalse);

    expect(find.byType(SellerListingFormScreen), findsNothing);
  });

  testWidgets('a legacy draft with missing age and weight can still be saved', (
    WidgetTester tester,
  ) async {
    final Listing legacy = Listing.fromJson(
      listingJson(
        id: 21,
        status: 'draft',
        ageValue: null,
        ageUnit: null,
        ageInformation: null,
        weightValue: null,
        weightInformation: null,
      ),
    );

    final List<RecordedRequest> recorded = await pumpEditForm(
      tester,
      listing: legacy,
      handler: (RecordedRequest request) async {
        if (request.method == 'PATCH' &&
            request.apiPath == '/seller/listings/21') {
          return sellerListingResponse(
            listing: listingJson(
              id: 21,
              status: 'draft',
              ageValue: null,
              ageUnit: null,
              ageInformation: null,
              weightValue: null,
              weightInformation: null,
            ),
          );
        }
        return sellerListingListResponse();
      },
    );

    await tapContinue(tester);
    await tapContinue(tester);
    expect(
      find.text(
        'This legacy draft is missing age or weight. You can save it, but add '
        'both before submitting it for review.',
      ),
      findsOneWidget,
    );

    await tapFormControl(
      tester,
      find.widgetWithText(FilledButton, 'Save changes'),
    );
    await settleSellerListings(tester);

    final RecordedRequest patch = recorded.singleWhere(
      (RecordedRequest request) =>
          request.method == 'PATCH' && request.apiPath == '/seller/listings/21',
    );
    for (final String key in <String>[
      'age_value',
      'age_unit',
      'age_information',
      'weight_value',
      'weight_unit',
      'weight_information',
    ]) {
      expect(patch.body.containsKey(key), isFalse, reason: key);
    }
  });

  testWidgets('chicken offers only the supported breed choices', (
    WidgetTester tester,
  ) async {
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 8, status: 'draft'),
            statusCode: 201,
          );
        }
        return emptyListHandler(request);
      },
    );

    await selectLivestockType(tester, 'Chicken');
    await tester.pump();

    expect(find.widgetWithText(TextFormField, 'Breed'), findsNothing);

    await tester.tap(breedDropdown());
    await tester.pumpAndSettle();
    for (final String breed in <String>[
      'Boholano Native Chicken',
      'Broiler',
      'Improved Native Chicken',
      'Layer',
    ]) {
      expect(find.text(breed), findsWidgets, reason: breed);
    }
    expect(find.text('Duck'), findsNothing);
    await tester.tap(find.text('Broiler').last);
    await tester.pumpAndSettle();

    await tester.enterText(field('Age'), '15');
    await selectAgeUnit(tester, 'Day');
    await tester.enterText(field('Weight'), '0.5');
    await selectWeightUnit(tester, 'Kilograms');
    await tester.pump();
    await tapContinue(tester);
    await tester.enterText(field('Total Animals in This Listing'), '1');
    await tester.enterText(field('Asking Price (₱) — Per Head'), '500');
    await selectListingLocation(tester, barangay: 'Banlasan');
    await tester.pump();
    await tapContinue(tester);
    await tapSave(tester);
    await settleSellerListings(tester);

    final RecordedRequest post = harness.recorded.singleWhere(
      (RecordedRequest request) =>
          request.method == 'POST' && request.apiPath == '/seller/listings',
    );
    expect(post.body['livestock_type'], 'chicken');
    expect(post.body['breed'], 'Broiler');
  });

  testWidgets(
    'AI Suggest saves a new draft, keeps the form open, and shows the estimate',
    (WidgetTester tester) async {
      final SellerListingsHarness harness = await openForm(
        tester,
        handler: (RecordedRequest request) async {
          if (request.method == 'POST' &&
              request.apiPath == '/seller/listings') {
            return sellerListingResponse(
              listing: listingJson(id: 7, status: 'draft'),
              statusCode: 201,
            );
          }
          if (request.method == 'POST' &&
              request.apiPath == '/seller/listings/7/price-suggestion') {
            return aiPriceSuggestionResponse(
              estimate: aiPriceEstimateJson(
                inputSnapshot: <String, dynamic>{
                  'livestock_type': 'cattle',
                  'breed': 'brahman',
                  'sex': 'male',
                  'age_months': 24,
                  'weight_kg': 500,
                  'source': <String, dynamic>{
                    'breed_raw': 'Brahman',
                    'age_value': 2,
                    'age_unit': 'year',
                    'weight_value': 500,
                    'weight_unit': 'kg',
                  },
                },
              ),
            );
          }
          return emptyListHandler(request);
        },
      );

      await fillSuggestionInputs(tester);
      expect(aiButton(), findsOneWidget);
      expect(
        find.text(
          'AI uses type, breed, sex, age, and weight. Requesting AI saves '
          'this draft first. The suggestion is a per-head reference only; '
          'you still choose the final asking price.',
        ),
        findsOneWidget,
      );

      await tapAiButton(tester);
      await settleSellerListings(tester, frames: 20);

      expect(find.byType(SellerListingFormScreen), findsOneWidget);
      expect(find.text('AI Suggested Price'), findsOneWidget);
      expect(find.text('Available'), findsOneWidget);
      expect(find.text('Suggested price per animal'), findsOneWidget);
      expect(find.text('1 animal × ₱9,798.00'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('ai-estimated-total')),
            )
            .data,
        '₱9,798.00',
      );
      expect(
        find.text('Estimated total if all animals are priced equally'),
        findsOneWidget,
      );
      expect(find.text('BASED ON YOUR LIVESTOCK DETAILS'), findsOneWidget);
      final Finder details = find.byKey(const ValueKey<String>('ai-details'));
      expect(
        find.descendant(of: details, matching: find.text('BREED')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: details, matching: find.text('Brahman')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: details, matching: find.text('SEX')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: details, matching: find.text('Male')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: details, matching: find.text('AGE')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: details, matching: find.text('2 years')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: details, matching: find.text('WEIGHT')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: details, matching: find.text('500 kg')),
        findsOneWidget,
      );
      expect(
        find.text(
          'Optional estimate only. You can edit your asking price anytime '
          'before submission.',
        ),
        findsOneWidget,
      );
      expect(find.text('How is this price estimated?'), findsOneWidget);
      expect(find.textContaining("Please review the animal's"), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Use suggested price'),
            )
            .onPressed,
        isNotNull,
      );
      await tester.ensureVisible(find.text('How is this price estimated?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('How is this price estimated?'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Prototype model v3-targeted'),
        findsOneWidget,
      );
      expect(find.textContaining('synthetic training data'), findsOneWidget);
      expect(fieldText(tester, 'Asking Price (₱) — Per Head'), '42500');

      expect(
        harness.recorded.where(
          (RecordedRequest request) =>
              request.method == 'POST' && request.apiPath == '/seller/listings',
        ),
        hasLength(1),
      );
      expect(
        harness.recorded.where(
          (RecordedRequest request) =>
              request.method == 'POST' &&
              request.apiPath == '/seller/listings/7/price-suggestion',
        ),
        hasLength(1),
      );
    },
  );

  testWidgets('AI details use the seller selected pound weight', (
    WidgetTester tester,
  ) async {
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 7, status: 'draft'),
            statusCode: 201,
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion') {
          return aiPriceSuggestionResponse(
            estimate: aiPriceEstimateJson(
              inputSnapshot: <String, dynamic>{
                'livestock_type': 'cattle',
                'breed': 'brahman',
                'sex': 'male',
                'age_months': 24,
                'weight_kg': 500,
                'source': <String, dynamic>{
                  'breed_raw': 'Brahman',
                  'age_value': 2,
                  'age_unit': 'year',
                  'weight_value': 1102.31,
                  'weight_unit': 'lb',
                },
              },
            ),
          );
        }
        return emptyListHandler(request);
      },
    );

    await fillSuggestionInputs(tester, weight: '1102.31', weightUnit: 'Pounds');
    await tapAiButton(tester);
    await settleSellerListings(tester, frames: 20);

    final Finder details = find.byKey(const ValueKey<String>('ai-details'));
    expect(
      find.descendant(of: details, matching: find.text('1,102.31 lb')),
      findsOneWidget,
    );
    final RecordedRequest create = harness.recorded.firstWhere(
      (RecordedRequest request) =>
          request.method == 'POST' && request.apiPath == '/seller/listings',
    );
    expect(create.body['weight_value'], '1102.31');
    expect(create.body['weight_unit'], 'lb');
  });

  testWidgets('AI details pluralize the age unit correctly', (
    WidgetTester tester,
  ) async {
    await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 7, status: 'draft'),
            statusCode: 201,
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion') {
          return aiPriceSuggestionResponse(
            estimate: aiPriceEstimateJson(
              inputSnapshot: <String, dynamic>{
                'livestock_type': 'cattle',
                'breed': 'brahman',
                'sex': 'male',
                'age_months': 12,
                'weight_kg': 500,
                'source': <String, dynamic>{
                  'breed_raw': 'Brahman',
                  'age_value': 1,
                  'age_unit': 'year',
                  'weight_value': 500,
                  'weight_unit': 'kg',
                },
              },
            ),
          );
        }
        return emptyListHandler(request);
      },
    );

    await fillSuggestionInputs(tester);
    await tapAiButton(tester);
    await settleSellerListings(tester, frames: 20);

    final Finder details = find.byKey(const ValueKey<String>('ai-details'));
    expect(
      find.descendant(of: details, matching: find.text('1 year')),
      findsOneWidget,
    );
    expect(find.text('1 years'), findsNothing);
  });

  testWidgets(
    'Use suggested price only changes the editable asking price when tapped',
    (WidgetTester tester) async {
      await openForm(
        tester,
        handler: (RecordedRequest request) async {
          if (request.method == 'POST' &&
              request.apiPath == '/seller/listings') {
            return sellerListingResponse(
              listing: listingJson(id: 7, status: 'draft'),
              statusCode: 201,
            );
          }
          if (request.method == 'POST' &&
              request.apiPath == '/seller/listings/7/price-suggestion') {
            return aiPriceSuggestionResponse();
          }
          return emptyListHandler(request);
        },
      );

      await fillSuggestionInputs(tester);
      await tapAiButton(tester);
      await settleSellerListings(tester, frames: 20);
      expect(fieldText(tester, 'Asking Price (₱) — Per Head'), '42500');

      await tapFormControl(
        tester,
        find.widgetWithText(FilledButton, 'Use suggested price'),
      );

      expect(fieldText(tester, 'Asking Price (₱) — Per Head'), '9798.00');
    },
  );

  testWidgets(
    'per-head labels and live totals stay separate for multiple animals',
    (WidgetTester tester) async {
      final SellerListingsHarness harness = await openForm(
        tester,
        handler: (RecordedRequest request) async {
          if (request.method == 'POST' &&
              request.apiPath == '/seller/listings') {
            return sellerListingResponse(
              listing: listingJson(id: 7, status: 'draft'),
              statusCode: 201,
            );
          }
          if (request.method == 'POST' &&
              request.apiPath == '/seller/listings/7/price-suggestion') {
            return aiPriceSuggestionResponse();
          }
          return emptyListHandler(request);
        },
      );

      await fillSuggestionInputs(tester, quantity: '2');
      expect(find.text('Total Animals in This Listing'), findsWidgets);
      expect(find.text('Asking Price (₱) — Per Head'), findsWidgets);
      expect(
        find.textContaining('Total listing value: ₱85,000.00'),
        findsOneWidget,
      );

      await tapAiButton(tester);
      await settleSellerListings(tester, frames: 20);

      expect(find.text('AI Suggested Price'), findsOneWidget);
      expect(find.text('Suggested price per animal'), findsOneWidget);
      expect(find.text('2 animals × ₱9,798.00'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('ai-estimated-total')),
            )
            .data,
        '₱19,596.00',
      );

      // Quantity is not a model input: changing it keeps the per-head estimate
      // and only recalculates the informational totals.
      await tester.ensureVisible(field('Total Animals in This Listing'));
      await tester.enterText(field('Total Animals in This Listing'), '3');
      await tester.pump();
      expect(find.text('AI Suggested Price'), findsOneWidget);
      expect(find.text('3 animals × ₱9,798.00'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('ai-estimated-total')),
            )
            .data,
        '₱29,394.00',
      );
      expect(
        find.textContaining('Total listing value: ₱127,500.00'),
        findsOneWidget,
      );

      await tapFormControl(
        tester,
        find.widgetWithText(FilledButton, 'Use suggested price'),
      );

      expect(fieldText(tester, 'Asking Price (₱) — Per Head'), '9798.00');
      expect(
        find.textContaining('Total listing value: ₱29,394.00'),
        findsOneWidget,
      );
      expect(
        harness.recorded.where((RecordedRequest r) => r.method == 'POST'),
        hasLength(2),
      );
    },
  );

  testWidgets('AI Suggest Price works without an asking price or barangay', (
    WidgetTester tester,
  ) async {
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'GET' && request.apiPath == '/seller/listings') {
          return sellerListingListResponse(
            listings: <Map<String, dynamic>>[],
            total: 0,
          );
        }
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(
              id: 7,
              askingPrice: null,
              location: null,
              status: 'draft',
            ),
            statusCode: 201,
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion') {
          return aiPriceSuggestionResponse();
        }
        return http.Response('Not found', 404);
      },
    );

    await fillSuggestionInputs(tester, askingPrice: null, barangay: null);
    expect(tester.widget<OutlinedButton>(aiButton()).onPressed, isNotNull);
    await tapAiButton(tester);
    await settleSellerListings(tester, frames: 14);

    expect(find.text('Enter the asking price.'), findsNothing);
    expect(find.text('Select a barangay.'), findsNothing);

    final List<RecordedRequest> posts = harness.recorded
        .where((RecordedRequest request) => request.method == 'POST')
        .toList(growable: false);
    expect(posts, hasLength(2));
    expect(posts.first.body.containsKey('asking_price'), isFalse);
    expect(posts.first.body.containsKey('location'), isFalse);
    expect(posts.last.apiPath, '/seller/listings/7/price-suggestion');
    expect(find.text('AI Suggested Price'), findsOneWidget);
  });

  testWidgets('a draft saves without an asking price or barangay', (
    WidgetTester tester,
  ) async {
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'GET' && request.apiPath == '/seller/listings') {
          return sellerListingListResponse(
            listings: <Map<String, dynamic>>[],
            total: 0,
          );
        }
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(
              id: 8,
              askingPrice: null,
              location: null,
              status: 'draft',
            ),
            statusCode: 201,
          );
        }
        return http.Response('Not found', 404);
      },
    );

    await fillSuggestionInputs(tester, askingPrice: null, barangay: null);
    await tapContinue(tester);
    await tapSave(tester);
    await settleSellerListings(tester, frames: 14);

    final List<RecordedRequest> posts = harness.recorded
        .where((RecordedRequest request) => request.method == 'POST')
        .toList(growable: false);
    expect(posts, hasLength(1));
    expect(posts.single.apiPath, '/seller/listings');
    expect(posts.single.body.containsKey('asking_price'), isFalse);
    expect(posts.single.body.containsKey('location'), isFalse);
    expect(find.text('Enter the asking price.'), findsNothing);
    expect(find.text('Select a barangay.'), findsNothing);
    expect(find.byType(SellerListingFormScreen), findsNothing);
  });

  testWidgets('missing model input prevents an unnecessary AI request', (
    WidgetTester tester,
  ) async {
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: emptyListHandler,
    );

    await selectLivestockType(tester, 'Cattle');
    await tester.enterText(field('Age'), '2');
    await selectAgeUnit(tester, 'Year');
    await tester.enterText(field('Weight'), '500');
    await selectWeightUnit(tester, 'Kilograms');
    await tester.pump();
    await tapContinue(tester);
    await tester.pump();

    expect(
      find.text('Choose a supported breed before requesting a price.'),
      findsOneWidget,
    );
    expect(tester.widget<OutlinedButton>(aiButton()).onPressed, isNull);
    expect(
      harness.recorded.where((RecordedRequest r) => r.method == 'POST'),
      isEmpty,
    );
  });

  testWidgets('invalid prediction values show guidance without saving', (
    WidgetTester tester,
  ) async {
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: emptyListHandler,
    );
    await selectLivestockType(tester, 'Cattle');
    await selectBreed(tester, 'Brahman');
    await selectGender(tester, 'Female');
    await tester.enterText(field('Age'), '0');
    await selectAgeUnit(tester, 'Year');
    await tester.enterText(field('Weight'), '0');
    await selectWeightUnit(tester, 'Kilograms');
    await tapContinue(tester);
    await tester.enterText(field('Total Animals in This Listing'), '1');

    expect(
      find.text('The age must be greater than zero for a price suggestion.'),
      findsOneWidget,
    );
    expect(tester.widget<OutlinedButton>(aiButton()).onPressed, isNull);
    expect(
      harness.recorded.where(
        (RecordedRequest request) => request.method == 'POST',
      ),
      isEmpty,
    );
  });

  testWidgets('AI request button blocks duplicate draft submissions', (
    WidgetTester tester,
  ) async {
    final Completer<http.Response> draftResponse = Completer<http.Response>();
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return draftResponse.future;
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion') {
          return aiPriceSuggestionResponse();
        }
        return emptyListHandler(request);
      },
    );
    await fillSuggestionInputs(tester);

    await tester.ensureVisible(aiButton());
    await tester.pumpAndSettle();
    await tester.tap(aiButton());
    await tester.pump();
    expect(tester.widget<OutlinedButton>(aiButton()).onPressed, isNull);
    await tester.tap(aiButton());
    await tester.pump();

    draftResponse.complete(
      sellerListingResponse(
        listing: listingJson(id: 7, status: 'draft'),
        statusCode: 201,
      ),
    );
    await settleSellerListings(tester, frames: 20);
    expect(
      harness.recorded.where(
        (RecordedRequest request) =>
            request.method == 'POST' && request.apiPath == '/seller/listings',
      ),
      hasLength(1),
    );
    expect(
      harness.recorded.where(
        (RecordedRequest request) =>
            request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion',
      ),
      hasLength(1),
    );
  });

  testWidgets('editing a model input clears the previous suggestion', (
    WidgetTester tester,
  ) async {
    await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 7, status: 'draft'),
            statusCode: 201,
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion') {
          return aiPriceSuggestionResponse();
        }
        return emptyListHandler(request);
      },
    );

    await fillSuggestionInputs(tester);
    await tapAiButton(tester);
    await settleSellerListings(tester, frames: 20);
    expect(find.text('AI Suggested Price'), findsOneWidget);

    await tapFormControl(tester, find.widgetWithText(OutlinedButton, 'Back'));
    await tester.enterText(field('Weight'), '600');
    await tester.pump();
    await tapContinue(tester);

    expect(find.text('AI Suggested Price'), findsNothing);
    expect(fieldText(tester, 'Asking Price (₱) — Per Head'), '42500');
  });

  testWidgets('a weight warning keeps the price and shows a review prompt', (
    WidgetTester tester,
  ) async {
    await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 7, status: 'draft'),
            statusCode: 201,
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion') {
          return aiPriceSuggestionResponse(
            estimate: aiPriceEstimateJson(
              status: 'warning',
              warnings: <String>[
                'weight_kg=500 is outside the typical range for age_months=48.',
              ],
              reasonCodes: <String>['outside_typical_weight'],
              inputSnapshot: <String, dynamic>{
                'livestock_type': 'cattle',
                'breed': 'brahman',
                'sex': 'male',
                'age_months': 48,
                'weight_kg': 500,
                'source': <String, dynamic>{
                  'breed_raw': 'Brahman',
                  'age_value': 4,
                  'age_unit': 'year',
                  'weight_value': 500,
                  'weight_unit': 'kg',
                },
              },
            ),
          );
        }
        return emptyListHandler(request);
      },
    );

    await fillSuggestionInputs(tester);
    await tapAiButton(tester);
    await settleSellerListings(tester, frames: 20);

    expect(find.text('Review inputs'), findsOneWidget);
    expect(find.text('₱9,798.00'), findsNWidgets(2));
    expect(find.text('Use suggested price'), findsOneWidget);
    expect(find.text("Please review the animal's weight"), findsOneWidget);
    expect(
      find.text(
        '500 kg is outside the model\'s typical range for this age. Check '
        'your details before using this price.',
      ),
      findsOneWidget,
    );
    expect(find.text('Outside the typical age-band range.'), findsNothing);

    // The raw diagnostic stays behind the explanation section.
    await tester.ensureVisible(find.text('How is this price estimated?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('How is this price estimated?'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'weight_kg=500 is outside the typical range for age_months=48.',
      ),
      findsOneWidget,
    );
    expect(find.text('Reason codes: outside_typical_weight'), findsOneWidget);
  });

  testWidgets('an lb warning uses the seller selected pound weight', (
    WidgetTester tester,
  ) async {
    await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 7, status: 'draft'),
            statusCode: 201,
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion') {
          return aiPriceSuggestionResponse(
            estimate: aiPriceEstimateJson(
              status: 'warning',
              reasonCodes: <String>['outside_typical_weight'],
              inputSnapshot: <String, dynamic>{
                'livestock_type': 'cattle',
                'breed': 'brahman',
                'sex': 'male',
                'age_months': 48,
                'weight_kg': 500,
                'source': <String, dynamic>{
                  'breed_raw': 'Brahman',
                  'age_value': 4,
                  'age_unit': 'year',
                  'weight_value': 1102.31,
                  'weight_unit': 'lb',
                },
              },
            ),
          );
        }
        return emptyListHandler(request);
      },
    );

    await fillSuggestionInputs(tester, weight: '1102.31', weightUnit: 'Pounds');
    await tapAiButton(tester);
    await settleSellerListings(tester, frames: 20);

    expect(find.text('Review inputs'), findsOneWidget);
    expect(find.text("Please review the animal's weight"), findsOneWidget);
    expect(
      find.text(
        '1,102.31 lb is outside the model\'s typical range for this age. '
        'Check your details before using this price.',
      ),
      findsOneWidget,
    );
    expect(find.text('Use suggested price'), findsOneWidget);
  });

  testWidgets('an age warning names the age', (WidgetTester tester) async {
    await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 7, status: 'draft'),
            statusCode: 201,
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion') {
          return aiPriceSuggestionResponse(
            estimate: aiPriceEstimateJson(
              status: 'warning',
              reasonCodes: <String>['outside_typical_age'],
              inputSnapshot: <String, dynamic>{
                'livestock_type': 'cattle',
                'breed': 'brahman',
                'sex': 'male',
                'age_months': 96,
                'weight_kg': 400,
                'source': <String, dynamic>{
                  'breed_raw': 'Brahman',
                  'age_value': 8,
                  'age_unit': 'year',
                  'weight_value': 400,
                  'weight_unit': 'kg',
                },
              },
            ),
          );
        }
        return emptyListHandler(request);
      },
    );

    await fillSuggestionInputs(tester);
    await tapAiButton(tester);
    await settleSellerListings(tester, frames: 20);

    expect(find.text("Please review the animal's age"), findsOneWidget);
    expect(
      find.text(
        '8 years is outside the model\'s typical range for this breed. Check '
        'your details before using this price.',
      ),
      findsOneWidget,
    );
    expect(find.text('Use suggested price'), findsOneWidget);
  });

  testWidgets('withheld shows the unavailable card without a price or action', (
    WidgetTester tester,
  ) async {
    await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 7, status: 'draft'),
            statusCode: 201,
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion') {
          return aiPriceSuggestionErrorResponse(
            status: 'withheld',
            warnings: <String>[
              'weight_kg=1000 is outside the supported envelope [230, 740].',
            ],
            reasonCodes: <String>['outside_supported_weight'],
          );
        }
        return emptyListHandler(request);
      },
    );

    await fillSuggestionInputs(tester, weight: '1000');
    await tapAiButton(tester);
    await settleSellerListings(tester, frames: 20);

    expect(find.text('AI Suggested Price'), findsOneWidget);
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.text('AI price unavailable'), findsOneWidget);
    expect(
      find.text(
        "This animal's weight (1,000 kg) is outside the range supported by "
        'our AI model.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Please check the weight or enter your own asking price. You can '
        'still save and submit your listing once all required fields are '
        'complete.',
      ),
      findsOneWidget,
    );
    expect(find.text('WEIGHT'), findsOneWidget);
    expect(find.text('1,000 kg'), findsOneWidget);
    expect(find.text('Review weight'), findsOneWidget);
    expect(find.text('Use suggested price'), findsNothing);
    expect(find.text('₱9,798.00'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('ai-estimated-total')),
      findsNothing,
    );
    expect(find.text('AI price service unavailable'), findsNothing);
    expect(fieldText(tester, 'Asking Price (₱) — Per Head'), '42500');
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
          .onPressed,
      isNotNull,
    );

    // Diagnostics are retained but not shown in the main card.
    await tester.ensureVisible(find.text('How is this price estimated?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('How is this price estimated?'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'This AI model estimates livestock prices using animal '
        'characteristics. Suggestions are unavailable when inputs fall '
        'outside its supported range.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Prototype model v'), findsNothing);
    expect(
      find.text('weight_kg=1000 is outside the supported envelope [230, 740].'),
      findsOneWidget,
    );
    expect(find.text('Reason codes: outside_supported_weight'), findsOneWidget);

    // The review action returns to the step that owns age and weight.
    await tester.ensureVisible(find.text('Review weight'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review weight'));
    await tester.pumpAndSettle();
    expect(currentStep(tester), 0);
  });

  testWidgets('an lb withheld prediction uses the selected pound weight', (
    WidgetTester tester,
  ) async {
    await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 7, status: 'draft'),
            statusCode: 201,
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion') {
          return aiPriceSuggestionErrorResponse(
            status: 'withheld',
            reasonCodes: <String>['outside_supported_weight'],
          );
        }
        return emptyListHandler(request);
      },
    );

    await fillSuggestionInputs(tester, weight: '2000', weightUnit: 'Pounds');
    await tapAiButton(tester);
    await settleSellerListings(tester, frames: 20);

    expect(find.text('AI price unavailable'), findsOneWidget);
    expect(
      find.text(
        "This animal's weight (2,000 lb) is outside the range supported by "
        'our AI model.',
      ),
      findsOneWidget,
    );
    expect(find.text('Use suggested price'), findsNothing);
  });

  testWidgets(
    'switching usable to withheld and then to warning never keeps a stale price',
    (WidgetTester tester) async {
      int suggestionAttempts = 0;
      final SellerListingsHarness harness = await openForm(
        tester,
        handler: (RecordedRequest request) async {
          if (request.method == 'POST' &&
              request.apiPath == '/seller/listings') {
            return sellerListingResponse(
              listing: listingJson(id: 7, status: 'draft'),
              statusCode: 201,
            );
          }
          if (request.method == 'PATCH' &&
              request.apiPath == '/seller/listings/7') {
            return sellerListingResponse(
              listing: listingJson(id: 7, status: 'draft'),
            );
          }
          if (request.method == 'POST' &&
              request.apiPath == '/seller/listings/7/price-suggestion') {
            suggestionAttempts += 1;
            if (suggestionAttempts == 1) {
              return aiPriceSuggestionResponse();
            }
            if (suggestionAttempts == 2) {
              return aiPriceSuggestionErrorResponse(
                status: 'withheld',
                reasonCodes: <String>['outside_supported_weight'],
              );
            }
            return aiPriceSuggestionResponse(
              estimate: aiPriceEstimateJson(
                status: 'warning',
                reasonCodes: <String>['outside_typical_weight'],
                inputSnapshot: <String, dynamic>{
                  'livestock_type': 'cattle',
                  'breed': 'brahman',
                  'sex': 'male',
                  'age_months': 24,
                  'weight_kg': 500,
                  'source': <String, dynamic>{
                    'breed_raw': 'Brahman',
                    'age_value': 2,
                    'age_unit': 'year',
                    'weight_value': 500,
                    'weight_unit': 'kg',
                  },
                },
              ),
            );
          }
          return emptyListHandler(request);
        },
      );

      await fillSuggestionInputs(tester);
      await tapAiButton(tester);
      await settleSellerListings(tester, frames: 20);
      expect(find.text('AI Suggested Price'), findsOneWidget);
      expect(find.text('Available'), findsOneWidget);
      expect(find.text('Use suggested price'), findsOneWidget);

      // A changed input clears the usable estimate before the next request.
      await tapFormControl(tester, find.widgetWithText(OutlinedButton, 'Back'));
      await tester.enterText(field('Weight'), '1000');
      await tester.pump();
      await tapContinue(tester);
      expect(find.text('AI Suggested Price'), findsNothing);

      await tapAiButton(tester);
      await settleSellerListings(tester, frames: 20);
      expect(find.text('AI price unavailable'), findsOneWidget);
      expect(find.text('Unavailable'), findsOneWidget);
      expect(find.text('Use suggested price'), findsNothing);
      expect(find.text('₱9,798.00'), findsNothing);
      expect(find.text('Available'), findsNothing);

      // A usable warning replaces the unavailable state without a stale price.
      await tapFormControl(tester, find.widgetWithText(OutlinedButton, 'Back'));
      await tester.enterText(field('Weight'), '500');
      await tester.pump();
      await tapContinue(tester);
      await tapAiButton(tester);
      await settleSellerListings(tester, frames: 20);

      expect(find.text('AI price unavailable'), findsNothing);
      expect(find.text('Review inputs'), findsOneWidget);
      expect(find.text("Please review the animal's weight"), findsOneWidget);
      expect(find.text('Use suggested price'), findsOneWidget);
      expect(suggestionAttempts, 3);
      expect(
        harness.recorded.where(
          (RecordedRequest request) =>
              request.method == 'POST' &&
              request.apiPath == '/seller/listings/7/price-suggestion',
        ),
        hasLength(3),
      );
    },
  );

  testWidgets(
    'a withheld model failure is not presented as an unsupported animal',
    (WidgetTester tester) async {
      await openForm(
        tester,
        handler: (RecordedRequest request) async {
          if (request.method == 'POST' &&
              request.apiPath == '/seller/listings') {
            return sellerListingResponse(
              listing: listingJson(id: 7, status: 'draft'),
              statusCode: 201,
            );
          }
          if (request.method == 'POST' &&
              request.apiPath == '/seller/listings/7/price-suggestion') {
            return aiPriceSuggestionErrorResponse(
              status: 'withheld',
              reasonCodes: <String>['missing_safety_profile'],
            );
          }
          return emptyListHandler(request);
        },
      );

      await fillSuggestionInputs(tester);
      await tapAiButton(tester);
      await settleSellerListings(tester, frames: 20);

      expect(find.text('AI price service unavailable'), findsOneWidget);
      expect(find.text('AI price unavailable'), findsNothing);
      expect(find.text('Unavailable'), findsNothing);
      expect(find.text('Use suggested price'), findsNothing);
    },
  );

  testWidgets('the AI card fits a narrow screen without overflow', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 7, status: 'draft'),
            statusCode: 201,
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion') {
          return aiPriceSuggestionResponse();
        }
        return emptyListHandler(request);
      },
    );

    await fillSuggestionInputs(tester, quantity: '10');
    await tapAiButton(tester);
    await settleSellerListings(tester, frames: 20);

    expect(tester.takeException(), isNull);
    expect(find.text('AI Suggested Price'), findsOneWidget);
    await tester.ensureVisible(find.text('AI Suggested Price'));
    await tester.pumpAndSettle();
    expect(find.text('10 animals × ₱9,798.00'), findsOneWidget);
    expect(
      find.widgetWithText(FilledButton, 'Use suggested price'),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (Widget widget) =>
            widget is Semantics &&
            widget.properties.label ==
                'AI suggested price ₱9,798.00 per animal',
      ),
      findsOneWidget,
    );
  });

  testWidgets('unavailable is displayed and Retry requests again', (
    WidgetTester tester,
  ) async {
    bool firstAttempt = true;
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 7, status: 'draft'),
            statusCode: 201,
          );
        }
        if (request.method == 'PATCH' &&
            request.apiPath == '/seller/listings/7') {
          return sellerListingResponse(
            listing: listingJson(id: 7, status: 'draft'),
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion') {
          if (firstAttempt) {
            firstAttempt = false;
            return aiPriceSuggestionErrorResponse(
              status: 'unavailable',
              reasonCodes: <String>['provider_unavailable'],
              message: 'The price suggestion service is unavailable.',
              statusCode: 503,
            );
          }
          return aiPriceSuggestionResponse();
        }
        return emptyListHandler(request);
      },
    );

    await fillSuggestionInputs(tester);
    await tapAiButton(tester);
    await settleSellerListings(tester, frames: 20);

    expect(find.text('Price suggestion unavailable'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Use suggested price'), findsNothing);

    await tester.ensureVisible(find.text('Retry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await settleSellerListings(tester, frames: 20);

    expect(find.text('AI Suggested Price'), findsOneWidget);
    expect(find.text('₱9,798.00'), findsNWidgets(2));
    expect(find.text('Use suggested price'), findsOneWidget);

    expect(
      harness.recorded.where(
        (RecordedRequest request) =>
            request.method == 'POST' && request.apiPath == '/seller/listings',
      ),
      hasLength(1),
    );
    expect(
      harness.recorded.where(
        (RecordedRequest request) =>
            request.method == 'POST' &&
            request.apiPath == '/seller/listings/7/price-suggestion',
      ),
      hasLength(2),
    );
  });

  testWidgets('an active listing does not offer AI Suggest Price', (
    WidgetTester tester,
  ) async {
    final Listing active = Listing.fromJson(
      listingJson(id: 42, status: 'active'),
    );
    await pumpEditForm(
      tester,
      listing: active,
      handler: (_) async => sellerListingListResponse(),
    );

    await tapContinue(tester);
    expect(aiButton(), findsNothing);
    expect(find.text('AI Suggest Price'), findsNothing);
  });

  testWidgets('an existing draft updates before requesting the suggestion', (
    WidgetTester tester,
  ) async {
    final Listing draft = Listing.fromJson(
      listingJson(id: 42, status: 'draft'),
    );
    final List<RecordedRequest> recorded = await pumpEditForm(
      tester,
      listing: draft,
      handler: (RecordedRequest request) async {
        if (request.method == 'PATCH' &&
            request.apiPath == '/seller/listings/42') {
          return sellerListingResponse(
            listing: listingJson(id: 42, status: 'draft'),
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/42/price-suggestion') {
          return aiPriceSuggestionResponse(
            estimate: aiPriceEstimateJson(listingId: 42),
          );
        }
        return sellerListingListResponse();
      },
    );

    await tapContinue(tester);
    await tapAiButton(tester);
    await settleSellerListings(tester, frames: 20);

    expect(find.text('AI Suggested Price'), findsOneWidget);
    expect(find.text('Use suggested price'), findsOneWidget);

    final int patchIndex = recorded.indexWhere(
      (RecordedRequest request) =>
          request.method == 'PATCH' && request.apiPath == '/seller/listings/42',
    );
    final int suggestionIndex = recorded.indexWhere(
      (RecordedRequest request) =>
          request.method == 'POST' &&
          request.apiPath == '/seller/listings/42/price-suggestion',
    );
    expect(patchIndex, greaterThanOrEqualTo(0));
    expect(suggestionIndex, greaterThan(patchIndex));
    expect(
      recorded.where(
        (RecordedRequest request) =>
            request.method == 'POST' && request.apiPath == '/seller/listings',
      ),
      isEmpty,
    );
  });

  testWidgets('a 422 opens the step that owns the field it names', (
    WidgetTester tester,
  ) async {
    const String serverMessage = 'The asking price must be at least 1 peso.';
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return validationResponse(
            errors: <String, Object>{
              'asking_price': <String>[serverMessage],
            },
          );
        }
        return emptyListHandler(request);
      },
    );

    await selectLivestockType(tester, 'Cattle');
    await tester.enterText(field('Age'), '2');
    await selectAgeUnit(tester, 'Year');
    await tester.enterText(field('Weight'), '500');
    await selectWeightUnit(tester, 'Kilograms');
    await tester.pump();
    await tapContinue(tester);

    await tester.enterText(field('Total Animals in This Listing'), '2');
    await tester.enterText(field('Asking Price (₱) — Per Head'), '42500');
    await selectListingLocation(tester, barangay: 'Banlasan');
    await tester.pump();
    await tapContinue(tester);

    await tapSave(tester);
    await settleSellerListings(tester);

    expect(
      harness.recorded.where((RecordedRequest r) => r.method == 'POST'),
      hasLength(1),
    );
    // The message belongs to a field on Details, so Details is reopened.
    expect(currentStep(tester), 1);
    expect(fieldError(tester, 'Asking Price (₱) — Per Head'), serverMessage);

    // The server's message wins over the local one: clearing the field leaves
    // the server's wording on it, not the client's "Enter the asking price."
    tester
            .widget<TextFormField>(field('Asking Price (₱) — Per Head'))
            .controller!
            .text =
        '';
    await tester.pump();
    expect(fieldError(tester, 'Asking Price (₱) — Per Head'), serverMessage);
    expect(find.text('Enter the asking price.'), findsNothing);
  });

  testWidgets('a 422 opens the earliest step that has a failing field', (
    WidgetTester tester,
  ) async {
    const String typeMessage = 'The type of livestock has already been taken.';
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return validationResponse(
            errors: <String, Object>{
              'livestock_type': <String>[typeMessage],
              'asking_price': <String>['The asking price is invalid.'],
            },
          );
        }
        return emptyListHandler(request);
      },
    );

    await selectLivestockType(tester, 'Cattle');
    await tester.enterText(field('Age'), '2');
    await selectAgeUnit(tester, 'Year');
    await tester.enterText(field('Weight'), '500');
    await selectWeightUnit(tester, 'Kilograms');
    await tester.pump();
    await tapContinue(tester);

    await tester.enterText(field('Total Animals in This Listing'), '2');
    await tester.enterText(field('Asking Price (₱) — Per Head'), '42500');
    await selectListingLocation(tester, barangay: 'Banlasan');
    await tester.pump();
    await tapContinue(tester);
    expect(currentStep(tester), 2);

    await tapSave(tester);
    await settleSellerListings(tester);

    expect(
      harness.recorded.where((RecordedRequest r) => r.method == 'POST'),
      hasLength(1),
    );
    // Information is earlier than Details, so it is the step that opens.
    expect(currentStep(tester), 0);
    expect(fieldError(tester, 'Type of livestock'), typeMessage);
    expect(find.text('Enter the type of livestock.'), findsNothing);
  });

  testWidgets('previews a picked photo through the shared byte preview', (
    WidgetTester tester,
  ) async {
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: emptyListHandler,
    );

    harness.controller.addPickedPhotos(<XFile>[
      XFile.fromData(_pngBytes, path: 'a.png'),
    ]);
    await tester.pump();
    await tester.pump();

    // The tile renders the picked file from its bytes, so the preview works in
    // a web build where `Image.file` cannot.
    expect(find.byType(LocalImagePreview), findsOneWidget);
    final Image image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<MemoryImage>());
  });

  testWidgets('an upload failure keeps the form open on the photo step', (
    WidgetTester tester,
  ) async {
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 42, status: 'draft'),
            statusCode: 201,
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/42/photos') {
          return http.Response('Upload failed', 500);
        }
        return emptyListHandler(request);
      },
    );

    harness.controller.addPickedPhotos(<XFile>[
      XFile.fromData(_pngBytes, path: 'a.png'),
    ]);
    await tester.pump();

    await fillAndReview(tester);
    await tapSave(tester);
    await settleSellerListings(tester);

    // The draft exists, but its photo does not. Closing the form here would
    // claim a success the seller did not get.
    expect(find.byType(SellerListingFormScreen), findsOneWidget);
    expect(currentStep(tester), 0);
    expect(find.text('1 photo failed to upload.'), findsOneWidget);
    expect(harness.controller.photos.single.status, ListingPhotoStatus.failed);
  });

  testWidgets('retrying a failed photo reuses the created draft', (
    WidgetTester tester,
  ) async {
    bool failUpload = true;
    final SellerListingsHarness harness = await openForm(
      tester,
      handler: (RecordedRequest request) async {
        if (request.method == 'POST' && request.apiPath == '/seller/listings') {
          return sellerListingResponse(
            listing: listingJson(id: 42, status: 'draft'),
            statusCode: 201,
          );
        }
        if (request.method == 'PATCH' &&
            request.apiPath == '/seller/listings/42') {
          return sellerListingResponse(
            listing: listingJson(id: 42, status: 'draft'),
          );
        }
        if (request.method == 'POST' &&
            request.apiPath == '/seller/listings/42/photos') {
          if (failUpload) return http.Response('Upload failed', 500);
          return sellerListingResponse(
            listing: listingJson(
              id: 42,
              status: 'draft',
              photos: <Object?>['https://api.test/storage/listings/a.jpg'],
            ),
            statusCode: 201,
          );
        }
        return emptyListHandler(request);
      },
    );

    harness.controller.addPickedPhotos(<XFile>[
      XFile.fromData(_pngBytes, path: 'a.png'),
    ]);
    await tester.pump();

    await fillAndReview(tester);
    await tapSave(tester);
    await settleSellerListings(tester);
    expect(harness.controller.photos.single.status, ListingPhotoStatus.failed);

    failUpload = false;
    await tapFormControl(tester, find.widgetWithText(TextButton, 'Retry'));
    await settleSellerListings(tester);

    expect(
      harness.controller.photos.single.status,
      ListingPhotoStatus.uploaded,
    );

    // Saving again must update the draft the first save created. Creating a
    // second draft would leave the seller with a duplicate listing.
    await tapContinue(tester);
    await tapContinue(tester);
    await tapSave(tester);
    await settleSellerListings(tester);

    final Iterable<RecordedRequest> creates = harness.recorded.where(
      (RecordedRequest r) =>
          r.method == 'POST' && r.apiPath == '/seller/listings',
    );
    expect(creates, hasLength(1));
    expect(
      harness.recorded.where(
        (RecordedRequest r) =>
            r.method == 'PATCH' && r.apiPath == '/seller/listings/42',
      ),
      hasLength(1),
    );
    expect(
      harness.recorded.where(
        (RecordedRequest r) => r.apiPath == '/seller/listings/42/photos',
      ),
      hasLength(2),
    );
    expect(find.byType(SellerListingFormScreen), findsNothing);
  });

  testWidgets('the form lays out on every phone and tablet size', (
    WidgetTester tester,
  ) async {
    await openForm(tester, handler: emptyListHandler);

    await expectLaysOutAcrossViewports(tester);
  });
}
