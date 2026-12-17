// Runs firestore.rules against the Firestore emulator. Each test performs the
// same reads and writes as the Flutter data sources, so a rule change that
// would break the app (or open a hole) fails here first.
//
//   npm install && npm test
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  collection,
  deleteDoc,
  deleteField,
  doc,
  getDoc,
  getDocs,
  increment,
  orderBy,
  query,
  runTransaction,
  serverTimestamp,
  setDoc,
  updateDoc,
  where,
  writeBatch,
} from 'firebase/firestore';

let env;

const db = (uid, token = {}) => env.authenticatedContext(uid, token).firestore();
const directId = (a, b) => `direct_${[a, b].sort().join('_')}`;

const message = (id, uid, text = 'hello') => ({
  id: 'm',
  offerId: id,
  senderId: uid,
  senderName: uid,
  text,
  createdAt: serverTimestamp(),
});

/** First message: conversation and message are created in one batch. */
function startDirect(uid, other, id = directId(uid, other)) {
  const fs = db(uid);
  const batch = writeBatch(fs);
  batch.set(
    doc(fs, 'conversations', id),
    {
      kind: 'direct',
      participants: [uid, other].sort(),
      participantNames: { [uid]: uid },
      lastMessageText: 'hello',
      lastSenderId: uid,
      unread: { [uid]: 0, [other]: 1 },
      createdAt: serverTimestamp(),
    },
    { merge: true },
  );
  batch.set(doc(collection(fs, 'conversations', id, 'messages')), message(id, uid));
  return batch.commit();
}

function startOfferThread(uid, offerId, participants) {
  const fs = db(uid);
  const batch = writeBatch(fs);
  batch.set(doc(fs, 'conversations', offerId), {
    kind: 'offer',
    offerId,
    participants,
    unread: {},
  });
  batch.set(doc(collection(fs, 'conversations', offerId, 'messages')), message(offerId, uid));
  return batch.commit();
}

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-corridorshare',
    firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8') },
  });
});

after(() => env.cleanup());

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'offers/offer1'), {
      senderId: 'alice',
      travellerId: 'bob',
      price: 300,
      status: 'proposed',
    });
  });
});

describe('direct conversations', () => {
  test('either participant can start the thread and both can read it', async () => {
    await assertSucceeds(getDoc(doc(db('alice'), 'conversations', directId('alice', 'bob'))));
    await assertSucceeds(startDirect('alice', 'bob'));

    const id = directId('alice', 'bob');
    for (const uid of ['alice', 'bob']) {
      await assertSucceeds(getDoc(doc(db(uid), 'conversations', id)));
      await assertSucceeds(
        getDocs(query(collection(db(uid), 'conversations', id, 'messages'), orderBy('createdAt'))),
      );
      await assertSucceeds(
        getDocs(query(collection(db(uid), 'conversations'), where('participants', 'array-contains', uid))),
      );
    }
  });

  test('a third user can neither read nor write the thread', async () => {
    await startDirect('alice', 'bob');
    const id = directId('alice', 'bob');
    const carol = db('carol');

    await assertFails(getDoc(doc(carol, 'conversations', id)));
    await assertFails(getDocs(collection(carol, 'conversations', id, 'messages')));
    await assertFails(setDoc(doc(carol, 'conversations', id, 'messages', 'x'), message(id, 'carol')));
    await assertFails(updateDoc(doc(carol, 'conversations', id), { lastMessageText: 'hi' }));
    await assertFails(getDocs(collection(carol, 'conversations')));
  });

  test('a thread cannot be created for other people or under a made-up id', async () => {
    await assertFails(startDirect('carol', 'bob', directId('alice', 'bob')));
    await assertFails(startDirect('alice', 'bob', 'direct_anything'));
    await assertFails(startDirect('alice', 'bob', 'traveller_bob'));
    await assertFails(
      setDoc(doc(db('alice'), 'conversations', 'direct_alice_alice'), {
        kind: 'direct',
        participants: ['alice', 'alice'],
      }),
    );
  });

  test('participants cannot be changed after creation', async () => {
    await startDirect('alice', 'bob');
    await assertFails(
      updateDoc(doc(db('alice'), 'conversations', directId('alice', 'bob')), {
        participants: ['alice', 'bob', 'carol'],
      }),
    );
  });
});

describe('offer conversations', () => {
  test('only the two people in the offer can start its thread', async () => {
    await assertFails(startOfferThread('carol', 'offer1', ['alice', 'carol']));
    await assertFails(startOfferThread('carol', 'offer1', ['bob', 'carol']));
    await assertFails(startOfferThread('alice', 'no-such-offer', ['alice', 'bob']));
    await assertSucceeds(startOfferThread('bob', 'offer1', ['alice', 'bob']));
    await assertSucceeds(getDocs(collection(db('alice'), 'conversations', 'offer1', 'messages')));
  });
});

describe('messages', () => {
  beforeEach(() => startDirect('alice', 'bob'));
  const id = directId('alice', 'bob');

  test('a reply updates the preview and the unread counter in one batch', async () => {
    const fs = db('bob');
    const batch = writeBatch(fs);
    batch.update(doc(fs, 'conversations', id), {
      lastMessageText: 'reply',
      lastSenderId: 'bob',
      lastMessageAt: serverTimestamp(),
      'unread.alice': increment(1),
      'participantNames.bob': 'Bob',
    });
    batch.set(doc(collection(fs, 'conversations', id, 'messages')), message(id, 'bob', 'reply'));
    await assertSucceeds(batch.commit());
  });

  test('messages cannot be sent in someone else\'s name, empty, oversized or back-dated', async () => {
    const ref = () => doc(collection(db('bob'), 'conversations', id, 'messages'));
    await assertFails(setDoc(ref(), message(id, 'alice')));
    await assertFails(setDoc(ref(), message(id, 'bob', '')));
    await assertFails(setDoc(ref(), message(id, 'bob', 'x'.repeat(2001))));
    await assertFails(setDoc(ref(), { ...message(id, 'bob'), createdAt: new Date(2020, 0, 1) }));
    await assertSucceeds(setDoc(ref(), message(id, 'bob', 'x'.repeat(2000))));
  });

  test('messages cannot be edited; only their author can delete them', async () => {
    const mine = doc(db('alice'), 'conversations', id, 'messages', 'mine');
    await setDoc(mine, message(id, 'alice'));

    await assertFails(updateDoc(mine, { text: 'edited' }));
    await assertFails(deleteDoc(doc(db('bob'), 'conversations', id, 'messages', 'mine')));
    await assertSucceeds(deleteDoc(mine));
  });

  test('marking read and hiding a chat are plain participant updates', async () => {
    await assertSucceeds(updateDoc(doc(db('bob'), 'conversations', id), { 'unread.bob': 0 }));
    await assertSucceeds(
      updateDoc(doc(db('bob'), 'conversations', id), {
        'clearedAt.bob': serverTimestamp(),
        'unread.bob': 0,
      }),
    );
    await assertFails(deleteDoc(doc(db('bob'), 'conversations', id)));
  });
});

