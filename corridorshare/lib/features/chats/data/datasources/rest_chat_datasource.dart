import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/firebase/firestore_rest_service.dart';
import 'package:corridorshare/features/chats/data/datasources/chat_datasource.dart';
import 'package:corridorshare/features/chats/data/datasources/in_memory_chat_datasource.dart';
import 'package:corridorshare/features/chats/data/models/chat_message_dto.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_conversation.dart';
import 'package:corridorshare/features/offers/data/datasources/offer_datasource.dart';
import 'package:corridorshare/features/offers/data/models/offer_dto.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_status.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Development-only chat data source for platforms without a native Firebase
/// SDK (Linux desktop), talking to Firestore over REST.
///
/// It keeps a local cache, loads demo seed data and does not report remote
/// failures, so it must not be used for production builds. Android, iOS and
/// web use `FirestoreChatDataSource`.
class RestChatDataSource implements ChatDataSource {
  RestChatDataSource({
    this.firestore,
    FirestoreRestService? restService,
    required this._offerDataSource,
    bool seed = true,
    String? storageFileName,
  })  : _hasCustomRestService = restService != null,
        _restService = restService ?? FirestoreRestService.instance,
        _storageFileName = storageFileName ?? 'chat_messages.json' {
    _broadcastController = StreamController<List<ChatMessageDto>>.broadcast();
    if (seed) {
      for (final msg in InMemoryChatDataSource.seedMessages()) {
        _messages[msg.id] = msg;
      }
    }
    _loadFromLocalStorage();
  }

  final FirebaseFirestore? firestore;
  final bool _hasCustomRestService;
  final FirestoreRestService _restService;
  final OfferDataSource _offerDataSource;
  final String _storageFileName;

  final Map<String, ChatMessageDto> _messages = {};
  final Set<String> _deletedConversations = <String>{};
  late final StreamController<List<ChatMessageDto>> _broadcastController;

  bool get _useNativeFirestore =>
      firestore != null || Firebase.apps.isNotEmpty;

  bool get _canSyncRemote =>
      _useNativeFirestore ||
      _hasCustomRestService ||
      _restService.isAuthenticated;

