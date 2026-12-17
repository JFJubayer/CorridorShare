// Runs firestore.rules against the Firestore emulator. Each test performs the
// same reads and writes as the Flutter data sources, so a rule change that
// would break the app (or open a hole) fails here first.
//
//   npm install && npm test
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
  doc,
  getDoc,
  getDocs,
  increment,
  orderBy,
  query,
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
