<?php

namespace Tests\Feature\Messaging;

use App\Enums\ListingStatus;
use App\Enums\UserRole;
use App\Models\Inquiry;
use App\Models\Listing;
use App\Models\Message;
use App\Models\Offer;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Testing\TestResponse;
use PHPUnit\Framework\Attributes\Test;
use Tests\TestCase;

/**
 * A received offer counts as one unread item in the buyer's conversation with
 * the seller, until the buyer opens the thread.
 *
 * Offers are not messages, so they carry their own `buyer_read_at` marker. The
 * count is folded into the existing `unread_count`, and the existing
 * `POST /api/conversations/{userId}/read` clears it. Reading never changes an
 * offer's status, and the sending seller's own count is never affected.
 */
class OfferUnreadTest extends TestCase
{
    use RefreshDatabase;

    private User $buyer;

    private User $seller;

    protected function setUp(): void
    {
        parent::setUp();

        $this->buyer = User::factory()->create([
            'role' => UserRole::User,
            'name' => 'Pedro Reyes',
        ]);

        $this->seller = User::factory()->seller()->create([
            'role' => UserRole::User,
            'name' => 'Juan Dela Cruz',
        ]);
    }

    private function mobileToken(User $user): string
    {
        return $user->createToken('mobile', ['mobile'])->plainTextToken;
    }

    private function as(User $user): static
    {
        app('auth')->forgetGuards();

        return $this->withHeader('Authorization', 'Bearer '.$this->mobileToken($user));
    }

    private function createListing(): Listing
    {
        return Listing::create([
            'seller_id' => $this->seller->id,
            'livestock_type' => 'cattle',
            'breed' => 'Angus',
            'age_value' => 2,
            'age_unit' => 'year',
            'gender' => 'male',
            'weight_value' => 500,
            'weight_unit' => 'kg',
            'quantity' => 5,
            'asking_price' => 50000.00,
            'location' => 'Bukidnon',
            'health_status' => 'healthy',
            'vaccination' => 'up_to_date',
            'short_description' => 'Healthy Angus bull',
            'photos' => [],
            'status' => ListingStatus::Active,
        ]);
    }

    /**
     * The inquiry and the chat message the inquiry flow writes to the seller.
     */
    private function inquire(Listing $listing): Inquiry
    {
        $inquiry = Inquiry::create([
            'buyer_id' => $this->buyer->id,
            'seller_id' => $this->seller->id,
            'listing_id' => $listing->id,
            'subject' => 'Is this still available?',
            'message' => 'I would like to buy this animal.',
            'status' => 'open',
        ]);

        Message::create([
            'sender_id' => $this->buyer->id,
            'receiver_id' => $this->seller->id,
            'listing_id' => $listing->id,
            'body' => 'I would like to buy this animal.',
        ]);

        return $inquiry;
    }

    private function sendOffer(Inquiry $inquiry): Offer
    {
        $this->as($this->seller)->postJson('/api/offers', [
            'inquiry_id' => $inquiry->id,
            'listing_id' => $inquiry->listing_id,
            'proposed_amount' => 48000.00,
        ])->assertStatus(201);

        return Offer::query()->latest('id')->firstOrFail();
    }

    private function unreadFor(User $user, User $counterpart): int
    {
        $conversation = collect(
            $this->as($user)->getJson('/api/conversations')->assertOk()->json('data.conversations'),
        )->firstWhere('counterpart.id', $counterpart->id);

        return $conversation === null ? 0 : $conversation['unread_count'];
    }

    private function readThread(User $user, User $counterpart, ?int $listingId = null): TestResponse
    {
        return $this->as($user)->postJson(
            "/api/conversations/{$counterpart->id}/read",
            $listingId === null ? [] : ['listing_id' => $listingId],
        );
    }

    #[Test]
    public function sending_an_offer_adds_one_unread_item_for_the_buyer(): void
    {
        $inquiry = $this->inquire($this->createListing());
        $this->assertSame(0, $this->unreadFor($this->buyer, $this->seller));

        $this->sendOffer($inquiry);

        $this->assertSame(1, $this->unreadFor($this->buyer, $this->seller));
        // Reading the inbox again does not count it twice.
        $this->assertSame(1, $this->unreadFor($this->buyer, $this->seller));
    }

    #[Test]
    public function the_buyer_conversation_stays_on_the_buyer_side(): void
    {
        $inquiry = $this->inquire($this->createListing());
        $this->sendOffer($inquiry);

        $conversation = collect(
            $this->as($this->buyer)->getJson('/api/conversations')->json('data.conversations'),
        )->firstWhere('counterpart.id', $this->seller->id);

        $this->assertSame(['buyer'], $conversation['roles']);
    }

