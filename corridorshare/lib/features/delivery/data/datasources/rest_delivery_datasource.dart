import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/core/firebase/firestore_rest_service.dart';
import 'package:corridorshare/features/delivery/data/datasources/delivery_datasource.dart';
import 'package:corridorshare/features/delivery/data/models/delivery_dto.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Development-only delivery data source for platforms without a native
/// Firebase SDK (Linux desktop), talking to Firestore over REST.
///
/// It keeps a local file cache and does not report remote failures, so it
/// must not be used for production builds. Android, iOS and web use
/// `FirestoreDeliveryDataSource`.
class RestDeliveryDataSource implements DeliveryDataSource {
  RestDeliveryDataSource({
    this.firestore,
    FirestoreRestService? restService,
    String? storageFileName,
    this.currentUserIdGetter,
  })  : _hasCustomRestService = restService != null,
        _restService = restService ?? FirestoreRestService.instance,
        _storageFileName = storageFileName ?? 'deliveries.json' {
    _loadFromLocalStorage();
  }

  final FirebaseFirestore? firestore;
  final bool _hasCustomRestService;
  final FirestoreRestService _restService;
  final String _storageFileName;
  final String? Function()? currentUserIdGetter;
  final Map<String, DeliveryDto> _deliveries = <String, DeliveryDto>{};

  bool get _useNativeFirestore =>
      firestore != null || Firebase.apps.isNotEmpty;

  bool get _canSyncRemote =>
      _useNativeFirestore ||
      _hasCustomRestService ||
      _restService.isAuthenticated;

  CollectionReference<Map<String, dynamic>> get _collection =>
      (firestore ?? FirebaseFirestore.instance).collection('deliveries');

  File? _getStorageFile() {
    if (kIsWeb) return null;
    try {
      String? dirPath;
      if (Platform.isLinux || Platform.isMacOS) {
        final home = Platform.environment['HOME'] ?? Directory.current.path;
        dirPath = '$home/.corridorshare';
      } else if (Platform.isWindows) {
        final appData =
            Platform.environment['APPDATA'] ?? Directory.current.path;
        dirPath = '$appData/CorridorShare';
      } else if (Platform.isAndroid || Platform.isIOS) {
        dirPath = Directory.systemTemp.path;
      }
      if (dirPath != null) {
        final dir = Directory(dirPath);
        if (!dir.existsSync()) {
          dir.createSync(recursive: true);
        }
        return File('${dir.path}/$_storageFileName');
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to resolve local deliveries storage file: $e');
      }
    }
    return null;
  }

  void _loadFromLocalStorage() {
    try {
      final file = _getStorageFile();
      if (file == null || !file.existsSync()) return;
      final content = file.readAsStringSync();
      if (content.trim().isEmpty) return;
      final jsonList = json.decode(content) as List<dynamic>;
      for (final item in jsonList) {
        if (item is Map<String, dynamic>) {
          final dto = DeliveryDto.fromJson(item);
          _deliveries[dto.id] = dto;
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to load deliveries from local storage: $e');
      }
    }
  }

  void _saveToLocalStorage() {
    try {
      final file = _getStorageFile();
      if (file == null) return;
      final jsonList = _deliveries.values.map((d) => d.toJson()).toList();
      file.writeAsStringSync(json.encode(jsonList));
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to save deliveries to local storage: $e');
      }
    }
  }

