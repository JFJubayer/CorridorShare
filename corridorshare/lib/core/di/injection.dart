import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/config/cloudinary_config.dart';
import 'package:corridorshare/core/firebase/firebase_bootstrap.dart';
import 'package:corridorshare/core/storage/cloudinary_storage_service.dart';
import 'package:corridorshare/core/storage/in_memory_storage_service.dart';
import 'package:corridorshare/core/storage/storage_service.dart';
import 'package:corridorshare/core/storage/unconfigured_storage_service.dart';
import 'package:corridorshare/features/admin/data/datasources/admin_datasource.dart';
import 'package:corridorshare/features/admin/data/repositories/admin_repository_impl.dart';
import 'package:corridorshare/features/admin/domain/repositories/admin_repository.dart';
import 'package:corridorshare/features/auth/data/datasources/auth_datasource.dart';
import 'package:corridorshare/features/auth/data/datasources/fake_auth_datasource.dart';
import 'package:corridorshare/features/auth/data/datasources/firebase_auth_datasource.dart';
import 'package:corridorshare/features/auth/data/datasources/rest_auth_datasource.dart';
import 'package:corridorshare/features/auth/data/repositories/auth_repository_impl.dart';
import 'package:corridorshare/features/auth/domain/repositories/auth_repository.dart';
import 'package:corridorshare/features/auth/presentation/providers/auth_providers.dart';
import 'package:corridorshare/features/chats/data/datasources/chat_datasource.dart';
import 'package:corridorshare/features/chats/data/datasources/firestore_chat_datasource.dart';
import 'package:corridorshare/features/chats/data/datasources/in_memory_chat_datasource.dart';
import 'package:corridorshare/features/chats/data/datasources/rest_chat_datasource.dart';
import 'package:corridorshare/features/chats/data/repositories/chat_repository_impl.dart';
import 'package:corridorshare/features/chats/domain/repositories/chat_repository.dart';
import 'package:corridorshare/features/delivery/data/datasources/delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/datasources/firestore_delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/datasources/in_memory_delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/datasources/rest_delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/repositories/delivery_repository_impl.dart';
import 'package:corridorshare/features/delivery/domain/repositories/delivery_repository.dart';
import 'package:corridorshare/features/offers/data/datasources/firestore_offer_datasource.dart';
import 'package:corridorshare/features/offers/data/datasources/in_memory_offer_datasource.dart';
import 'package:corridorshare/features/offers/data/datasources/offer_datasource.dart';
import 'package:corridorshare/features/offers/data/datasources/rest_offer_datasource.dart';
import 'package:corridorshare/features/offers/data/repositories/offer_repository_impl.dart';
import 'package:corridorshare/features/offers/domain/repositories/offer_repository.dart';
import 'package:corridorshare/features/parcels/data/datasources/firestore_parcel_datasource.dart';
import 'package:corridorshare/features/parcels/data/datasources/in_memory_parcel_datasource.dart';
import 'package:corridorshare/features/parcels/data/datasources/parcel_datasource.dart';
import 'package:corridorshare/features/parcels/data/datasources/rest_parcel_datasource.dart';
import 'package:corridorshare/features/parcels/data/repositories/parcel_repository_impl.dart';
import 'package:corridorshare/features/parcels/domain/repositories/parcel_repository.dart';
import 'package:corridorshare/features/reviews/data/datasources/firestore_review_datasource.dart';
import 'package:corridorshare/features/reviews/data/datasources/in_memory_review_datasource.dart';
import 'package:corridorshare/features/reviews/data/datasources/review_datasource.dart';
import 'package:corridorshare/features/reviews/data/repositories/review_repository_impl.dart';
import 'package:corridorshare/features/reviews/domain/repositories/review_repository.dart';
import 'package:corridorshare/features/trips/data/datasources/firestore_trip_datasource.dart';
import 'package:corridorshare/features/trips/data/datasources/in_memory_trip_datasource.dart';
import 'package:corridorshare/features/trips/data/datasources/rest_trip_datasource.dart';
import 'package:corridorshare/features/trips/data/datasources/trip_datasource.dart';
import 'package:corridorshare/features/trips/data/repositories/trip_repository_impl.dart';
import 'package:corridorshare/features/trips/domain/repositories/trip_repository.dart';
import 'package:corridorshare/features/wallet/data/datasources/firestore_wallet_datasource.dart';
import 'package:corridorshare/features/wallet/data/datasources/in_memory_wallet_datasource.dart';
import 'package:corridorshare/features/wallet/data/datasources/wallet_datasource.dart';
import 'package:corridorshare/features/wallet/data/repositories/wallet_repository_impl.dart';
import 'package:corridorshare/features/wallet/domain/repositories/wallet_repository.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// --- Auth ---
final authDataSourceProvider = Provider<AuthDataSource>((ref) {
  if (Firebase.apps.isNotEmpty) {
    return FirebaseAuthDataSource();
  }
  if (FirebaseBootstrap.isEnabled) {
    return RestAuthDataSource();
  }
  return FakeAuthDataSource();
});

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepositoryImpl(ref.watch(authDataSourceProvider)),
);

