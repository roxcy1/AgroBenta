import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/realtime/realtime_event.dart';
import '../../../core/realtime/refresh_coalescer.dart';
import '../../../models/ai_price_estimate.dart';
import '../../../models/listing.dart';
import '../../../models/marketplace_page.dart';
import '../../../repositories/seller_listing_repository.dart';
import 'listing_photo_item.dart';
import 'seller_listing_draft.dart';
import 'seller_listing_state.dart';

/// Presentation logic for a seller's own listings.
///
/// The only thing that mutates [state]. The screens call these methods and
/// listen; they never touch the repository or `ApiClient`.
///
/// ## The rule this class exists to enforce
///
/// Listing content requests never send `status`. Named action endpoints own
/// submit, mark-sold, deactivation and reactivation transitions; the server stays
/// authoritative about provenance, inventory eligibility and ownership.
///
/// Availability is decided by the **server's** rules and mirrored in
/// [SellerListingState] so the UI never offers an action that would answer `409`:
/// a `draft` can be edited and submitted; an `active` listing can be edited,
/// marked sold or deactivated; `pending` can do neither; an `inactive` listing
/// may be reactivated or deleted only when the server marks it eligible. The
/// mirror is a convenience, never the enforcement — every
/// transition below is checked again server-side.
///
/// ## Errors
///
/// Each [ApiErrorKind] is handled for what it *is*:
///
///  * `409` — the listing is not in a state for that action. Not a fault and not
///    a validation problem; it lands in [SellerListingState.conflictMessage] and
///    the list is re-read so the screen settles on the real state.
///  * `422` — per-field messages, shown beside the fields.
///  * `403` — the account is not an approved seller. Reported as an error rather
///    than as an empty list, because an empty list would imply "you have no
///    listings" when the truth is "you may not ask".
class SellerListingController extends ChangeNotifier {
  SellerListingController(this._repository, {this.realtimeEvents}) {
    _realtimeSubscription = realtimeEvents?.listen(_onRealtimeEvent);
  }

  /// How long typing must pause before the list is re-queried.
  static const Duration searchDebounce = Duration(milliseconds: 350);

  /// Client-side ceiling matching the server's `Listing::PHOTO_LIMIT` / the
  /// `listing.max_photos` setting (default 10), so the seller can never reach a
  /// state `POST /seller/listings/{id}/photos` rejects with a 422.
  static const int maxListingPhotos = 10;

  final SellerListingRepository _repository;

  /// The session's decoded events. When supplied, an approval/rejection
  /// notification reloads the seller's own listings so the status is current.
  final Stream<RealtimeEvent>? realtimeEvents;

  StreamSubscription<RealtimeEvent>? _realtimeSubscription;

  SellerListingState _state = const SellerListingState();
  SellerListingState get state => _state;

  /// The photo composer for the listing being created or edited.
  List<ListingPhotoItem> get photos => _state.photos;

  Timer? _searchDebounce;
  bool _disposed = false;

  /// Incremented for every first-page request; a stale response is discarded.
  int _generation = 0;

  /// Guards against a second page request while one is in flight.
  bool _loadingMore = false;

  /// The query of the first-page request currently in flight, or `null`.
  ///
  /// Lets [loadInitial] be idempotent without blocking the calls that *should*
  /// interrupt it: a rebuild that re-enters it must not cost a second request,
  /// while a changed filter genuinely has to supersede whatever is in flight.
  String? _inFlightFirstPageQuery;

  /// Loads the first page, unless that exact query is already being fetched.
  Future<void> loadInitial() {
    final String query = _firstPageQuery;
    if (_inFlightFirstPageQuery == query) {
      return Future<void>.value();
    }
    return _loadFirstPage();
  }

  /// Re-queries the first page, keeping the current filter and search.
  ///
  /// The error state's retry: there is nothing on screen to preserve, so a
  /// failure produces the full-screen error again.
  Future<void> retry() => _loadFirstPage();

  /// Clears action feedback left by another seller-listing screen.
  ///
  /// The controller is shared by the list and detail screens, but an action
  /// failure belongs to the screen where that action was attempted. A detail
  /// route must not present an older failure as though opening this listing
  /// caused it.
  void clearActionFeedback() {
    _set(
      _state.copyWith(
        clearActionMessage: true,
        clearActionError: true,
        clearActionFeedbackListingId: true,
        clearConflict: true,
        validationErrors: const <String, List<String>>{},
      ),
    );
  }

  /// Pull-to-refresh: re-queries page 1 **without** clearing the list.
  Future<void> refresh() async {
    if (_state.status == SellerListingStatus.loading ||
        _state.status == SellerListingStatus.refreshing) {
      return;
    }

    if (_state.status == SellerListingStatus.initial ||
        _state.status == SellerListingStatus.failed ||
        _state.listings.isEmpty) {
      await retry();
      return;
    }

    await _loadFirstPage(keepResults: true);
  }

