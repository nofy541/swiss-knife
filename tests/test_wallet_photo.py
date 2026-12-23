import json
from pathlib import Path
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch
import uuid
import zipfile
import zlib

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import wallet_photo


def png(width, height, white=False, damaged=False):
    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    pixel = b"\xff" if white else b"\x00"
    pixels = (b"\x00" + pixel * width) * height
    header = struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0)
    return (wallet_photo.PNG_MAGIC + chunk(b"IHDR", header)
            + chunk(b"IDAT", b"invalid zlib stream" if damaged else zlib.compress(pixels))
            + chunk(b"IEND", b""))


class PrepareChecks(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.project = self.root / "project.zip"
        self.issuer = self.root / "issuer.json"
        self.icons = self.root / "icons"
        self.icons.mkdir()
        self.serial = str(uuid.uuid4())
        self.values = dict(passTypeIdentifier="pass.invalid.fixture.photo", teamIdentifier="TEST000000",
                           organizationName="Synthetic fixture", title="Fixture",
                           purpose="Synthetic preparation test only", issuerAddress="Fixture address",
                           issuerPhone="+1 202 555 0100", issuerEmail="fixture@example.invalid")
        for name, dimensions in wallet_photo.ICONS.items():
            (self.icons / name).write_bytes(png(*dimensions))
        self.write_issuer()
        self.write_project()

    def write_issuer(self):
        self.issuer.write_bytes(wallet_photo.json_bytes(self.values))

    def write_project(self, white=False, damaged=False, bound_issuer=None, extra=False):
        metadata = {"formatVersion": 1, "serialNumber": self.serial, "passTypeIdentifier": bound_issuer}
        with zipfile.ZipFile(self.project, "w") as archive:
            archive.writestr("project.json", wallet_photo.json_bytes(metadata))
            for name, dimensions in wallet_photo.ARTWORK.items():
                archive.writestr(name, png(*dimensions, white=white, damaged=damaged))
            if extra:
                archive.writestr("unexpected.txt", "fixture")

    def prepare(self, name):
        output = self.root / name
        wallet_photo.prepare(self.project, self.issuer, self.icons, output)
        return output

    def test_artwork_and_reissue_identity(self):
        initial = self.prepare("prepared")
        first = json.loads((initial / "pass.json").read_bytes())
        self.assertEqual(set(path.name for path in initial.iterdir()), wallet_photo.ASSETS.keys() | {"pass.json"})
        self.assertNotIn("webServiceURL", first)
        self.assertNotIn("nfc", first)
        self.assertEqual({field["key"] for field in first["posterGeneric"]["backFields"]},
                         {"purpose", "organizationName", "issuerAddress", "issuerPhone", "issuerEmail"})
        self.write_project(white=True, bound_issuer=self.values["passTypeIdentifier"])
        revised = self.prepare("revised")
        second = json.loads((revised / "pass.json").read_bytes())
        self.assertEqual(first["serialNumber"], second["serialNumber"])
        self.assertEqual(first["passTypeIdentifier"], second["passTypeIdentifier"])
        for name in wallet_photo.ARTWORK:
            self.assertNotEqual((initial / name).read_bytes(), (revised / name).read_bytes())
        with self.assertRaises(FileExistsError):
            self.prepare("prepared")
        self.assertFalse(list(self.root.rglob("*.pkpass")))

    def test_rejects_bad_images_and_extra_entries(self):
        self.write_project(damaged=True)
        with self.assertRaisesRegex(ValueError, "compressed pixels"):
            self.prepare("bad")
        self.write_project(extra=True)
        with self.assertRaisesRegex(ValueError, "project ZIP"):
            self.prepare("bad")
        self.write_project()
        (self.icons / "icon.png").write_bytes(png(12, 12))
        with self.assertRaisesRegex(ValueError, "38 × 38"):
            self.prepare("bad")
        self.assertFalse((self.root / "bad").exists())

    def test_rejects_missing_issuer_details_and_wrong_identity(self):
        for key in ("issuerAddress", "issuerPhone", "issuerEmail", "purpose", "organizationName"):
            with self.subTest(key=key):
                old = self.values.pop(key)
                self.write_issuer()
                with self.assertRaisesRegex(ValueError, key):
                    self.prepare("missing")
                self.values[key] = old
        self.write_issuer()
        self.write_project(bound_issuer="pass.invalid.other")
        with self.assertRaisesRegex(ValueError, "original Pass Type ID"):
            self.prepare("wrong-issuer")

    def test_prepare_never_writes_pkpass(self):
        with self.assertRaisesRegex(ValueError, "source directory"):
            self.prepare("unsigned.pkpass")
        self.assertFalse((self.root / "unsigned.pkpass").exists())

    def test_sign_rejects_non_apple_root_before_private_key_use(self):
        source = self.prepare("prepared")
        output = self.root / "pass.pkpass"
        fixture_path = self.root / "unused.pem"
        with patch.object(wallet_photo.subprocess, "check_output", return_value=b"untrusted CA") as read_certificate:
            with self.assertRaisesRegex(ValueError, "Apple Root CA"):
                wallet_photo.sign(source, fixture_path, fixture_path, fixture_path, fixture_path, output, "openssl")
        self.assertEqual(read_certificate.call_count, 1)
        self.assertFalse(output.exists())


if __name__ == "__main__":
    unittest.main()
