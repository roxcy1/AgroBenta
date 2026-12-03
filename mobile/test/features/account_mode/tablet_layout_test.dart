import 'dart:math' as math;

import 'package:agrobenta_mobile/core/layout/adaptive_layout.dart';
import 'package:agrobenta_mobile/features/account_mode/state/account_mode.dart';
import 'package:agrobenta_mobile/features/home/widgets/home_hero_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/account_mode_shell_harness.dart';
import '../../support/responsive_viewports.dart';

/// Tablet layouts use the space beside the rail and arrange their sections in
/// columns; phones keep the stacked phone layout. Overflow checks alone cannot
/// show a screen that is merely a phone column in the middle of an iPad.
void main() {
  Finder tab(String label) => find.descendant(
    of: find.byWidgetPredicate(
      (Widget w) => w is NavigationBar || w is NavigationRail,
    ),
    matching: find.text(label),
  );

  Future<AccountModeShellHarness> pumpShell(
    WidgetTester tester,
    Size size,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final AccountModeShellHarness harness = await AccountModeShellHarness.pump(
      tester,
    );
    await useAppFont(tester);
    await settleAccountModeShell(tester);
    return harness;
  }

  /// The width beside the rail (all of it on a phone).
  double available(WidgetTester tester, Size size) {
    final Finder rail = find.byType(NavigationRail);
    return size.width -
        (rail.evaluate().isEmpty ? 0 : tester.getSize(rail).width + 1);
  }

  bool sideBySide(WidgetTester tester, Finder a, Finder b) =>
      (tester.getTopLeft(a).dy - tester.getTopLeft(b).dy).abs() < 1 &&
      tester.getTopLeft(b).dx > tester.getTopRight(a).dx;

  // Representative tablet widths: iPad mini, iPad, Android tablet and iPad
  // landscape, iPad Pro landscape.
  for (final Size size in const <Size>[
    Size(744, 1133),
    Size(820, 1180),
    Size(1024, 768),
    Size(1180, 820),
    Size(1366, 1024),
  ]) {
    testWidgets(
      'Seller Home fills the tablet canvas at ${size.width.toInt()}',
      (WidgetTester tester) async {
        final AccountModeShellHarness harness = await pumpShell(tester, size);
        harness.select(AccountMode.seller);
        await settleAccountModeShell(tester);

        // The action card spans the content column, inside the 16dp gutters.
        final double card = tester
            .getSize(
              find
                  .ancestor(
                    of: find.text('Add listing'),
                    matching: find.byType(InkWell),
                  )
                  .first,
            )
            .width;
        final double canvas = math.min(
          available(tester, size),
          ContentWidth.wide,
        );
        expect(card, greaterThanOrEqualTo(canvas - 32 - 1));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('the seller dashboard pairs its sections on an iPad', (
    WidgetTester tester,
  ) async {
    final AccountModeShellHarness harness = await pumpShell(
      tester,
      const Size(820, 1180),
    );
    harness.select(AccountMode.seller);
    await settleAccountModeShell(tester);

    expect(
      sideBySide(
        tester,
        find.text('Needs Your Attention'),
        find.text('Recent Activity'),
      ),
      isTrue,
    );
  });

  testWidgets('the seller dashboard keeps its phone stack', (
    WidgetTester tester,
  ) async {
    final AccountModeShellHarness harness = await pumpShell(
      tester,
      const Size(390, 844),
    );
    harness.select(AccountMode.seller);
    await settleAccountModeShell(tester);

    expect(
      tester.getTopLeft(find.text('Recent Activity')).dy,
      greaterThan(tester.getTopLeft(find.text('Needs Your Attention')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Recent Activity')).dx,
      tester.getTopLeft(find.text('Needs Your Attention')).dx,
    );
  });

  testWidgets('Buyer Home sets the banner beside the categories on a tablet', (
    WidgetTester tester,
  ) async {
    await pumpShell(tester, const Size(1180, 820));
    final Finder banner = find.byType(HomeHeroBanner);
    final Finder categories = find.text('Browse by Category');

    expect(
      tester.getTopLeft(categories).dx,
      greaterThan(tester.getTopRight(banner).dx - 1),
    );
    expect(
      tester.getTopLeft(categories).dy,
      lessThan(tester.getBottomLeft(banner).dy),
    );
  });

  testWidgets('Buyer Home keeps the banner above the categories on a phone', (
    WidgetTester tester,
  ) async {
    await pumpShell(tester, const Size(390, 844));

    expect(
      tester.getTopLeft(find.text('Browse by Category')).dy,
      greaterThan(tester.getBottomLeft(find.byType(HomeHeroBanner)).dy),
    );
  });

  testWidgets('Profile sets its settings beside the account on a tablet', (
    WidgetTester tester,
  ) async {
    await pumpShell(tester, const Size(1180, 820));
    await tester.tap(tab('Profile'));
    await settleAccountModeShell(tester);

    expect(
      tester.getTopLeft(find.text('Account Settings')).dx,
      greaterThan(tester.getTopRight(find.text('Account Mode')).dx),
    );
  });

  testWidgets('Profile keeps one column on a phone', (
    WidgetTester tester,
  ) async {
    await pumpShell(tester, const Size(390, 844));
    await tester.tap(tab('Profile'));
    await settleAccountModeShell(tester);

    expect(
      tester.getTopLeft(find.text('Account Settings')).dx,
      tester.getTopLeft(find.text('Account Mode')).dx,
    );
  });
}