    #[Test]
    public function the_sending_sellers_unread_count_is_unchanged(): void
    {
        $inquiry = $this->inquire($this->createListing());
        // The inquiry message is the seller's one unread item.
        $this->assertSame(1, $this->unreadFor($this->seller, $this->buyer));

        $this->sendOffer($inquiry);

        $this->assertSame(1, $this->unreadFor($this->seller, $this->buyer));
    }

    #[Test]
    public function opening_the_thread_clears_the_offer_without_changing_its_status(): void
    {
        $inquiry = $this->inquire($this->createListing());
        $offer = $this->sendOffer($inquiry);

        $this->readThread($this->buyer, $this->seller)
            ->assertOk()
            // The response still counts messages only.
            ->assertJsonPath('data.updated', 0);

        $this->assertSame(0, $this->unreadFor($this->buyer, $this->seller));
        $offer->refresh();
        $this->assertNotNull($offer->buyer_read_at);
        $this->assertSame('pending', $offer->status->value);
        $this->assertNull($offer->responded_at);
    }

    #[Test]
    public function reading_another_listing_leaves_the_offer_unread(): void
    {
        $listing = $this->createListing();
        $other = $this->createListing();
        $offer = $this->sendOffer($this->inquire($listing));

        $this->readThread($this->buyer, $this->seller, $other->id)->assertOk();
        $this->assertSame(1, $this->unreadFor($this->buyer, $this->seller));

        $this->readThread($this->buyer, $this->seller, $listing->id)->assertOk();
        $this->assertSame(0, $this->unreadFor($this->buyer, $this->seller));
        $this->assertNotNull($offer->refresh()->buyer_read_at);
    }

    #[Test]
    public function the_seller_reading_the_thread_does_not_mark_the_buyers_offer_read(): void
    {
        $offer = $this->sendOffer($this->inquire($this->createListing()));

        $this->readThread($this->seller, $this->buyer)->assertOk();

        $this->assertNull($offer->refresh()->buyer_read_at);
        $this->assertSame(1, $this->unreadFor($this->buyer, $this->seller));
    }

    #[Test]
    public function offers_and_messages_are_counted_together(): void
    {
        $listing = $this->createListing();
        $this->sendOffer($this->inquire($listing));
        Message::create([
            'sender_id' => $this->seller->id,
            'receiver_id' => $this->buyer->id,
            'listing_id' => $listing->id,
            'body' => 'Let me know if the price works.',
        ]);

        $this->assertSame(2, $this->unreadFor($this->buyer, $this->seller));

        $this->readThread($this->buyer, $this->seller)
            ->assertOk()
            ->assertJsonPath('data.updated', 1);
        $this->assertSame(0, $this->unreadFor($this->buyer, $this->seller));
    }

    #[Test]
    public function an_offer_without_any_message_is_still_unread(): void
    {
        $listing = $this->createListing();
        $inquiry = Inquiry::create([
            'buyer_id' => $this->buyer->id,
            'seller_id' => $this->seller->id,
            'listing_id' => $listing->id,
            'subject' => 'Is this still available?',
            'message' => 'I would like to buy this animal.',
            'status' => 'open',
        ]);

        $this->sendOffer($inquiry);

        $this->assertSame(0, Message::query()->count());
        $this->assertSame(1, $this->unreadFor($this->buyer, $this->seller));
    }

    #[Test]
    public function another_account_never_sees_the_buyers_offer_as_unread(): void
    {
        $stranger = User::factory()->create(['role' => UserRole::User]);
        $this->sendOffer($this->inquire($this->createListing()));

        $this->assertSame([], $this->as($stranger)->getJson('/api/conversations')->json('data.conversations'));
        $this->assertSame(1, $this->unreadFor($this->buyer, $this->seller));
    }

    #[Test]
    public function a_responded_offer_adds_no_new_unread_item(): void
    {
        $offer = $this->sendOffer($this->inquire($this->createListing()));
        $this->readThread($this->buyer, $this->seller)->assertOk();

        $this->as($this->buyer)->postJson("/api/offers/{$offer->id}/decline")->assertOk();

        $this->assertSame(0, $this->unreadFor($this->buyer, $this->seller));
        // Still only the inquiry message; a decline is not a new unread item.
        $this->assertSame(1, $this->unreadFor($this->seller, $this->buyer));
    }
}
