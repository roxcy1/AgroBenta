# Mobile — AI Agent Instructions

## Scope

This file applies **only** to `mobile/`.

The mobile application is a Flutter/Dart client for the AgroBenta Laravel API.
It is the customer-facing application: buyers, sellers, and seller verification.

**There is no admin mobile application.** Administrative functions stay in the
React Admin Web at `frontend/`. Do not port them, and do not add admin routes,
admin screens, or admin API calls to this app.

Inspect existing code before making changes. Follow the architecture, naming and
UI patterns already established here.

---

## Source-of-truth order

When rules appear to conflict, resolve in this order:

1. Root `AGENTS.md`
2. Root `DESIGN.md` (visual identity and brand)
3. **The capstone manuscript** (final document, PDF outside the repository) as
   restated in `docs/AGROBENTA_FUNCTIONAL_DOCUMENTATION.md`. The manuscript's
   prototype screens are part of it.
4. Backend API implementation and contracts (`backend/routes/api.php`,
   controllers, requests, resources, services, repositories, models,
   migrations) — the actual behaviour wins over any assumption
5. This file
6. `mobile/DESIGN.md` (mobile-specific visual rules only)
7. Existing Flutter code in `mobile/`

Consequences:

* **Business rules** come from the manuscript, as restated in
  `docs/AGROBENTA_FUNCTIONAL_DOCUMENTATION.md`. Where it is silent or lists the
  point as open (§13 there), **stop and report** — do not invent a rule. Do not
  edit that document to match the code; see `docs/AGENTS.md`.
* **API behaviour** must match the actual Laravel implementation, not a
  document describing it.
* **Mobile visual rules** govern only this app's UI. They never override the
  brand identity in the root `DESIGN.md`.
* Never change a higher-level rule to make implementation easier.

---

## A. Architecture

Flutter, feature-oriented. The layering is fixed and the dependency direction
is one-way:

```text
widgets / screens        (UI only — no business logic, no HTTP)
        ↓
state / controllers      (presentation logic for a feature)
        ↓
repositories             (orchestration; the mobile analogue of a Service)
        ↓
services                 (API calls, one per backend concern)
        ↓
ApiClient                (transport only)
```

```text
lib/
├── core/
│   ├── config/          AppConfig — build-time configuration, base URL
│   ├── constants/       transport constants (headers, timeouts, storage keys)
│   ├── layout/          breakpoints, content widths, adaptive grid/gallery sizing
│   ├── network/         ApiClient, ApiException
│   ├── storage/         TokenStore (interface) + TokenStorage (keystore)
│   ├── theme/           AppColors, AppSpacing, AppTheme
│   └── utils/           json_utils and other pure helpers
│
├── models/              data classes mirroring Laravel API Resources
├── services/            thin API surface per backend concern
├── repositories/        feature orchestration over services
├── features/            one folder per feature (see below)
├── widgets/             shared, reusable widgets
└── main.dart            composition root
```

`features/` folders are created **when the feature is built**, not in advance.
An empty `features/auth/` directory is not a plan; it is noise.

### Rules

* Separate UI, state, services/repositories, models and API communication.
  Do not collapse these layers to save a file.
* **No business logic in widgets.** A `build` method assembles widgets. It does
  not parse JSON, format money, decide permissions, or call the API.
* Reusable widgets go in `lib/widgets/` only once a second feature actually
  needs them. Do not pre-build a component library.
* Models mirror Laravel API Resources exactly. A model that invents a field the
  backend does not send is a bug.
* Keep `ApiClient` ignorant of endpoints. It transports; it does not know what
  a listing is.
* Follow the backend's own layering discipline (Controller → Request → Service
  → Repository → Resource) rather than inventing a Flutter-specific equivalent
  of it. On the client the useful cut is: widget → repository/service → model →
  HTTP.
* Compose long-lived dependencies in `main.dart` only.

---

## B. API

**The Laravel REST API in `backend/` is the source of truth.**

* **Do not invent endpoints.**
* **Do not invent response fields.**
* Use the existing API contracts. Read the controller and the Resource before
  writing a model.
* Never hard-code a URL. All base URLs resolve through `AppConfig`.
* All HTTP goes through `ApiClient`. Do not create a second client, and do not
  call `dart:io` or `package:http` directly from a feature.
* Token handling is centralised in `ApiClient` + `TokenStore`. Do not add
  per-request token logic.

### Response envelope

Controllers return:

```json
{ "success": true, "message": "...", "data": { } }
```

`ApiClient` unwraps `data`, so feature code never writes `json['data']`. See
`lib/models/api_envelope.dart`.

### Conventions that will bite you if you ignore them

These are verified against the Laravel implementation. Follow them.

| Concern | Reality | Consequence |
|---|---|---|
| Money | `decimal` columns serialised as **strings** (`asking_price`, `total_amount`) | Keep as `String` in the model. Format at the edge. Never `int`/`double` round-trip in the model. |
| Dates | ISO-8601 UTC strings | Parse once in `fromJson`, via `readDateTime`. |
| Nullable columns | Present as `null`, not absent | Model as `T?`, not optional `T?`. |
| Enums | Lowercase string values from PHP backed enums | Match exactly: `role` `user`/`admin`; `seller_capability` `buyer`/`seller`; verification `submitted`/`pending_review`/`approved`/`rejected`; listing `draft`/`pending`/`active`/`sold`/`inactive`; transaction `pending`/`completed`/`cancelled`. |
| Pagination | **Not** Laravel's `LengthAwarePaginator`. A hand-rolled `pagination` object: `{current_page, last_page, per_page, total}` | Use `lib/models/pagination.dart`. |
| List keys | Endpoint-specific: `listings`, `users`, `transactions`, `verifications`, `activities` | Parse per endpoint. Do not generalise. |
| Identifiers | Auto-increment ints — **except** `notifications.id`, a UUID string | Do not route notification ids through `readInt`. |
| Errors | `422` carries per-field `errors` | Read via `ApiException.validationErrors`. |

`lib/core/utils/json_utils.dart` exists so this parsing happens one way. Use it
instead of hand-rolling casts.

### Security requirements — BINDING

These are approved requirements, not suggestions. Full text in
`docs/AGROBENTA_FUNCTIONAL_DOCUMENTATION.md` §10; contract view in
`docs/MOBILE_API_CONTRACT_PROPOSAL.md` §4.5 and §6.2.

**The client must never send these fields.** The server rejects them with `422`;
sending one is a client bug, and "the server ignores it" is not an excuse.

| Field | Why it must never be sent |
|---|---|
| `seller_capability` | Server-side only. Sending `"seller"` is an attempt to bypass seller verification. |
| `is_verified` | Server-derived display flag; the client never sets or modifies administrator approval. |
| `role` | Server-side only. |
| `seller_id` (listings) | Ownership is the authenticated user. |
| `buyer_id` / `seller_id` (transactions) | Derived server-side. |
| `sender_id` (messages) | The authenticated user. |
| `total_amount` | Server-computed from the listing. |
| `status` (listings) | **Not settable by a seller at all** — see "Listing publication" below. |

Build request bodies from an **explicit allow-list** of fields, never by passing
a whole form map through. A field added to a model on the server must not
silently become client-settable.

**Seller capability comes from `GET /auth/me` and from the verification flow
only.** The client renders "Become a Seller" from
`seller_capability == 'buyer'` and never sets it.

### Listing publication

Lifecycle: `draft → pending → active → sold`, plus `pending → inactive` and
`active → inactive`. A seller **cannot** set `active` directly. A seller may
voluntarily deactivate their own active listing and later reactivate only that
same seller-deactivated listing when the backend reports eligibility and
reconciled available inventory. Sold listings remain terminal. Only an admin
may restore an admin-deactivated listing after resolving the moderation issue.

| Status | Buyer marketplace | Own listings screen |
|---|---|---|
| `draft` | hidden | visible |
| `pending` | hidden | visible — "awaiting review" |
| `active` | **visible** | visible |
| `sold` | not listed | visible |
| `inactive` | hidden | visible |

* Creating a listing produces `draft`. **The app sends no `status`.**
* Submission is a **separate action** (`POST /seller/listings/{id}/submit`),
  not a field. Show "Submit for review" on a `draft`.
* "Awaiting review" is the label for `pending`. Do not show a draft or pending
  listing as purchasable.
* Only `active` listings show a "contact seller" / "buy" affordance.
* A rejected listing becomes `inactive` and cannot be seller-reactivated.
  `seller_can_reactivate` is supplied only on the owner's listing projection;
  never infer reactivation eligibility from status alone.
* Permanent deletion is only for eligible draft/inactive listings without any
  transaction history, active reservations, or inventory reconciliation
  requirement. Transaction history must be retained. There is no deletion
  request or archive workflow.
* Photos: the API exposes them; the **database schema does not change** to make
  that happen.

### Resources are not shared with the Admin Web

**Do not expect seller email addresses.** Marketplace listing responses carry
only marketplace-appropriate seller fields (id, display name). The Admin Web
resources are admin-oriented and are not reused for mobile.

If a model needs a seller email, that is a bug in the contract, not a missing
field on the client. Do not add a field to a mobile model that the mobile API
does not send.

---

## C. Authentication

* **Laravel Sanctum personal access tokens.**
* Send `Authorization: Bearer <token>`. `ApiClient` does this for you.
* Preserve the existing backend authentication. Do not weaken or bypass it.
* **Do not introduce Firebase Authentication.**
* **Do not create a second authentication system.** No OAuth layer, no custom
  token format, no client-side session authority.
* Tokens are stored in the platform keystore via `flutter_secure_storage`
  (`TokenStorage`). Do **not** move the token to `shared_preferences` — that is
  unencrypted storage for a bearer credential.
* The Admin Web keeps its token in `localStorage`. Do not copy that. It is
  acceptable for a browser tab; it is not acceptable on a user's phone.
* A `401` clears the stored token in `ApiClient` only if it is still the token
  used by that request; a delayed response from an old session must not clear a
  newly authenticated user's token. Treat
  `ApiException.requiresReauthentication` as the signal to return to the
  sign-in flow. Do not retry a request with a revoked token.
* Sanctum tokens currently have **no expiry** and there is no refresh flow.
  See GAP-15. Do not invent a client-side expiry policy without agreement.

