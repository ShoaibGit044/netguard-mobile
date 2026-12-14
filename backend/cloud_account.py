"""Logs the backend in to Firebase as the user who started it (email + password,
the same login as the app) and writes Firestore documents as that user.

Only the Firebase REST APIs are used, so no service-account key is needed and the
Firestore security rules still apply: the backend can only write under its own user.

  sign up    POST identitytoolkit  accounts:signUp                -> a new account, logged in (2.3)
  sign in    POST identitytoolkit  accounts:signInWithPassword   -> idToken (1 hour) + refreshToken
  refresh    POST securetoken      token                         -> a new idToken
  write      POST firestore        documents:commit              (one write, lastSeen = server time)
  delete     DELETE firestore      documents/<path>

The Firebase emulators are used instead of the real project when
FIREBASE_AUTH_EMULATOR_HOST / FIRESTORE_EMULATOR_HOST are set (tests).
"""
import datetime as dt
import os
import re
import threading
import time
from typing import Any, Callable, Dict, List, Optional

GOOGLE_AUTH_HOST = "https://identitytoolkit.googleapis.com"
GOOGLE_TOKEN_HOST = "https://securetoken.googleapis.com"
GOOGLE_FIRESTORE_HOST = "https://firestore.googleapis.com"

# Firebase answers with codes like INVALID_LOGIN_CREDENTIALS; these are the words shown instead.
_FRIENDLY = {
    "INVALID_LOGIN_CREDENTIALS": "wrong email or password",
    "INVALID_PASSWORD": "wrong email or password",
    "EMAIL_NOT_FOUND": "wrong email or password",
    "INVALID_EMAIL": "that is not a valid email address",
    "USER_DISABLED": "this account is disabled",
    "TOO_MANY_ATTEMPTS_TRY_LATER": "too many tries, wait a few minutes",
    "MISSING_PASSWORD": "enter the password",
    "EMAIL_EXISTS": "this email already has an account: log in with it instead",
    "WEAK_PASSWORD": "the password needs at least 6 characters",
    "OPERATION_NOT_ALLOWED": "creating accounts with email and password is turned off in Firebase",
}
MIN_PASSWORD = 6  # Firebase's own minimum


class CloudError(Exception):
    pass


def find_web_api_key(project_root: str) -> Optional[str]:
    """The Firebase *web* API key. It is not a secret (every web app ships it), but
    firebase_options.dart is git-ignored, so it is read from there or from
    NETGUARD_FIREBASE_API_KEY instead of being written into this repository."""
    key = os.environ.get("NETGUARD_FIREBASE_API_KEY")
    if key:
        return key.strip()
    path = os.path.join(project_root, "app", "lib", "firebase_options.dart")
    try:
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
    except OSError:
        return None
    web = re.search(r"FirebaseOptions\s+web\s*=\s*FirebaseOptions\((.*?)\);", text, re.S)
    found = re.search(r"apiKey:\s*'([^']+)'", web.group(1) if web else text)
    return found.group(1) if found else None


def to_value(value: Any) -> Dict[str, Any]:
    """A Python value in Firestore's REST format."""
    if value is None:
        return {"nullValue": None}
    if isinstance(value, bool):                      # before int: bool is an int in Python
        return {"booleanValue": value}
    if isinstance(value, int):
        return {"integerValue": str(value)}
    if isinstance(value, float):
        return {"doubleValue": value}
    if isinstance(value, str):
        return {"stringValue": value}
    if isinstance(value, dt.datetime):
        stamp = value.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")
        return {"timestampValue": stamp}
    if isinstance(value, (list, tuple)):
        return {"arrayValue": {"values": [to_value(item) for item in value]}}
    if isinstance(value, dict):
        return {"mapValue": {"fields": {key: to_value(item) for key, item in value.items()}}}
    raise TypeError(f"cannot store {type(value).__name__} in Firestore")


