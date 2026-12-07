<?php

namespace App\Repositories\Marketplace;

use App\Enums\ListingStatus;
use App\Enums\TransactionStatus;
use App\Models\Listing;
use App\Models\Transaction;
use Illuminate\Contracts\Pagination\LengthAwarePaginator;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;

/**
 * Data access for the buyer marketplace.
 *
 * Marketplace visibility is owned here, in the query, and never by a client
 * parameter. Buyers browse only `active` listings [D-02 rules 3 and 9], so the
 * browse query is hard-restricted to that status. `draft` is the seller's own
 * unfinished work, `pending` is in review, `inactive` was removed from sale and
 * `sold` is no longer available — none of them are marketplace inventory.
 *
 * This is deliberately not an extension of `AdminListingRepository`: the admin
 * repository filters on a client-supplied `status` across all five states,
 * which is the opposite of the rule this surface enforces. What is shared is the
 * query shape, not the query intent.
 */
class MarketplaceListingRepository
{
    /**
     * Paginate the active listings that make up the marketplace.
     */
    public function paginateActive(
        ?string $search = null,
        ?array $livestockTypes = null,
        ?array $breeds = null,
        ?string $gender = null,
        ?float $minAge = null,
        ?float $maxAge = null,
        ?float $minWeight = null,
        ?float $maxWeight = null,
        ?string $location = null,
        ?float $minPrice = null,
        ?float $maxPrice = null,
        int $perPage = 15,
        ?int $excludeSellerId = null,
    ): LengthAwarePaginator {
        $query = $this->activeQuery();

        // A user never discovers their own listings while browsing. Applied in
        // SQL before pagination so totals and pages describe the same rows.
        if ($excludeSellerId !== null) {
            $query->where('seller_id', '!=', $excludeSellerId);
        }

        $this->applySearch($query, $search);
        $this->applyFilters(
            $query,
            $livestockTypes,
            $breeds,
            $gender,
            $minAge,
            $maxAge,
            $minWeight,
            $maxWeight,
            $location,
            $minPrice,
            $maxPrice,
        );
        $this->applyOrder($query, self::SORT_NEWEST);

        return $this->paginateCards($query, $perPage);
    }

    /**
     * The documented orderings for the public seller listing page.
     */
    public const SORT_NEWEST = 'newest';

    public const SORT_OLDEST = 'oldest';

    public const SORT_PRICE_ASC = 'price_asc';

    public const SORT_PRICE_DESC = 'price_desc';

    /**
     * @var list<string>
     */
    public const SORTS = [
        self::SORT_NEWEST,
        self::SORT_OLDEST,
        self::SORT_PRICE_ASC,
        self::SORT_PRICE_DESC,
    ];

    /**
     * Paginate one seller's marketplace-visible listings.
     *
     * This is the public profile's Listings tab, not the seller's own list.
     * It reuses [activeQuery] so the public surface cannot drift from the
     * marketplace: draft, pending, sold, inactive, reconciled and fully
     * reserved inventory is excluded by the same predicates buyers browse.
     *
     * Search, category and ordering are applied in the query before the page is
     * taken, so a filtered result paginates over the seller's whole visible
     * inventory rather than only the records already sent to the device.
     */
    public function paginateActiveForSeller(
        int $sellerId,
        ?string $search = null,
        ?string $livestockType = null,
        string $sort = self::SORT_NEWEST,
        int $perPage = 15,
    ): LengthAwarePaginator {
        $query = $this->activeQuery()->where('seller_id', $sellerId);

        $this->applySearch($query, $search);
        // The same exact-match category filter the marketplace uses, so a chip
        // means the same thing on both surfaces. Historical values outside the
        // catalog remain discoverable here for the same reason. The public
        // seller page keeps its single-value filter; it is wrapped here so both
        // surfaces share one query implementation.
        $this->applyFilters(
            $query,
            $livestockType === null || $livestockType === ''
                ? null
                : [$livestockType],
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
        );
        $this->applyOrder($query, $sort);

        return $this->paginateCards($query, $perPage);
    }

    /**
     * Count one seller's marketplace-visible listings.
     *
     * Used for the public profile's summary so the displayed count and the
     * Listings tab can never describe different result sets.
     */
    public function countActiveForSeller(int $sellerId): int
    {
        return $this->activeQuery()
            ->where('seller_id', $sellerId)
            ->count();
    }

    /**
     * Add the card aggregates to an active-listing query, then paginate it.
     *
     * Ordering is applied by the caller so the public seller page can offer a
     * documented sort without changing the marketplace's fixed newest-first
     * list.
     */
    private function paginateCards(Builder $query, int $perPage): LengthAwarePaginator
    {
        return $query
            // Completed-sale count for the card, aggregated in the same query
            // (one sub-select, never per-row queries).
            ->withCount([
                'transactions as completed_sales' => fn (Builder $query) => $query
                    ->where('status', TransactionStatus::Completed),
            ])
            ->paginate($perPage);
    }