// --- Trips ---
final tripDataSourceProvider = Provider<TripDataSource>((ref) {
  if (Firebase.apps.isNotEmpty) {
    return FirestoreTripDataSource(firestore: FirebaseFirestore.instance);
  }
  if (FirebaseBootstrap.isEnabled) {
    // No native Firebase SDK on this platform (Linux desktop development).
    return RestTripDataSource();
  }
  return InMemoryTripDataSource(seed: true);
});

final tripRepositoryProvider = Provider<TripRepository>((ref) {
  final dataSource = ref.watch(tripDataSourceProvider);
  return TripRepositoryImpl(dataSource);
});

// --- Parcels ---
final parcelDataSourceProvider = Provider<ParcelDataSource>((ref) {
  if (Firebase.apps.isNotEmpty) {
    return FirestoreParcelDataSource(firestore: FirebaseFirestore.instance);
  }
  if (FirebaseBootstrap.isEnabled) {
    // No native Firebase SDK on this platform (Linux desktop development).
    return RestParcelDataSource();
  }
  return InMemoryParcelDataSource(seed: true);
});

final parcelRepositoryProvider = Provider<ParcelRepository>((ref) {
  final dataSource = ref.watch(parcelDataSourceProvider);
  return ParcelRepositoryImpl(dataSource);
});

// --- Offers ---
final offerDataSourceProvider = Provider<OfferDataSource>((ref) {
  if (Firebase.apps.isNotEmpty) {
    return FirestoreOfferDataSource(
      firestore: FirebaseFirestore.instance,
      currentUserId: () => ref.read(currentUserProvider)?.id,
    );
  }
  if (FirebaseBootstrap.isEnabled) {
    // No native Firebase SDK on this platform (Linux desktop development).
    return RestOfferDataSource();
  }
  return InMemoryOfferDataSource(seed: true);
});

final offerRepositoryProvider = Provider<OfferRepository>((ref) {
  final dataSource = ref.watch(offerDataSourceProvider);
  return OfferRepositoryImpl(dataSource);
});

// --- Chats ---
final chatDataSourceProvider = Provider<ChatDataSource>((ref) {
  final offerDataSource = ref.watch(offerDataSourceProvider);
  if (Firebase.apps.isNotEmpty) {
    return FirestoreChatDataSource(
      firestore: FirebaseFirestore.instance,
      offerDataSource: offerDataSource,
      currentUserId: () => ref.read(currentUserProvider)?.id,
    );
  }
  if (FirebaseBootstrap.isEnabled) {
    // No native Firebase SDK on this platform (Linux desktop development).
    return RestChatDataSource(offerDataSource: offerDataSource);
  }
  return InMemoryChatDataSource(offerDataSource: offerDataSource, seed: true);
});