  /// Records new search text and schedules a debounced request.
  void updateSearch(String value) {
    if (_state.searchText == value) {
      return;
    }
    _set(_state.copyWith(searchText: value));
    _scheduleSearch();
  }

  /// Applies the search text immediately, cancelling any pending debounce.
  Future<void> submitSearch() async {
    _searchDebounce?.cancel();
    _searchDebounce = null;
    await _loadFirstPage();
  }

  /// Applies a status filter and reloads from page 1.
  ///
  /// The Active tab also carries the seller's `inactive` listings beneath the
  /// active ones: the server's `status` filter takes a single value, and the
  /// spec gives `inactive` no tab of its own, so the client fetches that tail
  /// itself (see [_loadFirstPage]).
  ///
  /// Pagination is always reset: keeping page 3 of one result set while showing a
  /// filter for a different query would be meaningless. Re-applying an identical
  /// filter is a no-op rather than a request.
  Future<void> applyStatusFilter(ListingStatus? status) async {
    if (status == _state.statusFilter) {
      return;
    }
    _set(
      status == null
          ? _state.copyWith(clearStatusFilter: true)
          : _state.copyWith(statusFilter: status),
    );
    await _loadFirstPage();
  }

  /// Clears the filter and the search in a single request.
  Future<void> clearQuery() async {
    if (!_state.hasActiveQuery) {
      return;
    }
    _searchDebounce?.cancel();
    _searchDebounce = null;
    _set(_state.copyWith(clearStatusFilter: true, searchText: ''));
    await _loadFirstPage();
  }

  /// Loads the next page and appends it to what is already on screen.
  ///
  /// Does nothing when a page is loading, when the first page has not succeeded,
  /// or when the server has reported no further pages.
  Future<void> loadMore() async {
    if (_loadingMore ||
        _state.isBusy ||
        _state.listings.isEmpty ||
        !_state.hasMorePages) {
      return;
    }

    _loadingMore = true;
    final int generation = _generation;
    _set(
      _state.copyWith(
        status: SellerListingStatus.loadingMore,
        clearLoadMoreError: true,
      ),
    );

    try {
      final MarketplacePage page = await _repository.listMine(
        statusFilter: _state.statusFilter?.value,
        search: _state.searchText,
        page: _state.currentPage + 1,
      );

      if (_disposed || generation != _generation) {
        return;
      }

      _set(
        _state.copyWith(
          status: SellerListingStatus.ready,
          listings: <Listing>[..._state.listings, ...page.listings],
          pagination: page.pagination,
        ),
      );
    } on ApiException catch (error) {
      if (_disposed || generation != _generation) {
        return;
      }
      // The listings already loaded are still valid and still on screen. Only
      // the "load more" affordance reports the failure.
      _set(
        _state.copyWith(
          status: SellerListingStatus.ready,
          loadMoreErrorMessage: error.message,
        ),
      );
    } on Object {
      if (_disposed || generation != _generation) {
        return;
      }
      _set(
        _state.copyWith(
          status: SellerListingStatus.ready,
          loadMoreErrorMessage:
              'Could not load more listings. Please try again.',
        ),
      );
    } finally {
      _loadingMore = false;
    }
  }

  /// Creates a draft from [draft]. Returns the created listing, or `null`.
  ///
  /// A second call while a creation is in flight returns `null` without touching
  /// the network. That is the duplicate-submission guard, and it lives here
  /// rather than only as a disabled button: a disabled button stops a tap, but
  /// not the request already in flight from being followed by another, and the
  /// seller would end up with two identical drafts.
  ///
  /// On success the created listing is put at the head of the list rather than
  /// triggering a reload, because the server returned the whole record. The list
  /// is *also* re-read in the background so the ordering and the pagination total
  /// come from the server rather than from this guess.
  Future<Listing?> create(SellerListingDraft draft) async {
    if (_state.isActioning) {
      return null;
    }

    _beginAction(SellerListingAction.creating, clearActionListingId: true);

    try {
      final Listing created = await _repository.create(draft.toRequestBody());

      if (_disposed) {
        return null;
      }

      _endAction(message: 'Listing saved as a draft.');
      _set(
        _state.copyWith(
          listings: <Listing>[
            created,
            ..._state.listings.where((Listing l) => l.id != created.id),
          ],
        ),
      );
      unawaited(refresh());
      return created;
    } on ApiException catch (error) {
      if (_disposed) {
        return null;
      }
      _failAction(error);
      return null;
    } on Object {
      if (_disposed) {
        return null;
      }
      _set(
        _state.copyWith(
          action: SellerListingAction.none,
          clearActionListingId: true,
          actionErrorMessage: 'Something went wrong. Please try again.',
          actionFeedbackListingId: _state.actionListingId,
        ),
      );
      return null;
    }
  }

