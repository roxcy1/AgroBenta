<?php

namespace App\Services\Marketplace;

use App\Models\Listing;
use App\Repositories\Marketplace\MarketplaceListingRepository;
use Illuminate\Contracts\Pagination\LengthAwarePaginator;
use Illuminate\Support\Collection;

/**
 * Application logic for the buyer marketplace.
 *
 * Deliberately thin: this layer exists so the controller never touches the
 * repository directly, matching the layering the rest of the backend uses. All
 * marketplace visibility decisions live in the query, not here, because a
 * service that filtered results in PHP would eventually be bypassed by a
 * paginator that counts the wrong rows.
 */
class MarketplaceListingService
{
    public function __construct(private readonly MarketplaceListingRepository $listings)
    {
        //
    }

    /**
     * Browse the marketplace. Always active listings only, never the viewer's
     * own when [$excludeSellerId] is given.
     */
    public function browseMarketplace(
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
        return $this->listings->paginateActive(
            search: $search,
            livestockTypes: $livestockTypes,
            breeds: $breeds,
            gender: $gender,
            minAge: $minAge,
            maxAge: $maxAge,
            minWeight: $minWeight,
            maxWeight: $maxWeight,
            location: $location,
            minPrice: $minPrice,
            maxPrice: $maxPrice,
            perPage: $perPage,
            excludeSellerId: $excludeSellerId,
        );
    }

    /**
     * The ranked livestock categories for Buyer Home.
     *
     * @return Collection<int, array{livestock_type: string, completed_sales: int, photo_url: string|null}>
     */
    public function popularLivestock(): Collection
    {
        return $this->listings->popularLivestock();
    }

    /**
     * Resolve a single listing for a viewer, or null when the viewer is not
     * allowed to see it. The caller maps null to the documented 404 so that a
     * forbidden listing is indistinguishable from a missing one.
     */
    public function findMarketplaceListing(int $listingId, int $viewerId): ?Listing
    {
        return $this->listings->findVisibleListing($listingId, $viewerId);
    }
}
