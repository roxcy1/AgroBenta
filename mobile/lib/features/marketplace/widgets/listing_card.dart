import 'package:flutter/material.dart';

import '../../../core/layout/adaptive_layout.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/app_formatters.dart';
import '../../../models/listing.dart';
import '../../../widgets/verified_seller_badge.dart';
import 'listing_photo.dart';

/// Narrowest a [ListingCard] gets before the grid drops a column. Two columns
/// always fit on a phone; a tablet gets as many as fit at this width.
const double _minCardWidth = 180;

/// The grid geometry shared by every grid of [ListingCard]s.
///
/// [width] is the width the tiles may use (inside the grid's padding). The
/// column count follows the width — two on a phone, more on a tablet or in
/// landscape — so cards keep a phone-like size instead of growing with the
/// screen. Each tile is the 4:3 photo plus [textHeight] for the text block,
/// grown with the user's text size so large accessibility fonts do not clip.
/// One extent per row keeps the columns pixel-aligned whatever the seller
/// wrote.
SliverGridDelegateWithFixedCrossAxisCount listingCardGridDelegate({
  required double width,
  required double spacing,
  required double textHeight,
  required TextScaler textScaler,
}) {
  final int columns = adaptiveColumnCount(
    width,
    minTileWidth: _minCardWidth,
    spacing: spacing,
    minColumns: 2,
  );
  final double itemWidth = (width - (columns - 1) * spacing) / columns;
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    mainAxisSpacing: spacing,
    crossAxisSpacing: spacing,
    mainAxisExtent: (itemWidth * 3 / 4) + textScaler.scale(textHeight),
  );
}

/// One listing in the marketplace list.
///
/// A card a buyer can judge from a thumbnail: what it is, what it costs, where
/// it is, and how much of it there is. Deliberately **not** every column —
/// `health_status`, `vaccination`, `additional_notes` and the seller's name
/// belong on the detail screen, and a card that lists everything is a card
/// nobody can scan.
///
/// Layout is the photo on top and the facts below, per `mobile/DESIGN.md` §14:
/// the image is the first thing a buyer scanning livestock wants to see, so it
/// leads the card at a fixed aspect ratio instead of squeezing beside the text
/// as a small square.
///
/// Tappable as a whole. The [onTap] target is the full card, comfortably past
/// the 48dp minimum, and the card is the only interactive element inside it —
/// nested tap targets inside a tappable row are a mis-tap problem, not a
/// feature.
class ListingCard extends StatelessWidget {
  const ListingCard({required this.listing, required this.onTap, super.key});

  final Listing listing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // The photo takes the whole card width at a fixed aspect ratio, so
            // every card has the same-shaped image band and the list stays
            // scannable when sellers write very different amounts of text.
            AspectRatio(
              aspectRatio: 4 / 3,
              child: ListingPhoto(listing: listing),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.sm,
                AppSpacing.xxxs,
                AppSpacing.sm,
                AppSpacing.xs,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    listing.title,
                    style: theme.textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  LayoutBuilder(
                    builder:
                        (BuildContext context, BoxConstraints constraints) {
                          return Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  listing.seller.name,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: AppColors.textSecondary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (listing.seller.isVerified) ...<Widget>[
                                const SizedBox(width: AppSpacing.xxs),
                                // At most half the row: with a large
                                // accessibility font the badge shrinks to fit
                                // a narrow card instead of overflowing it.
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: constraints.maxWidth / 2,
                                  ),
                                  child: const FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: VerifiedSellerBadge(compact: true),
                                  ),
                                ),
                              ],
                            ],
                          );
                        },
                  ),
                  const SizedBox(height: AppSpacing.xxxs),
                  _MetaRow(
                    icon: Icons.inventory_2_outlined,
                    text: '${_place()} · $_availableLabel',
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  // Price, left-aligned and outside a pill, per the type
                  // rules. Never the only thing carrying the value: the peso
                  // symbol is part of the formatted string, so it reads
                  // without colour.
                  Text(
                    AppFormatters.formatMoneyCompact(listing.askingPrice) ??
                        listing.askingPrice ??
                        'Price not set',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Age, weight and quantity in one line, skipping anything not recorded.
  ///
  /// Only the parts a seller actually filled in are shown. A card that renders
  /// "Age: —" for a listing with no age recorded is noise.
  /// The species next to the place, e.g. "Cattle · Lipa, Batangas", so a
  /// buyer still sees what the animal is when the photo does not show it.
  String _place() {
    final String type = listing.livestockType.trim();
    final String species = type.isEmpty
        ? ''
        : '${type[0].toUpperCase()}${type.substring(1)}';
    return <String>[
      if (species.isNotEmpty) species,
      if (listing.hasLocation) listing.location!.trim(),
    ].join(' · ');
  }

  String get _availableLabel {
    final int available = listing.availableQuantity ?? listing.quantity;
    return available == 1 ? 'Only 1 left' : '$available available';
  }
}

/// A small icon-and-label pair.
///
/// The icon is `excludeFromSemantics` so a screen reader hears
/// "Mabalacat, Pampanga" rather than "place Mabalacat, Pampanga": the glyph
/// carries no information the text does not.
class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Row(
      children: <Widget>[
        ExcludeSemantics(
          child: Icon(icon, size: 14, color: AppColors.textSecondary),
        ),
        const SizedBox(width: AppSpacing.xxs),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