describe('user profiles', () => {
  const profile = (extra = {}) => ({
    id: 'alice',
    name: 'Alice',
    email: 'a@example.com',
    phone: '',
    verified: false,
    ratingAvg: 5.0,
    ...extra,
  });

  test('sign-up profile is accepted; unproven trust flags are not', async () => {
    const ref = doc(db('alice'), 'users/alice');
    await assertFails(setDoc(ref, profile({ verified: true })));
    await assertFails(setDoc(ref, profile({ isPhoneVerified: true })));
    await assertFails(setDoc(ref, profile({ isIdentityApproved: true })));
    await assertFails(setDoc(ref, profile({ ratingAvg: 4.0 })));
    await assertFails(setDoc(doc(db('bob'), 'users/alice'), profile()));
    await assertSucceeds(setDoc(ref, profile()));
  });

  test('a phone or verified-email sign-in may mark itself verified', async () => {
    await assertSucceeds(
      setDoc(doc(db('alice', { phone_number: '+8801700000000' }), 'users/alice'), profile({ verified: true })),
    );
    await assertSucceeds(
      setDoc(doc(db('bob', { email_verified: true }), 'users/bob'), profile({ id: 'bob', verified: true })),
    );
  });

  test('owners can edit their name but not their rating, verification or approval', async () => {
    const ref = doc(db('alice'), 'users/alice');
    await setDoc(ref, profile());

    await assertSucceeds(updateDoc(ref, { name: 'Alice A.', updatedAt: serverTimestamp() }));
    await assertFails(updateDoc(ref, { verified: true }));
    await assertFails(updateDoc(ref, { ratingAvg: 1.0 }));
    await assertFails(updateDoc(ref, { isIdentityApproved: true }));
    await assertSucceeds(
      updateDoc(doc(db('admin', { admin: true }), 'users/alice'), { isIdentityApproved: true }),
    );
  });
});

// ---------------------------------------------------------------------------
// Agreements and deliveries. Alice sends a 2 kg parcel, Bob travels with 5 kg
// of room. The helpers below are the transactions of FirestoreOfferDataSource
// and FirestoreDeliveryDataSource, read for read and write for write.
// ---------------------------------------------------------------------------

const now = () => new Date().toISOString();
const admin = () => db('root', { admin: true });

/** Reads and writes behind the rules' back, to set a scene or to inspect it. */
async function unruled(action) {
  let result;
  await env.withSecurityRulesDisabled(async (ctx) => {
    result = await action(ctx.firestore());
  });
  return result;
}
const stored = (path) => unruled(async (fs) => (await getDoc(doc(fs, path))).data());

const dealOffer = (extra = {}) => ({
  id: 'deal1',
  parcelId: 'parcel1',
  tripId: 'trip1',
  senderId: 'alice',
  senderName: 'Alice',
  travellerId: 'bob',
  travellerName: 'Bob',
  parcelTitle: 'Documents',
  fromDistrict: 'Dhaka',
  toDistrict: 'Sylhet',
  price: 300,
  status: 'pendingTraveller',
  lastCounterBy: 'alice',
  senderAccepted: true,
  travellerAccepted: false,
  terms: { price: 300, weightKg: 2 },
  ...extra,
});

/** FirestoreDeliveryDataSource.initialDocument */
const deliveryFor = (offer, extra = {}) => ({
  id: offer.id,
  parcelId: offer.parcelId,
  tripId: offer.tripId,
  senderId: offer.senderId,
  senderName: offer.senderName,
  travellerId: offer.travellerId,
  travellerName: offer.travellerName,
  parcelTitle: offer.parcelTitle,
  fromDistrict: offer.fromDistrict,
  toDistrict: offer.toDistrict,
  agreedPrice: offer.price,
  status: 'matched',
  isDisputed: false,
  pinAttempts: 0,
  createdAt: now(),
  updatedAt: now(),
  ...extra,
});

async function seedMarket({ offer = {}, parcel = {}, trip = {} } = {}) {
  await unruled(async (fs) => {
    await setDoc(doc(fs, 'offers/deal1'), dealOffer(offer));
    await setDoc(doc(fs, 'parcels/parcel1'), {
      id: 'parcel1',
      senderId: 'alice',
      title: 'Documents',
      weightKg: 2,
      status: 'open',
      ...parcel,
    });
    await setDoc(doc(fs, 'trips/trip1'), {
      id: 'trip1',
      travellerId: 'bob',
      capacityKg: 5,
      bookedKg: 0,
      status: 'open',
      ...trip,
    });
  });
}

/**
 * FirestoreOfferDataSource.acceptOffer. `tamper` lets a test play a dishonest
 * client: it receives the writes the app would make and may change them.
 */
function accept(uid, { offerId = 'deal1', tamper = (writes) => writes } = {}) {
  const fs = db(uid);
  return runTransaction(fs, async (tx) => {
    const offerRef = doc(fs, 'offers', offerId);
    const offer = (await tx.get(offerRef)).data();
    const senderAccepted = offer.senderAccepted || uid === offer.senderId;
    const travellerAccepted = offer.travellerAccepted || uid === offer.travellerId;
    const agreed = senderAccepted && travellerAccepted;
    const writes = {
      offer: {
        status: agreed ? 'accepted' : senderAccepted ? 'pendingTraveller' : 'pendingSender',
        senderAccepted,
        travellerAccepted,
        updatedAt: now(),
      },
    };
    if (agreed) {
      const parcel = (await tx.get(doc(fs, 'parcels', offer.parcelId))).data();
      const trip = (await tx.get(doc(fs, 'trips', offer.tripId))).data();
      const booked = (trip.bookedKg ?? 0) + parcel.weightKg;
      writes.parcel = { status: 'matched', offerId, tripId: offer.tripId };
      writes.trip = {
        bookedKg: booked,
        status: booked >= trip.capacityKg - 0.001 ? 'full' : 'open',
        lastBookedOfferId: offerId,
      };
      writes.delivery = deliveryFor({ ...offer, id: offerId });
    }
    const final = tamper(writes);
    if (final.parcel) tx.update(doc(fs, 'parcels', offer.parcelId), final.parcel);
    if (final.trip) tx.update(doc(fs, 'trips', offer.tripId), final.trip);
    if (final.delivery) tx.set(doc(fs, 'deliveries', offerId), final.delivery);
    if (final.offer) tx.update(offerRef, final.offer);
  });
}

/** FirestoreDeliveryDataSource._withPin: what the sender's phone does on opening a delivery. */
async function openAsSender(uid, pin = '4821', id = 'deal1') {
  const fs = db(uid);
  const ref = doc(fs, 'deliveries', id, 'private', 'handover');
  const existing = await getDoc(ref);
  if (existing.exists()) return existing.data().pin;
  return runTransaction(fs, async (tx) => {
    const issued = await tx.get(ref);
    if (issued.exists()) return issued.data().pin;
    tx.set(ref, { pin, createdAt: now() });
    return pin;
  });
}

/** FirestoreDeliveryDataSource._update: a delivery step and its parcel, together. */
function step(uid, changes, parcelStatus, id = 'deal1') {
  const fs = db(uid);
  return runTransaction(fs, async (tx) => {
    const ref = doc(fs, 'deliveries', id);
    const delivery = (await tx.get(ref)).data();
    const parcelRef = doc(fs, 'parcels', delivery.parcelId);
    const parcel = (await tx.get(parcelRef)).data();
    tx.update(ref, { ...changes, updatedAt: now() });
    if (parcel?.offerId === id || parcel?.senderId === uid) {
      tx.update(parcelRef, { status: parcelStatus });
    }
  });
}

