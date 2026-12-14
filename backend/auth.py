"""Firebase ID token checks. The app sends the token as ?token=<id_token>.

Three modes (chosen with --auth):
  firebase-admin  the official library; needs a service-account key file (default)
  google-auth     lighter, needs only the Firebase project id (easier to install in Termux)
  none            NO checking. For local testing only; never expose this to the internet.
"""
import json
import time
from typing import Callable, Dict, Optional


class AuthError(Exception):
    pass


class Verifier:
    name = "base"

    def verify(self, token: Optional[str]) -> Dict:
        raise NotImplementedError


class NoAuthVerifier(Verifier):
    name = "none"

    def verify(self, token: Optional[str]) -> Dict:
        return {"uid": "dev-no-auth"}


class FirebaseAdminVerifier(Verifier):
    name = "firebase-admin"

    def __init__(self, service_account: Optional[str] = None):
        try:
            import firebase_admin
            from firebase_admin import auth, credentials
        except ImportError as error:
            raise AuthError("firebase-admin is not installed (pip install firebase-admin)") from error
        self._auth = auth
        if not firebase_admin._apps:
            cred = credentials.Certificate(service_account) if service_account else credentials.ApplicationDefault()
            firebase_admin.initialize_app(cred)

    def verify(self, token: Optional[str]) -> Dict:
        if not token:
            raise AuthError("missing token")
        try:
            return self._auth.verify_id_token(token)
        except Exception as error:
            raise AuthError(f"invalid token: {error}") from error


GOOGLE_CERTS_URL = "https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com"


class GoogleAuthVerifier(Verifier):
    """Verifies the RS256 token against Google's public certificates, no service account needed."""
    name = "google-auth"

    def __init__(self, project_id: str, certs_provider: Optional[Callable[[], Dict[str, str]]] = None):
        if not project_id:
            raise AuthError("--project-id is required for --auth google-auth")
        self.project_id = project_id
        self._certs_provider = certs_provider or self._download_certs
        self._certs: Optional[Dict[str, str]] = None
        self._certs_time = 0.0

    @staticmethod
    def _download_certs() -> Dict[str, str]:
        import requests
        return requests.get(GOOGLE_CERTS_URL, timeout=10).json()

    def _get_certs(self) -> Dict[str, str]:
        if self._certs is None or time.time() - self._certs_time > 3600:
            self._certs = self._certs_provider()
            self._certs_time = time.time()
        return self._certs

    def verify(self, token: Optional[str]) -> Dict:
        if not token:
            raise AuthError("missing token")
        try:
            from google.auth import jwt
            claims = jwt.decode(token, certs=self._get_certs(), audience=self.project_id)
        except Exception as error:
            raise AuthError(f"invalid token: {error}") from error
        if claims.get("iss") != f"https://securetoken.google.com/{self.project_id}":
            raise AuthError("wrong token issuer")
        if not claims.get("sub"):
            raise AuthError("token has no subject")
        claims["uid"] = claims["sub"]
        return claims


class OwnerOnlyVerifier(Verifier):
    """When the backend is logged in to an account, only that account may connect.
    Other NetGuard users of the same Firebase project are refused, even with a valid login."""

    def __init__(self, inner: Verifier, owner_uid: Callable[[], Optional[str]]):
        self.inner = inner
        self.name = inner.name
        self.owner_uid = owner_uid

    def verify(self, token: Optional[str]) -> Dict:
        claims = self.inner.verify(token)
        owner = self.owner_uid()
        if owner and self.inner.name != "none" and claims.get("uid") != owner:
            raise AuthError("this backend belongs to another account")
        return claims


def build_verifier(mode: str, service_account: Optional[str], project_id: Optional[str]) -> Verifier:
    if mode == "none":
        return NoAuthVerifier()
    if mode == "google-auth":
        return GoogleAuthVerifier(project_id or "")
    if mode == "firebase-admin":
        return FirebaseAdminVerifier(service_account)
    raise AuthError(f"unknown auth mode: {mode}")