---

## D. Single-account model

There is **one** account per person. The account does not change when the user
becomes a seller.

```text
registration ──> buyer                (seller_capability = 'buyer')
                     │
                     │ "Become a Seller"
                     ▼
              seller verification     (status = submitted)
                     │
              admin reviews
                     ▼
              approved ──> seller     (seller_capability = 'seller')
```

Every registered user starts as a **buyer**.

A user may choose to **Become a Seller** by submitting seller verification.
Verification states, exactly as implemented in
`backend/app/Enums/SellerVerificationStatus.php`:

| State | Meaning |
|---|---|
| `submitted` | Submitted by the user, not yet picked up |
| `pending_review` | Under admin review |
| `approved` | Approved — seller capabilities are granted |
| `rejected` | Rejected — `admin_note` explains why |

**Only an approved seller has seller capabilities.** The backend flips
`seller_capability` to `seller` on approval
(`AdminSellerVerificationService`). The mobile app reflects that state; it does
not grant capabilities itself.

**A user cannot become a seller by editing their own account.** The app never
sends `seller_capability` or `role` in any request. The only path to seller
capability is: submit verification → admin approves → the server sets the field.
`PATCH /profile` rejects both fields.

### Never do this

* Do not create a separate buyer account and a separate seller account.
* Do not treat being a seller as a different login, a different token, or a
  different user id.
* Do not let **Seller Mode / Buyer Mode** grant anything. The Account Mode
  switch (manuscript Figure 20; functional documentation §2.7) is a **view**
  switch only: Seller Mode is offered only when the server reports
  `seller_capability = seller`, switching sends no request that changes `role`
  or `seller_capability`, and the last selected mode is persisted separately
  for each authenticated user ID. The preference is retained on logout but is
  restored only for that same user and only while Seller Mode remains allowed.
* Do not let the client decide what a seller may do. The server decides; the
  client renders the consequence.

`seller_capability` is not a UI-only flag. Gate seller UI on it, and expect the
server to reject seller actions from a non-approved seller regardless.

### Account Mode shells

`AccountModeShell` replaces the whole signed-in destination when the mode
changes; it does not push another screen. It guards Seller Mode both ways: the
controller refuses to select it without server-granted seller capability, and
the shell falls back to `BuyerShell` if the selected mode and capability
disagree. Signing out, changing accounts or losing capability clears the mode.

Both shells frame their tabs with `AdaptiveNavigationScaffold`
(`lib/widgets/`): the bottom navigation bar below 600dp, a side
`NavigationRail` from 600dp (tablets, landscape, wide split-screen panes), with
the same destinations, order, badges and selection. Switching between the two
keeps every tab's state. Screens size themselves from their own constraints
through `lib/core/layout/adaptive_layout.dart`, never from the device type;
`mobile/DESIGN.md` §37 has the rules. A responsive change is checked with
`test/support/responsive_viewports.dart` and
`test/features/account_mode/responsive_shell_matrix_test.dart`: phones,
landscape, split screen and tablets, the keyboard open in portrait and
landscape, and 1.3× and 2× text, with the real app font. They fail on any
layout error and on text cut off without an ellipsis (`clippedText`).
`test/features/account_mode/tablet_layout_test.dart` and the tablet tests in the
transaction, listing and seller-listing suites check that tablets use the
width beside the rail (744, 820, 1024, 1180 and 1366dp) and arrange sections
in columns, while phones keep their stacked layout. This is automated viewport
validation, not a substitute for checking on a device.

* **BuyerShell** keeps Home, Browse, Messages, Transactions, Profile. Its
  Transactions screen is **My Purchases** and sends `role=buyer`. Buyer Mode
  exposes **no listing management**: Buyer Home has no My Listings card or
  Manage Listings shortcut, even when the account is seller-capable. A seller
  who wants to manage listings switches to Seller Mode.
* **SellerShell** has Home, My Listings, Messages, Transactions, Profile. Its
  Transactions screen is **My Sales** and sends `role=seller`. My Listings is a
  real tab here, and Seller Home's dashboard links to it; listing management is
  available in Seller Mode only.
* **Seller Home** is the seller landing and token-scoped summary: the header
  (logo, a "Seller Mode" badge, greeting, notification bell, Profile avatar),
  a Business Overview of four separate metric cards (Active Listings,
  Inquiries, Ongoing Transactions, Completed Sales), an Add listing action
  card, **Needs Your Attention** and **Recent Activity**. The counts come from
  `GET /seller/dashboard`: Ongoing is `transactions.pending` and Completed
  Sales is `transactions.completed`, the server's count of completed
  transactions. No revenue, conversion or other fabricated metric is shown, and
  `transactions.total` (all transaction records) is not displayed as sales.
  Needs Your Attention previews at most **2** inquiries with `can_make_offer`
  (the only actionable item the API exposes) and shows "You're all caught up"
  when there are none; its count covers every loaded actionable inquiry, shown
  as "N+" when the inbox has more pages. Recent Activity previews at most **3**
  events, newest first, and shows "No recent activity" when empty; See All
  opens the full history. Raw status tokens in activity text (e.g.
  `picked_up`) are shown with the app's labels. The first load shows a
  skeleton in the final layout; refreshes (pull-to-refresh or real-time) keep
  the content on screen, and the loading-to-content fade is skipped under
  reduced motion. Four metrics sit in one row from a 520dp content width
  (tablet, web), two per row on phones. Received
  Inquiries is a pushed screen, not a sixth tab, and shows the seller's own
  `GET /seller/inquiries` records. The list is read-only in this phase;
  responding to or re-statusing an inquiry remains unavailable (GAP-19).

---

## E. Backend safety

* **Never bypass authorization.** Do not add a client-side shortcut that assumes
  the server will not check.
* A seller may manage **only their own listings**. Scope every seller listing
  request by the authenticated user. Never trust a `seller_id` supplied by the
  device.
* Administrative functions remain in the Admin Web. Admin endpoints live under
  `/api/admin/*` and are guarded by the `admin` middleware. **This app must not
  call them.**
* Do not create an admin mobile app, an admin role check, or an admin screen.
* Do not modify the backend without explicit approval. If mobile needs something
  the API does not provide, record it in the **API Gap register** below and
  stop. Do not implement it in the backend to unblock yourself.
* Never commit secrets, API keys or tokens. Base URLs are configuration, not
  secrets, but still belong in `--dart-define`, not in source.

---

## F. Development

* Reuse what exists before adding. This project is new, but it will not stay
  that way — check for an existing widget, service or model first.
* Avoid duplicate architecture. Two API clients, two token stores, or two
  pagination models in one app is a defect.
* Avoid unnecessary dependencies. Before adding a package, confirm the platform
  or Flutter SDK cannot do it, and be able to say what it is for.
* Validate before reporting completion:

  ```sh
  flutter pub get
  flutter analyze          # must be clean
  flutter test             # must pass
  flutter build apk --debug
  ```

* Write tests where they earn their keep. Priority order:
  1. model `fromJson` against the real Resource shape,
  2. service request shape (method, path, body, query),
  3. widget behaviour for reusable widgets.
* Do not weaken a test to make it pass.
* Do not use `print` for diagnostics; use `debugPrint` or a logger.
* Do not commit build output. `mobile/.gitignore` already covers it.
* Keep documentation accurate. If behaviour, setup, commands or architecture
  change, update this file, `mobile/DESIGN.md` or the gap register.

### Current dependencies

| Package | Why it exists | Do not replace with |
|---|---|---|
| `http` | The single HTTP layer behind `ApiClient`. Chosen over `dio` to keep the dependency surface minimal; the one thing `dio` gave us — interceptors — is handled inside `ApiClient`. | A second client, or raw `dart:io`. |
| `flutter_secure_storage` | Sanctum bearer token in the Android Keystore / iOS Keychain. | `shared_preferences` (unencrypted). |
| `flutter_lints` | Analyzer baseline, via `analysis_options.yaml`. | — |
| `intl` | Peso, date and relative-date formatting in `AppFormatters`, added in M2 as the first screen that displays money. `main()` calls `initializeDateFormatting('en_PH')` before the first frame; **any locale other than `en_US` must be initialised or `DateFormat` throws**, and `test/flutter_test_config.dart` does the equivalent for the suite. | Hand-rolled month names or a second date library. |
| `font_awesome_flutter` | The Google brand mark on the registration and login screens' "Continue with Google" button (Facebook was removed, MS-11). Material has no Google glyph and the project ships no brand assets, so `FaIcon(FontAwesomeIcons.google/facebook)` is the only accurate source. Pin `^11.0.0`: earlier 10.x versions extend `IconData`, which this SDK declares `final`, and fail to compile. | A hand-drawn `CustomPainter`, an SVG asset, or a second icon-font package. |
| `google_sign_in` | Android Google sign-in: obtains the ID token sent to `POST /api/auth/google`, behind `GoogleSignInService`. | A WebView OAuth flow, or a client secret in the app. |
| `firebase_core`, `firebase_messaging` | Android push notifications (MS-15): the FCM registration token sent to `POST /api/devices`, and opening the Notifications screen from a tapped push, behind `PushMessaging` (`lib/core/push/`). Firebase is configured by the committed `android/app/google-services.json` through the Google Services Gradle plugin; no options file is generated. Held on `firebase_messaging` 16.x: 17.0 deprecates the registration-token API the backend's FCM HTTP v1 send targets. This is push only — **not** Firebase Authentication (§C). | `flutter_local_notifications` (a push received in the foreground is not shown; Reverb already updates the open app), or a second messaging SDK. |
| `google_sign_in_ios` | Not used directly; a version pin only. `google_sign_in`'s iOS implementation is held at `<6.4.0` because 6.4.0 needs Flutter 3.47, above the documented Flutter 3.44.4. Remove the pin when the documented toolchain moves to 3.47+. | — |
| `package_info_plus` | The installed version and build number for Profile → App Update, behind `InstalledApp` (`lib/core/platform/installed_app.dart`). Flutter has no SDK API for the app's own version. | Hard-coding the version, or a `--dart-define` that can drift from `pubspec.yaml`. |
| `url_launcher` | Opens the update APK's HTTPS download in the phone's browser, behind `ExternalLinkOpener`; Android's installer takes over from there. Chosen over in-app download + install, which would need `REQUEST_INSTALL_PACKAGES`. | An in-app APK downloader/installer package. |
| `cupertino_icons` | Scaffold default. Currently unused by app code; remove it if it stays unused when real iOS-styled widgets land. | — |