    /**
     * Apply one documented ordering.
     *
     * Every branch ends with the id as a deterministic tie-breaker, so records
     * written in the same second cannot appear on two pages at once. Price
     * sorts fall back to newest first for equal prices.
     */
    private function applyOrder(Builder $query, string $sort): void
    {
        match ($sort) {
            self::SORT_OLDEST => $query
                ->orderBy('created_at')
                ->orderBy('id'),
            self::SORT_PRICE_ASC => $query
                ->orderBy('asking_price')
                ->orderByDesc('created_at')
                ->orderByDesc('id'),
            self::SORT_PRICE_DESC => $query
                ->orderByDesc('asking_price')
                ->orderByDesc('created_at')
                ->orderByDesc('id'),
            // `newest` is the default for the marketplace and for this page.
            default => $query
                ->orderByDesc('created_at')
                ->orderByDesc('id'),
        };
    }

    /**
     * How far back a completed sale counts toward "popular".
     */
    public const POPULAR_WINDOW_DAYS = 30;

    /**
     * The approved livestock categories the buyer surface ranks, lowercased for
     * comparison. `listings.livestock_type` is free text; anything else is not
     * a category this feature can present, so it is excluded rather than
     * guessed at.
     *
     * @var list<string>
     */
    public const POPULAR_TYPES = ['cattle', 'carabao', 'goat', 'swine', 'chicken'];

    /**
     * Rank the canonical livestock categories by completed sales, newest window
     * first.
     *
     * A completed transaction is the only genuine "popularity" signal the
     * schema has: pending and cancelled rows never count, and a sale counts
     * once because each `transactions.id` is counted with `DISTINCT`. The
     * completion date is `updated_at` — the moment the status moved to
     * `completed` (the table has no dedicated `completed_at` column).
     *
     * @return Collection<int, array{livestock_type: string, completed_sales: int, photo_url: string|null}>
     */
    public function popularLivestock(int $days = self::POPULAR_WINDOW_DAYS): Collection
    {
        $since = now()->subDays($days);

        $ranked = Transaction::query()
            ->join('listings', 'listings.id', '=', 'transactions.listing_id')
            ->where('transactions.status', TransactionStatus::Completed)
            ->where('transactions.updated_at', '>=', $since)
            ->whereIn(DB::raw('LOWER(listings.livestock_type)'), self::POPULAR_TYPES)
            ->selectRaw('LOWER(listings.livestock_type) as livestock_type')
            ->selectRaw('COUNT(DISTINCT transactions.id) as completed_sales')
            ->groupByRaw('LOWER(listings.livestock_type)')
            ->orderByDesc('completed_sales')
            ->orderBy('livestock_type')
            ->get();

        if ($ranked->isEmpty()) {
            return collect();
        }

        // One representative photo per category: the listing of its most recent
        // completed sale. Separate query so the aggregate stays simple and the
        // photo accessor runs on real Listing models.
        $recentListings = Transaction::query()
            ->join('listings', 'listings.id', '=', 'transactions.listing_id')
            ->where('transactions.status', TransactionStatus::Completed)
            ->where('transactions.updated_at', '>=', $since)
            ->whereIn(DB::raw('LOWER(listings.livestock_type)'), self::POPULAR_TYPES)
            ->orderByDesc('transactions.updated_at')
            ->orderByDesc('transactions.id')
            ->get(['listings.id as listing_id', 'listings.livestock_type']);

        $photoByType = [];
        foreach ($recentListings as $row) {
            $type = strtolower((string) $row->livestock_type);
            if (! isset($photoByType[$type])) {
                $photoByType[$type] = (int) $row->listing_id;
            }
        }

        $photos = Listing::query()
            ->whereIn('id', array_values($photoByType))
            ->get()
            ->mapWithKeys(fn (Listing $listing): array => [
                $listing->id => $listing->photos[0] ?? null,
            ]);

        return $ranked->map(fn ($row): array => [
            'livestock_type' => ucfirst((string) $row->livestock_type),
            'completed_sales' => (int) $row->completed_sales,
            'photo_url' => $photos[$photoByType[(string) $row->livestock_type]] ?? null,
        ])->values();
    }

    /**
     * Fetch one listing the viewer is allowed to see, or null.
     *
     * An `active` listing is marketplace inventory and is visible to any
     * authenticated user. Every other status is visible only to the seller who
     * owns it [D-02 rules 1, 2 and 5]. Both conditions are applied in the query
     * so that a caller who is not allowed to see the listing gets the same null
     * as a caller who asked for an id that does not exist — the endpoint turns
     * that into the documented 404, and listing existence is never disclosed
     * through a different status code.
     */
    public function findVisibleListing(int $listingId, int $viewerId): ?Listing
    {
        return Listing::query()
            ->withInventoryTotals()
            ->with('seller:id,name,seller_capability,deleted_at')
            // Same completed-sale aggregate as the list, so the card and the
            // detail screen can never disagree.
            ->withCount([
                'transactions as completed_sales' => fn (Builder $query) => $query
                    ->where('status', TransactionStatus::Completed),
            ])
            ->where('id', $listingId)
            ->where(function (Builder $query) use ($viewerId): void {
                $query->where(function (Builder $active): void {
                    $active->where('status', ListingStatus::Active)
                        ->where('inventory_reconciliation_required', false)
                        ->where('quantity', '>', 0)
                        ->whereHas('seller');
                })
                    ->orWhere('seller_id', $viewerId);
            })
            ->first();
    }

