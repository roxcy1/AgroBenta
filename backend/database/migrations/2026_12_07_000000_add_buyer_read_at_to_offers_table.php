<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * A received offer counts toward the buyer's Messages unread badge until the
 * buyer opens the conversation. Offers are not messages, so they need their
 * own read marker; `null` means unread, like `messages.read_at`.
 *
 * Existing offers are backfilled as read so upgrading does not light up every
 * buyer's badge with offers they have already seen.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('offers', function (Blueprint $table): void {
            $table->timestamp('buyer_read_at')->nullable()->after('responded_at');
        });

        DB::table('offers')->update(['buyer_read_at' => DB::raw('created_at')]);
    }

    public function down(): void
    {
        Schema::table('offers', function (Blueprint $table): void {
            $table->dropColumn('buyer_read_at');
        });
    }
};