**Deliberately not added** in M0, and the phase that should justify each:
state management (M1+), routing (`go_router`, M1), `intl` for peso/date
formatting (first screen that displays money — added in M2), image handling
(marketplace), location, database, Firebase. Adding any of these early is scope
creep.

**Image handling is still not a dependency.** GAP-06 has no URL scheme, so
`ListingPhoto` uses the SDK's `Image.network` and only for a value that is
already an absolute `http`/`https` URL; anything else is a placeholder. There is
nothing to cache or manage until photos are actually fetchable, so
`cached_network_image` is not justified yet.

---

## G. Local development

The backend runs in Docker. Laravel is served by Nginx on
**`http://localhost:8001`**, API under `/api`.

### The Android address rule

**The default Android target is a physical device → the machine's LAN IP.**

A real phone cannot reach the host through the emulator loopback alias
`10.0.2.2` (that address exists only inside an Android emulator). The emulator
sits behind a virtual network bridge, so `localhost` inside it is the emulator
itself, not your development machine.

| Where the app runs | Base URL to use |
|---|---|
| Android — physical device (same Wi-Fi) | `http://<your-lan-ip>:8001/api` (**the default**) |
| Android — emulator | `http://10.0.2.2:8001/api` (opt in with `ANDROID_RUN_TARGET=emulator`) |
| iOS simulator | `http://localhost:8001/api` |
| Chrome / Edge (Flutter Web) | `http://localhost:8001/api` (already the default) |
| Staging / production | `https://…/api` |

`AppConfig.apiBaseUrl` already resolves this per platform. The address in
`<your-lan-ip>` is this development machine's LAN IP
(flagged `CHANGE_THIS_DEV_LAN_IP`); update it if the machine's IP ever changes.

### Never scatter URLs

`AppConfig` is the only place a base URL is defined. Choose the Android target
and override per build:

```sh
# Physical device (default, no flag needed)
flutter run

# Android emulator — explicit opt-in to the 10.0.2.2 host alias
flutter run --dart-define=ANDROID_RUN_TARGET=emulator

# Point anywhere explicitly
flutter run --dart-define=API_BASE_URL=https://api.staging.example.test/api
```

`API_BASE_URL` is the single canonical name for the URL. `ANDROID_RUN_TARGET`
only chooses between the two built-in Android defaults and must be `emulator`
to yield the host alias; any other value is a physical-device build, so a
physical build can never silently fall back to `10.0.2.2`. Do not introduce a
second spelling for `API_BASE_URL`. (The Admin Web has exactly this bug:
`lib/api.ts` reads `VITE_API_URL` while `vite-env.d.ts` declares
`VITE_API_BASE_URL`. Do not reproduce it.)

### Android cleartext traffic

Debug builds allow plain HTTP broadly via
`android/app/src/debug/res/xml/network_security_config.xml` — that is the only
reason a phone on the LAN can reach the plain-HTTP Docker stack. The main
config (`android/app/src/main/res/xml/network_security_config.xml`) stays
strict: it denies cleartext by default and permits it **only** for `10.0.2.2`,
`localhost` and `127.0.0.1`. That is a development allowance. Production must be
HTTPS. If a staging host cannot serve TLS, add it to the main config explicitly
with a comment — never flip the base config to `true`.

The main `AndroidManifest.xml` declares `android.permission.INTERNET`. The
`debug` and `profile` manifests also declare it, but those are not merged into
a release build, so the main manifest must keep it.

### Flutter Web (development target)

The repository has a configured Flutter web target: `web/` exists, `.metadata`
lists `web`, and `flutter build web` succeeds. It is a **development and
browser-verification target** — not a claim that the web build is a shipped
client, and not evidence that a browser flow has been verified.

* `backend/config/cors.php` allows `http://localhost:8080`, the default port of
  `flutter run -d chrome`. Starting the dev server on another port with
  `--web-port` requires adding that origin there too, or the browser refuses
  the response.
* `AppConfig` resolves web to `http://localhost:8001/api` from `kIsWeb`; it
  deliberately does not trust the browser's user agent.
* `web/flutter_bootstrap.js` uses the default single-view loader
  (`_flutter.loader.load()`), so Flutter renders full-page into `<body>` and
  `lib/main.dart` calls `runApp` on every platform. Do not enable
  `multiViewEnabled` without also adding each view from the bootstrap
  (`app.addView({ hostElement })`): multi-view mode creates no implicit view,
  and the page stays blank.
* Photo picking uses `image_picker`, which has web support, and local previews
  read `XFile` bytes through `LocalImagePreview` instead of `Image.file`, so the
  composer does not depend on `dart:io`.
* Token storage uses `flutter_secure_storage`'s web backend, which is browser
  storage — not the Android Keystore or iOS Keychain. Do not describe web token
  storage as equivalent to the native platforms.
* Windows and Linux desktop are **not** configured targets: there is no
  `windows/` or `linux/` runner in this repository.
* A successful build proves compilation only. Sign-in, listing submission,
  photo upload and CORS round trips still need manual browser verification
  before any flow is reported as working on web.

---

## H. Scope discipline

Implement **only** the phase you were asked for.

* Do not build a later phase's screens "while you are in there".
* Do not add a dependency for a feature that does not exist yet.
* Do not create feature folders, models or services in anticipation.
* Do not wire up navigation to screens that have not been built.
* Preserve compatibility with planned future phases, but do not build them.
* If you notice a problem outside your phase, **report it**; do not fix it
  unasked. Backend problems go in the gap register, not into a commit.

---

## API Gap register

**Resolved for M1 (auth).** The backend now exposes a mobile authentication API
behind `auth:sanctum` + `ability:mobile`:

| Endpoint | Purpose |
|---|---|
| `POST /api/auth/register` | Creates a buyer and returns a mobile token. |
| `POST /api/auth/login` | Returns a mobile token. `403` for administrators. |
| `POST /api/auth/google` | Exchanges a Google ID token (`id_token`) for a mobile token. Signs in an existing account with the same email, or creates a buyer account. `401` for a rejected token, `403` for administrators. |
| `GET /api/auth/me` | The current user, as a `UserResource`. |
| `POST /api/auth/logout` | Revokes the calling mobile token. |

Mobile tokens are issued with `createToken('mobile', ['mobile'])` and are
refused by the `admin` group, which additionally requires `ability:admin`. The
role and the seller capability are assigned by the server; the client never
sends them. See `docs/MOBILE_API_CONTRACT_PROPOSAL.md` for the agreed contract.

One contract detail to keep in mind: **`POST /api/auth/logout` returns
`{ success, message }` with no `data` key.** `ApiClient` normalises a valid
success envelope that omits `data` to `data: null`; `ApiEnvelope` itself stays
strict and still rejects a missing `success`.

**Resolved for push notifications (MS-15, Android).** One route behind
`auth:sanctum` + `ability:mobile`:

| Endpoint | Purpose |
|---|---|
| `POST /api/devices` | Registers the phone's FCM token (`token`, max 512) for the calling session. `{ success, message }` with no `data`; `user_id` is `422`. |

The registration belongs to the session's Sanctum token and is deleted with it,
so logout (and a password reset, which revokes every token) stops pushes with
no unregister call. A token re-registered by another account moves to it. The
backend pushes every stored notification from its `NotificationSent` hook on
the queue: the title, the fixed body "Open AgroBenta to see the details." and
string `data` (`notification_id`, `type`, `action`, `action_id`). The app
registers after sign-in through `PushRegistrationController`, re-registers a
refreshed token, deletes the FCM token on sign-out, and opens
`NotificationsScreen` when a push is tapped — after sign-in if the tap
launched the app. Only `main()` builds `FirebasePushMessaging`; tests and
non-Android platforms use `NoopPushMessaging`.

**Resolved for Notification Settings (phone push switches).** Two routes behind `auth:sanctum` + `ability:mobile`, resolved from the token:

| Endpoint | Purpose |
|---|---|
| `GET /api/notification-preferences` | The caller's switches: `transactions`, `messages`, `listings`, `verification`, each a boolean. All `true` until changed. |
| `PUT /api/notification-preferences` | Changes any of those four (booleans, at least one); returns all four. `user_id` is `422`. |

Profile → **Notification Settings** (`lib/features/notification_settings/`) shows one switch per category and saves each change straight away, putting the switch back with a message if the save fails. The tile opens the screen once (`_openOnce`). The server maps each stored notification `type` to a category (`transactions` → transactions, `inquiry` → messages, `listing` → listings, `seller_verification` → verification) and skips only the **FCM push** for a switched-off category; the notification is still stored and listed in the app. The switches follow the account to every phone. The screen's contents are not defined by the manuscript (functional documentation OQ-19).

**Resolved for app updates (Android).** One public route, outside the
`ability:*` groups because the public home page and a signed-out phone read it:

| Endpoint | Purpose |
|---|---|
| `GET /api/app-release` | The latest published APK: `version_name`, `version_code`, `download_url` (absolute HTTPS), `size_bytes`, `sha256`, `notes`, `published_at`; `data: null` before one is published. 60 requests a minute. |

Releases are published on the server with `php artisan app:publish-release`
(`docs/DEPLOYMENT.md`); there is no upload endpoint. Profile → **App Update**
(`lib/features/app_update/`) shows the installed version, checks when the
Profile screen opens and on tap, and offers an update only when the server's
`version_code` is **higher** than the installed build number, the same rule
Android applies. The update opens the HTTPS download in the browser; a
non-HTTPS link is never opened. Every release APK must be signed with the same
release key (`mobile/README.md`, "Release builds and app updates").

**Resolved for password recovery (MS-10).** Two public routes, for a signed-out
user:

| Endpoint | Purpose |
|---|---|
| `POST /api/auth/forgot-password` | Emails a six-digit code (`email`). The same `200` for every valid email, including unknown and administrator addresses. |
| `POST /api/auth/reset-password` | Sets a new password (`email`, `token`, `password`, `password_confirmation`) and revokes all the account's tokens. `422` for a wrong or expired code. |

