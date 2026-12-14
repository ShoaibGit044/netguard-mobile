// Firestore security rules tests (run in the Firebase emulator, no real project touched).
//   cd firebase/tests && npm install && npm test
// Every rule in ../firestore.rules has a test that must pass and one that must be refused.
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';
import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import {
  Timestamp, collection, deleteDoc, doc, getDoc, getDocs, serverTimestamp, setDoc, updateDoc,
} from 'firebase/firestore';

let env;
const ALICE = { uid: 'alice', email: 'alice@example.com' };
const BOB = { uid: 'bob', email: 'bob@example.com' };
const OWNER = { uid: 'owner1', email: 'owner@example.com' };

const db = (user) => (user ? env.authenticatedContext(user.uid, { email: user.email }) : env.unauthenticatedContext()).firestore();

function profile(user, extra = {}) {
  return { uid: user.uid, email: user.email, displayName: 'Name', createdAt: serverTimestamp(), role: 'user', ...extra };
}

function session(extra = {}) {
  return {
    name: 'Home test',
    note: '',
    setup: 'laptop_wifi',
    startedAt: Timestamp.fromDate(new Date('2026-12-06T10:00:00Z')),
    endedAt: Timestamp.fromDate(new Date('2026-12-06T10:05:00Z')),
    durationSec: 300,
    totalBytes: 123456,
    totalPackets: 789,
    avgKbps: 3.3,
    peakKbps: 12.5,
    deviceCount: 4,
    protocols: { HTTPS: 100000, DNS: 2000 },
    topTalkers: [{ ip: '192.168.0.5', role: 'local', bytesIn: 1, bytesOut: 2, packets: 3 }],
    location: { lat: 33.75, lng: 72.78, accuracyM: 20 },
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
    ...extra,
  };
}

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-netguard',
    firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8') },
  });
});

beforeEach(async () => {
  await env.clearFirestore();
  // seed data the way the console would (rules switched off): Bob and the Owner exist
  await env.withSecurityRulesDisabled(async (ctx) => {
    const fs = ctx.firestore();
    await setDoc(doc(fs, 'users/bob'), { uid: 'bob', email: BOB.email, displayName: 'Bob', createdAt: Timestamp.now(), role: 'user' });
    await setDoc(doc(fs, 'users/owner1'), { uid: 'owner1', email: OWNER.email, displayName: 'Owner', createdAt: Timestamp.now(), role: 'owner' });
    await setDoc(doc(fs, 'users/bob/sessions/s1'), { ...session(), createdAt: Timestamp.now(), updatedAt: Timestamp.now() });
  });
});

after(async () => {
  await env.cleanup();
});

describe('users/{uid}', () => {
  test('a new user can create their own profile with role "user"', async () => {
    await assertSucceeds(setDoc(doc(db(ALICE), 'users/alice'), profile(ALICE)));
  });
  test('nobody can make themselves owner', async () => {
    await assertFails(setDoc(doc(db(ALICE), 'users/alice'), profile(ALICE, { role: 'owner' })));
  });
  test('nobody can create a profile for someone else', async () => {
    await assertFails(setDoc(doc(db(ALICE), 'users/carol'), profile({ uid: 'carol', email: ALICE.email })));
  });
  test('the email must be the signed-in email', async () => {
    await assertFails(setDoc(doc(db(ALICE), 'users/alice'), profile(ALICE, { email: 'other@example.com' })));
  });
  test('extra fields are refused', async () => {
    await assertFails(setDoc(doc(db(ALICE), 'users/alice'), profile(ALICE, { admin: true })));
  });
  test('createdAt must be Firebase time (the backend sign-up sends REQUEST_TIME)', async () => {
    await assertFails(setDoc(doc(db(ALICE), 'users/alice'), profile(ALICE, { createdAt: Timestamp.now() })));
    await assertSucceeds(setDoc(doc(db(ALICE), 'users/alice'), profile(ALICE)));
  });
  test('an existing profile cannot be written again to change role, email or createdAt', async () => {
    await assertFails(setDoc(doc(db(BOB), 'users/bob'), profile(BOB, { role: 'owner' })));
    await assertFails(setDoc(doc(db(BOB), 'users/bob'), profile(BOB)));   // createdAt would change
  });
  test('a user reads their own profile but not others', async () => {
    await assertSucceeds(getDoc(doc(db(BOB), 'users/bob')));
    await assertFails(getDoc(doc(db(ALICE), 'users/bob')));
  });
  test('only the owner can list every user', async () => {
    await assertSucceeds(getDocs(collection(db(OWNER), 'users')));
    await assertFails(getDocs(collection(db(BOB), 'users')));
  });
  test('a user may change their display name only', async () => {
    await assertSucceeds(updateDoc(doc(db(BOB), 'users/bob'), { displayName: 'Bobby' }));
    await assertFails(updateDoc(doc(db(BOB), 'users/bob'), { role: 'owner' }));
  });
  test('profiles cannot be deleted from the app', async () => {
    await assertFails(deleteDoc(doc(db(BOB), 'users/bob')));
  });
  test('signed-out visitors read nothing', async () => {
    await assertFails(getDoc(doc(db(null), 'users/bob')));
  });
});

