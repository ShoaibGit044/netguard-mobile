"""End-to-end check of version 2.3 against the Firebase emulators (Auth + Firestore with
the real firestore.rules). Skipped in a normal pytest run. Start it with:

    cd firebase/tests
    npx firebase emulators:exec --only auth,firestore --project demo-netguard --config ../firebase.json
        "..\\..\\.venv\\Scripts\\python -m pytest ../../backend/tests/test_presence_emulator.py -v"

It makes a test user in the Auth emulator, runs a real backend server that logs in as
that user, and checks the record in Firestore: written with Firebase's clock, updated by
the Local network switch, refused for another user, and deleted on a normal stop.
"""
import os
import socket
import threading
import time

import pytest
import requests

pytestmark = pytest.mark.skipif(
    not (os.environ.get("FIRESTORE_EMULATOR_HOST") and os.environ.get("FIREBASE_AUTH_EMULATOR_HOST")),
    reason="needs the Firebase emulators (see the docstring)")

PROJECT = "demo-netguard"
KEY = "fake-api-key"                       # the emulator accepts any key


def auth_url(path):
    return f"http://{os.environ['FIREBASE_AUTH_EMULATOR_HOST']}/identitytoolkit.googleapis.com/v1/{path}?key={KEY}"


def doc_url(path):
    return (f"http://{os.environ['FIRESTORE_EMULATOR_HOST']}/v1/projects/{PROJECT}"
            f"/databases/(default)/documents/{path}")


def sign_up(email):
    body = requests.post(auth_url("accounts:signUp"),
                         json={"email": email, "password": "test-pass-123", "returnSecureToken": True}).json()
    return body["localId"], body["idToken"]


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


@pytest.fixture
def running_backend():
    import uvicorn
    import netinfo
    from auth import NoAuthVerifier
    from cloud_account import CloudAccount
    from config import Config
    from main import create_app
    from presence import Presence

    stamp = str(int(time.time() * 1000))
    uid, _ = sign_up(f"owner{stamp}@example.com")
    account = CloudAccount(KEY, PROJECT)
    account.sign_in(f"owner{stamp}@example.com", "test-pass-123")
    assert account.uid == uid
    port = free_port()
    presence = Presence(port=port, host="0.0.0.0", name="EMULATOR-TEST", version=1, auth="none",
                        source_mode=lambda: "simulate",
                        lan_networks=lambda: netinfo.lan_networks(netinfo.lan_ipv4_addresses()),
                        account=account, tunnel_factory=None, tunnel=False, doc_id="e2e" + stamp)
    config = Config(source="simulate", port=port, host="0.0.0.0", interval_sec=0.5, ids=False)
    app = create_app(config, NoAuthVerifier(), presence=presence)
    server = uvicorn.Server(uvicorn.Config(app, host="0.0.0.0", port=port, log_level="warning",
                                           proxy_headers=False))   # as in main.py
    thread = threading.Thread(target=server.run, daemon=True)
    thread.start()
    for _ in range(600):                  # up to 60 s on a slow laptop
        if server.started or not thread.is_alive():
            break
        time.sleep(0.1)
    assert server.started, "the test backend did not start"
    yield {"uid": uid, "account": account, "presence": presence, "port": port, "server": server}
    server.should_exit = True
    thread.join(timeout=10)


def read_doc(path, token):
    return requests.get(doc_url(path), headers={"Authorization": f"Bearer {token}"})


def test_record_lifecycle(running_backend):
    b = running_backend
    presence, account = b["presence"], b["account"]
    path = presence.path
    token = account.id_token()

    # 1. written at start, with Firebase's own time in lastSeen (the rules demand it)
    got = read_doc(path, token)
    assert got.status_code == 200, got.text
    fields = got.json()["fields"]
    assert fields["name"]["stringValue"] == "EMULATOR-TEST"
    assert "timestampValue" in fields["lastSeen"]
    assert fields["localEnabled"]["booleanValue"] is True
    assert presence.state()["registered"] is True

    # 2. another user cannot read it
    _, other_token = sign_up(f"other{time.time_ns()}@example.com")
    assert read_doc(path, other_token).status_code == 403

    # 3. Local network off: the record loses its addresses, LAN clients are refused
    lan = presence.lan_networks()
    if lan:
        url = f"http://{lan[0]['ip']}:{b['port']}/health"
        assert requests.get(url, timeout=5).status_code == 200
    presence.set_local(False)
    fields = read_doc(path, token).json()["fields"]
    assert fields["localEnabled"]["booleanValue"] is False
    assert fields["lanHosts"]["arrayValue"].get("values", []) == []
    if lan:
        assert requests.get(url, timeout=5).status_code == 403
    assert requests.get(f"http://127.0.0.1:{b['port']}/health", timeout=5).status_code == 200
    # the tunnel: cloudflared connects from 127.0.0.1 and adds the visitor's address in a header;
    # that header must not make it look like a network device (found in the real tunnel test)
    assert requests.get(f"http://127.0.0.1:{b['port']}/health", timeout=5,
                        headers={"X-Forwarded-For": "203.0.113.9"}).status_code == 200

    # 4. a normal stop removes the record
    b["server"].should_exit = True
    for _ in range(100):
        if read_doc(path, token).status_code == 404:
            break
        time.sleep(0.1)
    assert read_doc(path, token).status_code == 404


def test_wrong_password_is_refused():
    from cloud_account import CloudAccount, CloudError
    stamp = str(time.time_ns())
    sign_up(f"user{stamp}@example.com")
    with pytest.raises(CloudError):
        CloudAccount(KEY, PROJECT).sign_in(f"user{stamp}@example.com", "wrong-password")


def test_register_from_the_backend_window():
    # a new user with no app login yet creates the account in the backend window;
    # the profile must pass the same users/{uid} create rule as the app's Register screen
    from cloud_account import CloudAccount, CloudError
    from main import register
    stamp = str(time.time_ns())
    email = f"new{stamp}@example.com"
    account = CloudAccount(KEY, PROJECT)
    answers = iter(["Hamid", email])
    register(account, ask=lambda _: next(answers), ask_secret=lambda _: "test-pass-123")
    token = account.id_token()
    profile = read_doc(f"users/{account.uid}", token)
    assert profile.status_code == 200, profile.text
    fields = profile.json()["fields"]
    assert fields["role"] == {"stringValue": "user"}
    assert fields["displayName"] == {"stringValue": "Hamid"}
    assert "timestampValue" in fields["createdAt"]

    # the same email cannot be registered twice, and the login works like the app's
    with pytest.raises(CloudError, match="already has an account"):
        CloudAccount(KEY, PROJECT).sign_up(email, "test-pass-123")
    again = CloudAccount(KEY, PROJECT)
    assert again.sign_in(email, "test-pass-123") == account.uid
    # a second profile write is refused (never overwrites, so the role cannot be changed)
    with pytest.raises(CloudError):
        again.create_profile("Someone else")