const confirmPickup = (uid) =>
  step(uid, { status: 'inTransit', pickupPhotoUrl: 'https://example.test/p.jpg', pickupNotes: null, pickedUpAt: now() }, 'inTransit');

const reportDispute = (uid, reporterId = uid) =>
  step(
    uid,
    { status: 'disputed', isDisputed: true, disputeReason: 'Box was open', disputedBy: reporterId, disputedAt: now() },
    'disputed',
  );

/** Hand-over step 1: FirestoreDeliveryDataSource._recordPinAttempt */
function recordPin(uid, pin, id = 'deal1') {
  const fs = db(uid);
  return runTransaction(fs, async (tx) => {
    const ref = doc(fs, 'deliveries', id);
    const delivery = (await tx.get(ref)).data();
    tx.update(ref, {
      enteredPin: pin,
      pinAttempts: (delivery.pinAttempts ?? 0) + 1,
      pinEnteredAt: serverTimestamp(),
      updatedAt: now(),
    });
  });
}

/** Hand-over step 2: FirestoreDeliveryDataSource._markDelivered */
const markDelivered = (uid) => step(uid, { status: 'delivered', deliveredAt: now() }, 'delivered');

describe('agreement', () => {
  test('the traveller accepting last settles offer, parcel, trip and delivery in one commit', async () => {
    await seedMarket();
    await assertSucceeds(getDoc(doc(db('bob'), 'deliveries/deal1')));
    await assertSucceeds(accept('bob'));

    assert.equal((await stored('offers/deal1')).status, 'accepted');
    const parcel = await stored('parcels/parcel1');
    assert.deepEqual([parcel.status, parcel.offerId, parcel.tripId], ['matched', 'deal1', 'trip1']);
    const trip = await stored('trips/trip1');
    assert.deepEqual([trip.bookedKg, trip.status], [2, 'open']);
    const delivery = await stored('deliveries/deal1');
    assert.equal(delivery.status, 'matched');
    assert.equal('verificationPin' in delivery, false);
  });

  test('the sender accepting last settles it too, and a trip filled to capacity closes', async () => {
    await seedMarket({
      offer: { status: 'pendingSender', lastCounterBy: 'bob', senderAccepted: false, travellerAccepted: true },
      trip: { bookedKg: 3 },
    });
    await assertSucceeds(accept('alice'));

    assert.equal((await stored('parcels/parcel1')).status, 'matched');
    const trip = await stored('trips/trip1');
    assert.deepEqual([trip.bookedKg, trip.status], [5, 'full']);
    assert.equal((await stored('deliveries/deal1')).agreedPrice, 300);
  });

  test('a first acceptance settles nothing and nobody can accept for the other person', async () => {
    await seedMarket({ offer: { status: 'proposed', senderAccepted: false, travellerAccepted: false } });
    await assertSucceeds(accept('alice'));
    assert.equal((await stored('offers/deal1')).status, 'pendingTraveller');
    assert.equal((await stored('parcels/parcel1')).status, 'open');

    // Alice, impatient, says Bob agreed as well.
    await assertFails(
      updateDoc(doc(db('alice'), 'offers/deal1'), {
        status: 'accepted',
        senderAccepted: true,
        travellerAccepted: true,
      }),
    );
    await assertFails(updateDoc(doc(db('alice'), 'offers/deal1'), { status: 'accepted' }));
    // Bob keeps Alice's acceptance but for a price she never saw.
    await assertFails(
      updateDoc(doc(db('bob'), 'offers/deal1'), {
        price: 900,
        status: 'accepted',
        senderAccepted: true,
        travellerAccepted: true,
      }),
    );
    await assertFails(updateDoc(doc(db('bob'), 'offers/deal1'), { parcelId: 'another-parcel' }));
    await assertFails(updateDoc(doc(db('carol'), 'offers/deal1'), { status: 'rejected' }));
  });

  test('offers are still created, countered and rejected the way the app does it', async () => {
    await seedMarket();
    // FirestoreOfferDataSource.createOffer, by either side.
    await assertSucceeds(setDoc(doc(db('alice'), 'offers/new1'), dealOffer({ id: 'new1' })));
    await assertSucceeds(
      setDoc(
        doc(db('bob'), 'offers/new2'),
        dealOffer({ id: 'new2', status: 'pendingSender', lastCounterBy: 'bob', senderAccepted: false, travellerAccepted: true }),
      ),
    );
    // Born agreed, or agreed for the other person: refused.
    await assertFails(
      setDoc(doc(db('bob'), 'offers/new3'), dealOffer({ id: 'new3', status: 'accepted', travellerAccepted: true })),
    );
    await assertFails(setDoc(doc(db('bob'), 'offers/new4'), dealOffer({ id: 'new4', travellerAccepted: true })));
    await assertFails(
      setDoc(
        doc(db('bob'), 'offers/new5'),
        dealOffer({ id: 'new5', status: 'accepted', lastCounterBy: 'bob', senderAccepted: false, travellerAccepted: true }),
      ),
    );

    // counterOffer: a new price withdraws the other person's acceptance.
    await assertSucceeds(
      updateDoc(doc(db('bob'), 'offers/deal1'), {
        price: 450,
        status: 'pendingSender',
        lastCounterBy: 'bob',
        senderAccepted: false,
        travellerAccepted: true,
        updatedAt: now(),
      }),
    );
    // rejectOffer, and after that the offer is closed for good.
    await assertSucceeds(updateDoc(doc(db('alice'), 'offers/deal1'), { status: 'rejected', updatedAt: now() }));
    await assertFails(updateDoc(doc(db('alice'), 'offers/deal1'), { status: 'pendingTraveller' }));
  });

  test('a trip cannot be overbooked or booked for anything but the parcel\'s weight', async () => {
    await seedMarket({
      offer: { status: 'pendingSender', lastCounterBy: 'bob', senderAccepted: false, travellerAccepted: true },
      trip: { bookedKg: 4 },
    });
    // 4 kg booked + 2 kg parcel > 5 kg: the app refuses first, the rules do too.
    await assertFails(accept('alice'));
    assert.equal((await stored('offers/deal1')).status, 'pendingSender');
    assert.equal((await stored('parcels/parcel1')).status, 'open');

    await unruled((fs) => updateDoc(doc(fs, 'trips/trip1'), { bookedKg: 1 }));
    const lie = (trip) => ({ tamper: (writes) => ({ ...writes, trip: { ...writes.trip, ...trip } }) });
    await assertFails(accept('alice', lie({ bookedKg: 1.5 })));
    await assertFails(accept('alice', lie({ bookedKg: 0 })));
    await assertFails(accept('alice', lie({ status: 'full' })));
    await assertFails(accept('alice', lie({ capacityKg: 1 })));
    await assertFails(accept('alice', lie({ travellerId: 'alice' })));

    // The offer names somebody else's, much lighter, parcel.
    await unruled(async (fs) => {
      await setDoc(doc(fs, 'parcels/feather'), { senderId: 'carol', weightKg: 0.1, status: 'open' });
      await updateDoc(doc(fs, 'offers/deal1'), { parcelId: 'feather' });
    });
    await assertFails(accept('alice', { tamper: ({ offer, trip, delivery }) => ({ offer, trip, delivery }) }));
    await unruled((fs) => updateDoc(doc(fs, 'offers/deal1'), { parcelId: 'parcel1' }));

    await assertSucceeds(accept('alice'));
    assert.equal((await stored('trips/trip1')).bookedKg, 3);
  });

  test('fractional weights add up the way the app adds them', async () => {
    await seedMarket({
      offer: { status: 'pendingSender', lastCounterBy: 'bob', senderAccepted: false, travellerAccepted: true },
      parcel: { weightKg: 0.2 },
      trip: { capacityKg: 0.3, bookedKg: 0.1 },
    });
    await assertSucceeds(accept('alice'));
    assert.equal((await stored('trips/trip1')).status, 'full');
  });

  test('a parcel that is no longer open cannot be matched again', async () => {
    await seedMarket({ parcel: { status: 'matched', offerId: 'earlier' } });
    await assertFails(accept('bob'));
    assert.equal((await stored('offers/deal1')).status, 'pendingTraveller');
    assert.equal(await stored('deliveries/deal1'), undefined);
  });

  test('outside an agreement a non-owner cannot touch a parcel or a trip', async () => {
    await seedMarket();
    const match = { status: 'matched', offerId: 'deal1', tripId: 'trip1' };
    const book = { bookedKg: 2, status: 'open', lastBookedOfferId: 'deal1' };

    // The offer is not agreed.
    await assertFails(updateDoc(doc(db('bob'), 'parcels/parcel1'), match));
    await assertFails(updateDoc(doc(db('alice'), 'trips/trip1'), book));
    await assertFails(updateDoc(doc(db('bob'), 'parcels/parcel1'), { status: 'cancelled' }));
    await assertFails(updateDoc(doc(db('alice'), 'trips/trip1'), { status: 'cancelled' }));

    // Bob settles only part of it: taking the parcel while changing its price.
    await assertFails(
      accept('bob', { tamper: (writes) => ({ ...writes, parcel: { ...writes.parcel, offeredPrice: 1 } }) }),
    );

    // An offer agreed earlier is not a licence to do it again: Alice re-opens
    // her parcel, and Bob's trip is put back to empty.
    await assertSucceeds(accept('bob'));
    await assertSucceeds(updateDoc(doc(db('alice'), 'parcels/parcel1'), { status: 'open' }));
    await assertSucceeds(updateDoc(doc(db('bob'), 'trips/trip1'), { bookedKg: 0 }));
    await assertFails(updateDoc(doc(db('bob'), 'parcels/parcel1'), match));
    await assertFails(updateDoc(doc(db('alice'), 'trips/trip1'), book));

    // Carol and Dave agree between themselves on an offer that names Alice's
    // parcel and Bob's trip.
    await unruled((fs) =>
      setDoc(
        doc(fs, 'offers/fake'),
        dealOffer({ id: 'fake', senderId: 'carol', travellerId: 'dave', senderAccepted: true }),
      ),
    );
    await assertFails(accept('dave', { offerId: 'fake' }));
    await assertFails(
      accept('dave', { offerId: 'fake', tamper: ({ offer, parcel }) => ({ offer, parcel }) }),
    );
    await unruled((fs) =>
      updateDoc(doc(fs, 'offers/fake'), { senderAccepted: false, travellerAccepted: true, status: 'pendingSender' }),
    );
    await assertFails(accept('carol', { offerId: 'fake', tamper: ({ offer, trip }) => ({ offer, trip }) }));
    assert.equal((await stored('parcels/parcel1')).status, 'open');
    assert.equal((await stored('trips/trip1')).bookedKg, 0);
  });
});

