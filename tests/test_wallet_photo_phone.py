import json
import subprocess
import tempfile
import unittest
import shutil
import re
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class PhoneOnlyWalletChecks(unittest.TestCase):
    def test_phone_flow_has_local_key_and_manual_portal_boundary(self):
        identity = (ROOT / "Swiss Knife/Features/WalletPhoto/WalletPhotoIdentityStore.swift").read_text(encoding="utf-8")
        wizard = (ROOT / "Swiss Knife/Features/WalletPhoto/WalletPhotoPhoneOnboardingView.swift").read_text(encoding="utf-8")
        self.assertIn("kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly", identity)
        self.assertIn("kSecAttrIsExtractable as String: false", identity)
        self.assertIn("https://developer.apple.com/account/resources/certificates/list", wizard)
        self.assertIn("Apple ID", wizard)
        self.assertIn("importPhoneCertificate", wizard + identity)

    @unittest.skipUnless(shutil.which("openssl"), "OpenSSL is not installed on this Windows host")
    def test_synthetic_csr_is_accepted_by_openssl(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            key = root / "key.pem"
            csr = root / "request.csr"
            subprocess.run(
                ["openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes",
                 "-subj", "/CN=Swiss Knife synthetic fixture", "-keyout", str(key), "-out", str(csr)],
                check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
            checked = subprocess.run(
                ["openssl", "req", "-in", str(csr), "-noout", "-verify"],
                check=False, capture_output=True, text=True,
            )
            self.assertEqual(checked.returncode, 0, checked.stderr)
            self.assertIn("verify OK", checked.stdout)

    def test_new_strings_have_ru_and_en_units(self):
        path = ROOT / "Swiss Knife/Resources/Localizable.xcstrings"
        data = json.loads(path.read_text(encoding="utf-8"))
        source = (ROOT / "Swiss Knife/Features/WalletPhoto/WalletPhotoPhoneOnboardingView.swift").read_text(encoding="utf-8")
        sources = set(re.findall(r'L\("([^"]*)"', source))
        for source in sources:
            self.assertIn(source, data["strings"])
            localizations = data["strings"][source]["localizations"]
            self.assertIn("ru", localizations)
            self.assertIn("en", localizations)


if __name__ == "__main__":
    unittest.main()
