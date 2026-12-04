"""Check selection and least-privilege entitlements using synthetic profile data."""
import datetime
import hashlib
import runpy
import unittest
from pathlib import Path

signing = runpy.run_path(str(Path(__file__).resolve().parents[1] / "Scripts/prepare-icloud-signing.py"))
authorize = signing["authorized_entitlements"]
kvs = signing["KVS"]


class SigningTests(unittest.TestCase):
    def setUp(self):
        self.now = datetime.datetime(2030, 1, 1)
        self.cert = hashlib.sha1(b"sample public certificate").hexdigest()
        self.profile = {"TeamIdentifier": ["EXAMPLE"], "ApplicationIdentifierPrefix": ["EXAMPLE"],
                        "Platform": ["OSX"], "ExpirationDate": self.now + datetime.timedelta(days=5),
                        "DeveloperCertificates": [b"sample public certificate"],
                        "Entitlements": {"com.apple.application-identifier": "EXAMPLE.com.andrew.codex-pace",
                                         "com.apple.developer.team-identifier": "EXAMPLE", kvs: "EXAMPLE.*",
                                         "unrelated": True}}

    def test_specific_entitlements_only(self):
        result = authorize(self.profile, self.cert, self.now)
        self.assertEqual(result[kvs], "EXAMPLE.com.andrew.codex-pace")
        self.assertEqual(len(result), 3)

    def test_rejects_wrong_profile_or_certificate(self):
        self.assertIsNone(authorize(self.profile, "different", self.now))
        self.assertIsNone(authorize(self.profile, self.cert, self.profile["ExpirationDate"]))
        for key in (kvs, "com.apple.application-identifier", "com.apple.developer.team-identifier"):
            ent = dict(self.profile["Entitlements"], **{key: "OTHER.unsuitable"})
            self.assertIsNone(authorize(dict(self.profile, Entitlements=ent), self.cert, self.now))
        self.assertIsNone(authorize(dict(self.profile, Platform=["iOS"]), self.cert, self.now))

    def test_development_device_eligibility(self):
        profile = dict(self.profile, ProvisionedDevices=["fixture-device"])
        self.assertIsNone(authorize(profile, self.cert, self.now, {"DIFFERENT"}))
        self.assertTrue(authorize(profile, self.cert, self.now, {"FIXTURE-DEVICE"}))