  CollectionReference<Map<String, dynamic>> get _conversationsCollection =>
      (firestore ?? FirebaseFirestore.instance).collection('conversations');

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
        debugPrint('Failed to resolve local chat storage file: $e');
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
      final decoded = json.decode(content);
      if (decoded is List<dynamic>) {
        for (final item in decoded) {
          if (item is Map<String, dynamic>) {
            final msg = ChatMessageDto.fromJson(item);
            _messages[msg.id] = msg;
          }
        }
      } else if (decoded is Map<String, dynamic>) {
        final deleted = decoded['deletedConversations'];
        if (deleted is List<dynamic>) {
          for (final id in deleted) {
            if (id is String) _deletedConversations.add(id);
          }
        }
        final msgs = decoded['messages'];
        if (msgs is List<dynamic>) {
          for (final item in msgs) {
            if (item is Map<String, dynamic>) {
              final msg = ChatMessageDto.fromJson(item);
              if (!_deletedConversations.contains(msg.offerId)) {
                _messages[msg.id] = msg;
              }
            }
          }
        }
        for (final delId in _deletedConversations) {
          _messages.removeWhere((_, m) => m.offerId == delId);
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to load chat messages from local storage: $e');
      }
    }
  }

  void _saveToLocalStorage() {
    try {
      final file = _getStorageFile();
      if (file == null) return;
      final payload = <String, dynamic>{
        'messages': _messages.values.map((m) => m.toJson()).toList(),
        'deletedConversations': _deletedConversations.toList(),
      };
      file.writeAsStringSync(json.encode(payload));
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to save chat messages to local storage: $e');
      }
    }
  }

  List<ChatMessageDto> _getOfferMessages(String offerId) {
    if (_deletedConversations.contains(offerId)) return const <ChatMessageDto>[];
    final list = _messages.values.where((m) => m.offerId == offerId).toList();
    list.sort((a, b) {
      final da = DateTime.tryParse(a.createdAt) ?? DateTime(1970);
      final db = DateTime.tryParse(b.createdAt) ?? DateTime(1970);
      return da.compareTo(db);
    });
    return list;
  }

  Future<Map<String, dynamic>> _buildConversationMetadata(
    ChatMessageDto item,
  ) async {
    final participants = <String>{
      if (item.senderId.isNotEmpty) item.senderId,
    };
    String? senderId;
    String? travellerId;

    try {
      final offer = await _offerDataSource.getOfferById(item.offerId);
      if (offer.senderId.isNotEmpty) {
        senderId = offer.senderId;
        participants.add(offer.senderId);
      }
      if (offer.travellerId.isNotEmpty) {
        travellerId = offer.travellerId;
        participants.add(offer.travellerId);
      }
    } catch (_) {
      // Pre-deal / direct conversation (not tied to an Offer)
      if (item.offerId.startsWith('traveller_')) {
        final tid = item.offerId.substring('traveller_'.length);
        if (tid.isNotEmpty) {
          travellerId = tid;
          participants.add(tid);
        }
        if (item.senderId.isNotEmpty && item.senderId != tid) {
          senderId = item.senderId;
        }
      } else if (item.offerId.startsWith('sender_')) {
        final sid = item.offerId.substring('sender_'.length);
        if (sid.isNotEmpty) {
          senderId = sid;
          participants.add(sid);
        }
        if (item.senderId.isNotEmpty && item.senderId != sid) {
          travellerId = item.senderId;
        }
      }
    }

    // Include any other senders already seen in this conversation
    for (final msg in _messages.values) {
      if (msg.offerId == item.offerId && msg.senderId.isNotEmpty) {
        participants.add(msg.senderId);
      }
    }

    return <String, dynamic>{
      'id': item.offerId,
      'participants': participants.toList(),
      'senderId': ?senderId,
      'travellerId': ?travellerId,
      'lastMessageText': item.text,
      'lastMessageTime': item.createdAt,
      'lastSenderId': item.senderId,
      'lastSenderName': item.senderName,
      'updatedAt': item.createdAt,
    };
  }

  @override
  Future<ChatMessageDto> sendMessage(ChatMessageDto message) async {
    final docId = message.id.isNotEmpty
        ? message.id
        : 'msg_${DateTime.now().millisecondsSinceEpoch}';
    final item = message.copyWith(id: docId);

    // 1. Immediately store in local memory and disk cache so restarts never lose it
    _deletedConversations.remove(item.offerId);
    _messages[item.id] = item;
    _saveToLocalStorage();

    // 2. Broadcast immediately for instant UI reaction
    _broadcastController.add(_getOfferMessages(item.offerId));

    // 3. Persist to Firestore database with participant metadata for security rules
    try {
      if (_canSyncRemote) {
        final convMeta = await _buildConversationMetadata(item);
        if (_useNativeFirestore) {
          await _conversationsCollection
              .doc(item.offerId)
              .collection('messages')
              .doc(docId)
              .set(item.toJson());
          await _conversationsCollection
              .doc(item.offerId)
              .set(convMeta, SetOptions(merge: true));
        } else {
          await _restService.setDocument(
            'conversations/${item.offerId}/messages',
            docId,
            item.toJson(),
          );
          await _restService.setDocument(
            'conversations',
            item.offerId,
            convMeta,
          );
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Firestore sendMessage remote sync note: $e');
      }
    }

    return item;
  }

  @override
  Future<void> deleteConversation(String offerId) async {
    _deletedConversations.add(offerId);
    final msgIds = _messages.values
        .where((m) => m.offerId == offerId)
        .map((m) => m.id)
        .toList();
    _messages.removeWhere((_, m) => m.offerId == offerId);
    _saveToLocalStorage();
    _broadcastController.add(const <ChatMessageDto>[]);

    try {
      if (_canSyncRemote) {
        if (_useNativeFirestore) {
          final snap = await _conversationsCollection
              .doc(offerId)
              .collection('messages')
              .get();
          for (final doc in snap.docs) {
            await doc.reference.delete();
          }
          await _conversationsCollection.doc(offerId).delete();
        } else {
          for (final id in msgIds) {
            await _restService.deleteDocument(
              'conversations/$offerId/messages',
              id,
            );
          }
          await _restService.deleteDocument('conversations', offerId);
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Firestore deleteConversation note for $offerId: $e');
      }
    }
  }

  @override
  Future<void> deleteMessage(String offerId, String messageId) async {
    _messages.remove(messageId);
    _saveToLocalStorage();
    _broadcastController.add(_getOfferMessages(offerId));

    try {
      if (_canSyncRemote) {
        if (_useNativeFirestore) {
          await _conversationsCollection
              .doc(offerId)
              .collection('messages')
              .doc(messageId)
              .delete();
        } else {
          await _restService.deleteDocument(
            'conversations/$offerId/messages',
            messageId,
          );
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Firestore deleteMessage note for $messageId: $e');
      }
    }
  }

  Future<void> _syncMessagesFromFirestore(String offerId) async {
    if (!_canSyncRemote || _deletedConversations.contains(offerId)) return;
    try {
      if (_useNativeFirestore) {
        final snapshot = await _conversationsCollection
            .doc(offerId)
            .collection('messages')
            .orderBy('createdAt', descending: false)
            .get();
        bool changed = false;
        for (final doc in snapshot.docs) {
          final data = Map<String, dynamic>.from(doc.data());
          data['id'] = doc.id;
          final dto = ChatMessageDto.fromJson(data);
          if (!_messages.containsKey(dto.id) || _messages[dto.id] != dto) {
            _messages[dto.id] = dto;
            changed = true;
          }
        }
        if (changed) {
          _saveToLocalStorage();
          _broadcastController.add(_getOfferMessages(offerId));
        }
      } else {
        final docs =
            await _restService.getDocuments('conversations/$offerId/messages');
        bool changed = false;
        for (final map in docs) {
          final dto = ChatMessageDto.fromJson(map);
          if (!_messages.containsKey(dto.id) || _messages[dto.id] != dto) {
            _messages[dto.id] = dto;
            changed = true;
          }
        }
        if (changed) {
          _saveToLocalStorage();
          _broadcastController.add(_getOfferMessages(offerId));
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Firestore chat sync error for $offerId: $e');
      }
    }
  }

  @override
  Stream<List<ChatMessageDto>> getMessagesStream(String offerId) async* {
    // 1. Immediately yield local & seeded messages
    yield _getOfferMessages(offerId);

    // 2. Fetch from Firestore database in background to sync
    unawaited(_syncMessagesFromFirestore(offerId));

    // 3. If native Firestore, listen to real-time snapshots
    if (_useNativeFirestore) {
      final snapStream = _conversationsCollection
          .doc(offerId)
          .collection('messages')
          .orderBy('createdAt', descending: false)
          .snapshots();

      yield* snapStream.map((snapshot) {
        if (_deletedConversations.contains(offerId)) {
          return const <ChatMessageDto>[];
        }
        for (final doc in snapshot.docs) {
          final data = Map<String, dynamic>.from(doc.data());
          data['id'] = doc.id;
          final dto = ChatMessageDto.fromJson(data);
          _messages[dto.id] = dto;
        }
        _saveToLocalStorage();
        return _getOfferMessages(offerId);
      });
    } else {
      // 4. Yield live updates from local broadcast controller
      yield* _broadcastController.stream
          .map((_) => _getOfferMessages(offerId));
    }
  }

  @override
  Stream<List<ChatConversation>> watchConversations(
    String currentUserId,
  ) async* {
    yield await getConversations(currentUserId);
    yield* _broadcastController.stream
        .asyncMap((_) => getConversations(currentUserId));
  }

  @override
  Future<void> markConversationRead(
    String conversationId,
    String userId,
  ) async {}

  @override
  Future<List<ChatConversation>> getConversations(String currentUserId) async {
    List<OfferDto> userOffers = const <OfferDto>[];
    try {
      userOffers = await _offerDataSource.getOffersForUser(currentUserId);
    } catch (_) {
      userOffers = const <OfferDto>[];
    }

    final conversations = <ChatConversation>[];
    final seenIds = <String>{};

    for (final offer in userOffers) {
      if (_deletedConversations.contains(offer.id)) continue;
      seenIds.add(offer.id);

      // Background sync from remote database
      unawaited(_syncMessagesFromFirestore(offer.id));

      final isSender = offer.senderId == currentUserId;
      final counterpartId = isSender ? offer.travellerId : offer.senderId;
      final counterpartName = isSender ? offer.travellerName : offer.senderName;

      final offerMsgs = _getOfferMessages(offer.id);

      final lastText = offerMsgs.isNotEmpty
          ? offerMsgs.last.text
          : 'Offer initiated for ৳${offer.price.toStringAsFixed(0)}';
      final lastTime = offerMsgs.isNotEmpty
          ? (DateTime.tryParse(offerMsgs.last.createdAt) ?? DateTime.now())
          : (DateTime.tryParse(offer.updatedAt) ?? DateTime.now());

      int unread = 0;
      bool isVerified = true;
      String? customTag;
      String? customTagType;

      if (offer.id == 'offer-rafi') {
        unread = 2;
        isVerified = true;
        customTag = 'Agreed';
        customTagType = 'agreed';
      } else if (offer.id == 'offer-nila') {
        unread = 1;
        isVerified = true;
        customTag = 'Counter-offer';
        customTagType = 'counter';
      } else if (offer.id == 'offer-sabbir') {
        unread = 0;
        isVerified = false;
        customTag = 'Disputed';
        customTagType = 'disputed';
      } else if (offer.id == 'offer-imran') {
        unread = 0;
        isVerified = true;
        customTag = 'Delivered';
        customTagType = 'delivered';
      } else if (offer.id == 'offer-support') {
        unread = 0;
        isVerified = false;
        customTag = 'Help';
        customTagType = 'help';
      } else {
        if (offer.status == 'accepted') {
          customTag = 'Agreed';
          customTagType = 'agreed';
        } else {
          customTag = 'Pending';
          customTagType = 'pending';
        }
      }

      conversations.add(
        ChatConversation(
          offerId: offer.id,
          counterpartId: counterpartId,
          counterpartName: counterpartName,
          parcelTitle: offer.parcelTitle,
          fromDistrict: offer.fromDistrict,
          toDistrict: offer.toDistrict,
          price: offer.price,
          offerStatus: OfferStatus.values.firstWhere(
            (e) => e.name == offer.status,
            orElse: () => OfferStatus.pendingTraveller,
          ),
          lastMessageText: lastText,
          lastMessageTime: lastTime,
          unreadCount: unread,
          isVerified: isVerified,
          customTag: customTag,
          customTagType: customTagType,
        ),
      );
    }

    // Also include pre-deal / direct conversations from remote & local cache
    final remoteDirectDocs = <String, Map<String, dynamic>>{};
    if (_canSyncRemote) {
      try {
        if (_useNativeFirestore) {
          final snap = await _conversationsCollection
              .where('participants', arrayContains: currentUserId)
              .get();
          for (final doc in snap.docs) {
            remoteDirectDocs[doc.id] = Map<String, dynamic>.from(doc.data());
          }
        } else {
          final docs = await _restService.getDocuments('conversations');
          for (final doc in docs) {
            final id = doc['id'] as String? ?? '';
            if (id.isEmpty) continue;
            final participants = doc['participants'] as List<dynamic>?;
            final isParticipant =
                (participants?.contains(currentUserId) ?? false) ||
                    doc['senderId'] == currentUserId ||
                    doc['travellerId'] == currentUserId ||
                    doc['lastSenderId'] == currentUserId;
            if (isParticipant) {
              remoteDirectDocs[id] = doc;
            }
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Firestore getConversations direct sync note: $e');
        }
      }
    }

    final directIds = <String>{
      ...remoteDirectDocs.keys,
      ..._messages.values.map((m) => m.offerId),
    }.where(
      (id) => !seenIds.contains(id) && !_deletedConversations.contains(id),
    );

    for (final convId in directIds) {
      unawaited(_syncMessagesFromFirestore(convId));
      final msgs = _getOfferMessages(convId);
      final remoteMeta = remoteDirectDocs[convId];

      final isLocalParticipant = msgs.any((m) => m.senderId == currentUserId) ||
          convId == 'traveller_$currentUserId' ||
          convId == 'sender_$currentUserId';
      if (remoteMeta == null && !isLocalParticipant) continue;

      final otherMsg = msgs.cast<ChatMessageDto?>().firstWhere(
            (m) => m!.senderId != currentUserId,
            orElse: () => null,
          );

      final counterpartId = otherMsg?.senderId ??
          (convId.startsWith('traveller_')
              ? convId.substring('traveller_'.length)
              : (convId.startsWith('sender_')
                  ? convId.substring('sender_'.length)
                  : (remoteMeta?['travellerId'] as String? ??
                      remoteMeta?['senderId'] as String? ??
                      'peer')));
      final counterpartName = otherMsg?.senderName ??
          (convId.startsWith('traveller_')
              ? 'Traveller'
              : (convId.startsWith('sender_') ? 'Sender' : 'Direct Chat'));

      final lastText = msgs.isNotEmpty
          ? msgs.last.text
          : (remoteMeta?['lastMessageText'] as String? ?? '');
      final lastTimeStr = msgs.isNotEmpty
          ? msgs.last.createdAt
          : (remoteMeta?['lastMessageTime'] as String? ?? '');
      final lastTime = DateTime.tryParse(lastTimeStr) ?? DateTime.now();

      conversations.add(
        ChatConversation(
          offerId: convId,
          counterpartId: counterpartId,
          counterpartName: counterpartName,
          parcelTitle: 'Direct inquiry',
          fromDistrict: '',
          toDistrict: '',
          price: 0,
          offerStatus: OfferStatus.pendingTraveller,
          lastMessageText: lastText,
          lastMessageTime: lastTime,
          unreadCount: 0,
          isVerified: true,
          customTag: 'Direct',
          customTagType: 'pending',
        ),
      );
    }

    conversations.sort((a, b) => b.lastMessageTime.compareTo(a.lastMessageTime));
    return conversations;
  }
}