Each is limited to 5 requests a minute per client (`429`). A code lasts 60
minutes and works once, and an email gets 5 attempts across all its codes in
that time. Both routes return `{ success, message }` with no `data`, so the app
shows its own wording. The flow is `ForgotPasswordScreen` →
`ResetPasswordScreen` → the sign-in form with a confirmation; there is no
session until the user signs in with the new password.

**Resolved for M2 (marketplace browse).** The backend now exposes a read-only
buyer marketplace behind the same `auth:sanctum` + `ability:mobile` guard:

| Endpoint | Purpose |
|---|---|
| `GET /api/listings` | One page of `active` listings, excluding the caller's own, with search, filters and pagination. |
| `GET /api/listings/{listing}` | One listing's detail. Answers `404` for anything not visible to the caller. |

Both accept only the query keys `search`, `livestock_type`, `breed`, `gender`,
`min_age`, `max_age`, `min_weight`, `max_weight`, `location`, `min_price`,
`max_price`, `page` and `per_page`; `per_page` is capped at 50. `status` and
`seller_id` are **prohibited** (`422`), not silently dropped. The list is
`active`-only and ordered `created_at DESC, id DESC`. It never contains the
caller's own listings: the server excludes them in SQL before paginating, so
Buyer Home and Browse need no client-side filter and `pagination.total` already
leaves them out. Seller Mode manages them through `/seller/listings`; the owner
can still open one by id, and the public seller profile still lists them. The
marketplace controller is rebuilt when the signed-in account changes, so one
account's cached page never shows for another. A non-active listing, one
owned by another seller, and one that never existed are all `404` by design, so
listing existence is not disclosed — the app renders a single "no longer
available" state for all three. `GET /admin/listings` is **not** used by the
app; it is admin-only and returns seller fields the marketplace must not expose.

#### Marketplace filters and the multi-select query format

The buyer filter is a single `ListingFilters` value held by
`MarketplaceController` and shared by the Marketplace screen, the Home category
shortcuts and the Filter Livestock dialog, so the three can never disagree. It
is built from an explicit allow-list in `MarketplaceService.browse`; nothing
outside that map reaches the request.

`livestock_type` and `breed` are **multi-select**. One selected value is sent
under the plain key, exactly as the older single-select client did; several are
sent under `key[]`, the only spelling PHP parses into an array
(`IndexListingRequest::prepareForValidation` also wraps a scalar into a
one-element array, so both shapes are accepted and a pre-multi-select client
keeps working):

```text
livestock_type=cattle
livestock_type[]=cattle&livestock_type[]=goat
breed[]=Angus&breed[]=Boer
```

The server normalises both to a list, drops empty entries, and caps the array at
the size of its own catalog — so a client cannot widen the request past what the
UI offers. `breed` must be a breed the selected `livestock_type` actually lists;
the client does not decide that, `GET /livestock-types` does. `ListingFilters`
holds the server's exact catalog values, never a client-side label, and
`ListingFilters.pruneIncompatibleBreeds` is the single place that drops a breed
when its animal type is removed; `MarketplaceController.applyFilters` calls it,
so every surface that changes the types (the dialog, the Browse chips, the Home
shortcuts) is covered by one rule. Clearing every type clears the breeds too. A
breed name shared by two types survives a switch between them. With an empty
catalog the selection is left alone, because there is nothing to compare against.

`gender` is `male`/`female`; anything else is `422`. Age bounds are **months**
and weight bounds are **kilograms**, whatever unit the seller stored — the
repository converts in SQL (`year * 12`, `day * 300 / 9125`, `lb * 0.45359237`;
a null `weight_unit` is treated as kg). The server's ceilings are `300` months
and `99999999.99` kg. `location`, `min_price` and `max_price` are the remaining
filters; `location` is not offered by the app's filter UI.

Values are sent exactly as the buyer typed them and the server is the authority
on whether one is acceptable. The client parses a range only to answer one
question for itself — whether it is inverted — and explains that inline rather
than applying it.

Every query key except `location` is offered by the Filter dialog; `location`
is accepted by the endpoint but has no control in the app (the marketplace lists
by category, not by place). Adding a control means adding it to `ListingFilters`,
to `MarketplaceService.browse`'s allow-list and to the dialog together; a key
the service does not name has no path to the request.

The **Filter Livestock** screen (`marketplace_filter_screen.dart`) uses the
standard light Buyer theme; it is not a separate dark surface. Follow
`mobile/DESIGN.md` §16 and the shared `AppTheme`/`AppColors` palette. Reset
clears the form without applying; Apply prunes incompatible breeds, refuses an
inverted range and pops the selection back to the caller, which applies it
through the controller.


**Resolved for the public seller profile (clickable seller card).** The seller
card at the bottom of Listing Details is tappable and opens a public seller
profile with exactly two tabs, **Profile** and **Listings**. The backend exposes
two read-only routes behind the same `auth:sanctum` + `ability:mobile` guard;
neither requires seller capability, because a buyer reads them:

| Endpoint | Purpose |
|---|---|
| `GET /api/marketplace/sellers/{seller}` | One public profile: `id`, `name`, `avatar_url`, `bio`, `is_verified`, `public_location`, `member_since`, `active_listings_count`. |
| `GET /api/marketplace/sellers/{seller}/listings` | One `{listings, pagination}` page of that seller's marketplace-visible listings. Query allow-list is `search`, `livestock_type`, `sort` (`newest`/`oldest`/`price_asc`/`price_desc`), `page` and `per_page` (capped at 50); `seller_id`, `status` and `user_id` are `422`. |

`is_verified` is the server's current approved-seller decision (`seller_capability = seller` on a non-deactivated account), so the Verified Seller badge is shown only for an approved, active seller. The same boolean is present in the marketplace listing seller summary and chat-capable counterpart summaries; missing or null flags are unverified. The app never infers it from role and never sends it. `public_location`
is reduced server-side to the barangay-level Trinidad address; the account's
street or purok is never sent, and an unparseable legacy address is withheld.
The profile never carries email, phone, raw `location`, verification documents,
`admin_note`, reviewer identity, `role` or `seller_capability`.

A non-deleted account is public when it is an approved seller or has at least
one marketplace-visible listing; otherwise both routes answer `404`. The
listing page reuses the marketplace visibility query, so draft, pending, sold,
inactive, reconciled and fully reserved inventory never appears, and
`active_listings_count` matches the Listings tab. The Flutter screen reuses
`MarketplaceService`, `MarketplaceRepository` and `MarketplaceScope` — no new
scope or composition-root wiring — and reuses `ListingCard`, so a listing in the
profile opens the existing listing detail. Ask Seller / I'm Interested remain
listing actions only; the profile adds no message, offer, transaction or rating
action.

**Resolved for the Inquire screen (buyer inquiries).** Listing Details offers
two actions: **Ask Seller** opens the existing buyer–seller conversation
without creating an inquiry, offer, transaction or reservation; **I'm
Interested** opens the inquiry form. The backend exposes one write endpoint and
one buyer-scoped pre-check behind the same `auth:sanctum` + `ability:mobile`
guard:

| Endpoint | Purpose |
|---|---|
| `POST /api/inquiries` | Files one buyer inquiry against an `active` listing. Returns `201` with the `MobileInquiryResource` and the envelope message `Inquiry sent.`. |
| `GET /api/inquiries/listing/{listing}` | The caller's own inquiry for that listing in `data`, or `data: null`. Buyer-scoped from the token; `404` only when the listing does not exist. |

