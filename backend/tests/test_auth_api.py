import os
import sys
import unittest

from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

_BACKEND_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if _BACKEND_DIR not in sys.path:
    sys.path.insert(0, _BACKEND_DIR)

# Ensure unit tests do not require a live PostgreSQL server during module import
os.environ["DATABASE_URL"] = "sqlite://"
os.environ.setdefault("SESSION_SECRET", "test-session-secret-0123456789abcdef")

import database  # noqa: E402
import main  # noqa: E402
from models import Base, User  # noqa: E402
from security import hash_password, verify_password  # noqa: E402


class AuthApiTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        try:
            from fastapi.testclient import TestClient  # noqa: WPS433
        except Exception:  # pragma: no cover
            raise unittest.SkipTest("fastapi TestClient / httpx not installed")

        cls.engine = create_engine(
            "sqlite:///:memory:",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        Base.metadata.create_all(bind=cls.engine)
        cls.TestingSession = sessionmaker(autocommit=False, autoflush=False, bind=cls.engine)

        def override_get_db():
            db = cls.TestingSession()
            try:
                yield db
            finally:
                db.close()

        main.app.dependency_overrides[database.get_db] = override_get_db
        cls.client = TestClient(main.app, raise_server_exceptions=False)

    @classmethod
    def tearDownClass(cls) -> None:
        main.app.dependency_overrides.clear()

    def setUp(self) -> None:
        db = self.TestingSession()
        try:
            db.query(User).delete()
            db.add_all(
                [
                    User(
                        uid="u_admin",
                        login_id="admin@peramman.com",
                        email="admin@peramman.com",
                        name="Admin",
                        phone="9999900001",
                        role="admin",
                        password_hash=hash_password("Peramman@123"),
                        status="Active",
                    ),
                    User(
                        uid="u_mgr",
                        login_id="M01_karthik",
                        email="karthik@peramman.com",
                        name="Karthik R.",
                        phone="9999900002",
                        role="manager",
                        password_hash=hash_password("Peramman@123"),
                        status="Active",
                    ),
                    User(
                        uid="u_col",
                        login_id="COL-M01-04",
                        email="aravind@peramman.com",
                        name="Aravind S.",
                        phone="9999900003",
                        role="collector",
                        password_hash=hash_password("Peramman@123"),
                        status="Active",
                    ),
                ]
            )
            db.commit()
        finally:
            db.close()

    def test_case_insensitive_login_and_profile(self) -> None:
        for login_id, role in [
            ("ADMIN@PERAMMAN.COM", "admin"),
            ("m01_karthik", "manager"),
            ("col-m01-04", "collector"),
        ]:
            res = self.client.post(
                "/api/v1/auth/login",
                json={"loginId": login_id, "password": "Peramman@123", "role": role},
            )
            self.assertEqual(res.status_code, 200, res.text)
            token = res.json()["token"]
            self.assertEqual(res.json()["user"]["role"], role)

            prof = self.client.get(
                "/api/v1/profile",
                headers={"Authorization": f"Bearer {token}"},
            )
            self.assertEqual(prof.status_code, 200)
            self.assertEqual(prof.json()["user"]["role"], role)

    def test_invalid_password_and_nonexistent_user(self) -> None:
        bad_pw = self.client.post(
            "/api/v1/auth/login",
            json={"loginId": "M01_karthik", "password": "wrong", "role": "manager"},
        )
        self.assertEqual(bad_pw.status_code, 401)

        missing = self.client.post(
            "/api/v1/auth/login",
            json={"loginId": "nobody", "password": "Peramman@123", "role": "manager"},
        )
        self.assertEqual(missing.status_code, 401)

    def test_invalid_bearer_token_returns_401(self) -> None:
        res = self.client.get(
            "/api/v1/profile",
            headers={"Authorization": "Bearer invalid.token.value"},
        )
        self.assertEqual(res.status_code, 401)

    def test_verify_password_handles_malformed_hashes(self) -> None:
        self.assertFalse(verify_password("secret", ""))
        self.assertFalse(verify_password("secret", "malformed"))
        self.assertFalse(verify_password("secret", "scrypt::"))


if __name__ == "__main__":
    unittest.main()