    /**
     * The marketplace base query: active listings only, with a seller
     * projection that never loads the seller's email address.
     */
    private function activeQuery(): Builder
    {
        return Listing::query()
            ->withInventoryTotals()
            ->with('seller:id,name,seller_capability,deleted_at')
            ->where('status', ListingStatus::Active)
            ->where('inventory_reconciliation_required', false)
            ->where('quantity', '>', 0)
            // Preserve the listing row and status, but keep its live inventory
            // hidden when the owning account has been deactivated.
            ->whereHas('seller');
    }

    /**
     * Free-text search across the three searchable listing columns.
     *
     * Runs in SQL with bound parameters. The marketplace is never loaded into
     * PHP to be filtered there.
     */
    private function applySearch(Builder $query, ?string $search): void
    {
        if ($search === null || $search === '') {
            return;
        }

        $term = '%'.$search.'%';

        $query->where(function (Builder $q) use ($term): void {
            $q->where('livestock_type', 'like', $term)
                ->orWhere('breed', 'like', $term)
                ->orWhere('location', 'like', $term);
        });
    }

    /**
     * Apply the documented marketplace filters.
     *
     * `livestock_type` and `breed` are compared exactly and the read filter
     * stays permissive, so historical values outside the approved write
     * vocabulary remain discoverable. New and updated listings are validated
     * against [\App\Enums\LivestockType].
     *
     * Age and weight are stored in mixed units, so a range filter converts each
     * row to the unit the client sent (months, kilograms) in SQL before
     * comparing. A row whose measurement cannot be converted — a null age unit,
     * a null weight — cannot satisfy either bound and is excluded.
     *
     * @param  list<string>|null  $livestockTypes
     * @param  list<string>|null  $breeds
     */
    private function applyFilters(
        Builder $query,
        ?array $livestockTypes,
        ?array $breeds,
        ?string $gender,
        ?float $minAge,
        ?float $maxAge,
        ?float $minWeight,
        ?float $maxWeight,
        ?string $location,
        ?float $minPrice,
        ?float $maxPrice,
    ): void {
        $types = self::nonEmptyStrings($livestockTypes);
        if ($types !== []) {
            $query->whereIn('livestock_type', $types);
        }

        $breedNames = self::nonEmptyStrings($breeds);
        if ($breedNames !== []) {
            $query->whereIn('breed', $breedNames);
        }

        if ($gender !== null && $gender !== '') {
            $query->where('gender', $gender);
        }

        if ($minAge !== null || $maxAge !== null) {
            // 9,125 days is 300 months, so `day * 300 / 9125` lands on the same
            // scale as `year * 12` and a month left alone.
            $ageMonths = "CASE age_unit WHEN 'year' THEN age_value * 12"
                ." WHEN 'day' THEN age_value * 300 / 9125"
                .' ELSE age_value END';

            $query->whereNotNull('age_unit');

            if ($minAge !== null) {
                $query->whereRaw("({$ageMonths}) >= CAST(? AS REAL)", [$minAge]);
            }

            if ($maxAge !== null) {
                $query->whereRaw("({$ageMonths}) <= CAST(? AS REAL)", [$maxAge]);
            }
        }

        if ($minWeight !== null || $maxWeight !== null) {
            // Handle null weight_unit: treat as kg (the default client unit).
            // When weight_unit is NULL, weight_value is assumed to be in kg.
            $weightKg = "CASE weight_unit 
                WHEN 'lb' THEN weight_value * 0.45359237
                ELSE weight_value END";

            if ($minWeight !== null) {
                $query->whereRaw("({$weightKg}) >= CAST(? AS REAL)", [$minWeight]);
            }

            if ($maxWeight !== null) {
                $query->whereRaw("({$weightKg}) <= CAST(? AS REAL)", [$maxWeight]);
            }
        }

        if ($location !== null && $location !== '') {
            $query->where('location', $location);
        }

        if ($minPrice !== null) {
            $query->where('asking_price', '>=', $minPrice);
        }

        if ($maxPrice !== null) {
            $query->where('asking_price', '<=', $maxPrice);
        }
    }

    /**
     * The non-blank string entries of a normalised filter list.
     *
     * @param  list<string>|null  $values
     * @return list<string>
     */
    private static function nonEmptyStrings(?array $values): array
    {
        if ($values === null) {
            return [];
        }

        return array_values(array_filter(
            $values,
            static fn (mixed $value): bool => is_string($value) && trim($value) !== '',
        ));
    }
}