describe('deliveries', () => {
  test('a delivery exists only for an agreed offer, as agreed, made by its two people', async () => {
    await seedMarket();
    const offer = dealOffer();
    const create = (uid, extra = {}, id = 'deal1') =>
      setDoc(doc(db(uid), 'deliveries', id), deliveryFor(offer, extra));

    // Not agreed yet.
    await assertFails(create('alice'));
    await assertFails(create('bob'));

    await unruled((fs) =>
      updateDoc(doc(fs, 'offers/deal1'), { status: 'accepted', travellerAccepted: true }),
    );
    await assertFails(create('carol'));
    await assertFails(create('carol', { senderId: 'carol' }));
    await assertFails(create('bob', { agreedPrice: 3000 }));
    await assertFails(create('bob', { senderId: 'carol' }));
    await assertFails(create('bob', { parcelId: 'another-parcel' }));
    await assertFails(create('bob', { status: 'inTransit' }));
    await assertFails(create('bob', { status: 'delivered', deliveredAt: now() }));
    await assertFails(create('bob', { enteredPin: '0000' }));
    await assertFails(create('alice', { verificationPin: '4821' }));
    await assertFails(create('bob', {}, 'another-id'));

    // FirestoreDeliveryDataSource.createDelivery: the app's recovery path for
    // an agreed offer whose delivery is missing.
    const fs = db('bob');
    await assertSucceeds(
      runTransaction(fs, async (tx) => {
        const ref = doc(fs, 'deliveries/deal1');
        if (!(await tx.get(ref)).exists()) tx.set(ref, deliveryFor(offer));
      }),
    );
    // Creating it again would reset it.
    await assertFails(create('alice'));
  });

  test('both people can read and list it, nobody else, and nobody can delete it', async () => {
    await seedMarket();
    await accept('bob');

    for (const uid of ['alice', 'bob']) {
      await assertSucceeds(getDoc(doc(db(uid), 'deliveries/deal1')));
      await assertSucceeds(getDocs(query(collection(db(uid), 'deliveries'), where('senderId', '==', uid))));
      await assertSucceeds(getDocs(query(collection(db(uid), 'deliveries'), where('travellerId', '==', uid))));
      await assertFails(deleteDoc(doc(db(uid), 'deliveries/deal1')));
    }
    await assertFails(getDoc(doc(db('carol'), 'deliveries/deal1')));
    await assertFails(getDocs(collection(db('carol'), 'deliveries')));
    await assertFails(getDocs(query(collection(db('carol'), 'deliveries'), where('senderId', '==', 'alice'))));
    // "Not there" is an answer, not a refusal.
    await assertSucceeds(getDoc(doc(db('carol'), 'deliveries/no-such-delivery')));
    await assertSucceeds(getDocs(collection(admin(), 'deliveries')));
  });

  test('pickup is the traveller\'s step and takes the parcel with it', async () => {
    await seedMarket();
    await accept('bob');

    await assertFails(confirmPickup('alice'));
    await assertFails(confirmPickup('carol'));
    // No pickup without the photo that proves it.
    await assertFails(step('bob', { status: 'inTransit', pickedUpAt: now() }, 'inTransit'));
    await assertFails(step('bob', { status: 'inTransit', pickupPhotoUrl: '', pickedUpAt: now() }, 'inTransit'));
    // The parcel cannot run ahead of its delivery.
    await assertFails(updateDoc(doc(db('bob'), 'parcels/parcel1'), { status: 'inTransit' }));
    await assertFails(updateDoc(doc(db('bob'), 'parcels/parcel1'), { status: 'delivered' }));

    await assertSucceeds(confirmPickup('bob'));
    assert.equal((await stored('deliveries/deal1')).status, 'inTransit');
    assert.equal((await stored('parcels/parcel1')).status, 'inTransit');

    await assertFails(confirmPickup('bob'));
    await assertFails(updateDoc(doc(db('bob'), 'parcels/parcel1'), { status: 'delivered' }));
    await assertFails(updateDoc(doc(db('bob'), 'parcels/parcel1'), { status: 'matched' }));
    await assertFails(updateDoc(doc(db('bob'), 'parcels/parcel1'), { status: 'inTransit', weightKg: 9 }));
  });

  test('what was agreed cannot be edited afterwards', async () => {
    await seedMarket();
    await accept('bob');
    const asAlice = doc(db('alice'), 'deliveries/deal1');
    const asBob = doc(db('bob'), 'deliveries/deal1');

    await assertFails(updateDoc(asAlice, { agreedPrice: 1 }));
    await assertFails(updateDoc(asBob, { agreedPrice: 9000 }));
    await assertFails(updateDoc(asBob, { senderId: 'bob' }));
    await assertFails(updateDoc(asAlice, { travellerId: 'carol' }));
    await assertFails(updateDoc(asBob, { parcelId: 'another-parcel' }));
    await assertFails(updateDoc(asBob, { status: 'delivered', deliveredAt: now() }));
    await assertFails(updateDoc(asAlice, { status: 'inTransit' }));
    await assertFails(updateDoc(asBob, { status: 'cancelled' }));
    await assertFails(
      updateDoc(asBob, { status: 'inTransit', pickupPhotoUrl: 'p', pickedUpAt: now(), agreedPrice: 9000 }),
    );
  });

  test('either person can report a dispute in their own name; support closes it', async () => {
    await seedMarket();
    await accept('bob');
    await confirmPickup('bob');

    await assertFails(reportDispute('carol'));
    await assertFails(reportDispute('bob', 'alice'));
    await assertSucceeds(reportDispute('bob'));
    assert.equal((await stored('deliveries/deal1')).disputedBy, 'bob');
    assert.equal((await stored('parcels/parcel1')).status, 'disputed');

    // No second dispute, and neither person can declare it delivered.
    await assertFails(reportDispute('alice'));
    await assertFails(markDelivered('bob'));
    await assertFails(updateDoc(doc(db('alice'), 'deliveries/deal1'), { status: 'delivered' }));
    await assertSucceeds(markDeliveredAsAdmin());
    assert.equal((await stored('deliveries/deal1')).status, 'delivered');
    assert.equal((await stored('parcels/parcel1')).status, 'delivered');
  });

  test('the sender can report a dispute before pickup', async () => {
    await seedMarket();
    await accept('bob');
    await assertSucceeds(reportDispute('alice'));
    assert.equal((await stored('parcels/parcel1')).status, 'disputed');
    await assertFails(confirmPickup('bob'));
  });
});

