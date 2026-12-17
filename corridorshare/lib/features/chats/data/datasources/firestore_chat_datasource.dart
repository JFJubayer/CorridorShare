import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:corridorshare/core/errors/failure.dart';
import 'package:corridorshare/features/chats/data/datasources/chat_datasource.dart';
import 'package:corridorshare/features/chats/data/models/chat_message_dto.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_conversation.dart';
import 'package:corridorshare/features/chats/domain/entities/chat_ids.dart';
import 'package:corridorshare/features/offers/data/datasources/offer_datasource.dart';
import 'package:corridorshare/features/offers/data/models/offer_dto.dart';
import 'package:corridorshare/features/offers/domain/entities/offer_status.dart';

/// Real-time chat backed by Cloud Firestore.
///
/// Layout:
///
/// ```text
/// conversations/{conversationId}
///   participants      [uidA, uidB]   sorted, exactly two
///   participantNames  {uid: name}
///   kind              'offer' | 'direct'
///   offerId           set when kind == 'offer' (equals the document id)
///   lastMessage*      preview shown in the conversation list
///   unread            {uid: count}
///   clearedAt         {uid: timestamp}  history hidden for that user
///   messages/{messageId}
///     senderId, senderName, text, createdAt (server time)
/// ```
///
/// Nothing is cached or seeded here. Every write either reaches Firestore or
/// throws a [Failure], so the UI can tell the user a message was not sent.
class FirestoreChatDataSource implements ChatDataSource {
  FirestoreChatDataSource({
    required this._firestore,
    required this._offerDataSource,
    required this._currentUserId,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const int maxMessageLength = 2000;
  static const int _previewLength = 140;
  static const Duration _offerCacheTtl = Duration(seconds: 20);
  static const String _deletedPreview = 'Message deleted';
  static const String _unknownUserName = 'CorridorShare user';

  final FirebaseFirestore _firestore;
  final OfferDataSource _offerDataSource;
  final String? Function() _currentUserId;
  final DateTime Function() _clock;

  final Map<String, _Profile> _profiles = <String, _Profile>{};
  Map<String, OfferDto> _offerCache = <String, OfferDto>{};
  final Set<String> _unresolvedOfferIds = <String>{};
  Map<String, String> _statusMarkers = <String, String>{};
  String? _offerCacheUser;
  DateTime? _offerCacheAt;

  CollectionReference<Map<String, dynamic>> get _conversations =>
      _firestore.collection('conversations');

  CollectionReference<Map<String, dynamic>> _messages(String conversationId) =>
      _conversations.doc(conversationId).collection('messages');

  // --- Sending -------------------------------------------------------------

  @override
  Future<ChatMessageDto> sendMessage(ChatMessageDto message) async {
    final String uid = message.senderId;
    final String text = message.text.trim();
    if (uid.isEmpty) {
      throw const AuthFailure('Please sign in to send messages.');
    }
    if (text.isEmpty) {
      throw const ValidationFailure('Message cannot be empty');
    }
    if (text.length > maxMessageLength) {
      throw const ValidationFailure(
        'Message is too long. Please keep it under $maxMessageLength characters.',
      );
    }

    final DocumentReference<Map<String, dynamic>> conversationRef =
        _conversations.doc(message.offerId);
    final DocumentReference<Map<String, dynamic>> messageRef =
        _messages(message.offerId).doc();
    final bool isSystem = message.senderName == ChatIds.systemSenderName;

    try {
      final DocumentSnapshot<Map<String, dynamic>> snapshot =
          await conversationRef.get();
      final List<String> participants = _participantsOf(snapshot.data());

      final Map<String, dynamic> preview = <String, dynamic>{
        'lastMessageId': messageRef.id,
        'lastMessageText': _preview(text),
        'lastMessageAt': FieldValue.serverTimestamp(),
        'lastSenderId': uid,
        'lastSenderName': message.senderName,
        'updatedAt': FieldValue.serverTimestamp(),
      };

      final WriteBatch batch = _firestore.batch();
      if (participants.isEmpty) {
        // First message: the conversation and the message are created
        // together so a thread never exists without its participants.
        final Map<String, dynamic> seed = await _conversationSeed(
          conversationId: message.offerId,
          userId: uid,
          userName: isSystem ? null : message.senderName,
        );
        final String other = _counterpart(_participantsOf(seed), uid);
        batch.set(
          conversationRef,
          <String, dynamic>{
            ...seed,
            ...preview,
            'unread': <String, dynamic>{uid: 0, other: 1},
            'createdAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
      } else {
        if (!participants.contains(uid)) {
          throw const AuthFailure('You are not part of this conversation.');
        }
        final String other = _counterpart(participants, uid);
        batch.update(conversationRef, <String, dynamic>{
          ...preview,
          if (other.isNotEmpty) 'unread.$other': FieldValue.increment(1),
          if (!isSystem && message.senderName.isNotEmpty)
            'participantNames.$uid': message.senderName,
        });
      }
      batch.set(messageRef, <String, dynamic>{
        'id': messageRef.id,
        'offerId': message.offerId,
        'senderId': uid,
        'senderName': message.senderName,
        'text': text,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await batch.commit();
    } catch (error) {
      throw _mapError(error);
    }

    return message.copyWith(
      id: messageRef.id,
      text: text,
      createdAt: _clock().toIso8601String(),
    );
  }

  /// Fields that identify a new conversation: who is in it and what it is
  /// about. Throws when [userId] is not allowed to start it.
  Future<Map<String, dynamic>> _conversationSeed({
    required String conversationId,
    required String userId,
    String? userName,
  }) async {
    if (ChatIds.isDirect(conversationId)) {
      final String? other = ChatIds.directCounterpart(conversationId, userId);
      if (other == null || other == userId) {
        throw const ValidationFailure('This conversation cannot be started.');
      }
      final _Profile profile = await _profile(other);
      return <String, dynamic>{
        'kind': 'direct',
        'participants': <String>[userId, other]..sort(),
        'participantNames': <String, dynamic>{
          if (userName != null && userName.isNotEmpty) userId: userName,
          if (profile.name.isNotEmpty) other: profile.name,
        },
      };
    }

    final OfferDto offer;
    try {
      offer = await _offerDataSource.getOfferById(conversationId);
    } on Failure {
      throw const NotFoundFailure('This conversation is no longer available.');
    }
    if (offer.senderId.isEmpty ||
        offer.travellerId.isEmpty ||
        offer.senderId == offer.travellerId) {
      throw const ValidationFailure('This conversation cannot be started.');
    }
    if (userId != offer.senderId && userId != offer.travellerId) {
      throw const AuthFailure('You are not part of this conversation.');
    }
    return <String, dynamic>{
      'kind': 'offer',
      'offerId': offer.id,
      'participants': <String>[offer.senderId, offer.travellerId]..sort(),
      'participantNames': <String, dynamic>{
        offer.senderId: offer.senderName,
        offer.travellerId: offer.travellerName,
      },
      'parcelTitle': offer.parcelTitle,
      'fromDistrict': offer.fromDistrict,
      'toDistrict': offer.toDistrict,
      'price': offer.price,
    };
  }

  // --- Messages ------------------------------------------------------------

  @override
  Stream<List<ChatMessageDto>> getMessagesStream(String offerId) {
    final String conversationId = offerId;
    late final StreamController<List<ChatMessageDto>> controller;
    StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? conversationSub;
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? messagesSub;
    List<ChatMessageDto> latest = const <ChatMessageDto>[];
    DateTime? clearedAt;

    void emit() {
      if (controller.isClosed) {
        return;
      }
      final DateTime? cutoff = clearedAt;
      controller.add(
        cutoff == null
            ? latest
            : latest
                .where((ChatMessageDto m) =>
                    DateTime.parse(m.createdAt).isAfter(cutoff))
                .toList(),
      );
    }

    void onError(Object error, StackTrace stackTrace) {
      if (!controller.isClosed) {
        controller.addError(_mapError(error), stackTrace);
      }
    }

    controller = StreamController<List<ChatMessageDto>>(
      onListen: () {
        // The messages listener is attached only once the conversation
        // exists; security rules reject reads on a thread with no
        // participants yet, and a brand new chat should show as empty.
        conversationSub = _conversations.doc(conversationId).snapshots().listen(
          (DocumentSnapshot<Map<String, dynamic>> snapshot) {
            final String? uid = _currentUserId();
            final DateTime? nextClearedAt = uid == null
                ? null
                : _toDate(_mapOf(snapshot.data()?['clearedAt'])[uid]);
            final bool clearedChanged = nextClearedAt != clearedAt;
            clearedAt = nextClearedAt;

            if (!snapshot.exists) {
              emit();
              return;
            }
            if (messagesSub == null) {
              messagesSub = _messages(conversationId)
                  .orderBy('createdAt')
                  .snapshots()
                  .listen(
                (QuerySnapshot<Map<String, dynamic>> query) {
                  latest = query.docs
                      .map((QueryDocumentSnapshot<Map<String, dynamic>> doc) =>
                          _messageFromDoc(conversationId, doc))
                      .toList();
                  emit();
                },
                onError: onError,
              );
            } else if (clearedChanged) {
              emit();
            }
          },
          onError: onError,
        );
      },
      onCancel: () async {
        await messagesSub?.cancel();
        await conversationSub?.cancel();
      },
    );
    return controller.stream;
  }

  ChatMessageDto _messageFromDoc(
    String conversationId,
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final Map<String, dynamic> data = doc.data() ?? <String, dynamic>{};
    // `createdAt` is null while the server timestamp is still pending.
    final DateTime createdAt = _toDate(data['createdAt']) ?? _clock();
    return ChatMessageDto(
      id: doc.id,
      offerId: conversationId,
      senderId: (data['senderId'] as String?) ?? '',
      senderName: (data['senderName'] as String?) ?? '',
      text: (data['text'] as String?) ?? '',
      createdAt: createdAt.toIso8601String(),
    );
  }

  @override
  Future<void> deleteMessage(String offerId, String messageId) async {
    final DocumentReference<Map<String, dynamic>> conversationRef =
        _conversations.doc(offerId);
    try {
      await _messages(offerId).doc(messageId).delete();
      final DocumentSnapshot<Map<String, dynamic>> snapshot =
          await conversationRef.get();
      if (snapshot.data()?['lastMessageId'] == messageId) {
        await conversationRef.update(<String, dynamic>{
          'lastMessageText': _deletedPreview,
        });
      }
    } catch (error) {
      throw _mapError(error);
    }
  }

  // --- Conversations -------------------------------------------------------

  @override
  Stream<List<ChatConversation>> watchConversations(String currentUserId) {
    if (currentUserId.isEmpty) {
      return Stream<List<ChatConversation>>.value(const <ChatConversation>[]);
    }
    // No server-side ordering: an array-contains filter with orderBy would
    // need a composite index, and one user's list is small enough to sort
    // on the device.
    return _conversations
        .where('participants', arrayContains: currentUserId)
        .snapshots()
        .asyncMap((QuerySnapshot<Map<String, dynamic>> query) =>
            _buildConversations(currentUserId, query.docs))
        .transform(
      StreamTransformer<List<ChatConversation>,
          List<ChatConversation>>.fromHandlers(
        handleError: (Object error, StackTrace stackTrace,
            EventSink<List<ChatConversation>> sink) {
          sink.addError(_mapError(error), stackTrace);
        },
      ),
    );
  }

  @override
  Future<List<ChatConversation>> getConversations(String currentUserId) async {
    if (currentUserId.isEmpty) {
      return const <ChatConversation>[];
    }
    try {
      final QuerySnapshot<Map<String, dynamic>> query = await _conversations
          .where('participants', arrayContains: currentUserId)
          .get();
      return _buildConversations(currentUserId, query.docs);
    } catch (error) {
      throw _mapError(error);
    }
  }

  Future<List<ChatConversation>> _buildConversations(
    String uid,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) async {
    final Map<String, OfferDto> offers = await _offersFor(
      uid,
      docs
          .where((QueryDocumentSnapshot<Map<String, dynamic>> d) =>
              d.data()['kind'] == 'offer')
          .toList(),
    );

    final List<ChatConversation> result = <ChatConversation>[];
    final Set<String> seen = <String>{};

    for (final QueryDocumentSnapshot<Map<String, dynamic>> doc in docs) {
      seen.add(doc.id);
      final Map<String, dynamic> data = doc.data();
      final String other = _counterpart(_participantsOf(data), uid);
      if (other.isEmpty) {
        continue;
      }
      final DateTime lastAt = _toDate(data['lastMessageAt']) ??
          _toDate(data['updatedAt']) ??
          _clock();
      final DateTime? clearedAt = _toDate(_mapOf(data['clearedAt'])[uid]);
      if (clearedAt != null && !lastAt.isAfter(clearedAt)) {
        continue;
      }

      final OfferDto? offer = offers[doc.id];
      final _Profile profile = await _profile(other);
      final String name = _firstNonEmpty(<String?>[
        _mapOf(data['participantNames'])[other] as String?,
        if (offer != null)
          offer.senderId == other ? offer.senderName : offer.travellerName,
        profile.name,
      ]);

      result.add(
        _conversation(
          id: doc.id,
          counterpartId: other,
          counterpartName: name,
          isVerified: profile.verified,
          offer: offer,
          data: data,
          lastMessageText: (data['lastMessageText'] as String?) ?? '',
          lastMessageTime: lastAt,
          unreadCount: (_mapOf(data['unread'])[uid] as num?)?.toInt() ?? 0,
        ),
      );
    }

    // Offers that have no messages yet still get a thread to open.
    for (final OfferDto offer in offers.values) {
      if (seen.contains(offer.id)) {
        continue;
      }
      final bool isSender = offer.senderId == uid;
      final String other = isSender ? offer.travellerId : offer.senderId;
      if (other.isEmpty || other == uid) {
        continue;
      }
      result.add(
        _conversation(
          id: offer.id,
          counterpartId: other,
          counterpartName: _firstNonEmpty(<String?>[
            isSender ? offer.travellerName : offer.senderName,
          ]),
          isVerified: (await _profile(other)).verified,
          offer: offer,
          data: const <String, dynamic>{},
          lastMessageText:
              'Offer started at ৳${offer.price.toStringAsFixed(0)}',
          lastMessageTime: DateTime.tryParse(offer.updatedAt) ?? _clock(),
          unreadCount: 0,
        ),
      );
    }

    result.sort((ChatConversation a, ChatConversation b) =>
        b.lastMessageTime.compareTo(a.lastMessageTime));
    return result;
  }

  ChatConversation _conversation({
    required String id,
    required String counterpartId,
    required String counterpartName,
    required bool isVerified,
    required OfferDto? offer,
    required Map<String, dynamic> data,
    required String lastMessageText,
    required DateTime lastMessageTime,
    required int unreadCount,
  }) {
    final bool isOfferThread = offer != null || data['kind'] == 'offer';
    final OfferStatus status = offer == null
        ? OfferStatus.proposed
        : OfferStatus.values.firstWhere(
            (OfferStatus s) => s.name == offer.status,
            orElse: () => OfferStatus.proposed,
          );

    final String tag;
    final String tagType;
    if (!isOfferThread) {
      tag = 'Direct';
      tagType = 'pending';
    } else if (status == OfferStatus.accepted) {
      tag = 'Agreed';
      tagType = 'agreed';
    } else if (status.isTerminal) {
      tag = 'Closed';
      tagType = 'help';
    } else {
      tag = 'Pending';
      tagType = 'pending';
    }

    return ChatConversation(
      offerId: id,
      counterpartId: counterpartId,
      counterpartName: counterpartName,
      parcelTitle: offer?.parcelTitle ??
          (data['parcelTitle'] as String?) ??
          (isOfferThread ? 'Parcel' : 'Direct inquiry'),
      fromDistrict:
          offer?.fromDistrict ?? (data['fromDistrict'] as String?) ?? '',
      toDistrict: offer?.toDistrict ?? (data['toDistrict'] as String?) ?? '',
      price: offer?.price ?? (data['price'] as num?)?.toDouble() ?? 0,
      offerStatus: status,
      lastMessageText: lastMessageText,
      lastMessageTime: lastMessageTime,
      unreadCount: unreadCount,
      isVerified: isVerified,
      customTag: tag,
      customTagType: tagType,
    );
  }

  @override
  Future<void> markConversationRead(
    String conversationId,
    String userId,
  ) async {
    if (userId.isEmpty) {
      return;
    }
    try {
      await _conversations
          .doc(conversationId)
          .update(<String, dynamic>{'unread.$userId': 0});
    } on FirebaseException catch (error) {
      // Nothing to mark when the conversation has not been started yet.
      if (error.code != 'not-found') {
        throw _mapError(error);
      }
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<void> deleteConversation(String offerId) async {
    final String? uid = _currentUserId();
    if (uid == null || uid.isEmpty) {
      throw const AuthFailure('Please sign in again.');
    }
    final DocumentReference<Map<String, dynamic>> conversationRef =
        _conversations.doc(offerId);
    try {
      final DocumentSnapshot<Map<String, dynamic>> snapshot =
          await conversationRef.get();
      if (_participantsOf(snapshot.data()).isEmpty) {
        // An offer thread with no messages yet: record that this user hid it.
        final Map<String, dynamic> seed = await _conversationSeed(
          conversationId: offerId,
          userId: uid,
        );
        await conversationRef.set(
          <String, dynamic>{
            ...seed,
            'clearedAt': <String, dynamic>{uid: FieldValue.serverTimestamp()},
            'unread': <String, dynamic>{uid: 0},
            'createdAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
        return;
      }
      await conversationRef.update(<String, dynamic>{
        'clearedAt.$uid': FieldValue.serverTimestamp(),
        'unread.$uid': 0,
      });
    } catch (error) {
      throw _mapError(error);
    }
  }

  // --- Lookups -------------------------------------------------------------

  Future<Map<String, OfferDto>> _offersFor(
    String uid,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> offerDocs,
  ) async {
    final DateTime now = _clock();
    final bool hasNewOffer = offerDocs.any(
      (QueryDocumentSnapshot<Map<String, dynamic>> d) =>
          !_offerCache.containsKey(d.id) &&
          !_unresolvedOfferIds.contains(d.id),
    );
    // A status message ("Deal agreed", "countered with...") means the offer
    // behind that thread has just changed.
    final Map<String, String> statusMarkers = <String, String>{
      for (final QueryDocumentSnapshot<Map<String, dynamic>> d in offerDocs)
        if (d.data()['lastSenderName'] == ChatIds.systemSenderName)
          d.id: (d.data()['lastMessageId'] as String?) ?? '',
    };
    final bool statusChanged = statusMarkers.entries.any(
      (MapEntry<String, String> e) => _statusMarkers[e.key] != e.value,
    );
    final DateTime? fetchedAt = _offerCacheAt;
    final bool stale = _offerCacheUser != uid ||
        fetchedAt == null ||
        now.difference(fetchedAt) > _offerCacheTtl;

    if (stale || hasNewOffer || statusChanged) {
      try {
        final List<OfferDto> offers =
            await _offerDataSource.getOffersForUser(uid);
        _offerCache = <String, OfferDto>{
          for (final OfferDto offer in offers) offer.id: offer,
        };
      } on Object {
        // Offer details only enrich the list (title, route, status). The
        // conversations themselves still render from their own documents.
        if (_offerCacheUser != uid) {
          _offerCache = <String, OfferDto>{};
        }
      }
      _offerCacheUser = uid;
      _offerCacheAt = now;
      _statusMarkers = statusMarkers;
      _unresolvedOfferIds
        ..clear()
        ..addAll(
          offerDocs
              .map((QueryDocumentSnapshot<Map<String, dynamic>> d) => d.id)
              .where((String id) => !_offerCache.containsKey(id)),
        );
    }
    return _offerCache;
  }

  Future<_Profile> _profile(String uid) async {
    final _Profile? cached = _profiles[uid];
    if (cached != null) {
      return cached;
    }
    try {
      final DocumentSnapshot<Map<String, dynamic>> snapshot =
          await _firestore.collection('users').doc(uid).get();
      final Map<String, dynamic>? data = snapshot.data();
      final _Profile profile = _Profile(
        name: ((data?['name'] as String?) ?? '').trim(),
        verified: data?['verified'] == true,
      );
      _profiles[uid] = profile;
      return profile;
    } on FirebaseException {
      return const _Profile();
    }
  }

  // --- Helpers -------------------------------------------------------------

  static List<String> _participantsOf(Map<String, dynamic>? data) {
    final Object? raw = data?['participants'];
    if (raw is! List) {
      return const <String>[];
    }
    return raw.whereType<String>().toList();
  }

  static String _counterpart(List<String> participants, String uid) {
    return participants.firstWhere((String p) => p != uid, orElse: () => '');
  }

  static Map<String, dynamic> _mapOf(Object? value) {
    return value is Map
        ? Map<String, dynamic>.from(value)
        : const <String, dynamic>{};
  }

  static DateTime? _toDate(Object? value) {
    if (value is Timestamp) {
      return value.toDate();
    }
    if (value is DateTime) {
      return value;
    }
    if (value is String) {
      return DateTime.tryParse(value);
    }
    return null;
  }

  static String _firstNonEmpty(List<String?> candidates) {
    for (final String? candidate in candidates) {
      if (candidate != null && candidate.trim().isNotEmpty) {
        return candidate.trim();
      }
    }
    return _unknownUserName;
  }

  static String _preview(String text) {
    final String singleLine = text.replaceAll(RegExp(r'\s+'), ' ');
    return singleLine.length <= _previewLength
        ? singleLine
        : '${singleLine.substring(0, _previewLength - 1)}…';
  }

  static Failure _mapError(Object error) {
    if (error is Failure) {
      return error;
    }
    if (error is FirebaseException) {
      switch (error.code) {
        case 'permission-denied':
          return const AuthFailure(
            'You do not have access to this conversation.',
          );
        case 'unauthenticated':
          return const AuthFailure('Please sign in again.');
        case 'unavailable':
        case 'deadline-exceeded':
          return const NetworkFailure(
            'No connection. Check your internet and try again.',
          );
        case 'not-found':
          return const NotFoundFailure('This conversation no longer exists.');
      }
      return ServerFailure(
        error.message ?? 'Something went wrong. Please try again.',
      );
    }
    return UnknownFailure(error.toString());
  }
}

class _Profile {
  const _Profile({this.name = '', this.verified = false});

  final String name;
  final bool verified;
}