  Future<void> _syncForUser(String userId) async {
    if (!_canSyncRemote || userId.isEmpty) return;
    try {
      if (_useNativeFirestore) {
        final senderSnap =
            await _collection.where('senderId', isEqualTo: userId).get();
        final travellerSnap =
            await _collection.where('travellerId', isEqualTo: userId).get();
        for (final doc in <QueryDocumentSnapshot<Map<String, dynamic>>>[
          ...senderSnap.docs,
          ...travellerSnap.docs,
        ]) {
          final map = Map<String, dynamic>.from(doc.data());
          map['id'] = doc.id;
          final dto = DeliveryDto.fromJson(map);
          _deliveries[dto.id] = dto;
        }
      } else {
        final docs = await _restService.getDocuments('deliveries');
        for (final map in docs) {
          final dto = DeliveryDto.fromJson(map);
          if (dto.senderId == userId || dto.travellerId == userId) {
            _deliveries[dto.id] = dto;
          }
        }
      }
      _saveToLocalStorage();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Firestore getDeliveriesForUser remote sync note: $e');
      }
    }
  }

  @override
  bool get keepsParcelInStep => false;

  @override
  bool get checksPinRemotely => false;

  @override
  Future<DeliveryDto> getDeliveryById(String id) async {
    if (_deliveries.containsKey(id)) {
      return _deliveries[id]!;
    }
    if (_canSyncRemote) {
      try {
        if (_useNativeFirestore) {
          final doc = await _collection.doc(id).get();
          if (doc.exists && doc.data() != null) {
            final map = Map<String, dynamic>.from(doc.data()!);
            map['id'] = doc.id;
            final dto = DeliveryDto.fromJson(map);
            _deliveries[dto.id] = dto;
            _saveToLocalStorage();
            return dto;
          }
        } else {
          final map = await _restService.getDocument('deliveries', id);
          if (map != null) {
            final dto = DeliveryDto.fromJson(map);
            _deliveries[dto.id] = dto;
            _saveToLocalStorage();
            return dto;
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Firestore getDeliveryById error: $e');
        }
      }
    }
    throw const NotFoundFailure('Delivery record not found');
  }

  @override
  Future<DeliveryDto> getDeliveryByParcelId(String parcelId) async {
    DeliveryDto? findLocal() => _deliveries.values.cast<DeliveryDto?>().firstWhere(
          (d) => d!.parcelId == parcelId,
          orElse: () => null,
        );

    final existing = findLocal();
    if (existing != null) {
      return existing;
    }

    if (_canSyncRemote) {
      try {
        final uid = currentUserIdGetter?.call();
        if (uid != null && uid.isNotEmpty) {
          await _syncForUser(uid);
          final synced = findLocal();
          if (synced != null) return synced;
        }
        if (!_useNativeFirestore) {
          final docs = await _restService.getDocuments('deliveries');
          for (final map in docs) {
            final dto = DeliveryDto.fromJson(map);
            if (dto.parcelId == parcelId) {
              _deliveries[dto.id] = dto;
              _saveToLocalStorage();
              return dto;
            }
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Firestore getDeliveryByParcelId error: $e');
        }
      }
    }
    throw const NotFoundFailure('Delivery record for parcel not found');
  }

  @override
  Future<List<DeliveryDto>> getDeliveriesForUser(String userId) async {
    await _syncForUser(userId);
    final list = _deliveries.values
        .where((d) => d.senderId == userId || d.travellerId == userId)
        .toList();
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  @override
  Future<List<DeliveryDto>> getAllDeliveries() async {
    return List<DeliveryDto>.unmodifiable(_deliveries.values);
  }

  @override
  Future<DeliveryDto> createDelivery(DeliveryDto delivery) async {
    final docId = delivery.id.isNotEmpty
        ? delivery.id
        : 'del_${DateTime.now().millisecondsSinceEpoch}';
    final item = delivery.copyWith(id: docId);

    _deliveries[item.id] = item;
    _saveToLocalStorage();

    if (_canSyncRemote) {
      try {
        if (_useNativeFirestore) {
          await _collection.doc(docId).set(item.toJson());
        } else {
          await _restService.setDocument('deliveries', docId, item.toJson());
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Firestore createDelivery remote sync note: $e');
        }
      }
    }

    return item;
  }

  Future<void> _updateRemote(DeliveryDto updated) async {
    if (!_canSyncRemote) return;
    try {
      if (_useNativeFirestore) {
        await _collection
            .doc(updated.id)
            .set(updated.toJson(), SetOptions(merge: true));
      } else {
        await _restService.setDocument(
          'deliveries',
          updated.id,
          updated.toJson(),
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Firestore updateDelivery remote sync note: $e');
      }
    }
  }

  @override
  Future<DeliveryDto> confirmPickup({
    required String deliveryId,
    required String photoUrl,
    String? notes,
  }) async {
    final current = await getDeliveryById(deliveryId);
    final now = DateTime.now().toIso8601String();
    final updated = current.copyWith(
      status: 'inTransit',
      pickupPhotoUrl: photoUrl,
      pickupNotes: notes,
      pickedUpAt: now,
      updatedAt: now,
    );
    _deliveries[updated.id] = updated;
    _saveToLocalStorage();
    await _updateRemote(updated);
    return updated;
  }

  @override
  Future<DeliveryDto> verifyDelivery({
    required String deliveryId,
    required String inputPin,
    String? photoUrl,
  }) async {
    final current = await getDeliveryById(deliveryId);
    final now = DateTime.now().toIso8601String();
    final updated = current.copyWith(
      status: 'delivered',
      deliveredAt: now,
      updatedAt: now,
    );
    _deliveries[updated.id] = updated;
    _saveToLocalStorage();
    await _updateRemote(updated);
    return updated;
  }

  @override
  Future<DeliveryDto> reportDispute({
    required String deliveryId,
    required String reason,
    required String reporterId,
  }) async {
    final current = await getDeliveryById(deliveryId);
    final now = DateTime.now().toIso8601String();
    final updated = current.copyWith(
      status: 'disputed',
      isDisputed: true,
      disputeReason: reason,
      disputedBy: reporterId,
      disputedAt: now,
      updatedAt: now,
    );
    _deliveries[updated.id] = updated;
    _saveToLocalStorage();
    await _updateRemote(updated);
    return updated;
  }
}
