import 'package:agrobenta_mobile/core/layout/adaptive_layout.dart';
import 'package:agrobenta_mobile/features/marketplace/widgets/listing_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('adaptiveColumnCount', () {
    test('fits as many minimum-width tiles as the width allows', () {
      expect(adaptiveColumnCount(400, minTileWidth: 180), 2);
      expect(adaptiveColumnCount(560, minTileWidth: 180, spacing: 12), 2);
      expect(adaptiveColumnCount(600, minTileWidth: 180, spacing: 12), 3);
    });

    test('clamps to the minimum and maximum column counts', () {
      expect(adaptiveColumnCount(100, minTileWidth: 180, minColumns: 2), 2);
      expect(adaptiveColumnCount(5000, minTileWidth: 180, maxColumns: 6), 6);
    });
  });

  test('centeredInset is zero until the width exceeds the column', () {
    expect(centeredInset(390, ContentWidth.reading), 0);
    expect(centeredInset(560, ContentWidth.reading), 0);
    expect(centeredInset(1000, ContentWidth.reading), 220);
  });

  group('adaptiveGalleryHeight', () {
    test('keeps the phone height below the medium breakpoint', () {
      expect(
        adaptiveGalleryHeight(
          const BoxConstraints(maxWidth: 430, maxHeight: 932),
          base: 260,
        ),
        260,
      );
    });

    test('keeps a 16:9 band on a tablet, up to the maximum', () {
      expect(
        adaptiveGalleryHeight(
          const BoxConstraints(maxWidth: 720, maxHeight: 1180),
          base: 260,
        ),
        405,
      );
      expect(
        adaptiveGalleryHeight(
          const BoxConstraints(maxWidth: 1200, maxHeight: 1366),
          base: 260,
        ),
        480,
      );
    });

    test('never takes more than half the height in landscape', () {
      expect(
        adaptiveGalleryHeight(
          const BoxConstraints(maxWidth: 720, maxHeight: 390),
          base: 260,
        ),
        195,
      );
    });
  });

  group('listingCardGridDelegate', () {
    SliverGridDelegateWithFixedCrossAxisCount delegate(
      double width, {
      double textScale = 1,
    }) {
      return listingCardGridDelegate(
        width: width,
        spacing: 12,
        textHeight: 120,
        textScaler: TextScaler.linear(textScale),
      );
    }

    test('keeps two columns on every phone width', () {
      // 320, 390 and 430 wide phones, less the 16dp gutters.
      for (final double width in <double>[288, 358, 398]) {
        expect(delegate(width).crossAxisCount, 2, reason: 'width $width');
      }
    });

    test('adds columns on tablets instead of stretching cards', () {
      // iPad portrait and landscape content widths beside the rail.
      expect(delegate(655).crossAxisCount, 3);
      expect(delegate(911).crossAxisCount, 4);
      expect(delegate(1253).crossAxisCount, 6);
    });

    test('grows the text band with the text size', () {
      final double base = delegate(358).mainAxisExtent!;
      final double large = delegate(358, textScale: 2).mainAxisExtent!;
      expect(large - base, 120);
    });
  });

  group('AdaptiveContent', () {
    Future<Size> layOut(WidgetTester tester, double screenWidth) async {
      tester.view.physicalSize = Size(screenWidth, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const Key key = Key('content');
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AdaptiveContent(child: SizedBox.expand(key: key)),
          ),
        ),
      );
      return tester.getSize(find.byKey(key));
    }

    testWidgets('fills a phone screen exactly as before', (
      WidgetTester tester,
    ) async {
      expect(await layOut(tester, 390), const Size(390, 800));
    });

    testWidgets('centres a capped column on a tablet, full height', (
      WidgetTester tester,
    ) async {
      expect(await layOut(tester, 1024), const Size(560, 800));
      expect(
        tester.getTopLeft(find.byKey(const Key('content'))).dx,
        (1024 - 560) / 2,
      );
    });
  });
}