/** FirestoreDeliveryDataSource._markDelivered for support closing a dispute. */
function markDeliveredAsAdmin() {
  const fs = admin();
  return runTransaction(fs, async (tx) => {
    const ref = doc(fs, 'deliveries/deal1');
    const delivery = (await tx.get(ref)).data();
    const parcelRef = doc(fs, 'parcels', delivery.parcelId);
    await tx.get(parcelRef);
    tx.update(ref, { status: 'delivered', deliveredAt: now(), updatedAt: now() });
    tx.update(parcelRef, { status: 'delivered' });
  });
}

describe('hand-over PIN', () => {
  const delivery = (uid) => doc(db(uid), 'deliveries/deal1');
  const handover = (uid) => doc(db(uid), 'deliveries/deal1/private/handover');

  beforeEach(async () => {
    await seedMarket();
    await accept('bob');
  });

  test('the sender\'s phone issues the PIN once; the traveller can neither read nor write it', async () => {
    // Bob gets in first and tries to choose the PIN himself.
    await assertFails(setDoc(handover('bob'), { pin: '0000', createdAt: now() }));
    await assertFails(setDoc(handover('carol'), { pin: '0000', createdAt: now() }));
    await assertFails(getDoc(handover('bob')));

    assert.equal(await assertSucceeds(openAsSender('alice', '4821')), '4821');
    // Opening it again, or on another phone, shows the same PIN.
    assert.equal(await assertSucceeds(openAsSender('alice', '9999')), '4821');
    assert.equal('verificationPin' in (await stored('deliveries/deal1')), false);

    await assertFails(getDoc(handover('bob')));
    await assertFails(getDoc(handover('carol')));
    await assertFails(getDocs(collection(db('bob'), 'deliveries/deal1/private')));
    await assertSucceeds(getDoc(doc(admin(), 'deliveries/deal1/private/handover')));

    // Issued once, never changed, by anyone.
    await assertFails(setDoc(handover('bob'), { pin: '0000', createdAt: now() }));
    await assertFails(updateDoc(handover('bob'), { pin: '0000' }));
    await assertFails(setDoc(handover('alice'), { pin: '1111', createdAt: now() }));
    await assertFails(updateDoc(handover('alice'), { pin: '1111' }));
    await assertFails(deleteDoc(handover('alice')));
    // Nor can a second "PIN" be put next to it, or a PIN that is not four digits.
    await assertFails(setDoc(doc(db('alice'), 'deliveries/deal1/private/other'), { pin: '1111' }));
    assert.equal((await stored('deliveries/deal1/private/handover')).pin, '4821');
  });

  test('a PIN must be four digits and belongs to an existing delivery of the sender', async () => {
    await assertFails(setDoc(handover('alice'), { pin: '12345', createdAt: now() }));
    await assertFails(setDoc(handover('alice'), { pin: 4821, createdAt: now() }));
    await assertFails(setDoc(handover('alice'), { pin: '4821', createdAt: now(), hint: 'x' }));
    await assertFails(
      setDoc(doc(db('alice'), 'deliveries/nothing/private/handover'), { pin: '4821', createdAt: now() }),
    );
  });

  test('the right PIN, recorded and then checked, delivers the parcel', async () => {
    await openAsSender('alice', '4821');
    await confirmPickup('bob');

    await assertSucceeds(recordPin('bob', '4821'));
    await assertSucceeds(markDelivered('bob'));

    const done = await stored('deliveries/deal1');
    assert.deepEqual([done.status, done.pinAttempts], ['delivered', 1]);
    assert.equal((await stored('parcels/parcel1')).status, 'delivered');
    // Delivered is final for both of them.
    await assertFails(reportDispute('alice'));
    await assertFails(recordPin('bob', '4821'));
  });

  test('a wrong PIN is refused but counted, and the sixth attempt is not accepted', async () => {
    await openAsSender('alice', '4821');
    await confirmPickup('bob');

    for (const guess of ['0001', '0002', '0003', '0004', '0005']) {
      await assertSucceeds(recordPin('bob', guess));
      await assertFails(markDelivered('bob'));
    }
    const locked = await stored('deliveries/deal1');
    assert.deepEqual([locked.status, locked.pinAttempts], ['inTransit', 5]);
    assert.equal((await stored('parcels/parcel1')).status, 'inTransit');

    // Even the right PIN comes too late now; only a dispute is left.
    await assertFails(recordPin('bob', '4821'));
    await assertFails(markDelivered('bob'));
    await assertSucceeds(reportDispute('bob'));
  });

  test('the traveller cannot deliver without a matching recorded PIN', async () => {
    await openAsSender('alice', '4821');
    await confirmPickup('bob');
    const arrived = { status: 'delivered', deliveredAt: now(), updatedAt: now() };

    // Nothing recorded.
    await assertFails(updateDoc(delivery('bob'), arrived));
    await assertFails(markDelivered('bob'));
    // The parcel cannot be delivered on its own either.
    await assertFails(updateDoc(doc(db('bob'), 'parcels/parcel1'), { status: 'delivered' }));
    // Recording and delivering in one write.
    await assertFails(
      updateDoc(delivery('bob'), { ...arrived, enteredPin: '4821', pinAttempts: 1, pinEnteredAt: serverTimestamp() }),
    );
    // A wrong PIN recorded properly.
    await assertSucceeds(recordPin('bob', '1234'));
    await assertFails(updateDoc(delivery('bob'), arrived));
    assert.equal((await stored('deliveries/deal1')).status, 'inTransit');
  });

  test('every guess costs an attempt: the counter cannot be skipped, reset or batched away', async () => {
    await openAsSender('alice', '4821');
    await confirmPickup('bob');
    await assertSucceeds(recordPin('bob', '0001'));
    const guess = (extra) => ({ enteredPin: '0002', pinEnteredAt: serverTimestamp(), ...extra });

    await assertFails(updateDoc(delivery('bob'), { enteredPin: '0002' }));
    await assertFails(updateDoc(delivery('bob'), guess({})));
    await assertFails(updateDoc(delivery('bob'), guess({ pinAttempts: 1 })));
    await assertFails(updateDoc(delivery('bob'), guess({ pinAttempts: 0 })));
    await assertFails(updateDoc(delivery('bob'), guess({ pinAttempts: 3 })));
    await assertFails(updateDoc(delivery('bob'), { pinAttempts: 0 }));
    await assertFails(updateDoc(delivery('bob'), { enteredPin: '12', pinAttempts: 2, pinEnteredAt: serverTimestamp() }));
    // A back-dated guess, to get past "recorded by an earlier commit".
    await assertFails(
      updateDoc(delivery('bob'), { enteredPin: '0002', pinAttempts: 2, pinEnteredAt: new Date(2020, 0, 1) }),
    );
    // Alice cannot type a PIN for Bob, nor hand him attempts back.
    await assertFails(updateDoc(delivery('alice'), guess({ pinAttempts: 2 })));
    await assertFails(updateDoc(delivery('alice'), { pinAttempts: 0 }));

    // Guess and check in one batch: were it allowed, a wrong guess would be
    // rolled back with the batch and cost nothing. It is refused even when
    // the guess is right.
    for (const pin of ['0002', '4821']) {
      const fs = db('bob');
      const batch = writeBatch(fs);
      batch.update(doc(fs, 'deliveries/deal1'), { enteredPin: pin, pinAttempts: 2, pinEnteredAt: serverTimestamp() });
      batch.update(doc(fs, 'deliveries/deal1'), { status: 'delivered', deliveredAt: now() });
      await assertFails(batch.commit());
    }
    const after = await stored('deliveries/deal1');
    assert.deepEqual([after.status, after.enteredPin, after.pinAttempts], ['inTransit', '0001', 1]);

    // The same guess, counted, is fine.
    await assertSucceeds(updateDoc(delivery('bob'), guess({ pinAttempts: 2 })));
  });

  test('the sender cannot mark the parcel delivered, with or without the PIN', async () => {
    await openAsSender('alice', '4821');
    await confirmPickup('bob');
    const arrived = { status: 'delivered', deliveredAt: now(), updatedAt: now() };

    await assertFails(updateDoc(delivery('alice'), arrived));
    await assertSucceeds(recordPin('bob', '4821'));
    await assertFails(updateDoc(delivery('alice'), arrived));
    await assertFails(updateDoc(delivery('carol'), arrived));
    assert.equal((await stored('deliveries/deal1')).status, 'inTransit');
  });

  test('no attempt is spent before the sender has opened the delivery', async () => {
    await confirmPickup('bob');
    await assertFails(recordPin('bob', '0001'));
    assert.equal((await stored('deliveries/deal1')).pinAttempts, 0);

    await openAsSender('alice', '4821');
    await assertSucceeds(recordPin('bob', '4821'));
    await assertSucceeds(markDelivered('bob'));
  });

  test('a delivery stored before PINs were secret still works', async () => {
    // Old shape: PIN inside the document, no counter, parcel not linked.
    await unruled(async (fs) => {
      await setDoc(doc(fs, 'deliveries/old1'), {
        ...deliveryFor(dealOffer({ id: 'old1', parcelId: 'parcel-old' })),
        status: 'inTransit',
        verificationPin: '5555',
      });
      await updateDoc(doc(fs, 'deliveries/old1'), { pinAttempts: deleteField() });
      await setDoc(doc(fs, 'parcels/parcel-old'), { senderId: 'alice', weightKg: 1, status: 'matched' });
    });

    assert.equal(await assertSucceeds(openAsSender('alice', '7310', 'old1')), '7310');
    // The PIN that used to be readable no longer opens anything.
    await assertSucceeds(recordPin('bob', '5555', 'old1'));
    await assertFails(step('bob', { status: 'delivered', deliveredAt: now() }, 'delivered', 'old1'));
    await assertSucceeds(recordPin('bob', '7310', 'old1'));
    await assertSucceeds(step('bob', { status: 'delivered', deliveredAt: now() }, 'delivered', 'old1'));
    assert.equal((await stored('deliveries/old1')).pinAttempts, 2);
    // Its parcel was never linked to the delivery, so Bob cannot move it.
    await assertFails(updateDoc(doc(db('bob'), 'parcels/parcel-old'), { status: 'delivered' }));
  });
});

