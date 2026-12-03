import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A window the app must lay out without overflow or clipped text, at a text
/// size a user might have set, optionally with the on-screen keyboard open.
class ResponsiveViewport {
  const ResponsiveViewport(
    this.name,
    this.size, {
    this.textScale = 1,
    this.keyboardHeight = 0,
  });

  final String name;
  final Size size;
  final double textScale;

  /// The keyboard's height, applied as the window's bottom view inset.
  final double keyboardHeight;

  @override
  String toString() =>
      '$name ${size.width.toInt()}x${size.height.toInt()}'
      '${textScale == 1 ? '' : ' @${textScale}x text'}'
      '${keyboardHeight == 0 ? '' : ' with keyboard'}';
}

/// The device matrix for pushed screens: the narrowest and a standard phone,
/// both landscape phones, a narrow split-screen pane, tablets in both
/// orientations, the keyboard open in portrait and landscape, and 1.3× and 2×
/// accessibility text.
const List<ResponsiveViewport> responsiveViewports = <ResponsiveViewport>[
  ResponsiveViewport('small phone', Size(320, 568)),
  ResponsiveViewport('standard phone', Size(390, 844)),
  ResponsiveViewport('phone landscape', Size(844, 390)),
  ResponsiveViewport('small phone landscape', Size(667, 375)),
  ResponsiveViewport('iPad split view', Size(320, 1024)),
  ResponsiveViewport('iPad portrait', Size(820, 1180)),
  ResponsiveViewport('iPad landscape', Size(1180, 820)),
  ResponsiveViewport('iPad Pro landscape', Size(1366, 1024)),
  ResponsiveViewport('Android tablet', Size(800, 1280)),
  ResponsiveViewport('small phone', Size(320, 568), keyboardHeight: 260),
  ResponsiveViewport('standard phone', Size(390, 844), keyboardHeight: 336),
  ResponsiveViewport('phone landscape', Size(844, 390), keyboardHeight: 200),
  ResponsiveViewport('iPad portrait', Size(820, 1180), keyboardHeight: 400),
  ResponsiveViewport('standard phone', Size(390, 844), textScale: 1.3),
  ResponsiveViewport('standard phone', Size(390, 844), textScale: 2),
  ResponsiveViewport('iPad landscape', Size(1180, 820), textScale: 2),
];

/// Loads the app's real typeface into the test engine and re-measures any text
/// already on screen, so widths are what a phone shows. Idempotent.
Future<void> useAppFont(WidgetTester tester) async {
  await tester.runAsync(_loadAppFont);
  // Text laid out before the font arrived keeps the old metrics until told
  // the fonts changed; the engine's own notice does not reach a widget test.
  // ignore: invalid_use_of_protected_member
  await tester.binding.handleSystemMessage(<String, Object?>{
    'type': 'fontsChange',
  });
}

/// Resizes the already-pumped screen through every [responsiveViewports]
/// entry — as a rotation, a split-screen resize, the keyboard opening or a
/// text-size change would — and fails on the first layout exception (overflow,
/// unbounded constraints) or clipped text, naming the viewport and the widget.
///
/// [settle] advances frames after each change; it defaults to ten 50ms frames.
/// Pass the screen test's own settle when it needs more.
Future<void> expectLaysOutAcrossViewports(
  WidgetTester tester, {
  Future<void> Function()? settle,
}) async {
  await useAppFont(tester);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.view.devicePixelRatio = 1;

  final List<String> errors = <String>[];
  final FlutterExceptionHandler? previous = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) =>
      errors.add(describeLayoutError(details));
  Future<void> advance() async {
    if (settle != null) {
      await settle();
    } else {
      // Fixed frames, not pumpAndSettle: a loading spinner never settles.
      for (int frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }
  }

  try {
    for (final ResponsiveViewport viewport in responsiveViewports) {
      // Moved the way a device moves: the keyboard closes, the window takes
      // its new size and text scale, then the keyboard opens. Switching both
      // at once would show, for the length of an inset animation, a portrait
      // keyboard over a landscape window, taller than the screen itself.
      if (tester.view.viewInsets.bottom != 0) {
        tester.view.viewInsets = FakeViewPadding.zero;
        await advance();
      }
      tester.view.physicalSize = viewport.size;
      tester.platformDispatcher.textScaleFactorTestValue = viewport.textScale;
      await advance();
      if (viewport.keyboardHeight != 0) {
        tester.view.viewInsets = FakeViewPadding(
          bottom: viewport.keyboardHeight,
        );
        await advance();
      }
      expect(errors, isEmpty, reason: '$viewport');
      expect(clippedText(tester), isEmpty, reason: 'clipped text on $viewport');
    }
  } finally {
    FlutterError.onError = previous;
  }
}

