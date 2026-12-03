import 'package:agrobenta_mobile/core/theme/app_theme.dart';
import 'package:agrobenta_mobile/widgets/adaptive_navigation_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A body that counts its own taps, so a test can tell whether the body's
/// `State` survived a layout switch or was rebuilt from scratch.
class _Counter extends StatefulWidget {
  const _Counter();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int taps = 0;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: TextButton(
        onPressed: () => setState(() => taps++),
        child: Text('taps $taps'),
      ),
    );
  }
}

class _Shell extends StatefulWidget {
  const _Shell();

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  int index = 0;

  @override
  Widget build(BuildContext context) {
    return AdaptiveNavigationScaffold(
      selectedIndex: index,
      onDestinationSelected: (int value) => setState(() => index = value),
      destinations: const <NavigationDestination>[
        NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
        NavigationDestination(icon: Icon(Icons.search), label: 'Browse'),
        NavigationDestination(
          icon: Badge(label: Text('3'), child: Icon(Icons.chat_outlined)),
          label: 'Messages',
        ),
        NavigationDestination(icon: Icon(Icons.receipt_long), label: 'Deals'),
        NavigationDestination(icon: Icon(Icons.person), label: 'Profile'),
      ],
      body: const _Counter(),
    );
  }
}

Future<void> _pump(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(theme: AppTheme.light(), home: const _Shell()),
  );
  await tester.pumpAndSettle();
}

/// A rail destination's label text: the rail sets each label in a fixed
/// slot, scaled to fit.
String? railLabel(NavigationRailDestination destination) =>
    (((destination.label as SizedBox).child! as FittedBox).child! as Text).data;

void main() {
  testWidgets('a phone keeps the bottom navigation bar', (
    WidgetTester tester,
  ) async {
    await _pump(tester, const Size(390, 844));

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
  });

  testWidgets('a tablet gets a side rail with the same tabs and badge', (
    WidgetTester tester,
  ) async {
    await _pump(tester, const Size(1024, 768));

    expect(find.byType(NavigationBar), findsNothing);
    final NavigationRail rail = tester.widget<NavigationRail>(
      find.byType(NavigationRail),
    );
    expect(
      rail.destinations.map((NavigationRailDestination d) => railLabel(d)),
      <String>['Home', 'Browse', 'Messages', 'Deals', 'Profile'],
    );
    expect(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.byType(Badge),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Browse'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex,
      1,
    );
  });

  testWidgets('the selected tab and the body state survive a resize', (
    WidgetTester tester,
  ) async {
    await _pump(tester, const Size(390, 844));
    await tester.tap(find.text('Messages'));
    await tester.tap(find.text('taps 0'));
    await tester.pumpAndSettle();

    // Rotate to a landscape tablet, then back to the phone.
    tester.view.physicalSize = const Size(1180, 820);
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex,
      2,
    );
    expect(find.text('taps 1'), findsOneWidget, reason: 'state kept');

    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      2,
    );
    expect(find.text('taps 1'), findsOneWidget, reason: 'state kept');
  });

  testWidgets('the rail scrolls on a short landscape phone', (
    WidgetTester tester,
  ) async {
    await _pump(tester, const Size(667, 300));

    expect(tester.takeException(), isNull);
    final Finder last = find.text('Profile');
    await tester.ensureVisible(last);
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex,
      4,
    );
  });

  testWidgets('the body does not pad again for a notch the rail clears', (
    WidgetTester tester,
  ) async {
    tester.view.padding = const FakeViewPadding(left: 44);
    addTearDown(tester.view.resetPadding);
    await _pump(tester, const Size(932, 430));

    final BuildContext body = tester.element(find.byType(_Counter));
    expect(MediaQuery.paddingOf(body).left, 0);
    expect(tester.getTopLeft(find.byType(NavigationRail)).dx, 44);
  });

  testWidgets('the body never accounts for the keyboard a second time', (
    WidgetTester tester,
  ) async {
    // The Scaffold already lifts the body above the keyboard and the bottom
    // bar; a tab screen's own Scaffold must not do it again.
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.view.resetPadding);

    for (final Size size in const <Size>[Size(390, 844), Size(1180, 820)]) {
      await _pump(tester, size);
      final BuildContext body = tester.element(find.byType(_Counter));
      expect(MediaQuery.viewInsetsOf(body).bottom, 0, reason: '$size');
      if (size.width < 600) {
        expect(MediaQuery.paddingOf(body).bottom, 0, reason: 'under the bar');
      }
    }
  });

  testWidgets('the rail keeps its width whatever the text size', (
    WidgetTester tester,
  ) async {
    // A rail as wide as its longest label would take the content's width
    // with a large font; the labels shrink into a fixed slot instead.
    await _pump(tester, const Size(1180, 820));
    final double width = tester.getSize(find.byType(NavigationRail)).width;
    expect(width, lessThanOrEqualTo(88));

    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(NavigationRail)).width, width);
    expect(tester.takeException(), isNull);
  });
}