// ---------------------------------------------------------------------------
// Demo wallet and reviews. Both hang off the delivery Alice and Bob agreed on
// for ৳300. The helpers below are the writes of FirestoreWalletDataSource and
// FirestoreReviewDataSource.
// ---------------------------------------------------------------------------

/** Hand-over from start to finish: the delivery ends up delivered. */
async function deliver() {
  await openAsSender('alice', '4821');
  await confirmPickup('bob');
  await recordPin('bob', '4821');
  await markDelivered('bob');
}

const ENTRY_TYPES = {
  topup: 'topUp',
  withdraw: 'refund',
  hold: 'escrowHold',
  release: 'escrowRelease',
  payout: 'escrowRelease',
  refund: 'refund',
};

/**
 * A ledger entry as FirestoreWalletDataSource.document builds it: `kind` is
 * the prefix of its id. `change` lets a test play a dishonest client.
 */
function ledgerEntry(uid, kind, { owner = uid, deliveryId = 'deal1', amount = 300, id, change = {} } = {}) {
  const forDelivery = !['topup', 'withdraw'].includes(kind);
  const entryId = id ?? `${kind}_${forDelivery ? deliveryId : 'Fq3xK9aZ'}`;
  return [
    doc(db(uid), 'users', owner, 'wallet_transactions', entryId),
    {
      id: entryId,
      userId: owner,
      type: ENTRY_TYPES[kind],
      amount,
      ...(forDelivery ? { referenceId: deliveryId } : {}),
      description: 'Demo',
      createdAt: now(),
      ...change,
    },
  ];
}