  /// Edits [listingId] from [draft]. Returns the updated listing, or `null`.
  ///
  /// The draft is sent whole, which is valid on a PATCH: every field the form
  /// owns is present, and fields the seller left empty are omitted rather than
  /// sent as null, so nothing they did not touch is cleared.
  Future<Listing?> update(int listingId, SellerListingDraft draft) async {
    if (_state.isActioning) {
      return null;
    }

    _beginAction(SellerListingAction.updating, listingId: listingId);

    try {
      final Listing updated = await _repository.update(
        listingId,
        draft.toRequestBody(),
      );

      if (_disposed) {
        return null;
      }

      _endAction(message: 'Listing updated.');
      _replaceListing(updated);
      return updated;
    } on ApiException catch (error) {
      if (_disposed) {
        return null;
      }
      _failAction(error);
      return null;
    } on Object {
      if (_disposed) {
        return null;
      }
      _set(
        _state.copyWith(
          action: SellerListingAction.none,
          clearActionListingId: true,
          actionErrorMessage: 'Something went wrong. Please try again.',
          actionFeedbackListingId: _state.actionListingId,
        ),
      );
      return null;
    }
  }

  /// Requests an AI price suggestion for a draft. Returns the result, or `null`
  /// when another action is already in flight.
  ///
  /// The endpoint is decision support only: it never writes `asking_price` and
  /// never changes the listing lifecycle. The parsed result is also published in
  /// [SellerListingState.priceSuggestion] so the form can render it.
  Future<PriceSuggestionResult?> requestPriceSuggestion(int listingId) async {
    if (_state.isActioning) {
      return null;
    }

    _beginAction(SellerListingAction.suggestingPrice, listingId: listingId);

    try {
      final AiPriceEstimate estimate = await _repository.requestPriceSuggestion(
        listingId,
      );

      if (_disposed) {
        return null;
      }

      final PriceSuggestionResult result = PriceSuggestionResult(
        outcome: estimate.isWarning
            ? PriceSuggestionOutcome.warning
            : PriceSuggestionOutcome.ok,
        message: estimate.isWarning
            ? 'The estimate is usable, but the model flagged the input.'
            : 'Price suggestion generated.',
        estimate: estimate,
        warnings: estimate.warnings,
        reasonCodes: estimate.reasonCodes,
      );
      _set(
        _state.copyWith(
          action: SellerListingAction.none,
          clearActionListingId: true,
          priceSuggestion: result,
        ),
      );
      return result;
    } on ApiException catch (error) {
      if (_disposed) {
        return null;
      }
      final PriceSuggestionResult result = _suggestionErrorFrom(error);
      _set(
        _state.copyWith(
          action: SellerListingAction.none,
          clearActionListingId: true,
          priceSuggestion: result,
        ),
      );
      return result;
    } on Object {
      if (_disposed) {
        return null;
      }
      const PriceSuggestionResult result = PriceSuggestionResult(
        outcome: PriceSuggestionOutcome.error,
        message:
            'The price suggestion could not be generated. Please try again.',
      );
      _set(
        _state.copyWith(
          action: SellerListingAction.none,
          clearActionListingId: true,
          priceSuggestion: result,
        ),
      );
      return result;
    }
  }

  /// Clears the form's current price suggestion.
  ///
  /// Called when a model input changes, so a result is never presented beside
  /// values it was not produced from.
  void clearPriceSuggestion() {
    if (_state.priceSuggestion == null) {
      return;
    }
    _set(_state.copyWith(clearPriceSuggestion: true));
  }

  /// Submits [listingId] for review. Returns the updated listing, or `null`.
  ///
  /// The one transition a seller can make, and one-way: the server answers `409`
  /// for anything that is not a draft, which lands in
  /// [SellerListingState.conflictMessage] with the list re-read behind it.
  Future<Listing?> submit(int listingId) async {
    if (_state.isActioning) {
      return null;
    }

    _beginAction(SellerListingAction.submitting, listingId: listingId);

    try {
      final Listing submitted = await _repository.submit(listingId);

      if (_disposed) {
        return null;
      }

      _endAction(message: 'Listing submitted for review.');
      _replaceListing(submitted);
      return submitted;
    } on ApiException catch (error) {
      if (_disposed) {
        return null;
      }
      _failAction(error, reloadAfterConflict: true);
      return null;
    } on Object {
      if (_disposed) {
        return null;
      }
      _set(
        _state.copyWith(
          action: SellerListingAction.none,
          clearActionListingId: true,
          actionErrorMessage: 'Something went wrong. Please try again.',
          actionFeedbackListingId: _state.actionListingId,
        ),
      );
      return null;
    }
  }

