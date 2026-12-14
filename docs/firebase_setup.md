# Firebase setup and check

The project `netguard-a991d` (Spark, free plan) is already set up: Email/Password sign-in, Firestore in
`asia-south1`, and an account with `role: owner`. The current `firestore.rules` were deployed on
2026-12-06; before that the live rules were older and refused "Save session" with `permission-denied`.
Version 2.2 (IDS) changed the rules again; they were deployed on 2026-12-12.
Version 2.3 changed the rules again; **they were deployed on 2026-12-14** (see the next section).
Deploy again after every change to the rules file (step 1 below). This page lists what each part is for,
what changed in version 2, and how to check that everything still works.

## What Firebase is used for

| Feature | Firebase part | Where in the code |
|---|---|---|
| Register, log in, log out | Authentication (Email/Password) | `services/auth_service.dart` |
| User profile, single Owner | Firestore `users/{uid}` | `services/user_repository.dart` |
| Saved capture sessions (create, list, rename, delete) | Firestore `users/{uid}/sessions/{id}` | `services/session_repository.dart` |
| Running backends, so the app can suggest them (2.3) | Firestore `users/{uid}/backends/{id}`, written by the backend after its login | `backend/presence.py`, `services/backend_directory.dart` |
| Backend accepts only signed-in users | ID token checked by the backend (`--auth google-auth --project-id netguard-a991d`) | `backend/auth.py` |

Raw snapshots are no longer written to Firestore (the old `traffic_snapshots` collection and the
"Save snapshots" switch are gone). Sessions store a short summary instead: far fewer writes on the free plan,
and no packet contents in the cloud.

## Things to do after updating to version 2.3 (backend finds itself)

1. **Deploy the rules.** In the `firebase/` folder:

       firebase deploy --only firestore:rules --project netguard-a991d

   Done on 2026-12-14. The rules add `users/{uid}/backends/{id}` (only the owner, `lastSeen` must be
   Firebase's time, only `trycloudflare.com` addresses). Without them the backend prints "Firebase refused
   the write (permission denied ...)" and the app finds nothing under Suggested.
   A TTL policy on `expireAt` was tried too, but Firebase refused it: TTL needs the paid Blaze plan. So the
   app deletes the user's expired records itself (`BackendDirectory.deleteExpired`).
2. Nothing else: Email/Password login is already on (the backend's `new` sign-up needs it too, 2.3.1), and
   the backend uses the same web API key as the app
   (read from `app/lib/firebase_options.dart`, which stays git-ignored).
3. Check: start the backend and log in. Firestore > users > your uid > backends shows one document whose
   `lastSeen` changes every 30 seconds. Press Ctrl+C: the document disappears.

## Things to do after updating to version 2.2 (intrusion detection)

Only the Firestore rules changed. Saved sessions may now carry two IDS numbers, `alertCount` and
`highAlertCount` (never the alerts themselves). The rules accept them only both together, as whole numbers
from 0 to 1,000,000, with `highAlertCount` not more than `alertCount`, and they cannot be edited later.

1. **Deploy the rules.** In the `firebase/` folder:

       firebase deploy --only firestore:rules --project netguard-a991d

   Or open Firestore > Rules in the console, paste `firestore.rules`, press Publish.
   Done on 2026-12-12. Without it, the new app gets `permission-denied` when it saves a session while the IDS runs.
2. Nothing else changes: Authentication, `firebase_options.dart`, `google-services.json`, the indexes,
   existing accounts, the Owner role and old sessions (they simply have no alert counts) stay as they are.
3. Check: save a session after a few alerts (fake mode, Settings > Port scan). Firestore > users > your uid >
   sessions shows the new document with `alertCount` and `highAlertCount`.

## Things to do after updating to version 2

1. **Publish the new rules** (they add `sessions` and close `traffic_snapshots`). In the `firebase/` folder:

       firebase use netguard-a991d
       firebase deploy --only firestore

   Or open Firestore > Rules in the console, paste `firestore.rules`, press Publish.
2. **Register the web app** for setup 3 (and keep Android). In `app`:

       flutterfire configure        # choose netguard-a991d, tick android AND web, overwrite: yes

   If it asks "reuse the values in firebase.json?", answer **no**.
3. **Authorized domains** (Authentication > Settings): `localhost` must be listed (it is by default).
   Open the browser app at `http://localhost:8765`, not `127.0.0.1`.
4. Nothing else changes: existing accounts, profiles and the Owner role stay as they are.

## Check that it works (5 minutes)

| Step | Expected |
|---|---|
| Register a new test account in the app | Firestore > users has a new document with `role: "user"` |
| Log in with the Owner account | a people icon in the header opens Registered Users |
| Log in with the test account | no people icon |
| Save a session (Home > Save session) | Firestore > users > your uid > sessions has a new document |
| Rename it, then delete it in the app | the document changes, then disappears |
| Start the backend with the setup 2 script and connect | the app connects; with a wrong project id it shows "refused your login token (401)" |

## Automated rules tests

`firebase/tests/rules.test.mjs` checks every rule against the Firestore emulator (no real data touched):
profiles (own only, never owner, display name only), Owner listing, and sessions (own only, field types and
limits, only name/note editable, the IDS alert counts). 21 tests, all passing on 2026-12-12. They run in GitHub Actions on every push, or locally:

    cd firebase/tests
    npm install
    npm test          # the emulator needs Java 11 or newer (checked with Java 17)

## What the rules allow

* A signed-in user creates their own profile, always with role `user`, and may change only `displayName`.
* Only the Owner (role set by hand in the console) can list all users.
* A user can create, read, rename and delete only their own sessions. A session must have the exact
  fields the app writes, a name of 1 to 60 characters, a note up to 500, at most 5 top talkers and
  10 protocols, a location inside valid latitude/longitude, and optionally the two IDS alert counts.
  The numbers cannot be edited later.
* Everything else is closed.