/** FirestoreWalletDataSource._record: an entry is stored once and never overwritten. */
function record(uid, kind, options) {
  const [ref, data] = ledgerEntry(uid, kind, options);
  return runTransaction(ref.firestore, async (tx) => {
    if (!(await tx.get(ref)).exists()) tx.set(ref, data);
  });
}

/** The same entry written blindly, the way a modified client would. */
const forge = (uid, kind, options) => setDoc(...ledgerEntry(uid, kind, options));

describe('wallet ledger', () => {
  const entries = (uid, owner = uid) => collection(db(uid), 'users', owner, 'wallet_transactions');

  beforeEach(async () => {
    await seedMarket();
  });

  test('a top-up is free demo credit, capped, and only in your own ledger', async () => {
    await assertFails(forge('alice', 'topup', { amount: 50001 }));
    await assertFails(forge('alice', 'topup', { amount: 0 }));
    await assertFails(forge('alice', 'topup', { amount: -500 }));
    await assertFails(forge('alice', 'topup', { amount: '500' }));
    // Not in someone else's ledger, in either direction.
    await assertFails(forge('bob', 'topup', { owner: 'alice' }));
    await assertFails(forge('alice', 'topup', { change: { userId: 'bob' } }));
    // Only the entries the app knows, under the ids it gives them.
    await assertFails(forge('alice', 'topup', { id: 'tx_1700000000000' }));
    await assertFails(forge('alice', 'topup', { id: 'bonus_Fq3xK9aZ', change: { type: 'bonus' } }));
    await assertFails(forge('alice', 'topup', { change: { type: 'escrowRelease' } }));
    await assertFails(forge('alice', 'topup', { change: { id: 'topup_other' } }));
    await assertFails(forge('alice', 'topup', { change: { balance: 1000000 } }));
    await assertFails(forge('alice', 'topup', { change: { createdAt: 'yesterday' } }));
    await assertFails(forge('alice', 'topup', { change: { referenceId: 'deal1' } }));

    await assertSucceeds(record('alice', 'topup', { amount: 500 }));
    await assertSucceeds(record('alice', 'topup', { amount: 50000, id: 'topup_Zz9' }));

    await assertSucceeds(getDocs(entries('alice')));
    await assertFails(getDocs(entries('bob', 'alice')));
    await assertFails(getDoc(doc(db('bob'), 'users/alice/wallet_transactions/topup_Fq3xK9aZ')));
    await assertSucceeds(getDocs(collection(admin(), 'users/alice/wallet_transactions')));
  });

  test('entries are never edited or deleted, by anyone', async () => {
    await record('alice', 'topup', { amount: 500 });
    const [ref] = ledgerEntry('alice', 'topup');

    await assertFails(updateDoc(ref, { amount: 50000 }));
    await assertFails(forge('alice', 'topup', { amount: 50000 }));
    await assertFails(deleteDoc(ref));
    await assertFails(updateDoc(doc(admin(), ref.path), { amount: 50000 }));
    await assertFails(deleteDoc(doc(admin(), ref.path)));
    // Recording it again changes nothing.
    await assertSucceeds(record('alice', 'topup', { amount: 50000 }));
    assert.equal((await stored(ref.path)).amount, 500);
  });

  test('a withdrawal is the owner\'s own entry', async () => {
    await assertFails(forge('bob', 'withdraw', { owner: 'alice' }));
    await assertFails(forge('alice', 'withdraw', { amount: 0 }));
    await assertFails(forge('alice', 'withdraw', { change: { type: 'topUp' } }));
    await assertFails(forge('alice', 'withdraw', { change: { referenceId: 'deal1' } }));
    await assertSucceeds(record('alice', 'withdraw', { amount: 200 }));
  });

  test('the sender holds the agreed price, once, for a delivery that exists', async () => {
    // Nothing is agreed yet: there is no delivery to hold escrow for.
    await assertFails(forge('alice', 'hold'));
    await accept('bob');

    await assertFails(forge('alice', 'hold', { amount: 1 }));
    await assertFails(forge('alice', 'hold', { amount: 3000 }));
    await assertFails(forge('alice', 'hold', { id: 'hold_other' }));
    await assertFails(forge('alice', 'hold', { id: 'hold_deal1_again' }));
    await assertFails(forge('alice', 'hold', { deliveryId: 'no-such-delivery' }));
    await assertFails(forge('alice', 'hold', { change: { type: 'topUp' } }));
    // The traveller has nothing to hold, and nobody holds in Alice's name.
    await assertFails(forge('bob', 'hold'));
    await assertFails(forge('carol', 'hold'));
    await assertFails(forge('bob', 'hold', { owner: 'alice' }));

    await assertSucceeds(record('alice', 'hold'));
    await assertSucceeds(record('alice', 'hold'));
    await assertFails(forge('alice', 'hold'));
    assert.deepEqual(
      (await unruled((fs) => getDocs(collection(fs, 'users/alice/wallet_transactions')))).docs.map((d) => d.id),
      ['hold_deal1'],
    );
  });

  test('the traveller is paid, and the escrow released, only once the delivery is delivered', async () => {
    await accept('bob');
    await record('alice', 'hold');

    // Agreed, then picked up: nothing is earned yet.
    await assertFails(forge('bob', 'payout'));
    await assertFails(forge('alice', 'release'));
    await openAsSender('alice', '4821');
    await confirmPickup('bob');
    await assertFails(forge('bob', 'payout'));
    await assertFails(forge('alice', 'release'));
    await recordPin('bob', '4821');
    await markDelivered('bob');

    // Delivered. The payout is the traveller's, for the agreed price, once.
    await assertFails(forge('alice', 'payout'));
    await assertFails(forge('carol', 'payout'));
    await assertFails(forge('alice', 'payout', { owner: 'bob' }));
    await assertFails(forge('bob', 'payout', { amount: 3000 }));
    await assertFails(forge('bob', 'payout', { amount: 300.5 }));
    await assertFails(forge('bob', 'payout', { id: 'payout_deal1_again' }));
    await assertFails(forge('bob', 'payout', { id: 'payout_other' }));
    await assertFails(forge('bob', 'payout', { deliveryId: 'no-such-delivery' }));
    await assertFails(forge('bob', 'payout', { change: { type: 'topUp' } }));
    await assertSucceeds(record('bob', 'payout'));
    await assertSucceeds(record('bob', 'payout'));
    await assertFails(forge('bob', 'payout'));

    // The release is the sender's side of it; a released escrow is not refunded.
    await assertFails(forge('bob', 'release'));
    await assertFails(forge('alice', 'release', { amount: 1 }));
    await assertFails(forge('alice', 'refund'));
    await assertSucceeds(record('alice', 'release'));
    await assertFails(forge('alice', 'refund'));
  });

  test('escrow that was never held is neither released nor refunded', async () => {
    await accept('bob');
    await deliver();

    await assertFails(forge('alice', 'release'));
    await assertFails(forge('alice', 'refund'));
    // The sender who opens the wallet late still pays: hold, then release.
    await assertSucceeds(record('alice', 'hold'));
    await assertSucceeds(record('alice', 'release'));
  });

  test('a cancelled delivery refunds the hold and pays nobody', async () => {
    await accept('bob');
    await assertFails(forge('alice', 'refund'));
    await record('alice', 'hold');
    // Not while the delivery is under way.
    await assertFails(forge('alice', 'refund'));

    await unruled((fs) => updateDoc(doc(fs, 'deliveries/deal1'), { status: 'cancelled' }));
    await assertFails(forge('bob', 'payout'));
    await assertFails(forge('alice', 'release'));
    await assertFails(forge('bob', 'refund'));
    await assertFails(forge('alice', 'refund', { amount: 3000 }));
    await assertSucceeds(record('alice', 'refund'));
    await assertFails(forge('alice', 'refund'));
    await assertFails(forge('alice', 'release'));
  });

  test('nothing is held or refunded for a delivery cancelled before the hold', async () => {
    await accept('bob');
    await unruled((fs) => updateDoc(doc(fs, 'deliveries/deal1'), { status: 'cancelled' }));

    await assertFails(forge('alice', 'hold'));
    await assertFails(forge('alice', 'refund'));
  });

  test('only support can decide a dispute for the sender, and then the traveller is not paid', async () => {
    await accept('bob');
    await record('alice', 'hold');
    await reportDispute('alice');

    // FirestoreWalletDataSource.refundEscrow on the admin's device.
    const decide = (fs) => updateDoc(doc(fs, 'deliveries/deal1'), { escrowRefunded: true });
    await assertFails(decide(db('alice')));
    await assertFails(decide(db('bob')));
    await assertFails(forge('alice', 'refund'));
    await assertSucceeds(decide(admin()));
    await assertSucceeds(markDeliveredAsAdmin());

    // Delivered on paper, but refunded: no payout and no release.
    await assertFails(forge('bob', 'payout'));
    await assertFails(forge('alice', 'release'));
    await assertSucceeds(record('alice', 'refund'));
    await assertFails(forge('alice', 'release'));
  });

  test('a delivery cannot be created already refunded', async () => {
    await assertFails(
      accept('bob', { tamper: (writes) => ({ ...writes, delivery: { ...writes.delivery, escrowRefunded: true } }) }),
    );
  });
});