class CloudAccount:
    """The signed-in user of this backend. Thread safe."""

    def __init__(self, api_key: str, project_id: str, session=None,
                 clock: Callable[[], float] = time.time):
        if not api_key:
            raise CloudError("the Firebase web API key was not found "
                             "(app/lib/firebase_options.dart or NETGUARD_FIREBASE_API_KEY)")
        if not project_id:
            raise CloudError("the Firebase project id is missing (--project-id)")
        import requests
        self.api_key = api_key
        self.project_id = project_id
        self.http = session or requests.Session()
        self.clock = clock
        self.uid: Optional[str] = None
        self.email: Optional[str] = None
        self._id_token: Optional[str] = None
        self._refresh_token: Optional[str] = None
        self._expires_at = 0.0
        self._lock = threading.Lock()
        auth_emulator = os.environ.get("FIREBASE_AUTH_EMULATOR_HOST")
        store_emulator = os.environ.get("FIRESTORE_EMULATOR_HOST")
        self.auth_host = f"http://{auth_emulator}/identitytoolkit.googleapis.com" if auth_emulator else GOOGLE_AUTH_HOST
        self.token_host = f"http://{auth_emulator}/securetoken.googleapis.com" if auth_emulator else GOOGLE_TOKEN_HOST
        self.store_host = f"http://{store_emulator}" if store_emulator else GOOGLE_FIRESTORE_HOST

    @property
    def signed_in(self) -> bool:
        return self.uid is not None

    # ---- login -------------------------------------------------------------------------
    def sign_in(self, email: str, password: str) -> str:
        """Returns the uid. Raises CloudError with a plain message on a wrong password."""
        body = self._post(f"{self.auth_host}/v1/accounts:signInWithPassword?key={self.api_key}",
                          json={"email": email.strip(), "password": password, "returnSecureToken": True})
        with self._lock:
            self._store_tokens(body.get("idToken"), body.get("refreshToken"), body.get("expiresIn"))
            self.uid = body.get("localId")
            self.email = body.get("email") or email.strip()
        if not self.uid or not self._id_token:
            raise CloudError("Firebase did not return a login")
        return self.uid

    def sign_up(self, email: str, password: str) -> str:
        """Creates a new NetGuard account (the same kind the app's Register screen makes) and
        logs in with it. Returns the uid. Raises CloudError with a plain message."""
        if len(password) < MIN_PASSWORD:
            raise CloudError(_FRIENDLY["WEAK_PASSWORD"])
        body = self._post(f"{self.auth_host}/v1/accounts:signUp?key={self.api_key}",
                          json={"email": email.strip(), "password": password, "returnSecureToken": True})
        with self._lock:
            self._store_tokens(body.get("idToken"), body.get("refreshToken"), body.get("expiresIn"))
            self.uid = body.get("localId")
            self.email = body.get("email") or email.strip()
        if not self.uid or not self._id_token:
            raise CloudError("Firebase did not create the account")
        return self.uid

    def create_profile(self, name: str = "") -> None:
        """Writes users/{uid} the way the app does after registration: role 'user' and
        createdAt = Firebase's time (the rules check both). Only when no profile exists yet."""
        if not self.signed_in:
            raise CloudError("not signed in")
        display = name.strip() or (self.email or "").split("@")[0]
        self.set_doc(f"users/{self.uid}",
                     {"uid": self.uid, "email": self.email, "displayName": display, "role": "user"},
                     server_time_fields=["createdAt"], must_not_exist=True)

    def sign_out(self) -> None:
        with self._lock:
            self.uid = self.email = self._id_token = self._refresh_token = None
            self._expires_at = 0.0

    def id_token(self) -> str:
        """A valid ID token; refreshed 5 minutes before the hour runs out."""
        with self._lock:
            if not self._refresh_token:
                raise CloudError("not signed in")
            if self._id_token and self.clock() < self._expires_at - 300:
                return self._id_token
            body = self._post(f"{self.token_host}/v1/token?key={self.api_key}",
                              data={"grant_type": "refresh_token", "refresh_token": self._refresh_token})
            self._store_tokens(body.get("id_token"), body.get("refresh_token"), body.get("expires_in"))
            return self._id_token

    def _store_tokens(self, id_token, refresh_token, expires_in) -> None:
        self._id_token = id_token
        self._refresh_token = refresh_token or self._refresh_token
        try:
            seconds = float(expires_in)
        except (TypeError, ValueError):
            seconds = 3600.0
        self._expires_at = self.clock() + seconds

    # ---- Firestore ---------------------------------------------------------------------
    def _doc_name(self, path: str) -> str:
        return f"projects/{self.project_id}/databases/(default)/documents/{path}"

    def set_doc(self, path: str, fields: Dict[str, Any], server_time_fields: List[str] = (),
                must_not_exist: bool = False) -> None:
        """Replaces the whole document. Fields named in server_time_fields get Firebase's own
        clock (request.time), so a laptop with a wrong clock cannot fake "still running".
        must_not_exist: only create it; fail if it is already there."""
        write: Dict[str, Any] = {"update": {"name": self._doc_name(path),
                                            "fields": {k: to_value(v) for k, v in fields.items()}}}
        if server_time_fields:
            write["updateTransforms"] = [{"fieldPath": name, "setToServerValue": "REQUEST_TIME"}
                                         for name in server_time_fields]
        if must_not_exist:
            write["currentDocument"] = {"exists": False}
        self._post(f"{self.store_host}/v1/projects/{self.project_id}/databases/(default)/documents:commit",
                   json={"writes": [write]}, auth=True)

    def delete_doc(self, path: str) -> None:
        url = f"{self.store_host}/v1/{self._doc_name(path)}"
        response = self.http.delete(url, headers=self._headers(), timeout=10)
        if response.status_code not in (200, 404):
            raise CloudError(self._error_text(response))

    # ---- HTTP helpers ------------------------------------------------------------------
    def _headers(self) -> Dict[str, str]:
        return {"Authorization": f"Bearer {self.id_token()}"}

    def _post(self, url: str, json=None, data=None, auth: bool = False) -> Dict[str, Any]:
        try:
            response = self.http.post(url, json=json, data=data,
                                      headers=self._headers() if auth else None, timeout=10)
        except CloudError:
            raise
        except Exception as error:                     # no internet, DNS ...
            raise CloudError(f"cannot reach Firebase ({type(error).__name__})") from error
        if response.status_code != 200:
            raise CloudError(self._error_text(response))
        return response.json()

    @staticmethod
    def _error_text(response) -> str:
        try:
            error = response.json().get("error", {})
            code = str(error.get("message") or error.get("status") or "")
        except Exception:
            code = ""
        code_word = code.split(" ")[0].split(":")[0]
        if code_word in _FRIENDLY:
            return _FRIENDLY[code_word]
        if response.status_code == 403:
            return "Firebase refused the write (permission denied: are the latest rules deployed?)"
        return f"Firebase answered {response.status_code} {code}".strip()
