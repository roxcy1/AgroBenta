import 'package:agrobenta_mobile/features/account_mode/state/account_mode.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/account_mode_shell_harness.dart';
import '../../support/responsive_viewports.dart';

/// Small, standard and large phones, both orientations, split-screen panes,
/// iPads and an Android tablet, the keyboard open over the tabs that search,
/// and large accessibility text.
const List<ResponsiveViewport> _viewports = <ResponsiveViewport>[
  ResponsiveViewport('small phone', Size(320, 568)),
  ResponsiveViewport('standard phone', Size(390, 844)),
  ResponsiveViewport('large phone', Size(430, 932)),
  ResponsiveViewport('phone landscape', Size(844, 390)),
  ResponsiveViewport('small phone landscape', Size(667, 375)),
  ResponsiveViewport('iPad split view', Size(320, 1024)),
  ResponsiveViewport('iPad half split', Size(507, 1024)),
  ResponsiveViewport('iPad mini portrait', Size(744, 1133)),
  ResponsiveViewport('iPad portrait', Size(820, 1180)),
  ResponsiveViewport('iPad landscape', Size(1180, 820)),
  ResponsiveViewport('iPad Pro landscape', Size(1366, 1024)),
  ResponsiveViewport('Android tablet portrait', Size(800, 1280)),
  ResponsiveViewport('Android tablet landscape', Size(1280, 800)),
  ResponsiveViewport('small phone', Size(320, 568), keyboardHeight: 260),
  ResponsiveViewport('standard phone', Size(390, 844), keyboardHeight: 336),
  ResponsiveViewport('phone landscape', Size(844, 390), keyboardHeight: 200),
  ResponsiveViewport('standard phone', Size(390, 844), textScale: 1.3),
  ResponsiveViewport('standard phone', Size(390, 844), textScale: 2),
  ResponsiveViewport('iPad landscape', Size(1180, 820), textScale: 2),
];

const Map<AccountMode, List<String>> _tabs = <AccountMode, List<String>>{
  AccountMode.buyer: <String>[
    'Home',
    'Browse',
    'Messages',
    'Transactions',
    'Profile',
  ],
  AccountMode.seller: <String>[
    'Home',
    'My Listings',
    'Messages',
    'Transactions',
    'Profile',
  ],
};

/// The tab in whichever navigation the window shows: the bottom bar on a phone,
/// the side rail on a wider screen.
Finder _tab(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (Widget widget) => widget is NavigationBar || widget is NavigationRail,
  ),
  matching: find.text(label),
);

void main() {
  for (final ResponsiveViewport viewport in _viewports) {
    testWidgets('every tab in both modes lays out on $viewport', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = viewport.size;
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = FakeViewPadding(bottom: viewport.keyboardHeight);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = viewport.textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final AccountModeShellHarness harness =
          await AccountModeShellHarness.pump(tester);
      await useAppFont(tester);

      // Collected rather than thrown, so a failure names the widget.
      final List<String> errors = <String>[];
      final FlutterExceptionHandler? previous = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) =>
          errors.add(describeLayoutError(details));

      try {
        for (final MapEntry<AccountMode, List<String>> mode in _tabs.entries) {
          harness.select(mode.key);
          await settleAccountModeShell(tester);
          expect(errors, isEmpty, reason: '${mode.key} on $viewport');

          for (final String label in mode.value) {
            await tester.ensureVisible(_tab(label));
            await tester.tap(_tab(label));
            await settleAccountModeShell(tester);
            expect(
              errors,
              isEmpty,
              reason: '${mode.key} › $label on $viewport',
            );
            expect(
              clippedText(tester),
              isEmpty,
              reason: 'clipped text: ${mode.key} › $label on $viewport',
            );
          }
        }

        final bool rail = viewport.size.width >= 600;
        expect(
          find.byType(NavigationRail),
          rail ? findsOneWidget : findsNothing,
        );
        expect(
          find.byType(NavigationBar),
          rail ? findsNothing : findsOneWidget,
        );
      } finally {
        FlutterError.onError = previous;
      }
    });
  }
}