/// Every text on screen that its box cuts off without saying so: taller (or,
/// for unwrapped text, wider) than the space it was given, with no `maxLines`
/// or ellipsis to mark the truncation as intended. Flutter reports no error
/// for this; the words are simply not visible.
List<String> clippedText(WidgetTester tester) {
  final List<String> clipped = <String>[];
  for (final RenderParagraph paragraph
      in tester.allRenderObjects.whereType<RenderParagraph>()) {
    if (!paragraph.attached ||
        !paragraph.hasSize ||
        paragraph.maxLines != null ||
        paragraph.overflow != TextOverflow.clip) {
      continue;
    }
    final Size size = paragraph.size;
    // A fresh painter, not the paragraph's intrinsics: those are cached and
    // can still hold the metrics of the font in use before useAppFont. It is
    // measured at the width the text was offered, not its own size: a text
    // shrinks to its content, and re-measuring at that rounded width can wrap.
    final TextPainter needed =
        TextPainter(
          text: paragraph.text,
          textAlign: paragraph.textAlign,
          textDirection: paragraph.textDirection,
          textScaler: paragraph.textScaler,
          locale: paragraph.locale,
          strutStyle: paragraph.strutStyle,
          textWidthBasis: paragraph.textWidthBasis,
        )..layout(
          maxWidth: paragraph.softWrap
              ? paragraph.constraints.maxWidth
              : double.infinity,
        );
    final bool cutVertically = needed.height > size.height + 0.5;
    final bool cutHorizontally =
        !paragraph.softWrap && needed.width > size.width + 0.5;
    needed.dispose();
    if (cutVertically || cutHorizontally) {
      final String text = paragraph.text.toPlainText();
      clipped.add(
        '"${text.length > 40 ? '${text.substring(0, 40)}…' : text}" '
        'in ${size.width.toStringAsFixed(0)}x'
        '${size.height.toStringAsFixed(0)}',
      );
    }
  }
  return clipped;
}

/// One line per layout error: the message, the widget that caused it and its
/// constraints, so a failure says what to fix rather than only a pixel count.
String describeLayoutError(FlutterErrorDetails details) {
  final List<String> lines = details.toString().split('\n');
  final int marker = lines.indexWhere(
    (String line) => line.contains('error-causing widget'),
  );
  final int at = marker < 0
      ? -1
      : lines.indexWhere((String line) => line.contains('file:'), marker);
  final int constraints = lines.indexWhere(
    (String line) => line.trim().startsWith('constraints:'),
  );
  return '${details.exceptionAsString().split('\n').first}'
      '${at >= 0 ? ' at ${lines[at].trim()}' : ''}'
      '${constraints >= 0 ? ' with ${lines[constraints].trim()}' : ''}';
}

bool _appFontLoaded = false;

/// Loads Public Sans, the app's typeface.
///
/// The test default font draws every glyph a full em wide, roughly twice the
/// width of real text, so a width check without the real font reports
/// overflows a phone never shows and can hide the ones it does.
Future<void> _loadAppFont() async {
  if (_appFontLoaded) {
    return;
  }
  final FontLoader loader = FontLoader('PublicSans');
  for (final String weight in <String>[
    'Regular',
    'Medium',
    'SemiBold',
    'Bold',
  ]) {
    loader.addFont(rootBundle.load('assets/fonts/PublicSans-$weight.ttf'));
  }
  await loader.load();
  _appFontLoaded = true;
}