  /// Marks [listingId] as sold. Returns the updated listing, or `null`.
  ///
  /// Permitted only while the listing is `active`, and one-way: the server
  /// answers `409` for anything else, which lands in
  /// [SellerListingState.conflictMessage] with the list re-read behind it.
  Future<Listing?> markSold(int listingId) async {
    if (_state.isActioning || !canMarkSold(_state.findListing(listingId))) {
      return null;
    }

    _beginAction(SellerListingAction.markingSold, listingId: listingId);

    try {
      final Listing marked = await _repository.markSold(listingId);

      if (_disposed) {
        return null;
      }

      _endAction(message: 'Listing marked as sold.');
      _replaceListing(marked);
      return marked;
    } on ApiException catch (error) {
      if (_disposed) {
        return null;
      }
      _failAction(error, reloadAfterConflict: true);
      return null;
    } on Object {
      if (_disposed) {
        return null;
      }
      _set(
        _state.copyWith(
          action: SellerListingAction.none,
          clearActionListingId: true,
          actionErrorMessage: 'Something went wrong. Please try again.',
          actionFeedbackListingId: _state.actionListingId,
        ),
      );
      return null;
    }
  }

  /// Voluntarily hides an active listing from buyers without changing its stock.
  Future<Listing?> deactivate(int listingId) async {
    if (_state.isActioning || !canDeactivate(_state.findListing(listingId))) {
      return null;
    }

    _beginAction(SellerListingAction.deactivating, listingId: listingId);
    try {
      final Listing deactivated = await _repository.deactivate(listingId);
      if (_disposed) return null;
      _endAction(
        message: 'Listing deactivated. Existing reservations remain unchanged.',
      );
      _replaceListing(deactivated);
      unawaited(refresh());
      return deactivated;
    } on ApiException catch (error) {
      if (_disposed) return null;
      _failAction(error, reloadAfterConflict: true);
      return null;
    } on Object {
      if (_disposed) return null;
      _set(
        _state.copyWith(
          action: SellerListingAction.none,
          clearActionListingId: true,
          actionErrorMessage: 'Something went wrong. Please try again.',
          actionFeedbackListingId: _state.actionListingId,
        ),
      );
      return null;
    }
  }

  /// Restores only an inactive listing the server says this seller may restore.
  Future<Listing?> reactivate(int listingId) async {
    if (_state.isActioning || !canReactivate(_state.findListing(listingId))) {
      return null;
    }

    _beginAction(SellerListingAction.reactivating, listingId: listingId);
    try {
      final Listing reactivated = await _repository.reactivate(listingId);
      if (_disposed) return null;
      _endAction(message: 'Listing reactivated.');
      _replaceListing(reactivated);
      unawaited(refresh());
      return reactivated;
    } on ApiException catch (error) {
      if (_disposed) return null;
      _failAction(error, reloadAfterConflict: true);
      return null;
    } on Object {
      if (_disposed) return null;
      _set(
        _state.copyWith(
          action: SellerListingAction.none,
          clearActionListingId: true,
          actionErrorMessage: 'Something went wrong. Please try again.',
          actionFeedbackListingId: _state.actionListingId,
        ),
      );
      return null;
    }
  }

  /// Destroys [listingId]. Returns `true` when the server confirmed it.
  ///
  /// Only an eligible draft or inactive listing. The server refuses deletion
  /// when transaction history, a reservation, or unreconciled inventory exists.
  ///
  /// The row is removed from the list on success rather than by reloading, so the
  /// list does not jump. A delete genuinely changes the `total` and the page
  /// count, so a refresh follows in the background to correct them.
  Future<bool> delete(int listingId) async {
    if (_state.isActioning) {
      return false;
    }

    _beginAction(SellerListingAction.deleting, listingId: listingId);

    try {
      await _repository.delete(listingId);

      if (_disposed) {
        return false;
      }

      _endAction(message: 'Listing deleted.');
      _set(
        _state.copyWith(
          listings: _state.listings
              .where((Listing listing) => listing.id != listingId)
              .toList(growable: false),
        ),
      );
      unawaited(refresh());
      return true;
    } on ApiException catch (error) {
      if (_disposed) {
        return false;
      }
      _failAction(error, reloadAfterConflict: true);
      return false;
    } on Object {
      if (_disposed) {
        return false;
      }
      _set(
        _state.copyWith(
          action: SellerListingAction.none,
          clearActionListingId: true,
          actionErrorMessage: 'Something went wrong. Please try again.',
          actionFeedbackListingId: _state.actionListingId,
        ),
      );
      return false;
    }
  }

