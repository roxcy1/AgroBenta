import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Window-width breakpoints, after the Material 3 window size classes.
///
/// Layouts branch on the width they are actually given (a `LayoutBuilder`'s
/// constraints, or the window width for app-level chrome), never on the device
/// type. An iPad in Split View is a compact window; a large phone in landscape
/// is a medium one. Treating them by width is what makes both look right.
abstract final class AppBreakpoints {
  /// Below this, a compact window: every phone in portrait, and a tablet in a
  /// narrow split-screen pane. The phone layouts are designed for this range.
  static const double medium = 600;

  /// From this up, an expanded window: tablets in landscape.
  static const double expanded = 840;

  /// From this width the signed-in shells swap the bottom navigation bar for a
  /// side `NavigationRail`.
  static const double navigationRail = medium;
}

/// Maximum widths for a screen's content column.
///
/// A phone is narrower than all of them, so they only take effect on a tablet,
/// in landscape or in a wide split-screen pane, where they stop text lines,
/// fields and cards stretching edge to edge.
abstract final class ContentWidth {
  /// Short single-purpose forms: sign in, register, password screens.
  static const double form = 460;

  /// The default column: home, detail screens and most forms.
  static const double reading = 560;

  /// Lists and long documents, where a row needs room for a leading image,
  /// text and a trailing value side by side.
  static const double list = 720;

  /// The tablet canvas for overview screens (home, dashboard, card lists):
  /// wide enough to arrange sections in two columns and cards in rows,
  /// instead of one phone-width column in the middle of the screen. Each
  /// column inside it stays near [reading] width, so text lines do not grow.
  static const double wide = 1040;
}

/// [first] and [second] side by side when each can be at least
/// [minPaneWidth] wide, otherwise stacked, [first] on top.
///
/// Every phone, an iPad mini in portrait and a narrow split-screen pane get
/// the stacked layout, exactly as before (give [stackedGap] the spacing the
/// screen used); a full-size iPad or Android tablet, beside the rail, in
/// portrait or landscape, gets two readable columns instead of one long one.
class AdaptivePair extends StatelessWidget {
  const AdaptivePair({
    required this.first,
    required this.second,
    this.minPaneWidth = 320,
    this.gap = 24,
    this.stackedGap = 20,
    super.key,
  });

  final Widget first;
  final Widget second;
  final double minPaneWidth;
  final double gap;
  final double stackedGap;

  /// Whether [width] fits two panes side by side.
  static bool fits(
    double width, {
    double minPaneWidth = 320,
    double gap = 24,
  }) => width >= minPaneWidth * 2 + gap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (fits(constraints.maxWidth, minPaneWidth: minPaneWidth, gap: gap)) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(child: first),
              SizedBox(width: gap),
              Expanded(child: second),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            first,
            SizedBox(height: stackedGap),
            second,
          ],
        );
      },
    );
  }
}

/// How many columns of tiles at least [minTileWidth] wide fit in [width],
/// with [spacing] between them, clamped to [minColumns]..[maxColumns].
int adaptiveColumnCount(
  double width, {
  required double minTileWidth,
  double spacing = 0,
  int minColumns = 1,
  int maxColumns = 6,
}) {
  final int fit = ((width + spacing) / (minTileWidth + spacing)).floor();
  return fit.clamp(minColumns, maxColumns);
}

/// The extra horizontal inset on each side that centres a column of
/// [maxWidth] inside [width]; zero when the column already fills it.
///
/// For a `ListView`/`CustomScrollView` that must stay full width (so the whole
/// screen scrolls and the scrollbar sits at the edge) but whose rows should
/// not: add this to the list's existing horizontal padding.
double centeredInset(double width, double maxWidth) =>
    math.max(0, (width - maxWidth) / 2);

/// Height of a full-width photo gallery heading a screen, laid out in
/// [constraints] (the screen body's).
///
/// Below [AppBreakpoints.medium] it is [base], the phone design, unchanged. On
/// a wider column the photo keeps a 16:9 band (up to [maxHeight]) instead of
/// becoming a thin strip, and on any screen it takes at most half the
/// available height, so landscape still shows the details below it.
double adaptiveGalleryHeight(
  BoxConstraints constraints, {
  required double base,
  double maxHeight = 480,
}) {
  double height = base;
  if (constraints.maxWidth >= AppBreakpoints.medium) {
    height = math.min(math.max(base, constraints.maxWidth * 9 / 16), maxHeight);
  }
  if (constraints.hasBoundedHeight) {
    height = math.min(height, constraints.maxHeight / 2);
  }
  return height;
}

/// Centres [child] in a column at most [maxWidth] wide.
///
/// It pads rather than aligns, so the child keeps the exact constraints it had
/// (tight stays tight, in both axes): a screen body, a `Column` in an
/// `Expanded`, or a list keep their size and position, only narrower. On a
/// phone the cap never binds, the padding is zero and the layout is unchanged.
class AdaptiveContent extends StatelessWidget {
  const AdaptiveContent({
    required this.child,
    this.maxWidth = ContentWidth.reading,
    super.key,
  });

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (!constraints.hasBoundedWidth) {
          return child;
        }
        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: centeredInset(constraints.maxWidth, maxWidth),
          ),
          child: child,
        );
      },
    );
  }
}

/// One row of a card list laid out [columns] to a row: equal-width cells, top
/// aligned, and a short last row keeps the same cell width rather than
/// stretching its cards. With one column it is the card itself, so a phone
/// list is built exactly as before.
class AdaptiveCardRow extends StatelessWidget {
  const AdaptiveCardRow({
    required this.children,
    required this.columns,
    this.spacing = 12,
    super.key,
  });

  final List<Widget> children;
  final int columns;
  final double spacing;

  /// How many rows [count] items make, [columns] to a row.
  static int rowCount(int count, int columns) =>
      (count + columns - 1) ~/ columns;

  @override
  Widget build(BuildContext context) {
    if (columns == 1 && children.length == 1) {
      return children.single;
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (int i = 0; i < columns; i++) ...<Widget>[
          if (i > 0) SizedBox(width: spacing),
          Expanded(
            child: i < children.length ? children[i] : const SizedBox.shrink(),
          ),
        ],
      ],
    );
  }
}