The body allow-list (`StoreInquiryRequest`, mirrored by
`InquiryEndpoints.writableFields`) is exactly `listing_id`, `message`,
`payment_method`, `collection_method`, `subject`, `purchase_interest`,
`transaction_method`, `delivery_method`, `delivery_fee`, `contact_method` and
`preferred_schedule`; `buyer_id`, `seller_id` and `status` are rejected with
`422` (see the security requirements above — the app builds the body from the
allow-list only). `payment_method` and `collection_method` are **required**:
the form validates both before sending, and the server rejects a body missing
either with `422`. `payment_method` defaults to `other` ("Discuss with
Seller"). The current collection values are
`farm_pickup`/`buyer_arranged_transportation`/`seller_arranged_delivery`/
`not_sure_yet`; the historical `discuss_with_seller` value remains readable but
is not offered. The message and preferred collection date are optional.

**One inquiry per buyer per listing, whatever its status.** The service answers
`409` with `You have already sent an inquiry about this listing.` when the
pair already exists; the unique index
`inquiries_buyer_id_listing_id_unique` makes that true under concurrent
requests, and the service maps that violation to the same `409` rather than a
`500`. A different buyer may still inquire about the same listing.
`InquiryService` also answers `409` for a non-active listing and `409` for the
caller's own listing, and `404` when the listing does not exist. Creating an
inquiry changes nothing else: no transaction, no listing status change, no
reservation. There are no administrator inquiry endpoints: an inquiry is
between the buyer and the seller only.

The Inquire screen runs the pre-check before rendering the form. A record in
any status shows **Inquiry Already Sent** with **Open Conversation** and
**Back to Browse**; the primary action reopens the existing thread rather than
creating another inquiry. A failed pre-check still shows the form with a
notice, because the server's duplicate guard is authoritative.

The **Inquiry Sent** confirmation is rendered entirely from that create
response — the record it returns is the screen's single source of truth, and
its status card is a fixed, honest sentence, never a fetched or modelled
server status. There is still no buyer inquiry-detail endpoint (GAP-19), so
**Go to Messages** pushes the existing `ConversationsScreen` rather than
pretending an inquiry-detail route exists. It is a pushed route, not a switch
of the BuyerShell Messages tab.

**Resolved for the Seller Home dashboard (HTTP only).** The backend exposes a
token-scoped summary behind the same `auth:sanctum` + `ability:mobile` guard
plus the `seller` gate:

| Endpoint | Purpose |
|---|---|
| `GET /api/seller/dashboard` | Aggregated listing, inquiry and transaction counts for the authenticated seller. |

The response `data` shape is:

```json
{
  "listings": {
    "total": 6,
    "draft": 1,
    "pending": 1,
    "active": 2,
    "sold": 1,
    "inactive": 1
  },
  "inquiries": { "total": 3 },
  "transactions": { "total": 4, "pending": 2, "completed": 1 }
}
```

`SellerDashboardRequest` accepts no filter, ownership or status input;
`buyer_id`, `seller_id`, `user_id`, `role` and `status` are `422`. Every query
is scoped to `$request->user()` in repository SQL, so no client value can widen
the result to another seller's records. `listings.total` is derived from all
five status buckets; `transactions.total` counts the seller's transaction
records and is **not** a completed-sales figure; `transactions.completed` is
the count of completed transactions, shown as Completed Sales. There is no
revenue, conversion, completion-rate or historical metric. Transaction completion and
fulfillment are now consumed by the mobile detail/status screens. Seller Home
renders loading, empty, error/retry and
refresh-failure states from real responses; the summary cards navigate to the
existing My Listings tab, Received Inquiries screen and Transactions tab. The
shell still has exactly five destinations. Backend coverage lives in
`backend/tests/Feature/SellerDashboard/SellerDashboardTest.php`.

**Resolved for the Received Inquiries screen (seller inbox, HTTP only).** The
backend exposes the approved seller's own inbox behind the same
`auth:sanctum` + `ability:mobile` guard plus the `seller` gate:

| Endpoint | Purpose |
|---|---|
| `GET /api/seller/inquiries` | One paginated page of inquiries whose listing belongs to the caller (`?page`, `?per_page`; `per_page` capped at 50). |

`IndexSellerInquiryRequest` accepts only `page` and `per_page`; `buyer_id`,
`seller_id` and `status` are `422`. The scope is always the token, applied in
the repository SQL, so no request can widen the result to another seller's
inbox. `SellerInquiryResource` carries `id`, `buyer{id,name}` (or null),
`listing{id,livestock_type,breed}` (or null after deletion), `subject`,
`message`, `purchase_interest`, `transaction_method`, `delivery_method`,
`delivery_fee`, `contact_method`, `preferred_schedule` and `created_at`. It
deliberately omits `status`, the seller, and every buyer contact detail,
including email.

Seller Home links to `ReceivedInquiriesScreen`; the shell still has exactly five
destinations. The screen loads the first page, supports pull-to-refresh and
load-more, and renders loading, empty, error/retry and refresh-failure states
from real responses. It shows no status badge and no response control, because
no seller response or inquiry-detail endpoint exists. A null buyer is rendered
as "Unknown buyer" and a null listing as "Listing no longer available"; neither
is fabricated. The repository clamps `per_page` to `1..50` and normalises a page
below 1, the same policy the transactions list uses.

**Resolved for the Messages screen (inbox + chat, HTTP only).** The backend
exposes the caller's own conversations and messages behind the same
`auth:sanctum` + `ability:mobile` guard:

| Endpoint | Purpose |
|---|---|
| `GET /api/conversations` | The caller's conversation list. A conversation is derived from message pairs — there is no `conversations` table and no conversation id. |
| `POST /api/conversations/{userId}/read` | Marks the caller's unread messages in the thread with `userId` (optional `listing_id`), and the offers `userId` sent the caller, as read; returns `{updated}` (messages only). |
| `GET /api/conversations/{userId}/messages` | One paginated `messages` page for the thread with `userId` (`?listing_id`, `?page`, `?per_page`). |
| `POST /api/messages` | Sends one message. The sender is the authenticated user; `sender_id` is never sent. |
| `PATCH /api/messages/{id}/read` | Marks one message read. |

`POST /api/messages` is limited to **30 requests per minute per authenticated
user** and answers `429` when the limit is exceeded. Its accepted body is
`receiver_id`, optional `listing_id`, and `body`; `sender_id` and `read_at` are
prohibited even when explicitly null or empty. A listing context must be visible
to the sender under Marketplace rules, owned by the sender, or a sold/inactive
listing linked by an existing message, inquiry or transaction between the exact
sender-recipient pair for that same listing. That history exception keeps
transaction/historical chats usable without authorizing a guessed id or a
relationship to another listing. Pair-wide thread reads and read
receipts remain available for history regardless of current listing visibility.
Omitting `listing_id` means the aggregate pair thread, including messages whose
listing id is null; supplying it narrows the thread or read receipt to that
listing. Listing-filtered reads are pair-scoped and do not globally test listing
existence.

`ConversationResource` carries `counterpart{id,name,avatar_url,is_verified}`, `listing_id`,
`listing_title`, `listing_price`, `last_message`, `last_message_at`,
`unread_count`, `has_inquiry`, `has_transaction`, `roles`, `listing_count`,
`latest_offer` and `eligible_inquiry`; `MessageResource` carries the message
plus embedded sender/receiver summaries, each with server-derived `is_verified`.
The same flag is returned by inquiry and transaction counterpart summaries so
all existing chat entry paths receive authoritative seller status. Deactivated
accounts are unverified in these projections even when their prior
`seller_capability` remains `seller`. The app's `Conversation` and `Message`
models mirror them exactly. A conversation is the buyer–seller pair, not one
listing: `listing_id`/`listing_title`/`listing_price` describe the **most
relevant** listing, and `listing_count` says how many distinct listings the
thread covers. Relevance is server-decided: a pending offer's listing first,
then an open inquiry's, then the newest message's — so the price and status on
a preview always belong to the same listing. The client renders `+N more
listings` when the count exceeds one. Search and
the category chips are **local view filters** — the API has no conversation
search and no category column. "Inquiries" and "Transactions" read the server's
pair-level booleans; neither guesses from `listing_id`.

The inbox is also scoped by the **existing Account Mode**. `roles` is the
server-computed set of sides the caller acts on with that counterpart
(`buyer`, `seller`, both, or none). Buyer Mode shows buyer-side threads, Seller
Mode seller-side threads, a pair traded both ways appears in both, and a thread
whose role cannot be determined is shown in both rather than hidden. The
unread badge counts unread **messages** (never the caller's own) for the active
mode, plus each **offer the caller received as buyer** and has not yet read.
Offers are not messages, so the server keeps `offers.buyer_read_at` and folds
them into the thread's `unread_count`; the seller who sent the offer is never
counted. Opening the thread (`POST /conversations/{id}/read`) marks them read
without changing the offer's status, and an open chat marks an incoming
`offer.created` read the same way it does an incoming message. Accepting,
declining or withdrawing adds no unread item. `latest_offer` and `eligible_inquiry` exist so the preview and the
in-chat offer action never guess: `eligible_inquiry` is the seller's own newest
**open** inquiry from that buyer with no pending or accepted offer, carries the
buyer's original preferences (payment, collection, preferred date, asking price,
listing photo) so the offer form can prefill them without another request, and
is null on the buyer side.

The Messages chips are real tabs over three server surfaces:
**All** is `GET /conversations` (the shared buyer–seller thread);
**Inquiries** is `GET /api/inquiries?role=<mode>`, one row per active inquiry
that still needs negotiation or a buyer decision, with the listing, asking
price, counterpart and latest offer, and inquiries converted to an accepted
transaction excluded; **Transactions** reuses `GET /transactions?role=<mode>`
(read-only records with View details and Open chat). The bottom Transactions
module remains the place that manages transactions. Each tab loads its own
list on first open; search filters the loaded rows locally.

Messages exposes All, Inquiries and Transactions only. Notifications is not a
conversation category and is no longer a chip on this screen; it remains on
Home's bell, which opens the existing notifications destination. The chat
header shows the counterpart's public avatar/name/role (initials when there is
no photo) and opens a compact panel built only from `UserSummaryResource`.
The message that opened an inquiry carries the service-attached `inquiry`
object (`listing{id,title,asking_price,photo_url}`, payment/collection values,
preferred date and the buyer's message); the client renders it as one
structured card and never re-parses the generated prose body, so a thread with
several inquiries shows one card each and no duplicates. Opening a
thread marks it read through the
same endpoint from two callers by design (the inbox optimistically, the chat
screen on open). Real-time delivery is available (GAP-20, closed): the app
subscribes to the caller's `private-user.{id}` channel and refreshes the
inbox/thread on events and on reconnect, while still recovering via
pull-to-refresh and an on-return refresh.

**Resolved for purchase offers (MS-05).** A seller answers an inquiry with a
structured offer behind the same `auth:sanctum` + `ability:mobile` guard;
creation and withdrawal additionally require the `seller` gate:

| Endpoint | Purpose |
|---|---|
| `GET /api/offers` | The caller's offers, newest first. Optional `inquiry_id`, `listing_id`, `counterpart_id`, `status`; ownership filters are `422`. |
| `POST /api/offers` | Creates a `pending` offer from `inquiry_id`, `listing_id` and `proposed_amount` (numeric, min 0.01). Seller-only. |
| `GET /api/offers/{offer}` | One offer the caller is party to; `404` for a non-party. |
| `POST /api/offers/{offer}/accept` | The inquiry's buyer accepts; atomically creates exactly one `pending` transaction whose `total_amount` is `proposed_amount`. |
| `POST /api/offers/{offer}/decline` | The inquiry's buyer declines. |
| `POST /api/offers/{offer}/withdraw` | The creating seller withdraws. |

`OfferResource` carries `id`, `inquiry_id`, `listing_id`, `seller_id`,
`buyer_id`, `proposed_amount` (decimal string), `proposed_pickup_date`,
`payment_method`, `collection_method`, `note`, `status`
(`pending`/`accepted`/`declined`/`withdrawn`/`expired`), `responded_at`,
`created_at`, a `listing{id,livestock_type,breed,asking_price,photo_url}`
summary, and
`original_terms{payment_method,collection_method,pickup_date}` copied from the
buyer's inquiry. Offer rules are server-owned: one **pending** offer per
inquiry; **acceptance is permanent** (no further offer for that inquiry, ever);
a **declined or withdrawn** offer may be revised; the inquiry is locked for the
duration, so concurrent creates collapse to one. The seller inbox and the
inquiry-list projection expose `can_make_offer`, and both the Received
Inquiries card and the in-chat action are hidden when it is false. The client diffs the offer terms against `original_terms` to
highlight what the seller changed; it never reconstructs the buyer's originals.
An offer carries **no transaction id**, so "View transaction" is shown
only in the accept response dialog, from `data.transaction`; an
already-accepted offer loaded from the list never fabricates a link. The seller
starts an offer from a `ReceivedInquiryCard`, or from the chat's **Make an
Offer** action when `ConversationResource.eligible_inquiry` is present (Seller
Mode only — the server already excluded inquiries with a pending offer and
inquiries where the caller is the buyer). Both entry points open the same
structured form: buyer, listing (with photo) and listed price are read-only,
while the final price (prefilled with the listed price), pickup date, payment
method, collection method and note are editable and prefilled from the inquiry.
The pickup date is future-only in both layers: the Flutter picker starts
tomorrow, and `StoreOfferRequest` refuses a past `proposed_pickup_date` with
`422`. When the buyer's preferred date has already passed, the form starts on
tomorrow and keeps the original preference only for the change marker. The chat's offer panel loads
`GET /offers?counterpart_id=` and lets the buyer accept or decline and the
seller withdraw. Acceptance copies the accepted price and terms onto exactly
one `pending` transaction (`transactions.offer_id` is unique), so the agreement
is snapshotted independently of later offer/inquiry/listing edits, and the
resulting transaction appears in My Purchases and My Sales through the existing
transaction list.
Buyer and seller lists refresh when their shell selects the Transactions tab
(`TransactionsScreen.isActive`). The detail screen now consumes the backend
fulfillment actions and completion response.

**Resolved for the Transactions screens (My Purchases / My Sales, HTTP only).**
The backend exposes the caller's transactions behind the same `auth:sanctum` +
`ability:mobile` guard:

| Endpoint | Purpose |
|---|---|
| `GET /api/transactions` | One paginated page of the caller's own transactions (`?role`, `?status`, `?page`, `?per_page`; `per_page` capped at 50). |
| `POST /api/transactions` | Creates a `pending` transaction as the authenticated buyer. The body allow-list is exactly `listing_id`, `quantity`. |
| `GET /api/transactions/{id}` | One transaction the caller is party to; `404` for missing and foreign records alike. |
| `POST /api/transactions/{id}/cancel` | Cancels a `pending` transaction (either party) before handover/dispatch; `409` once terminal or after the cutoff. The body allow-list is empty. |
| `POST /api/transactions/{id}/complete` | Buyer-only receipt confirmation after `picked_up`/`delivered`; completes the transaction. |
| `GET /api/transactions/{id}/receipt` | Completed-only, party-authorized receipt snapshot. `404` non-party; `409` pending/cancelled. No emails. |
| `POST /api/transactions/{id}/preparing` | Seller-only fulfillment action. |
| `POST /api/transactions/{id}/ready-for-pickup` | Seller-only pickup-flow action. |
| `POST /api/transactions/{id}/picked-up` | Seller-only pickup-flow handover action. |
| `POST /api/transactions/{id}/on-the-way` | Seller-only delivery-flow dispatch action. |
| `POST /api/transactions/{id}/delivered` | Seller-only delivery-flow handover action. |

`IndexTransactionRequest` accepts only `role` (`buyer`/`seller`), `status`
(`pending`/`completed`/`cancelled`), `page` and `per_page`; `buyer_id` and
`seller_id` are `422`. `MobileTransactionResource` carries `id`, `role` (the
viewer's side), `listing{id,livestock_type,breed,photos}`,
`counterparty{id,name,email,is_verified}`, `quantity`, `total_amount` (server-derived
`asking_price × quantity`, a decimal **string**), `status`, `created_at` and
`updated_at`. There is **no location field**, so the card shows none.

Buyer Mode's **My Purchases** always sends `role=buyer`; Seller Mode's **My
Sales** always sends `role=seller`. Neither side can leak into the other's list.
The filters are server statuses rather than a local view: All sends no `status`;
Ongoing sends `pending`; Completed and Cancelled send their own values. The
design's separate **Pending** chip is **not shown**: the backend has a single
`pending` state, already labelled Ongoing across the app (`mobile/DESIGN.md`
§26), so the row carries the three real states plus All rather than two chips
that cannot return different records. Cards are labelled "Agreed price" and show
the exact `total_amount`; a listing's asking price is not in the resource and is
never shown here. Empty copy names the viewer's side ("No purchases yet" / "No
sales yet"). Tapping a card opens the existing detail screen with the persisted
id. Creation yields `pending`; the client never sends `status`.

The **Transaction Details** screen (`transaction_detail_screen.dart` +
`transaction_detail_content.dart`) is built only from a single
`GET /transactions/{id}` payload, and renders exactly what
`MobileTransactionResource` carries — nothing wider:

* **Amount.** The one money field is the server-derived `total_amount`,
  labelled "Transaction total". The resource has no `asking_price`, so no
  reference-vs-agreed pair is shown and none is fabricated; the screen states
  that the listing's reference asking price is not part of the transaction.
* **Counterparty** is `{ id, name, email }`, read through the server's `role`:
  the seller for a buyer, the buyer for a seller. The section title is "Seller"
  or "Buyer" accordingly and there is **no verification flag or location**, so
  no badge and no location row render. The action is "Message seller" or
  "Message buyer" and opens the existing `ChatScreen` with the counterparty's
  real id from the payload — the same chat route the marketplace uses.
* **Livestock** shows only Type and Breed, the only attributes the snapshot
  holds; age/weight/gender/health are not in the transaction record and an
  honest line says so.
* **Status** uses the real `pending`/`completed`/`cancelled` state plus the
  separate fulfillment stage. The detail screen shows only the server-permitted
  next action: one seller step, or buyer **Confirm Received** after
  pickup/delivery. Cancellation is rendered only when `permitted_actions`
  contains `cancel`.
* **Inquiry** is an honest statement, not a record: the resource links to no
  inquiry. The mobile API's only inquiry read surface is the seller's aggregate
  inbox, which has no transaction association or inquiry detail, and there is
  no buyer read endpoint (GAP-19). A buyer sees "Your inquiry"; a seller sees
  "Buyer inquiry".
* **Cancel** is pending-only, confirmed, and posted to
  `POST /transactions/{id}/cancel`; a `409` reloads the terminal state. The
  wording follows the role: "Cancel request" for a buyer, "Cancel sale" for a
  seller, including the confirmation dialog and immutable notice.

The **Purchase Receipt** screen (`mobile/lib/features/receipts/`) is built from
`GET /transactions/{id}/receipt`, a completed-only, party-authorized projection.
The receipt opens automatically after the buyer's successful **Confirm
Received** and is reopened from a completed buyer's detail screen; sellers have
no receipt UI. Laravel returns the historical `receipt_snapshot` (`completed_at`,
reference, buyer/seller names, type/breed, quantity, agreed total, payment and
collection methods). The client renders those values without arithmetic:
`payment_method` is labelled a preference, and the fixed disclaimer states the
document is not proof of payment. **Save to Gallery** is a manual buyer action:
a `RepaintBoundary` PNG is written through `gal` on Android/iOS; web displays the
receipt but hides the save action. A legacy completed row without a snapshot
falls back to live relations and `updated_at`.

The **Transaction Status** screen (`transaction_status_screen.dart` +
`transaction_status_content.dart`, reached from the detail screen's "View
status") reuses the same single `GET /transactions/{id}` call through
`TransactionDetailController` — there is no separate status endpoint and none
is invented. It shows the listing summary (image when a real loadable URL
exists, title, server-derived total, status badge), a metadata card (request id
and the one persisted `created_at`, labelled "Request ID"/"Requested" for a
buyer and "Sale ID"/"Recorded" for a seller), a **Transaction Progress** tracker
whose wording follows the server's `role`, and a full-width **Message Seller**
or **Message Buyer** action that follows the same real chat route the detail
screen uses.

The tracker is derived from the real state machine, not the design's five-step
reference. The backend holds a **single current `status` and no transition
history**: `transactions` has no history table and no per-step timestamps
(migration `2026_09_20_120004_create_transactions_table`), and
`MobileTransactionResource` returns only `status`, `created_at` and
`updated_at`. Per the design (§5/§59), no per-step dates and no
seller-acceptance/delivery/receipt steps are fabricated. Instead
`TransactionTimeline.stepsFor` produces a truthful three-marker summary of the
actual workflow — Submitted, In progress, Outcome — where `pending` shows In
progress as current with an unknown outcome, `completed` shows the completion
as current, and `cancelled` shows a terminal, explicitly **not-completed**
outcome. The first marker is a purchase request for a buyer and a recorded sale
for a seller; `TransactionTimeline.stepsFor` takes the viewer's `TransactionRole`
so the words are true on both sides. A pale-green note states that only the
current status and fulfillment stage are recorded, so no dated history is shown.
No payment, rider, GPS or fabricated tracking step is implied. The tracker uses
the collection-specific fulfillment flow: pickup stages for personal pickup,
buyer-arranged transportation and legacy/unknown methods, and delivery stages
for seller-arranged delivery.

**Still open below.** GAP-01 to GAP-09, GAP-11 to GAP-13, GAP-16 and GAP-20 are
`CLOSED` — implemented in the backend and consumed by the app. GAP-14 and GAP-15
are `OPEN`. GAP-19 is `PARTIALLY CLOSED`: the seller inbox is
implemented and consumed, while buyer re-read, inquiry detail and seller
response remain missing.

Status: `CLOSED` = implemented and consumed. `PARTIALLY CLOSED` = some of the
surface exists and is consumed, with the rest still missing. `OPEN` = does not
exist. Nothing missing here has been worked around in the app.

| ID | Gap | Backend evidence | Blocks |
|---|---|---|---|
| GAP-01 | Mobile login for non-admin users | **CLOSED.** `POST /api/auth/login` (`routes/api.php`) with `Api/Auth/AuthController@login` and `MobileAuthService`. Administrators are refused with `403`. | — |
| GAP-02 | Registration endpoint | **CLOSED.** `POST /api/auth/register` with `Api/Auth/RegisterRequest`; the server fixes `role=user` and `seller_capability=buyer`. | — |
| GAP-03 | Current-user endpoint for non-admins | **CLOSED.** `GET /api/auth/me` returns a `UserResource` in the standard envelope. | — |
| GAP-04 | Logout for non-admins | **CLOSED.** `POST /api/auth/logout` revokes the calling mobile token. | — |
| GAP-05 | Marketplace browse (list/detail/filter/paginate) | **CLOSED.** `GET /api/listings` and `GET /api/listings/{listing}`, served by `Api/Marketplace/MarketplaceController` over `MobileListingResource` (seller narrowed to `id`, `name` and server-derived `is_verified` by `MobileSellerResource`). `active`-only list; `404` for any non-visible listing. | — |
| GAP-06 | Listing photo delivery | **CLOSED.** [D-10]: `listings.photos` stores **bare filenames** (the model mutator normalises URLs, relative paths and filenames to the filename) and `MobileListingResource` serves **absolute URLs** via the `listing-photos` disk — local by default under `storage/app/public/listings` (requires `php artisan storage:link`), S3 by env (`LISTING_PHOTOS_DRIVER`). Sellers manage photos with `POST /api/seller/listings/{id}/photos` (multipart `photos[]`, jpeg/png/webp only, ≤5 MB each, ≤10 per listing including existing → `422`) and `DELETE /api/seller/listings/{id}/photos` (`photo` = the served URL or filename, unknown → `404`); owner-scoped (`404` for another seller), buyer → `403`, editable only while `draft`/`active` (`409`). The app's absolute-URL check now receives real URLs; the client never synthesises a base URL. | Listing management |
| GAP-07 | Seller verification submission | **CLOSED.** `POST /api/seller-verification` (`routes/api.php`) with `Api/SellerVerification/SellerVerificationController@store` and `SellerVerificationService`. Creates a `submitted` record; **grants no capability** — `seller_capability` is still written only by the admin approval endpoint. A second submission while one is `submitted`/`pending_review` is `409`; an approved seller is `403`; a rejected record may be resubmitted as a new row. The request requires a canonical `government_id_type` and explicit `has_no_back_image`; `government_id_description` is required only for `others`. The front, Proof of Address and selfie must be newly staged; the back must also be staged unless the applicant explicitly declares that their ID has no back. ID sides, Proof of Address and selfie use the private `seller-verification-documents` disk through `POST /seller-verification/documents` (`type` is `id_document_front`, `id_document_back`, `id_document` (legacy), `proof_of_address`, `selfie` or `farm_photo`). Farm photos are optional, at most ten; the upload returns a `photo_id`, the record's `farm_photo_ids` lists them, and `GET`/`DELETE /seller-verification/documents/farm_photo/{id}` read a submitted photo or remove a staged one. Legacy one-sided `id_document_path` records remain readable and are exposed as a front only. Deliberately **unthrottled** — see D-09. | — |
| GAP-08 | Own verification status retrieval | **CLOSED.** `GET /api/seller-verification/me` with `MobileSellerVerificationController@me`, returning the caller's latest record by `submitted_at DESC, id DESC` through `MobileSellerVerificationResource` (omits `seller`, `reviewer`, `user_id`, timestamps). `404` when the caller has never applied, which the app reads as "not submitted" rather than as an error. No route takes an id, so one buyer cannot read another's record. | — |
| GAP-09 | Seller listing CRUD, own listings only | **CLOSED.** `routes/api.php` seller group is protected by `auth:sanctum` + `ability:mobile` + approved-seller middleware and serves `MobileListingResource`. `GET` is seller-scoped and paginated; `POST` creates a draft; named actions submit, mark sold, deactivate and eligible reactivate; `PATCH` edits only `draft`/`active`; `DELETE` permits only eligible `draft`/`inactive` listings with no transaction history, active reservation or reconciliation hold. No client-sent `status` or `seller_id`. Seller reactivation uses the latest lifecycle audit to refuse rejected/admin-deactivated listings, and requires reconciled available inventory. Admin restoration of admin-deactivated listings is separately protected by the admin token ability. Transaction history is never cascade-deleted. Tests: `backend/tests/Feature/SellerListing/MobileSellerListingTest.php`, `backend/tests/Feature/Admin/ListingModerationTest.php`, plus Flutter seller-listing service/controller/screen tests. | — |
| GAP-10 | AI price suggestion | **CLOSED.** `POST /api/seller/listings/{listing}/price-suggestion` exists behind `auth:sanctum` + `ability:mobile` + `seller`, is owner-scoped and draft-only, accepts no body, never writes `asking_price` or a listing status, and persists `ok`/`warning` estimates. The mobile form saves the draft first, then consumes the endpoint; it displays `ok`, `warning`, `withheld`, `unavailable` and unexpected failures from the server's structured response, with no invented confidence or range. A draft may be saved without an asking price or barangay so the seller can request a reference before deciding either; both remain required to submit the listing for review. Tests: `backend/tests/Feature/SellerListing/PriceSuggestionTest.php`, plus the mobile service/controller/form suites. | — |
| GAP-11 | Transactions | **CLOSED** for the mobile surface. `GET /api/transactions` (own records only; `?role`, `?status`, paginated), `POST /api/transactions` (buyer creates `pending` from an `active` listing; body `listing_id` + `quantity` only; `total_amount` server-derived), `GET /api/transactions/{id}` (party-only; `404` otherwise) and `POST /api/transactions/{id}/cancel` (pending-only, either party; `409` once terminal; the reserved quantity is restored exactly once), behind `auth:sanctum` + `ability:mobile`, served by `Api/Transaction/TransactionController` over `MobileTransactionResource`. A transaction atomically reserves its quantity from `listings.quantity`; offer acceptance uses the same reservation path and notifies the seller. The backend implements a separate `fulfillment_status` progression, seller-only `preparing`/`ready-for-pickup`/`picked-up`/`on-the-way`/`delivered` actions, and buyer-only `complete` after handover/delivery. Cancellation is blocked after pickup handover or dispatch. The mobile model, detail screen, status tracker and action buttons consume these fields; buttons come only from server `permitted_actions`. Completed receipts are served by `GET /api/transactions/{id}/receipt` from the completion snapshot (`completed_at`, party names, listing type/breed, quantity, total, payment/collection), are buyer-visible in the app, and can be saved as a PNG on Android/iOS. Tests: `backend/tests/Feature/Transaction/MobileTransactionTest.php`, `backend/tests/Feature/Transaction/FulfillmentTest.php`, `backend/tests/Feature/Transaction/ReceiptTest.php`, plus the Flutter transaction and receipt model/service/controller/widget suites. | - |
| GAP-12 | Notifications | **CLOSED.** `GET /api/notifications` (paginated `notifications` list with `pagination` and `unread_count`), `GET /api/notifications/unread-count`, `PATCH /api/notifications/{id}/read`, `POST /api/notifications/read-all` and `DELETE /api/notifications/{id}`, all behind `auth:sanctum` + `ability:mobile` and served by `Api/Notification/NotificationController` over `NotificationResource`. Every route resolves the record from the token — no route takes a user id — and notification ids are UUID strings. The app consumes this through its own Notifications screen, reached from the Home bell and from the Messages screen's Notifications chip. Tapping a notification marks it read and opens its `action` target: `inquiry` → the chat with `action_id` (the counterpart; the thread about `listing_id` is preferred, any thread with that person is the fallback, and only inquiry notifications carry `listing_id`; a failed inbox re-read is reported as such, not as a missing thread), `transaction` → Transaction Details, `listing` → that listing from My Listings (or My Listings when it is not on the loaded page, since there is no seller detail endpoint), `verification` → Seller Verification. No target, an unknown action or a missing id stays on the screen. One target opens at a time: further taps are ignored until it is popped. Only a buyer's first message in a thread creates a notification (`NewInquiry`); replies do not. The category chips send `type` = `transactions`/`inquiries`/`listings`/`system` (none for All); these are category names, not stored types. The server maps each to the stored `data.type` values in `IndexNotificationRequest::CATEGORY_TYPES`: `inquiries` → `inquiry`/`inquiries`, `listings` → `listing`/`listings`, `system` → `system`/`seller_verification` plus a missing or null type. A category switch or reload drops any in-flight page for the previous list, and `unread_count` stays the global badge count. | — |
| GAP-13 | Messaging | **CLOSED.** `GET /api/conversations`, `POST /api/conversations/{userId}/read`, `GET /api/conversations/{userId}/messages`, `POST /api/messages` and `PATCH /api/messages/{id}/read`, behind `auth:sanctum` + `ability:mobile`, served by `Api/Messaging/ConversationController` and `MessageController` over `ConversationResource` / `MessageResource`. Conversations are derived from message pairs (no table, no id); the caller's own participation scopes every query, and `sender_id`/`receiver_id` are server-derived on send. User summaries include server-derived `is_verified`, false for deactivated accounts. Consumed by the Messages inbox and chat screens. `ConversationResource` also carries the pair-level `has_inquiry` / `has_transaction` booleans the inbox filters use; backend coverage lives in `backend/tests/Feature/Messaging/ConversationClassificationTest.php`. Real-time delivery now accompanies it — see GAP-20 (closed). | — |
| GAP-14 | Profile read/update for the current user | **CLOSED.** `GET /api/profile` and `PUT /api/profile` are authenticated with `auth:sanctum` + `ability:mobile`; both resolve the user from the token. `UserResource` returns the nullable `location` string, and `UpdateProfileRequest` accepts only partial profile fields, validates new locations against the Trinidad catalog, and prohibits server-owned fields. The mobile Profile feature consumes this through `ProfileService`, `ProfileRepository`, and `ProfileController`. Coverage: `backend/tests/Feature/ProfileTest.php` and Flutter profile service/controller/screen tests. | — |
| GAP-15 | Token lifetime policy | Mobile tokens are issued non-expiring, the same as admin tokens. No expiry, no refresh, no revocation-all. Still needs an explicit decision before shipping, so a mobile session currently lasts until it is logged out or revoked. | Security |
| GAP-16 | Sanctum token ability scoping for mobile | **CLOSED.** Mobile tokens carry `['mobile']`; mobile routes require `ability:mobile`. The `admin` group now also requires `ability:admin`, so a mobile token is refused by admin routes and an admin token is refused by mobile routes. Both directions are covered by `backend/tests/Feature/Auth/MobileAuthTest.php`. | — |
| GAP-19 | Buyer inquiry read; seller inquiry detail/response (mobile) | **PARTIALLY CLOSED.** `POST /api/inquiries` creates a buyer inquiry, and `GET /api/inquiries/listing/{listing}` pre-checks the buyer's existing inquiry for a listing. `GET /api/seller/inquiries` lists the approved seller's inquiries through `SellerInquiryResource`, which omits buyer email and inquiry status. Administrator inquiry endpoints have been removed; inquiries are handled between buyers and sellers only. The app directs buyers to Messages after submitting an inquiry or when an inquiry already exists. Buyer inquiry list/detail and dedicated seller inquiry detail/status actions remain unavailable. | Buyer inquiry list/detail, dedicated seller inquiry detail/status actions, any remaining server-driven status display |
| GAP-20 | Real-time messaging / notifications | **CLOSED.** Laravel Reverb is installed (`laravel/reverb`), `BROADCAST_CONNECTION=reverb`, `QUEUE_CONNECTION=redis`, with `config/broadcasting.php`, `config/reverb.php` and `routes/channels.php`. The `reverb` service (internal `0.0.0.0:8080`, published `8083`) and a Redis `queue` worker run in `compose.yaml`; `/broadcasting/auth` uses `auth:sanctum`. Broadcast events (`MessageSent`, `InquiryCreated`, `OfferCreated`, `OfferUpdated`, `TransactionCreated`, `TransactionUpdated`, `NotificationCreated`, `ActivityRecorded`) are queued + after-commit and target `private-user.{id}` or the shared `private-admin`. The mobile app subscribes with `pusher_reverb_flutter` (`lib/core/realtime/`) and refreshes REST data on events and on reconnect; the Admin Web subscribes with `laravel-echo`/`pusher-js` and invalidates react-query caches. Reverb itself has no push/background delivery; phone push for stored notifications is FCM, separately (see "Resolved for push notifications" above). | — |

**Resolved for user reporting.** One authenticated mobile write endpoint:

| Endpoint | Purpose |
|---|---|
| `POST /api/reports` | File one report against another account. Multipart body: `reported_user_id`, `reason`, `description`, one optional `evidence` screenshot. |

The reporter is the bearer token. `reporter_id`, `status`, `reviewed_by`,
`reviewed_at`, `admin_note` and `evidence_path` are server-owned and refused
with `422`. The six reasons are `scam_fraud`, `harassment`,
`misleading_information`, `spam_suspicious_activity`, `inappropriate_content`
and `other`; the description is required (10–2000 characters); evidence is one
JPEG/PNG/WebP image up to 5 MB. The server refuses self-reporting, administrator
targets, deactivated targets, and a second **pending** report for the same
reporter/target pair (`409`), and rate-limits the route per authenticated
account. The response is reporter-safe: `id`, `reason`, `reason_label`,
`status`, `status_label`, `created_at`; no reporter identity, moderation field
or evidence path is exposed. Evidence is stored on the private
`user-report-evidence` disk and is never a public URL; there is no mobile
evidence-read endpoint.

The Flutter app uses one shared `ReportUserScreen` reached from three entry
points: Seller Public Profile → **Report Seller**, Conversation Header →
**Report User**, and Transaction Details → **Report User** for the other
participant. It validates the required reason/description, enforces the
self-report guard locally, reuses `image_picker`/`LocalImagePreview` for one
screenshot, shows confirmation before submission, and maps `422`, `409`, `429`,
`403`, `404`, network and server failures to clear messages. Reporting never
changes account status or sessions. There are no mobile admin-report endpoints
and no notification to the reported user.

### Gaps that are design questions, not missing code

Report these; do not decide them unilaterally.

* **`livestock_type` categories — resolved by DEC-06.** The supported values
  are Cattle, Carabao, Goat, Swine and Chicken. The backend's authenticated
  `/livestock-types` catalog provides labels and optional breed choices; use it
  rather than duplicating the list in the app. Historical unsupported values
  remain readable and must not be silently rewritten. The manuscript should be
  updated to reflect the project decision (§4.1, MS-03).
* **Currency and locale.** The Admin Web formats as `₱` / `en-PH`. The schema
  has no currency column. Assume PHP peso until told otherwise, and centralise
  the formatter so it is a one-line change.
* ~~No approved functional documentation exists~~ — **closed.** The
  functional documentation lives at
  `docs/AGROBENTA_FUNCTIONAL_DOCUMENTATION.md` and, since 2026-10-24, is
  aligned to the capstone manuscript, which is the final document (DG-01
  closed).

---

## Mobile API contract — **see `docs/MOBILE_API_CONTRACT_PROPOSAL.md`**

An abbreviated contract was drafted inline here during M0. It has since been
**superseded** by the full proposal at
`docs/MOBILE_API_CONTRACT_PROPOSAL.md`, which specifies every endpoint across all
ten required dimensions and carries the open-decision register. **Use that
document, not this section.** The inline copy is kept only as a record of what
M0 proposed.

**Business rules come from the capstone manuscript**, restated in
`docs/AGROBENTA_FUNCTIONAL_DOCUMENTATION.md`, which **outranks** the proposal
and this file. The earlier decision round (D-02 listing publication, D-03 price
suggestion, D-15 transaction status, and the security requirements) is kept
there only where the manuscript agrees. Where the proposal still reflects the
older rules, the functional documentation wins.

Nothing may be built against the contract until the backend actually serves
those routes. Laravel is authoritative; if the real implementation differs, the
implementation wins and the documents get corrected.

The M0 endpoint set, unchanged except where D-02 replaced seller-set `status`
with a submit action:

```
POST   /auth/register
POST   /auth/login
GET    /auth/me              auth:sanctum
POST   /auth/logout          auth:sanctum
GET    /listings             ?search&livestock_type&page&per_page
GET    /listings/{id}
POST   /seller-verification
GET    /seller-verification/me
GET    /seller/listings
POST   /seller/listings
POST   /seller/listings/{id}/submit     (new — D-02)
PATCH  /seller/listings/{id}
DELETE /seller/listings/{id}
```

AI price suggestion, transactions, notifications, messaging and profile were
deliberately left unscoped in M0. They are now specified in the proposal, still
subject to GAP-11 through GAP-14 and GAP-17, and the open decisions recorded
there.

### New findings from the contract review

The review surfaced backend issues that were **not** in the M0 register. Full
detail and evidence in `docs/MOBILE_API_CONTRACT_PROPOSAL.md` §7. The two that
most affect any mobile work are now **approved requirements** (functional
documentation §10), not open questions:

* **`role` and `seller_capability` are mass-assignable** — `#[Fillable]`
  includes both (`User.php:17`), as do `Listing.seller_id`,
  `Transaction.buyer_id`, `Transaction.seller_id` and `Message.sender_id`. A
  request class that passes these through lets a device set its own
  `seller_capability` to `seller` and bypass seller verification. Every mobile
  write endpoint needs an explicit field allow-list. See "Security
  requirements" above.
* **`ListingResource` embeds `seller.email`** (also `TransactionResource` and
  `SellerVerificationResource`). Those are administrator views; reusing them on
  mobile would hand every seller's email address to every marketplace reader.
  Admin resources stay admin-oriented; mobile gets its own public projections.

### Gap register changes from the decision round

> **Updated 2026-10-24 — manuscript alignment.** Read these rows together with
> the functional documentation, which now settles several of them:
>
> * **GAP-10** — **closed for the seller flow.** The backend exposes the
>   draft-only price-suggestion endpoint and the mobile form consumes it as
>   decision support. The provider remains an external service selected through
>   configuration; buyers still see no estimate on a listing. See functional
>   documentation §5.1 for the buyer-reference rule.
> * **GAP-11** — the completing actor is decided: **the seller accepts, then
>   the buyer confirms receipt** (§6.4). How the intermediate "seller accepted"
>   and "in delivery" steps are stored is still open (MS-12), so completion
>   stays blocked in the app until the backend implements it.
> * **GAP-17** — closed: admin `approve` / `reject` / `deactivate` exist.
> * **GAP-18** — still holds while admin approval is required. Whether a seller
>   may publish directly is open (MS-01).
> * Inquiries (seller view and response), document upload for verification and
>   the Account Mode switch are now in scope (§8.2, §3.3, §2.7).

Listing publication (D-02) and transaction status (D-15) were **decided** in
the earlier round. The register entries changed accordingly:

| Gap | Change |
|---|---|
| **GAP-06** photos | **Decided [D-10]**: no schema change is permitted to expose photos — the JSON column holds bare filenames, and the API serves absolute URLs. Upload/delete live under `/seller/listings/{id}/photos`. |
| **GAP-09** seller listing CRUD | A seller **cannot** set `status`. Create yields `draft`; a separate `submit` action moves it to `pending`. |
| **GAP-10** AI price suggestion | **Closed for the seller form.** The endpoint is implemented and consumed; the UI presents the server result as reference-only, never writes `asking_price` automatically, and never invents a confidence score or range. |
| **GAP-11** transactions | Lifecycle decided: `pending → completed \| cancelled`, both terminal. Cancellation by either party is implementable; **completion is blocked** — the confirming actor is undecided. |
| **GAP-17** *(new)* admin listing moderation | **Required by D-02 but does not exist.** Admin can only read listings. Until `approve`/`reject`/`deactivate` exist, no listing can legitimately become `active`. |
| **GAP-18** *(new)* seller cannot self-publish | A seller-side `status` field would violate D-02 rule 6. The app must send no `status` and use the submit action. |

---

## Change safety

* Do not delete, rename or replace existing files, routes, screens, widgets or
  services unless the current task requires it and it is approved.
* Do not remove something because it looks unused. Unused foundation code is
  cheaper than a broken app.
* Avoid unrelated refactoring.
* Report anything you notice but were not asked to change.

## Git safety

* Do not commit, push, reset, rebase or force-push unless explicitly asked.
* Never discard existing user changes. (`frontend/src/index.css` had
  uncommitted changes as of M0 — leave it alone.)
* Report the exact files you changed.

## Validation before reporting

```sh
flutter pub get
flutter analyze     # must be clean
flutter test        # must pass
flutter build apk --debug
```

Never claim a command succeeded without having run it. If a command cannot run,
say so and say why.
