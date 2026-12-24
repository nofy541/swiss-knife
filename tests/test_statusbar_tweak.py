import hashlib
import plistlib
import struct
import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

import modules.statusbar_tweak as sb


class StatusBarTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.client = SimpleNamespace(udid="123-ABC", product_version="15.0",
                                      get_developer_mode_status=AsyncMock(return_value=True))
        self.manager = sb.StatusbarTweakManager(self.client)
        self.payload = self.manager.build_plist_payload(" 🌙 & <SIM> ", "Связь", True, True,
                                                        dict.fromkeys(sb.ICONS, True))
        service = patch.object(sb, "Mobilebackup2Service", autospec=True)
        self.service = service.start()
        self.addCleanup(service.stop)
        self.restore = self.service.return_value.__aenter__.return_value.restore = AsyncMock()
        self.restore.side_effect = self.read_backup

    async def read_backup(self, **args):
        self.root = args["backup_directory"]
        folder = self.root / self.client.udid
        for filename in ("Info", "Manifest", "Status"):
            plistlib.loads((folder / f"{filename}.plist").read_bytes())
        index = (folder / "Manifest.mbdb").read_bytes()
        self.assertEqual(index[:6], b"mbdb\x05\x00")
        fields = []
        offset = 6
        for _ in range(5):
            size, = struct.unpack_from(">H", index, offset)
            fields.append(index[offset+2:offset+2+size])
            offset += size + 2
        path = b"Library/Preferences/com.apple.statusbar.domain.plist"
        self.assertEqual(fields[:2], [b"HomeDomain", path])
        blob = (folder / hashlib.sha1(b"HomeDomain-" + path).hexdigest()).read_bytes()
        self.assertEqual(fields[3], hashlib.sha1(blob).digest())
        metadata = struct.unpack(">HQIIIIIQBB", index[offset:])
        self.assertEqual(metadata[-3], len(blob))
        self.sent = plistlib.loads(blob)
        for option in ("system", "reboot", "copy", "remove"):
            self.assertFalse(args[option])

    async def test_apply_and_cleanup(self):
        await self.manager.apply_statusbar_tweak(self.payload)
        self.assertEqual(self.sent[sb.NAMES[0]], "🌙 & <SIM>")
        self.assertEqual(self.sent[sb.NAMES[1]], "Связь")
        self.assertEqual(len(self.sent), 13)
        self.assertTrue(all(self.sent[k] is True for k in sb.FLAGS))
        self.assertFalse(self.root.exists())

    async def test_reset(self):
        await self.manager.reset_statusbar()
        self.assertEqual(len(self.sent), 13)
        self.assertFalse(any(self.sent.values()))

    def test_secondary_only(self):
        self.assertEqual(self.manager.build_plist_payload(" ", "📶", hide_icons={"VPN": False}),
                         {"StatusBarSecondaryCarrierName": "📶"})

    async def test_invalid_input(self):
        for payload in ({}, {"Other": True}, {"HideVPNIcon": 1}, {sb.NAMES[1]: "a\nb"}):
            with self.assertRaises(ValueError):
                await self.manager.apply_statusbar_tweak(payload)
        self.client.udid = "../bad"
        with self.assertRaises(ValueError):
            await self.manager.reset_statusbar()
        self.service.assert_not_called()

    async def test_find_my(self):
        for version in ("17.0", "18.1.1"):
            self.client.product_version = version
            with self.assertRaisesRegex(ValueError, "find-my-off"):
                await self.manager.reset_statusbar()
        self.service.assert_not_called()
        self.manager.find_my_off = True
        await self.manager.reset_statusbar()
        self.restore.assert_awaited_once()

    async def test_developer_mode_and_admin(self):
        for version in ("18.2", "27.3"):
            self.client.product_version = version
            with patch.object(sb, "is_admin", return_value=False), self.assertRaises(PermissionError):
                await self.manager.reset_statusbar()
            self.client.get_developer_mode_status.return_value = False
            with patch.object(sb, "is_admin", return_value=True), self.assertRaises(ValueError):
                await self.manager.reset_statusbar()
        self.service.assert_not_called()
        self.client.get_developer_mode_status.return_value = True
        with patch.object(sb, "is_admin", return_value=True):
            await self.manager.reset_statusbar()
        self.restore.assert_awaited_once()

    async def test_failure_cleanup(self):
        async def fail(**args):
            await self.read_backup(**args)
            raise OSError("USB")
        self.restore.side_effect = fail
        with self.assertRaisesRegex(RuntimeError, "USB"):
            await self.manager.reset_statusbar()
        self.assertFalse(self.root.exists())
