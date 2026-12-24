"""Swiss Knife USB companion. Run python -m modules.statusbar_tweak --help."""
import argparse
import asyncio
import ctypes
import hashlib
import os
import plistlib
import re
import struct
import tempfile
import time
import unicodedata
import uuid
from datetime import datetime, timezone
from pathlib import Path

from pymobiledevice3.lockdown import LockdownClient, create_using_usbmux
from pymobiledevice3.services.mobilebackup2 import Mobilebackup2Service

DOMAIN = "HomeDomain"
TARGET = "Library/Preferences/com.apple.statusbar.domain.plist"
ICONS = ("VPN", "Location", "Alarm", "Bluetooth", "RotationLock", "AirplaneMode", "DoNotDisturb")
NAMES = ("StatusBarCarrierName", "StatusBarSecondaryCarrierName")
FLAGS = ("OverrideCarrierName", "EnableCarrierNameOverride", "ShowNumericWifiStrength",
         "ShowNumericCellularStrength", *(f"Hide{i}Icon" for i in ICONS))


def _name(value):
    if not isinstance(value, str) or any(unicodedata.category(c) in ("Cc", "Cs", "Zl", "Zp")
                                         or c in "\ufffe\uffff" for c in value):
        raise ValueError("Введите имя оператора одной строкой без управляющих символов.")
    return value.strip()


def validate(payload):
    if not isinstance(payload, dict) or not payload:
        raise ValueError("Выберите настройки или используйте сброс.")
    for key, value in payload.items():
        if key in NAMES:
            if _name(value) != value:
                raise ValueError("Уберите пробелы по краям имени.")
        elif key not in FLAGS or type(value) is not bool:
            raise ValueError(f"Недопустимая настройка: {key}")
    if any(payload.get(k, False) != bool(payload.get(NAMES[0])) for k in FLAGS[:2]):
        raise ValueError("Проверьте флаги замены имени оператора.")


def write_backup(folder, payload):
    """Single regular file, matching SparseRestoreMBDBRecord in the iOS app."""
    validate(payload)
    folder.mkdir()
    data = plistlib.dumps(payload)
    now = int(time.time())
    file_id = hashlib.sha1(f"{DOMAIN}-{TARGET}".encode()).hexdigest()
    (folder / file_id).write_bytes(data)
    record = bytearray(b"mbdb\x05\x00")
    for field in (DOMAIN.encode(), TARGET.encode(), b"", hashlib.sha1(data).digest(), b""):
        record.extend(struct.pack(">H", len(field)) + field)
    record.extend(struct.pack(">HQIIIIIQBB", 0o100644, now, 501, 501, now, now, now, len(data), 4, 0))
    (folder / "Manifest.mbdb").write_bytes(record)
    manifest = {"BackupKeyBag": Path(__file__).with_name("backup-keybag.bin").read_bytes(),
                "Lockdown": {}, "SystemDomainsVersion": "20.0", "Version": "9.1", "IsEncrypted": False}
    status = {"BackupState": "new", "Date": datetime.fromtimestamp(now, timezone.utc).replace(tzinfo=None),
              "IsFullBackup": False, "SnapshotState": "finished", "UUID": str(uuid.uuid4()), "Version": "2.4"}
    for key, value in (("Info", {}), ("Manifest", manifest), ("Status", status)):
        (folder / f"{key}.plist").write_bytes(plistlib.dumps(value))


def is_admin():
    return bool(ctypes.windll.shell32.IsUserAnAdmin()) if os.name == "nt" else os.geteuid() == 0


class StatusbarTweakManager:
    def __init__(self, lockdown: LockdownClient, *, find_my_off=False):
        self.lockdown = lockdown
        self.find_my_off = find_my_off

    @staticmethod
    def build_plist_payload(carrier_name=None, secondary_carrier=None, numeric_wifi=False,
                            numeric_cellular=False, hide_icons=None):
        result = {}
        for key, name in zip(NAMES, (carrier_name, secondary_carrier)):
            if name is not None and (text := _name(name)):
                result[key] = text
        if NAMES[0] in result:
            result.update(dict.fromkeys(FLAGS[:2], True))
        options = dict(zip(FLAGS[2:4], (numeric_wifi, numeric_cellular)))
        for icon, value in (hide_icons or {}).items():
            if icon not in ICONS:
                raise ValueError(f"Неизвестный значок: {icon}")
            options[f"Hide{icon}Icon"] = value
        for key, value in options.items():
            if type(value) is not bool:
                raise ValueError(key)
            if value:
                result[key] = True
        return result

    async def apply_statusbar_tweak(self, payload):
        validate(payload)
        udid = self.lockdown.udid or ""
        if not re.fullmatch(r"[a-zA-Z0-9-]{1,128}", udid):
            raise ValueError("Некорректный UDID.")
        version = tuple(map(int, self.lockdown.product_version.split(".")[:2]))
        if version < (15, 0):
            raise ValueError("Требуется iOS 15 или новее.")
        needs_find_my = (17, 0) <= version < (18, 2)
        if needs_find_my and not self.find_my_off:
            raise ValueError("После отключения «Локатора» укажите --find-my-off. Затем включите его снова.")
        if version >= (18, 2):
            if not is_admin():
                raise PermissionError("Для iOS 18.2+ запустите от администратора.")
            if not await self.lockdown.get_developer_mode_status():
                raise ValueError("Включите режим разработчика на iPhone.")
        with tempfile.TemporaryDirectory() as root:
            write_backup(Path(root) / udid, payload)
            try:
                async with Mobilebackup2Service(self.lockdown) as service:
                    await service.restore(backup_directory=Path(root), source=udid, system=False,
                                          reboot=False, copy=False, remove=False, skip_apps=True)
            except Exception as exc:
                hint = " Проверьте «Локатор» и включите его после операции." if needs_find_my else ""
                raise RuntimeError(f"Ошибка восстановления: {exc}.{hint}") from exc
        return True

    async def reset_statusbar(self):
        return await self.apply_statusbar_tweak({**dict.fromkeys(FLAGS, False), **dict.fromkeys(NAMES, "")})


async def run(args):
    async with await create_using_usbmux(serial=args.udid, connection_type="USB") as client:
        manager = StatusbarTweakManager(client, find_my_off=args.find_my_off)
        if args.reset:
            await manager.reset_statusbar()
        else:
            await manager.apply_statusbar_tweak(plistlib.loads(args.apply.read_bytes()))
        print("Передача завершена. Выполните Respring в Swiss Knife и проверьте результат.")
        if args.find_my_off:
            print("Включите «Локатор» снова.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--udid", required=True)
    parser.add_argument("--find-my-off", action="store_true", help="Подтверждаю отключение Локатора")
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--apply", type=Path)
    action.add_argument("--reset", action="store_true")
    try:
        asyncio.run(run(parser.parse_args()))
    except Exception as error:
        parser.exit(1, f"{error}\n")
