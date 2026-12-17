# Production readiness

Last reviewed: 2026-12-17, branch `parted-production-readiness`.

This page records what was measured, not what is intended. "Verified" means a
command was run and its result observed.

## What works and how it was verified

| Area | State | Evidence |
| --- | --- | --- |
| Build from a fresh clone | Works | `flutter analyze`: no issues. `flutter test`: 293 pass, with only the placeholder `.env` |
| Chat (send, receive, list, unread, hide) | Real-time on Firestore | 19 data-source tests; 12 security-rule tests on the Firestore emulator; the same write and read sequence succeeded against the live project using two test accounts |
| Offers (propose, counter, accept, reject) | Server-backed, transactional | 8 data-source tests |
| Agreement (offer, parcel, trip and delivery change in one transaction) | Atomic, enforced by the security rules | 14 data-source tests; 8 security-rule tests on the emulator. Not run against the live project |
| Pickup, hand-over PIN (secret from the traveller, 5 attempts), disputes | Enforced by the security rules | 16 data-source tests; 15 security-rule tests on the emulator. Not run against the live project |
| Security rules (chat, profiles, offers, parcels, trips, deliveries) | Written and tested, **not deployed** | `rules-test/` on the emulator: 35 pass |
| Android debug build | Works | `flutter build apk --debug` produced an APK (before the signing change below) |
| Android release signing | Configured | `gradlew :app:signingReport`: release uses `key.properties` when present, the debug key otherwise |
| Android release build | **Not verified** | The build exhausted the memory of the 7 GB development laptop and was abandoned. Build it on CI or a larger machine |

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
2. **Wallet, reviews and the admin dashboard are in-memory.** Balances, ratings
   and KPIs reset when the app restarts and are not shared between users. The
   wallet is demo money.
3. **Trips, parcels and deliveries still hide server errors.** Their Firestore
   data sources log a failed write and carry on, and deliveries keep a local
   cache. They need the same treatment chat and offers received here.
4. **No photo upload.** Cloudinary is configured, but no screen picks or
   uploads an image, so parcel and pickup-proof photos do not exist yet.
5. **Identity approval is bypassed.** `UserDto.toDomain` treats any `verified`
   user as identity-approved, so travellers can post trips without admin
   review. Removing the shortcut needs an admin (step 2) first.
6. **Status messages can be imitated.** "Deal agreed" style messages are
   ordinary chat messages with the sender name `System`. A participant could
   write one by hand. They should come from a Cloud Function.
7. **No push notifications.** `firebase_messaging` is a dependency but nothing
   registers a device or sends a notification; new messages only appear while
   the app is open.
8. **Much of the UI is English-only** even though Bangla is offered; many
   screens use hardcoded strings instead of the ARB files.
