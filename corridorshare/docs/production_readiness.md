# Production readiness

Last reviewed: 2026-12-17, branch `parted-production-readiness`.

This page records what was measured, not what is intended. "Verified" means a
command was run and its result observed.

## What works and how it was verified

| Area | State | Evidence |
| --- | --- | --- |
| Build from a fresh clone | Works | CI copies `.env.example` to `.env` before running `flutter analyze` and `flutter test` |
| Log trip & offer | Uses the saved trip and offer IDs for the chat | Widget test against fake Firestore from the parcel sheet through confirmation and chat navigation |
| Chat (send, receive, list, unread, hide) | Real-time on Firestore | 19 data-source tests; 12 security-rule tests on the Firestore emulator; the same write and read sequence succeeded against the live project using two test accounts |
| Offers (propose, counter, accept, reject) | Server-backed, transactional | 8 data-source tests |
| Agreement (offer, parcel, trip and delivery change in one transaction) | Atomic, enforced by the security rules | 14 data-source tests; 8 security-rule tests on the emulator. Not run against the live project |
| Pickup, hand-over PIN (secret from the traveller, 5 attempts), disputes | Enforced by the security rules | 16 data-source tests; 15 security-rule tests on the emulator. Not run against the live project |
| Demo wallet (top-up, escrow hold, release, payout, refund) | A ledger on Firestore, native Firebase builds only | 9 data-source tests; 10 security-rule tests on the emulator. Not run against the live project |
| Reviews (one per person and delivery, average rating) | On Firestore, native Firebase builds only | 5 data-source tests; 4 security-rule tests on the emulator. Not run against the live project |
| Security rules (chat, profiles, offers, parcels, trips, deliveries, wallet, reviews) | Written and tested, **not deployed** | `rules-test/` on the emulator: 49 pass |
| Android release build | Compiles on CI | The `Android build` job runs `flutter build apk --release` (arm64, debug-signed) on every push, including with `image_picker` |
| Android release signing | Configured | `gradlew :app:signingReport`: release uses `key.properties` when present, the debug key otherwise |
| CI | Green | `Lint, Test & Coverage`, `Firestore security rules`, `Android build` and `Web demo preview` all pass on this branch |
| Screens (sign-in, home, profile, My posts) | Reviewed in the web demo build | CI uploads a `web-demo` artifact: the app in demo mode (in-memory data, no backend). Download it from the workflow run, serve the folder with `python3 -m http.server`, and sign in with a demo account from `fake_auth_datasource.dart`. Post trip, send parcel, chat, deals and wallet screens were **not** reviewed this way |

Not verified: the app has not been run on a phone or emulator against the
live project by the author of this branch. Do that before a release.

## Before anyone outside the team uses it

### 1. Deploy the security rules (urgent)

On 2026-12-17 the live project let any signed-in account read any other
users' conversation and its messages. The rules in this branch close that,
but only once deployed:

```bash
npm install -g firebase-tools
firebase login
cd corridorshare
firebase deploy --only firestore:rules,firestore:indexes --project corridorshare-dev
```

After deploying:

- Conversations created before this branch have no `participants` field and
  become unreadable. They hold demo data only.
- An offer can no longer be accepted in the other person's name. The chat
  banner still offers "accept" to the person who has already accepted; that
  tap is now refused with a message instead of closing the deal alone.
- Deliveries agreed before this branch keep working, with limits: the PIN
  stored inside them is ignored (the sender gets a new one on opening the
  delivery), and their parcel was never linked to the delivery, so its status
  does not follow the traveller's steps.
- The Linux desktop development build (REST data sources) and any older
  build of the app can no longer create or complete a delivery on the live
  project: the rules refuse their writes.
- One leftover document from the live check can be deleted from the Firebase
  console: `conversations/direct_…/messages/check_…`, text
  "[automated check] please ignore", sent by `test@example.com`.

### 2. Grant an admin

No account has the `admin` claim, including `admin@corridorshare.com`, so the
Admin Dashboard is hidden for everyone and admin-only rules never match. A
claim can only be set with the Admin SDK and a service-account key (keep the
key out of Git). This snippet has not been run as part of this work:

