import 'package:flutter/material.dart';

import '../core/layout/adaptive_layout.dart';
import '../core/theme/app_colors.dart';

/// The signed-in shells' frame: a bottom [NavigationBar] on a phone and a side
/// [NavigationRail] on a wider window (a tablet, a phone in landscape, a wide
/// split-screen pane), switching at [AppBreakpoints.navigationRail].
///
/// Both are built from the same [destinations], [selectedIndex] and
/// [onDestinationSelected], so the tabs, their order, the selected state and
/// any badge in a destination's icon are identical in either layout. The rail
/// reuses each [NavigationDestination]'s icon, selected icon and label.
///
/// The [body] keeps its `State` across a switch (rotation, resizing a
/// split-screen pane): it is the last child of the same `Row` in both layouts,
/// under an unchanged widget type, so the shell's `IndexedStack` and every
/// screen in it — scroll positions, loaded pages, typed searches — survive.
class AdaptiveNavigationScaffold extends StatelessWidget {
  const AdaptiveNavigationScaffold({
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
    required this.body,
    super.key,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<NavigationDestination> destinations;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final bool useRail =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.navigationRail;

    return Scaffold(
      body: Row(
        children: <Widget>[
          if (useRail) ...<Widget>[
            _Rail(
              selectedIndex: selectedIndex,
              onDestinationSelected: onDestinationSelected,
              destinations: destinations,
            ),
            // A hairline separates the rail from the content, as the bottom
            // bar's top border does.
            const VerticalDivider(
              width: 1,
              thickness: 1,
              color: AppColors.border,
            ),
          ],
          Expanded(
            // The rail already clears a landscape notch on its side, so the
            // screens beside it must not pad for it again. Read from the
            // body's own context: the Scaffold has already taken the keyboard
            // and the bottom bar's inset out of it, and the tab screens must
            // not account for either a second time.
            child: Builder(
              builder: (BuildContext bodyContext) => MediaQuery.removePadding(
                context: bodyContext,
                removeLeft: useRail,
                child: body,
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: useRail
          ? null
          // A hairline separates the bar from the content, as on the app bar.
          : DecoratedBox(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: NavigationBar(
                selectedIndex: selectedIndex,
                onDestinationSelected: onDestinationSelected,
                destinations: destinations,
              ),
            ),
    );
  }
}

/// The rail, scrollable so all five destinations stay reachable on a short
/// landscape phone, and inset from the status bar and a landscape notch.
class _Rail extends StatelessWidget {
  const _Rail({
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<NavigationDestination> destinations;

  /// Room for a label under its icon: the rail stays at its standard 80dp.
  static const double _labelWidth = 72;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.surface,
      child: SafeArea(
        right: false,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: IntrinsicHeight(
                  child: NavigationRail(
                    selectedIndex: selectedIndex,
                    onDestinationSelected: onDestinationSelected,
                    groupAlignment: -1,
                    destinations: <NavigationRailDestination>[
                      for (final NavigationDestination destination
                          in destinations)
                        NavigationRailDestination(
                          icon: destination.icon,
                          selectedIcon: destination.selectedIcon,
                          // A fixed slot keeps the rail its standard width
                          // whatever the font or text size: the longest
                          // label shrinks to fit rather than widening the
                          // rail and narrowing every screen beside it.
                          label: SizedBox(
                            width: _labelWidth,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(destination.label),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