  /// Starts the photo composer for the listing being created or edited.
  ///
  /// [listingId] is `null` for a new draft: its photos can only be uploaded
  /// once the draft exists and has an id. [existingUrls] are the absolute URLs
  /// the server already serves for an existing listing, shown as uploaded
  /// items. The list order is the display order.
  void startPhotoComposer(int? listingId, List<String> existingUrls) {
    if (_state.isActioning) return;
    _set(
      _state.copyWith(
        actionListingId: listingId,
        photos: existingUrls
            .map((String url) => ListingPhotoItem.uploaded(url))
            .toList(growable: false),
      ),
    );
  }

  /// Whether the composer can accept another photo, mirroring the server's
  /// 10-photo ceiling so the add affordance disables at the limit.
  bool get canAddPhoto => _state.photos.length < maxListingPhotos;

  /// Appends picked photos to the composer, capped at [maxListingPhotos].
  void addPickedPhotos(List<XFile> picked) {
    if (_state.isActioning) return;
    final int room = maxListingPhotos - _state.photos.length;
    if (room <= 0) return;
    final List<XFile> toAdd = picked.take(room).toList(growable: false);
    _set(
      _state.copyWith(
        photos: <ListingPhotoItem>[
          ..._state.photos,
          ...ListingPhotoItem.fromPicked(toAdd),
        ],
      ),
    );
  }

  /// Removes one item from the composer by id.
  ///
  /// An uploaded photo is deleted from the server by the value it was served
  /// (never by index). A locally-picked photo that was never uploaded is
  /// dropped locally. Removal is optimistic and reverted if the server refuses.
  Future<void> removePhotoItem(String itemId) async {
    int itemIndex = -1;
    ListingPhotoItem? item;
    for (int i = 0; i < _state.photos.length; i++) {
      if (_state.photos[i].id == itemId) {
        itemIndex = i;
        item = _state.photos[i];
        break;
      }
    }
    if (item == null) return;

    final bool wasUploaded = item.status == ListingPhotoStatus.uploaded;

    _set(
      _state.copyWith(
        photos: _state.photos
            .where((ListingPhotoItem p) => p.id != itemId)
            .toList(growable: false),
      ),
    );

    if (!wasUploaded || item.deleteValue == null) {
      return;
    }

    final int? listingId = _state.actionListingId;
    if (listingId == null) return;

    try {
      await _repository.removePhoto(
        listingId: listingId,
        photo: item.deleteValue!,
      );
      if (_disposed) return;
    } on ApiException catch (error) {
      if (_disposed) return;
      final List<ListingPhotoItem> photos = List.of(_state.photos)
        ..insert(itemIndex, item);
      _set(_state.copyWith(photos: photos));
      _failAction(error);
    } on Object {
      if (_disposed) return;
      final List<ListingPhotoItem> photos = List.of(_state.photos)
        ..insert(itemIndex, item);
      _set(
        _state.copyWith(
          photos: photos,
          actionErrorMessage: 'Something went wrong. Please try again.',
          actionFeedbackListingId: listingId,
        ),
      );
    }
  }

  /// Reorders two items in the composer by index.
  ///
  /// This is client-side only for this phase: there is no photo-reorder
  /// endpoint, so the new order is reflected on screen immediately but is not
  /// persisted to the server until a future phase adds one. New uploads still
  /// append to the stored set server-side in the order they are sent.
  void reorderPhotos(int oldIndex, int newIndex) {
    if (_state.isActioning) return;
    if (oldIndex < 0 || oldIndex >= _state.photos.length) return;
    if (newIndex < 0 || newIndex >= _state.photos.length) return;
    if (oldIndex == newIndex) return;
    final List<ListingPhotoItem> photos = List.of(_state.photos);
    final ListingPhotoItem moved = photos.removeAt(oldIndex);
    photos.insert(newIndex, moved);
    _set(_state.copyWith(photos: photos));
  }