```js
// node grant-admin.mjs <uid>   with GOOGLE_APPLICATION_CREDENTIALS set
import admin from 'firebase-admin';
admin.initializeApp();
await admin.auth().setCustomUserClaims(process.argv[2], { admin: true });
```

### 3. Change the test passwords

The demo accounts and their passwords are in the source code
(`fake_auth_datasource.dart`, the sign-in page) and in Git history. Treat them
as public: change them on the live project or delete the accounts.

### 4. Android release identity

- `applicationId` is still `com.example.corridorshare`, which Google Play
  rejects. Changing it requires registering the new package in the Firebase
  console and replacing `android/app/google-services.json`.
- Without `android/key.properties` a release build is signed with the debug
  key and must not be published. Create an upload keystore and
  `android/key.properties` (both gitignored); the expected keys are listed at
  the top of `android/app/build.gradle.kts`.
- Phone-number sign-in on Android also needs the app's SHA-1 and SHA-256
  fingerprints added in the Firebase console.

## Known gaps

These are real limitations of the current app, in rough order of impact.

1. **Money is not enforced by a server.** The Cloud Functions (`acceptOffer`,
   `payToEscrow`, OTP verification, cancellation) exist but are not deployed
   and the app never calls them. Deploying them needs the Blaze plan. Until
   then escrow is decided on the user's own phone. Agreement, pickup and the
   hand-over PIN are enforced by `firestore.rules` instead, with these limits:
   the owner of a parcel or trip can still edit it freely (re-open a matched
   parcel, change booked capacity), a delivery cannot be cancelled by its
   participants, and only an admin (see step 2) can close a dispute or unlock
   a delivery after five wrong PINs.
2. **The wallet is demo credit and its escrow is bookkeeping, not a
   guarantee.** Balances are a ledger in Firestore
   (`users/{uid}/wallet_transactions`), added up by the app; topping up is
   free. The rules tie every hold, release, payout and refund to a real
   delivery, the right person and the agreed price, and nothing can be edited
   or deleted. They cannot add up a ledger, so "not more than the balance" is
   checked by the app only, a deal can be agreed without credit, and its
   traveller is credited on delivery all the same. Each person's entries are
   written by their own phone, at the latest when they open the wallet.
   The deal timeline shows delivery progress, not payment confirmation.
   Check the demo wallet ledger for recorded transactions. On the Linux
   desktop build (REST) the wallet and reviews are still in memory.
3. **Ratings shown are not computed from reviews.** Reviews are stored in
   Firestore and their average is shown above the review list, but the rating
   on a profile is the stored `ratingAvg` (5.0 for everyone, nothing updates
   it) and the one on an offer is whatever the offer was created with.
4. **The admin dashboard is partly made up.** Its KPIs add fixed numbers to
   the real counts and the identity queue is a hardcoded list; approving an
   identity changes nothing on the server. Closing a dispute with "refund
   the sender" marks the delivery `escrowRefunded`, which is what stops the
   traveller's payout; every other outcome, "dismiss" included, pays the
   traveller. Covered by data-source and emulator tests only: no account has
   the admin claim yet (step 2).
5. **Photo upload has not been run on a device.** The traveller must take or
   choose a pickup-proof photo, which is uploaded to Cloudinary and shown to
   both sides. The Android app builds with it on CI, and it is covered by
   tests with a stand-in camera and image host, but no real camera, picker or
   upload has been observed. A live build without `CLOUDINARY_CLOUD_NAME`
   refuses the upload, so pickup cannot be confirmed there. Parcel photos
   (`Parcel.photoUrl`) are still not picked, uploaded or shown.
6. **Identity approval is bypassed.** `UserDto.toDomain` treats any `verified`
   user as identity-approved, so travellers can post trips without admin
   review. Removing the shortcut needs an admin (step 2) first.
7. **Status messages can be imitated.** "Deal agreed" style messages are
   ordinary chat messages with the sender name `System`. A participant could
   write one by hand. They should come from a Cloud Function.
8. **No push notifications.** `firebase_messaging` is a dependency but nothing
   registers a device or sends a notification; new messages only appear while
   the app is open. Sending a notification needs a trusted server (Cloud
   Functions on the Blaze plan, or another backend holding a service-account
   key), so it cannot be done on the free plan alone.
9. **Much of the UI is English-only** even though Bangla is offered; many
   screens use hardcoded strings instead of the ARB files.