final chatRepositoryProvider = Provider<ChatRepository>((ref) {
  final dataSource = ref.watch(chatDataSourceProvider);
  return ChatRepositoryImpl(dataSource);
});

// --- Delivery ---
final deliveryDataSourceProvider = Provider<DeliveryDataSource>((ref) {
  if (Firebase.apps.isNotEmpty) {
    return FirestoreDeliveryDataSource(
      firestore: FirebaseFirestore.instance,
      currentUserId: () => ref.read(currentUserProvider)?.id,
    );
  }
  if (FirebaseBootstrap.isEnabled) {
    // No native Firebase SDK on this platform (Linux desktop development).
    return RestDeliveryDataSource(
      currentUserIdGetter: () => ref.read(currentUserProvider)?.id,
    );
  }
  return InMemoryDeliveryDataSource();
});

final deliveryRepositoryProvider = Provider<DeliveryRepository>((ref) {
  final dataSource = ref.watch(deliveryDataSourceProvider);
  return DeliveryRepositoryImpl(dataSource);
});

// --- Wallet ---
final walletDataSourceProvider = Provider<WalletDataSource>((ref) {
  if (Firebase.apps.isNotEmpty) {
    return FirestoreWalletDataSource(
      firestore: FirebaseFirestore.instance,
      currentUserId: () => ref.read(currentUserProvider)?.id,
      isAdmin: () => ref.read(isAdminProvider.future),
    );
  }
  // There is no REST variant: without the native Firebase SDK the demo
  // wallet lives in memory and is lost when the app closes.
  return InMemoryWalletDataSource();
});

final walletRepositoryProvider = Provider<WalletRepository>((ref) {
  final dataSource = ref.watch(walletDataSourceProvider);
  return WalletRepositoryImpl(dataSource);
});

// --- Reviews ---
final reviewDataSourceProvider = Provider<ReviewDataSource>((ref) {
  if (Firebase.apps.isNotEmpty) {
    return FirestoreReviewDataSource(
      firestore: FirebaseFirestore.instance,
      currentUserId: () => ref.read(currentUserProvider)?.id,
    );
  }
  // There is no REST variant: without the native Firebase SDK reviews live
  // in memory and are lost when the app closes.
  return InMemoryReviewDataSource();
});

final reviewRepositoryProvider = Provider<ReviewRepository>((ref) {
  final dataSource = ref.watch(reviewDataSourceProvider);
  return ReviewRepositoryImpl(dataSource);
});

// --- Admin ---
final adminDataSourceProvider = Provider<AdminDataSource>((ref) {
  return InMemoryAdminDataSource(
    tripDataSource: ref.watch(tripDataSourceProvider),
    parcelDataSource: ref.watch(parcelDataSourceProvider),
    deliveryDataSource: ref.watch(deliveryDataSourceProvider),
    walletDataSource: ref.watch(walletDataSourceProvider),
  );
});

final adminRepositoryProvider = Provider<AdminRepository>((ref) {
  return AdminRepositoryImpl(ref.watch(adminDataSourceProvider));
});

// --- Storage ---

/// Picks where photos are uploaded to.
///
/// [InMemoryStorageService] only pretends to upload, so it is used for demo
/// mode and tests alone. A live app ([usesRealFirebase]) without Cloudinary
/// gets a service that fails clearly instead, so a made-up photo address is
/// never saved to a real delivery.
StorageService resolveStorageService({
  required bool cloudinaryConfigured,
  required bool usesRealFirebase,
}) {
  if (cloudinaryConfigured) {
    return CloudinaryStorageService();
  }
  if (usesRealFirebase) {
    return const UnconfiguredStorageService();
  }
  return InMemoryStorageService();
}

final storageServiceProvider = Provider<StorageService>((ref) {
  return resolveStorageService(
    cloudinaryConfigured: CloudinaryConfig.isConfigured,
    usesRealFirebase: Firebase.apps.isNotEmpty || FirebaseBootstrap.isEnabled,
  );
});