describe('users/{uid}/sessions/{id}', () => {
  test('a user saves a valid session', async () => {
    await assertSucceeds(setDoc(doc(db(ALICE), 'users/alice/sessions/new1'), session()));
  });
  test('a session without a location is fine', async () => {
    await assertSucceeds(setDoc(doc(db(ALICE), 'users/alice/sessions/new2'), session({ location: null })));
  });
  test('nobody saves into another user\'s sessions', async () => {
    await assertFails(setDoc(doc(db(ALICE), 'users/bob/sessions/x'), session()));
  });
  test('missing and extra fields are refused', async () => {
    const missing = session();
    delete missing.totalBytes;
    await assertFails(setDoc(doc(db(ALICE), 'users/alice/sessions/a'), missing));
    await assertFails(setDoc(doc(db(ALICE), 'users/alice/sessions/b'), session({ packetsHex: 'aa' })));
  });
  test('bad values are refused', async () => {
    const cases = [
      { setup: 'cloud' },
      { name: '' },
      { name: 'x'.repeat(61) },
      { note: 'x'.repeat(501) },
      { totalBytes: -1 },
      { durationSec: 1.5 },
      { location: { lat: 95, lng: 0, accuracyM: 1 } },
      { location: { lat: 1, lng: 1, accuracyM: 1, street: 'x' } },
      { endedAt: Timestamp.fromDate(new Date('2026-12-06T09:00:00Z')) },
      { topTalkers: [1, 2, 3, 4, 5, 6] },
    ];
    for (const [i, bad] of cases.entries()) {
      await assertFails(setDoc(doc(db(ALICE), `users/alice/sessions/bad${i}`), session(bad)));
    }
  });
  test('IDS counts: both or neither, whole numbers, high <= all', async () => {
    await assertSucceeds(setDoc(doc(db(ALICE), 'users/alice/sessions/ids1'), session({ alertCount: 12, highAlertCount: 3 })));
    await assertSucceeds(setDoc(doc(db(ALICE), 'users/alice/sessions/ids2'), session({ alertCount: 0, highAlertCount: 0 })));
    await assertSucceeds(setDoc(doc(db(ALICE), 'users/alice/sessions/ids3'), session({ alertCount: 1000000, highAlertCount: 1000000 })));
    const bad = [
      { alertCount: 5 },                                   // high count missing
      { highAlertCount: 1 },                               // all count missing
      { alertCount: -1, highAlertCount: 0 },
      { alertCount: 1.5, highAlertCount: 0 },
      { alertCount: '7', highAlertCount: 0 },
      { alertCount: 1000001, highAlertCount: 0 },
      { alertCount: 2, highAlertCount: 3 },                // more high alerts than alerts
      { alertCount: 2, highAlertCount: -1 },
      { alertCount: 2, highAlertCount: 0, alerts: [{ rule: 'port_scan' }] },   // the alerts themselves
    ];
    for (const [i, extra] of bad.entries()) {
      await assertFails(setDoc(doc(db(ALICE), `users/alice/sessions/idsbad${i}`), session(extra)));
    }
  });
  test('the IDS counts cannot be changed later', async () => {
    await assertFails(updateDoc(doc(db(BOB), 'users/bob/sessions/s1'), { alertCount: 0, highAlertCount: 0, updatedAt: serverTimestamp() }));
  });
  test('a user lists and reads their own sessions only', async () => {
    await assertSucceeds(getDocs(collection(db(BOB), 'users/bob/sessions')));
    await assertFails(getDocs(collection(db(ALICE), 'users/bob/sessions')));
    await assertFails(getDoc(doc(db(OWNER), 'users/bob/sessions/s1')));
  });
  test('only the name and note can be edited', async () => {
    await assertSucceeds(updateDoc(doc(db(BOB), 'users/bob/sessions/s1'), { name: 'Renamed', note: 'ok', updatedAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(db(BOB), 'users/bob/sessions/s1'), { totalBytes: 1, updatedAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(db(BOB), 'users/bob/sessions/s1'), { name: '', updatedAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(db(ALICE), 'users/bob/sessions/s1'), { name: 'Hacked', note: '', updatedAt: serverTimestamp() }));
  });
  test('a user deletes their own session, not others\'', async () => {
    await assertFails(deleteDoc(doc(db(ALICE), 'users/bob/sessions/s1')));
    await assertSucceeds(deleteDoc(doc(db(BOB), 'users/bob/sessions/s1')));
  });
});

function backend(extra = {}) {
  return {
    name: 'LAPTOP',
    platform: 'windows',
    port: 8765,
    version: 1,
    auth: 'google-auth',
    source: 'real',
    localEnabled: true,
    lanHosts: [{ ip: '10.120.11.90', prefix: 16 }],
    tunnelEnabled: true,
    tunnelUrl: 'https://blue-cat-hill.trycloudflare.com',
    startedAt: Timestamp.now(),
    lastSeen: serverTimestamp(),
    expireAt: Timestamp.fromMillis(Date.now() + 10 * 60 * 1000),
    ...extra,
  };
}

describe('users/{uid}/backends/{id}', () => {
  test('a backend logged in as Alice saves and removes its own record', async () => {
    await assertSucceeds(setDoc(doc(db(ALICE), 'users/alice/backends/b1'), backend()));
    await assertSucceeds(setDoc(doc(db(ALICE), 'users/alice/backends/b1'), backend({ tunnelEnabled: false, tunnelUrl: null })));
    await assertSucceeds(getDoc(doc(db(ALICE), 'users/alice/backends/b1')));
    await assertSucceeds(deleteDoc(doc(db(ALICE), 'users/alice/backends/b1')));
  });
  test('nobody else can read, write or delete it', async () => {
    await assertSucceeds(setDoc(doc(db(ALICE), 'users/alice/backends/b1'), backend()));
    await assertFails(setDoc(doc(db(BOB), 'users/alice/backends/b2'), backend()));
    await assertFails(getDoc(doc(db(BOB), 'users/alice/backends/b1')));
    await assertFails(getDocs(collection(db(OWNER), 'users/alice/backends')));
    await assertFails(deleteDoc(doc(db(BOB), 'users/alice/backends/b1')));
    await assertFails(setDoc(doc(db(null), 'users/alice/backends/b3'), backend()));
  });
  test('lastSeen must be Firebase time, and expireAt within an hour', async () => {
    await assertFails(setDoc(doc(db(ALICE), 'users/alice/backends/b1'), backend({ lastSeen: Timestamp.now() })));
    await assertFails(setDoc(doc(db(ALICE), 'users/alice/backends/b1'),
      backend({ expireAt: Timestamp.fromMillis(Date.now() + 2 * 60 * 60 * 1000) })));
    await assertFails(setDoc(doc(db(ALICE), 'users/alice/backends/b1'),
      backend({ expireAt: Timestamp.fromMillis(Date.now() - 1000) })));
  });
  test('switched-off parts may not keep their addresses', async () => {
    await assertFails(setDoc(doc(db(ALICE), 'users/alice/backends/b1'), backend({ tunnelEnabled: false })));
    await assertFails(setDoc(doc(db(ALICE), 'users/alice/backends/b1'), backend({ localEnabled: false })));
    await assertSucceeds(setDoc(doc(db(ALICE), 'users/alice/backends/b1'), backend({ localEnabled: false, lanHosts: [] })));
  });
  test('only Cloudflare quick-tunnel addresses and sane values', async () => {
    await assertFails(setDoc(doc(db(ALICE), 'users/alice/backends/b1'), backend({ tunnelUrl: 'https://evil.example.com' })));
    await assertFails(setDoc(doc(db(ALICE), 'users/alice/backends/b1'), backend({ port: 70000 })));
    await assertFails(setDoc(doc(db(ALICE), 'users/alice/backends/b1'), backend({ source: 'other' })));
    await assertFails(setDoc(doc(db(ALICE), 'users/alice/backends/b1'),
      backend({ lanHosts: Array.from({ length: 9 }, (_, i) => ({ ip: `10.0.0.${i}`, prefix: 24 })) })));
    await assertFails(setDoc(doc(db(ALICE), 'users/alice/backends/b1'), backend({ extra: 1 })));
    await assertFails(setDoc(doc(db(ALICE), 'users/alice/backends/bad-id!'), backend()));
  });
});

describe('everything else', () => {
  test('unknown collections are closed', async () => {
    await assertFails(setDoc(doc(db(ALICE), 'traffic_snapshots/x'), { a: 1 }));
    await assertFails(getDocs(collection(db(OWNER), 'anything')));
  });
});
