import datetime
import time
import pytest
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID
from google.auth import crypt, jwt

import auth
from auth import AuthError, GoogleAuthVerifier, build_verifier

PROJECT = "netguard-test"


def make_key_and_cert():
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "test")])
    now = datetime.datetime.now(datetime.timezone.utc)
    cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key())
            .serial_number(1).not_valid_before(now - datetime.timedelta(days=1))
            .not_valid_after(now + datetime.timedelta(days=1)).sign(key, hashes.SHA256()))
    key_pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                serialization.NoEncryption())
    return key_pem, cert.public_bytes(serialization.Encoding.PEM).decode()


KEY_PEM, CERT_PEM = make_key_and_cert()
OTHER_KEY_PEM, _ = make_key_and_cert()


def make_token(key_pem=KEY_PEM, aud=PROJECT, iss=None, sub="user42", exp_in=3600):
    signer = crypt.RSASigner.from_string(key_pem, "kid1")
    now = int(time.time())
    claims = {"iss": iss or f"https://securetoken.google.com/{PROJECT}", "aud": aud, "sub": sub,
              "iat": now, "exp": now + exp_in}
    return jwt.encode(signer, claims, header={"kid": "kid1"}).decode()


@pytest.fixture
def verifier():
    return GoogleAuthVerifier(PROJECT, certs_provider=lambda: {"kid1": CERT_PEM})


def test_valid_token(verifier):
    claims = verifier.verify(make_token())
    assert claims["uid"] == "user42"


@pytest.mark.parametrize("token", [
    lambda: make_token(aud="other-project"),
    lambda: make_token(iss="https://evil.example.com/x"),
    lambda: make_token(exp_in=-4000),
    lambda: make_token(key_pem=OTHER_KEY_PEM),
    lambda: make_token(sub=""),
    lambda: "garbage.token.value",
    lambda: "",
    lambda: None,
])
def test_invalid_tokens_rejected(verifier, token):
    with pytest.raises(AuthError):
        verifier.verify(token())


def test_certificates_are_cached():
    calls = []
    v = GoogleAuthVerifier(PROJECT, certs_provider=lambda: calls.append(1) or {"kid1": CERT_PEM})
    v.verify(make_token()); v.verify(make_token())
    assert len(calls) == 1


def test_project_id_required():
    with pytest.raises(AuthError):
        build_verifier("google-auth", None, None)


def test_firebase_admin_verifier_wraps_errors(monkeypatch):
    import firebase_admin
    from firebase_admin import auth as fb_auth
    monkeypatch.setattr(firebase_admin, "_apps", {"fake": object()})      # skip real initialization
    v = auth.FirebaseAdminVerifier(None)
    monkeypatch.setattr(fb_auth, "verify_id_token", lambda t: {"uid": "abc"} if t == "ok" else (_ for _ in ()).throw(ValueError("expired")))
    assert v.verify("ok") == {"uid": "abc"}
    with pytest.raises(AuthError):
        v.verify("bad")
    with pytest.raises(AuthError):
        v.verify(None)


def test_unknown_mode():
    with pytest.raises(AuthError):
        build_verifier("magic", None, None)