describe('reviews', () => {
  const NAMES = { alice: 'Alice', bob: 'Bob', carol: 'Carol' };

  /** The review SubmitReviewDialog builds and FirestoreReviewDataSource stores. */
  function reviewDoc(uid, target, { id, change = {} } = {}) {
    const reviewId = id ?? `deal1_${uid}`;
    return [
      doc(db(uid), 'reviews', reviewId),
      {
        id: reviewId,
        deliveryId: 'deal1',
        reviewerId: uid,
        reviewerName: NAMES[uid],
        targetUserId: target,
        targetUserName: NAMES[target],
        rating: 5,
        comment: 'Careful and on time.',
        createdAt: now(),
        ...change,
      },
    ];
  }

  /** FirestoreReviewDataSource.createReview: one review per person and delivery. */
  function postReview(uid, target, options) {
    const [ref, data] = reviewDoc(uid, target, options);
    return runTransaction(ref.firestore, async (tx) => {
      if ((await tx.get(ref)).exists()) throw new Error('already reviewed');
      tx.set(ref, data);
    });
  }

  const forgeReview = (uid, target, options) => setDoc(...reviewDoc(uid, target, options));

  beforeEach(async () => {
    await seedMarket();
    await accept('bob');
  });

  test('nobody is reviewed before the delivery is delivered', async () => {
    await assertFails(forgeReview('alice', 'bob'));
    await openAsSender('alice', '4821');
    await confirmPickup('bob');
    await assertFails(forgeReview('alice', 'bob'));
    await assertFails(forgeReview('bob', 'alice'));
    // Nor for a delivery that does not exist.
    await assertFails(
      forgeReview('alice', 'bob', { id: 'nothing_alice', change: { deliveryId: 'nothing' } }),
    );
  });

  test('the sender and the traveller review each other, and only each other', async () => {
    await deliver();

    // Carol took no part in it.
    await assertFails(forgeReview('carol', 'bob'));
    await assertFails(forgeReview('carol', 'alice'));
    // Not yourself, not a stranger, not in the other person's name.
    await assertFails(forgeReview('alice', 'alice'));
    await assertFails(forgeReview('alice', 'carol'));
    await assertFails(forgeReview('alice', 'bob', { id: 'deal1_bob', change: { reviewerId: 'bob' } }));
    await assertFails(forgeReview('alice', 'bob', { change: { reviewerId: 'bob' } }));
    await assertFails(forgeReview('alice', 'bob', { change: { reviewerName: 'CorridorShare Support' } }));
    await assertFails(forgeReview('alice', 'bob', { change: { targetUserName: 'Someone else' } }));
    // One to five whole stars, and a comment of a sane size.
    for (const rating of [0, 6, -1, 4.5, '5', null]) {
      await assertFails(forgeReview('alice', 'bob', { change: { rating } }));
    }
    await assertFails(forgeReview('alice', 'bob', { change: { comment: '' } }));
    await assertFails(forgeReview('alice', 'bob', { change: { comment: 'x'.repeat(1001) } }));
    await assertFails(forgeReview('alice', 'bob', { change: { comment: 5 } }));
    await assertFails(forgeReview('alice', 'bob', { change: { verified: true } }));
    // A time the app could not read back would break Bob's profile.
    await assertFails(forgeReview('alice', 'bob', { change: { createdAt: 'yesterday' } }));
    await assertFails(forgeReview('alice', 'bob', { change: { createdAt: 1700000000000 } }));
    // Only under the one id a person has for a delivery.
    await assertFails(forgeReview('alice', 'bob', { id: 'rev_1700000000000' }));
    await assertFails(forgeReview('alice', 'bob', { id: 'deal1_alice_2' }));
    await assertFails(forgeReview('alice', 'bob', { id: 'deal2_alice' }));

    await assertSucceeds(postReview('alice', 'bob', { change: { rating: 4, comment: 'x'.repeat(1000) } }));
    await assertSucceeds(postReview('bob', 'alice', { change: { rating: 1 } }));
    assert.equal((await stored('reviews/deal1_alice')).rating, 4);
  });

  test('a review is posted once and its author cannot change or remove it', async () => {
    await deliver();
    await postReview('alice', 'bob', { change: { rating: 2 } });
    const [ref] = reviewDoc('alice', 'bob');

    await assert.rejects(postReview('alice', 'bob'), /already reviewed/);
    await assertFails(forgeReview('alice', 'bob'));
    await assertFails(updateDoc(ref, { rating: 5 }));
    await assertFails(deleteDoc(ref));
    // The person reviewed cannot touch it either.
    await assertFails(updateDoc(doc(db('bob'), ref.path), { rating: 5 }));
    await assertFails(deleteDoc(doc(db('bob'), ref.path)));
    assert.equal((await stored(ref.path)).rating, 2);
    await assertSucceeds(deleteDoc(doc(admin(), ref.path)));
  });

  test('signed-in users can read the reviews of a user', async () => {
    await deliver();
    await postReview('alice', 'bob');

    // FirestoreReviewDataSource.getReviewsForUser
    const received = await assertSucceeds(
      getDocs(query(collection(db('carol'), 'reviews'), where('targetUserId', '==', 'bob'))),
    );
    assert.equal(received.size, 1);
    await assertFails(
      getDocs(query(collection(env.unauthenticatedContext().firestore(), 'reviews'), where('targetUserId', '==', 'bob'))),
    );
  });
});