  /// Uploads every locally-picked photo for the listing being edited.
  ///
  /// Files are sent in one `multipart/form-data` request as the `photos` array,
  /// in composer order. Both `pending` and previously `failed` items are
  /// included, so a retry resends the batch that failed rather than only the
  /// photos that were never attempted. Each item shows an upload indicator while
  /// the request is in flight. On success the composer is rebuilt from the URLs
  /// the server served, so client and server agree.
  ///
  /// Returns `true` only when the server stored every file. On failure the items
  /// are marked `failed`, [SellerListingState.actionListingId] is preserved so
  /// [retryFailedPhotos] can still reach the listing, and this returns `false`;
  /// the caller must not report success or close the form.
  Future<bool> uploadComposerPhotos(int listingId) async {
    if (_state.isActioning) return false;
    final List<ListingPhotoItem> pending = _state.photos
        .where(
          (ListingPhotoItem p) =>
              p.status == ListingPhotoStatus.pending ||
              p.status == ListingPhotoStatus.failed,
        )
        .toList(growable: false);
    if (pending.isEmpty) return false;

    _beginAction(SellerListingAction.uploadingPhotos, listingId: listingId);

    try {
      final List<XFile> files = pending
          .map((ListingPhotoItem item) => item.file!)
          .toList(growable: false);

      final Listing updated = await _repository.uploadPhotos(
        listingId: listingId,
        files: files,
        onProgress: (int sent, int total) {
          if (_disposed) return;
          final double progress = total == 0 ? 0.0 : sent / total;
          _set(
            _state.copyWith(
              photos: _state.photos
                  .map((ListingPhotoItem p) {
                    if (p.status != ListingPhotoStatus.pending &&
                        p.status != ListingPhotoStatus.failed) {
                      return p;
                    }
                    return ListingPhotoItem(
                      id: p.id,
                      status: ListingPhotoStatus.uploading,
                      file: p.file,
                      url: p.url,
                      progress: progress,
                      error: p.error,
                    );
                  })
                  .toList(growable: false),
            ),
          );
        },
      );

      if (_disposed) return false;
      _endAction(message: 'Photos uploaded.');
      _set(
        _state.copyWith(
          actionListingId: listingId,
          photos: updated.photos
              .map((String url) => ListingPhotoItem.uploaded(url))
              .toList(growable: false),
        ),
      );
      return true;
    } on ApiException catch (error) {
      if (_disposed) return false;
      _set(_state.copyWith(photos: _markUploadsFailed(error.message)));
      _failAction(error, keepActionListingId: true);
      return false;
    } on Object {
      if (_disposed) return false;
      _set(
        _state.copyWith(
          photos: _markUploadsFailed('Upload failed. Please try again.'),
          action: SellerListingAction.none,
          actionListingId: listingId,
          actionErrorMessage: 'Something went wrong. Please try again.',
          actionFeedbackListingId: listingId,
        ),
      );
      return false;
    }
  }

  /// Retries the photos that failed for the listing currently open.
  ///
  /// Returns `false` when there is no listing to attach them to, or when the
  /// retry fails; the caller stays on the form in either case.
  Future<bool> retryFailedPhotos() async {
    final int? listingId = _state.actionListingId;
    if (listingId == null) return false;
    return uploadComposerPhotos(listingId);
  }

  /// Rebuilds the composer with every in-flight item marked `failed`.
  List<ListingPhotoItem> _markUploadsFailed(String message) {
    return _state.photos
        .map((ListingPhotoItem p) {
          if (p.status == ListingPhotoStatus.pending ||
              p.status == ListingPhotoStatus.uploading) {
            return ListingPhotoItem(
              id: p.id,
              status: ListingPhotoStatus.failed,
              file: p.file,
              url: p.url,
              progress: null,
              error: message,
            );
          }
          return p;
        })
        .toList(growable: false);
  }

  /// Discards a form-level message so a retry starts clean.
  void clearActionMessage() {
    if (_state.actionErrorMessage == null &&
        _state.conflictMessage == null &&
        _state.actionMessage == null &&
        _state.validationErrors.isEmpty) {
      return;
    }
    _set(
      _state.copyWith(
        clearActionError: true,
        clearActionFeedbackListingId: true,
        clearConflict: true,
        clearActionMessage: true,
        validationErrors: const <String, List<String>>{},
      ),
    );
  }

  /// Whether a listing can be edited right now.
  ///
  /// Mirrors the server rule ([D-24]: `draft` and `active`), so the Edit action
  /// is not offered for a listing that would answer `409`. A `pending` listing is
  /// with an administrator; changing it mid-review is not the seller's call.
  static bool canEdit(Listing listing) =>
      listing.status == ListingStatus.draft ||
      listing.status == ListingStatus.active;

  /// Whether a listing can be submitted for review right now.
  ///
  /// Only a `draft`. There is no reverse transition, so a listing that has been
  /// submitted cannot be recalled by the seller.
  static bool canSubmit(Listing listing) =>
      listing.status == ListingStatus.draft;

  /// Whether a listing can be marked as sold right now.
  ///
  /// Only an `active` listing. The transition is one-way and terminal: no new
  /// transactions can be created against a sold listing.
  static bool canMarkSold(Listing? listing) =>
      listing?.status == ListingStatus.active &&
      !listing!.inventoryReconciliationRequired;

  /// Only an active listing may be voluntarily hidden by its seller.
  static bool canDeactivate(Listing? listing) =>
      listing?.status == ListingStatus.active;

  /// The backend-provided eligibility flag distinguishes a seller's own
  /// withdrawal from rejection/admin moderation and validates current stock.
  static bool canReactivate(Listing? listing) =>
      listing?.status == ListingStatus.inactive &&
      listing!.sellerCanReactivate &&
      !listing.inventoryReconciliationRequired &&
      (listing.availableQuantity ?? listing.quantity) > 0;

