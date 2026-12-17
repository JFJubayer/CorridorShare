# CorridorShare (Flutter, Firebase)

A peer-to-peer crowd-shipping app for Bangladesh. Senders post parcels, travelers
post trips, they agree on a price, the traveler delivers.

This subproject is the **Firebase** variant. The sibling `corridorshare-app/`
uses Supabase. They share product intent but live on separate stacks so we can
evaluate both during the CSE-3102 sprint.

## Tech

- Flutter (stable), Dart 3.12, Material 3
- Riverpod for state, go_router for routing
- freezed + json_serializable for models
- Firebase: Auth (email/password, phone OTP), Firestore. Cloud Functions are
  written (`functions/`) but not deployed or called yet
- Cloudinary for image storage (unsigned upload preset); `image_picker` for
  the camera and photo library. Used by the pickup-proof photo so far
- `flutter_localizations` + ARB (`en`, `bn`)

## Folder layout

```text
lib/
  main.dart            // bootstraps Firebase and ProviderScope
  app.dart             // MaterialApp.router + theme + l10n
  core/                // theme, router, l10n, errors, utils, firebase bootstrap
  features/            // one folder per feature
    auth/
      domain/          // entities, repository interfaces, use cases
      data/            // DTOs, datasources, repository impls
      presentation/    // widgets + Riverpod notifiers
    home/ my_posts/ chats/ profile/
test/
  core/ features/
tool/
  run_emulators.sh     // Firebase emulator suite
firestore.rules        // deny-by-default, participant-only access, admin claim
rules-test/            // emulator tests for firestore.rules
firebase.json
```

## Quick start

Requires **Flutter 3.44.6** (Dart 3.12.2), the version recorded in `.metadata`
and pinned in CI. Newer stable releases deprecate `package:flutter/material.dart`
and fail analysis.

```bash
cp .env.example .env        # then set CLOUDINARY_CLOUD_NAME
flutter pub get
flutter run                 # Android, iOS or web: uses the live Firebase project
```

`.env` is bundled into the app, so it must exist before any build or test, and
it must only hold client-side identifiers (never secrets). It is gitignored.

Generated code (`*.freezed.dart`, `*.g.dart`, `lib/l10n/generated/`) is
committed. Regenerate after changing a model or an ARB file:

```bash
dart run build_runner build --delete-conflicting-outputs
```

### Data modes

| How it is started | Data |
| --- | --- |
| `flutter run` on Android, iOS, web | Live Firebase project (`corridorshare-dev`) through the native SDK |
| `flutter run -d linux` | Same project over REST. Development only: `Rest*DataSource` classes cache locally, load demo seed data and hide server errors |
| `flutter run --dart-define=FIREBASE_ENABLED=false` | No backend. In-memory demo data that resets on restart |

### Building for Android on a low-memory machine

`android/gradle.properties` (Flutter's default) allows Gradle an 8 GB heap. On
a machine with 8 GB of RAM or less this can freeze the system. Cap it for your
own machine in `~/.gradle/gradle.properties`, which overrides the project file:

```properties
org.gradle.jvmargs=-Xmx2g -XX:MaxMetaspaceSize=1g
```

## Checks

```bash
tool/check.sh               # analyze + tests + Cloud Functions build
cd rules-test && npm install && npm test   # firestore.rules on the emulator (needs Java 11+)
```

CI (`.github/workflows/corridorshare-ci.yml` at the repository root) runs
analysis and tests on every push and pull request that touches `corridorshare/`.

## Deploying

See [docs/production_readiness.md](docs/production_readiness.md) for the
deployment steps, what has been verified, and what is still missing before
this can be offered to the public.

## Increments Delivered & Verified (CSE-3102)

All four course increments have been built, rigorously tested, and verified:

1. **Increment 1 — Trips, Parcels, and Routing Foundation**:
   - Bangladesh 64-districts dataset (`core/constants/bangladesh_districts.dart`).
   - Clean Architecture domain models, status lifecycles, and use cases for trips and parcels.
   - Prohibited items declaration verification and form validations.
   - Home dual-feed and My Posts tabs.
   - [docs/increment_1.md](docs/increment_1.md)

2. **Increment 2 — Matching, Offers, and Realtime Chat**:
   - Corridor route, deadline, capacity, and traveller no-carry restriction matching engine.
   - Bidirectional offer and counter-offer negotiation state machine.
   - Parcel status integration (`matched` on offer acceptance).
   - Realtime offer-linked message stream and chat composer.
   - [docs/increment_2.md](docs/increment_2.md)

3. **Increment 3 — Verification & Delivery Tracking**:
   - Pickup proof capture with condition checklist and photo verification (`inTransit`).
   - Two-Factor delivery verification via 4-digit recipient PIN (`delivered`).
   - Dispute reporting mechanism (`disputed`).
   - Real-time 3-stage delivery timeline tracking widget.
   - [docs/increment_3.md](docs/increment_3.md)

4. **Increment 4 — Demo Wallet, Reviews, and Admin Oversight**:
   - Demo-only simulated BDT wallet with ledger history, top-up actions, and escrow lifecycle.
   - Peer ratings (1–5 stars) and review feedback.
   - Administrative KPI dashboard and dispute escalation queue with refund/payout actions.
   - [docs/increment_4.md](docs/increment_4.md)

## Contributing

Branch off `parted`. Run `tool/check.sh` before pushing, and the rules tests
when `firestore.rules` changes. Keep PRs small and tested.