  /// Whether the listing has the photo DEC-03 requires before submission.
  ///
  /// A draft may have none; a listing may not enter review without one stored
  /// photo. The client mirrors that rule so the submit action is not offered
  /// when the server would refuse it, while the server remains the authority.
  static bool hasSubmissionPhotos(Listing listing) => listing.photos.isNotEmpty;

  /// Whether a listing can be deleted right now.
  ///
  /// A draft or inactive listing the server marks as having no transaction
  /// history, active reservation, or inventory-reconciliation hold.
  static bool canDelete(Listing listing) =>
      (listing.status == ListingStatus.draft ||
          listing.status == ListingStatus.inactive) &&
      listing.sellerCanDelete != false;

  void _scheduleSearch() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(searchDebounce, () {
      _searchDebounce = null;
      // Fire-and-forget: the state carries the outcome, and a failure must not
      // become an unhandled async error.
      unawaited(_loadFirstPage());
    });
  }

  /// A stable string for the query a first-page request would send.
  String get _firstPageQuery =>
      '${_state.statusFilter?.value ?? ''}|${_state.searchText}|1';

  Future<void> _loadFirstPage({bool keepResults = false}) async {
    _searchDebounce?.cancel();
    _searchDebounce = null;

    final int generation = ++_generation;
    final String query = _firstPageQuery;
    _inFlightFirstPageQuery = query;

    _set(
      _state.copyWith(
        status: keepResults
            ? SellerListingStatus.refreshing
            : SellerListingStatus.loading,
        clearListings: !keepResults,
        clearError: true,
        clearLoadMoreError: true,
        clearRefreshError: true,
      ),
    );

    try {
      final MarketplacePage page = await _repository.listMine(
        statusFilter: _state.statusFilter?.value,
        search: _state.searchText,
        page: 1,
      );

      if (_disposed || generation != _generation) {
        return;
      }

      _inFlightFirstPageQuery = null;

      // The Active tab also carries the seller's `inactive` listings as a
      // tail section. The server's `status` filter takes a single value and
      // `inactive` has no tab of its own, so when this tab is unsearched the
      // client fetches page 1 of `inactive` and appends it. The tail is a
      // display concern only: the state's pagination stays the active query's
      // own, so `loadMore` pages the active set and the tail is fetched once
      // and only up front.
      List<Listing> listings = page.listings;
      if (_state.statusFilter == ListingStatus.active &&
          _state.searchText.trim().isEmpty) {
        final MarketplacePage inactiveTail = await _repository.listMine(
          statusFilter: ListingStatus.inactive.value,
          page: 1,
        );
        if (_disposed || generation != _generation) {
          return;
        }
        _inFlightFirstPageQuery = null;
        final Set<int> seen = <int>{
          for (final Listing listing in listings) listing.id,
        };
        listings = <Listing>[
          ...listings,
          for (final Listing listing in inactiveTail.listings)
            if (seen.add(listing.id)) listing,
        ];
      }

      _set(
        _state.copyWith(
          status: SellerListingStatus.ready,
          listings: listings,
          pagination: page.pagination,
        ),
      );
    } on ApiException catch (error) {
      if (_disposed || generation != _generation) {
        return;
      }
      _inFlightFirstPageQuery = null;
      _set(
        keepResults
            ? _state.copyWith(
                status: SellerListingStatus.ready,
                refreshErrorMessage: error.message,
              )
            : _state.copyWith(
                status: SellerListingStatus.failed,
                errorMessage: error.message,
              ),
      );
    } on Object {
      if (_disposed || generation != _generation) {
        return;
      }
      _inFlightFirstPageQuery = null;
      _set(
        keepResults
            ? _state.copyWith(
                status: SellerListingStatus.ready,
                refreshErrorMessage: 'Something went wrong. Please try again.',
              )
            : _state.copyWith(
                status: SellerListingStatus.failed,
                errorMessage: 'Something went wrong. Please try again.',
              ),
      );
    } finally {
      _backgroundRefresh.settled();
    }
  }

  /// Event-driven refreshes. [refresh] keeps the listings on screen; this
  /// makes sure a decision arriving during a load is answered afterwards.
  late final RefreshCoalescer _backgroundRefresh = RefreshCoalescer(
    refresh,
    isBusy: () =>
        _state.status == SellerListingStatus.loading ||
        _state.status == SellerListingStatus.refreshing,
  );

  /// Refreshes after a listing decision or a reconnect without dropping a
  /// request that arrives while a load is in flight. Listings that were never
  /// loaded are left alone: they load when My Listings is opened, and a buyer
  /// (who has no seller listings) never spends a request on them.
  void refreshInBackground() {
    if (_state.status == SellerListingStatus.initial) {
      return;
    }
    _backgroundRefresh.request();
  }

  /// Swaps one listing in place, keeping the list's order and length.
  void _replaceListing(Listing updated) {
    _set(
      _state.copyWith(
        listings: _state.listings
            .map(
              (Listing listing) => listing.id == updated.id ? updated : listing,
            )
            .toList(growable: false),
      ),
    );
  }

  void _beginAction(
    SellerListingAction action, {
    int? listingId,
    bool clearActionListingId = false,
  }) {
    _set(
      _state.copyWith(
        action: action,
        actionListingId: listingId,
        clearActionListingId: clearActionListingId || listingId == null,
        clearActionError: true,
        clearActionFeedbackListingId: true,
        clearConflict: true,
        clearActionMessage: true,
        clearPriceSuggestion: true,
        validationErrors: const <String, List<String>>{},
      ),
    );
  }

  /// Converts a structured API refusal into the form's suggestion result.
  ///
  /// A price-suggestion `422` carries top-level `status`, `warnings` and
  /// `reason_codes` rather than Laravel field errors. [ApiException.details]
  /// preserves that body so the form can distinguish `withheld` from `invalid`,
  /// and a `503` can remain visibly retryable.
  PriceSuggestionResult _suggestionErrorFrom(ApiException error) {
    final Map<String, dynamic> details = error.details;
    final Object? serverStatus = details['status'];
    final Object? serverMessage = details['message'];
    final List<String> warnings = _stringList(details['warnings']);
    final List<String> reasonCodes = _stringList(details['reason_codes']);

    final PriceSuggestionOutcome outcome = switch (serverStatus) {
      'withheld' => PriceSuggestionOutcome.withheld,
      'invalid' => PriceSuggestionOutcome.invalid,
      'unavailable' => PriceSuggestionOutcome.unavailable,
      'error' => PriceSuggestionOutcome.error,
      _ when error.kind == ApiErrorKind.validation =>
        PriceSuggestionOutcome.invalid,
      _ => PriceSuggestionOutcome.error,
    };

    return PriceSuggestionResult(
      outcome: outcome,
      message: serverMessage is String && serverMessage.trim().isNotEmpty
          ? serverMessage
          : error.message,
      warnings: warnings,
      reasonCodes: reasonCodes,
    );
  }

  static List<String> _stringList(Object? value) {
    if (value is! List) {
      return const <String>[];
    }
    return value.whereType<String>().toList(growable: false);
  }

  void _endAction({required String message}) {
    _set(
      _state.copyWith(
        action: SellerListingAction.none,
        clearActionListingId: true,
        actionMessage: message,
        actionFeedbackListingId: _state.actionListingId,
      ),
    );
  }

  /// Routes an [ApiException] to the right slot for what it *is*.
  ///
  /// [reloadAfterConflict] is set for actions where a `409` means the server's
  /// view has moved on from the screen's — a listing already submitted, or one
  /// that has since been approved. The list is re-read so the row settles on the
  /// truth rather than on a status the client still believes.
  void _failAction(
    ApiException error, {
    bool reloadAfterConflict = false,
    bool keepActionListingId = false,
  }) {
    if (error.kind == ApiErrorKind.conflict) {
      _set(
        _state.copyWith(
          action: SellerListingAction.none,
          clearActionListingId: !keepActionListingId,
          conflictMessage: error.message,
          actionFeedbackListingId: _state.actionListingId,
        ),
      );
      if (reloadAfterConflict) {
        unawaited(refresh());
      }
      return;
    }

    if (error.kind == ApiErrorKind.validation) {
      _set(
        _state.copyWith(
          action: SellerListingAction.none,
          clearActionListingId: !keepActionListingId,
          actionErrorMessage: error.message,
          actionFeedbackListingId: _state.actionListingId,
          validationErrors: error.validationErrors,
        ),
      );
      return;
    }

    _set(
      _state.copyWith(
        action: SellerListingAction.none,
        clearActionListingId: !keepActionListingId,
        actionErrorMessage: error.message,
        actionFeedbackListingId: _state.actionListingId,
      ),
    );
  }

  void _set(SellerListingState next) {
    if (_disposed) {
      return;
    }
    _state = next;
    notifyListeners();
  }

  /// An approval/rejection notification reloads the seller's own listings so
  /// `pending` reflects the decision. Scoped to the `listing` notification type.
  void _onRealtimeEvent(RealtimeEvent event) {
    if (event.name == 'notification.created' &&
        event.data['type'] == 'listing') {
      refreshInBackground();
    }
  }

  @override
  void dispose() {
    _backgroundRefresh.dispose();
    _realtimeSubscription?.cancel();
    _realtimeSubscription = null;
    _disposed = true;
    _searchDebounce?.cancel();
    _searchDebounce = null;
    super.dispose();
  }
}
