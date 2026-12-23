"""Prepare and sign an issuer's Swiss Knife photo pass locally."""

import argparse
import hashlib
import io
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
import uuid
import zipfile
import zlib


ARTWORK = {"artwork.png": (358, 448), "artwork@2x.png": (716, 896), "artwork@3x.png": (1074, 1344)}
ICONS = {"icon.png": (38, 38), "icon@2x.png": (76, 76), "icon@3x.png": (114, 114)}
ASSETS = ARTWORK | ICONS
PNG_MAGIC = b"\x89PNG\r\n\x1a\n"
MAX_FILE = 16 * 1024 * 1024
APPLE_ROOT_SHA256 = "b0b1730ecbc7ff4505142c49f1295e6eda6bcaed7e2c68c5be91b5a11001f024"
APPLE_WWDR_G4_SHA256 = "ea4757885538dd8cb59ff4556f676087d83c85e70902c122e42c0808b5bce14c"


def json_bytes(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2).encode("utf-8")


def required_text(value, key):
    text = value.get(key)
    if not isinstance(text, str) or not text.strip() or len(text) > 250 or any(ord(c) < 32 for c in text):
        raise ValueError(f"Expected nonempty issuer field {key!r} (up to 250 characters).")
    return text.strip()


def read_bounded(path, limit=MAX_FILE):
    with path.open("rb") as stream:
        contents = stream.read(limit + 1)
    if len(contents) > limit:
        raise ValueError(f"File too large: {path.name}")
    return contents


def check_png(name, contents, dimensions):
    if not contents.startswith(PNG_MAGIC):
        raise ValueError(f"{name} must be a PNG.")
    position = len(PNG_MAGIC)
    header = None
    compressed = bytearray()
    while position + 12 <= len(contents):
        length, kind = struct.unpack_from(">I4s", contents, position)
        end = position + 12 + length
        if end > len(contents):
            break
        if header is None:
            if kind != b"IHDR" or length != 13 or struct.unpack_from(">II", contents, position + 8) != dimensions:
                raise ValueError(f"{name} must measure {dimensions[0]} × {dimensions[1]} pixels.")
            header = struct.unpack_from(">5B", contents, position + 16)
        crc = zlib.crc32(contents[position + 4:end - 4])
        if crc != struct.unpack_from(">I", contents, end - 4)[0]:
            break
        if kind == b"IDAT":
            compressed.extend(contents[position + 8:end - 4])
        if kind == b"IEND" and length == 0 and compressed and end == len(contents):
            depth, color, compression, filtering, interlace = header
            channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}.get(color)
            depths = {0: (1, 2, 4, 8, 16), 2: (8, 16), 3: (1, 2, 4, 8), 4: (8, 16), 6: (8, 16)}
            if not channels or depth not in depths[color] or compression or filtering or interlace:
                raise ValueError(f"{name} must be a noninterlaced PNG.")
            stride = (dimensions[0] * depth * channels + 7) // 8 + 1
            expected = stride * dimensions[1]
            inflater = zlib.decompressobj()
            try:
                pixels = inflater.decompress(compressed, expected + 1)
            except zlib.error as error:
                raise ValueError(f"{name} has invalid compressed pixels.") from error
            if len(pixels) == expected and inflater.eof and not inflater.unused_data and all(
                value <= 4 for value in pixels[::stride]
            ):
                return
            break
        position = end
    raise ValueError(f"{name} is a damaged PNG.")


def read_project(path):
    with zipfile.ZipFile(io.BytesIO(read_bounded(path, 24 * 1024 * 1024))) as archive:
        entries = archive.infolist()
        names = {entry.filename for entry in entries}
        if len(entries) != 4 or names != ARTWORK.keys() | {"project.json"}:
            raise ValueError("Select the project ZIP exported by Swiss Knife.")
        files = {}
        for entry in entries:
            limit = 4096 if entry.filename == "project.json" else MAX_FILE
            with archive.open(entry) as stream:
                data = stream.read(limit + 1)
            if len(data) > limit:
                raise ValueError(f"Project entry too large: {entry.filename}")
            files[entry.filename] = data
    project = json.loads(files.pop("project.json"))
    serial = project.get("serialNumber")
    if project.get("formatVersion") != 1 or not isinstance(serial, str) or str(uuid.UUID(serial)) != serial:
        raise ValueError("Invalid project metadata.")
    for name, dimensions in ARTWORK.items():
        check_png(name, files[name], dimensions)
    return project, files


def check_identity(pass_type, team):
    if not re.fullmatch(r"pass\.[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", pass_type):
        raise ValueError("Pass Type ID must be the issuer's registered pass.… identifier.")
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise ValueError("Team ID must contain ten uppercase letters or digits.")


def issuer_details(issuer):
    details = {key: required_text(issuer, key) for key in
               ("organizationName", "purpose", "issuerAddress", "issuerPhone", "issuerEmail")}
    if not re.fullmatch(r"[^\s@]+@[^\s@]+\.[^\s@]+", details["issuerEmail"]):
        raise ValueError("Enter the issuer's real contact email.")
    if not re.fullmatch(r"[+0-9 ()-]+", details["issuerPhone"]) or sum(
        char.isdigit() for char in details["issuerPhone"]
    ) < 5:
        raise ValueError("Enter the issuer's real contact telephone number.")
    return details


def prepare(project_path, issuer_path, icons, output):
    project, files = read_project(project_path)
    issuer = json.loads(read_bounded(issuer_path, 8192))
    team = required_text(issuer, "teamIdentifier")
    pass_type = required_text(issuer, "passTypeIdentifier")
    check_identity(pass_type, team)
    if project.get("passTypeIdentifier") not in (None, pass_type):
        raise ValueError("Use the original Pass Type ID when reissuing this project.")
    details = issuer_details(issuer)
    title = required_text(issuer, "title")
    for name, dimensions in ICONS.items():
        files[name] = read_bounded(icons / name)
        check_png(name, files[name], dimensions)
    fields = {
        "primaryFields": [{"key": "title", "value": title}],
        "backFields": [
            {"key": key, "label": label, "value": details[key]}
            for key, label in (("purpose", "Purpose"), ("organizationName", "Issuer"), ("issuerAddress", "Address"),
                               ("issuerPhone", "Phone"), ("issuerEmail", "Email"))
        ],
    }
    files["pass.json"] = json_bytes({
        "formatVersion": 1,
        "serialNumber": project["serialNumber"],
        "teamIdentifier": team,
        "passTypeIdentifier": pass_type,
        "organizationName": details["organizationName"],
        "description": details["purpose"],
        "backgroundColor": "rgb(24, 24, 28)",
        "foregroundColor": "rgb(255, 255, 255)",
        "posterGeneric": fields,
        "generic": fields,
    })
    if output.suffix.lower() == ".pkpass":
        raise ValueError("Prepare writes a source directory. Use sign to produce a .pkpass.")
    output.mkdir()
    try:
        for name, data in files.items():
            (output / name).write_bytes(data)
    except BaseException:
        shutil.rmtree(output)
        raise


def sign(source, certificate, key, wwdr, root, output, openssl):
    if output.suffix.lower() != ".pkpass" or output.exists():
        raise ValueError("Choose a new output file with the .pkpass extension.")
    names = {path.name for path in source.iterdir()}
    if names != ASSETS.keys() | {"pass.json"}:
        raise ValueError("Use only the clean source directory produced by prepare.")
    files = {name: read_bounded(source / name) for name in sorted(names)}
    for name, dimensions in ASSETS.items():
        check_png(name, files[name], dimensions)
    metadata = json.loads(files["pass.json"])
    team = required_text(metadata, "teamIdentifier")
    pass_type = required_text(metadata, "passTypeIdentifier")
    check_identity(pass_type, team)
    if metadata.get("formatVersion") != 1 or set(metadata) != {
        "formatVersion", "serialNumber", "teamIdentifier", "passTypeIdentifier", "organizationName",
        "description", "backgroundColor", "foregroundColor", "posterGeneric", "generic",
    } or not metadata.get("posterGeneric"):
        raise ValueError("Use the pass metadata produced by prepare.")
    serial = required_text(metadata, "serialNumber")
    if str(uuid.UUID(serial)) != serial:
        raise ValueError("Invalid pass serial number.")
    for style in ("posterGeneric", "generic"):
        details = issuer_details({field["key"]: field["value"] for field in metadata[style]["backFields"]})
        if details["organizationName"] != metadata["organizationName"] or details["purpose"] != metadata["description"]:
            raise ValueError("Pass metadata and issuer details disagree.")

    for path, fingerprint in ((root, APPLE_ROOT_SHA256), (wwdr, APPLE_WWDR_G4_SHA256)):
        der = subprocess.check_output([openssl, "x509", "-in", str(path), "-outform", "DER"])
        if hashlib.sha256(der).hexdigest() != fingerprint:
            raise ValueError("Use the Apple Root CA and the official Apple WWDR G4 intermediate.")
    subprocess.run([openssl, "verify", "-CAfile", str(root), "-untrusted", str(wwdr), str(certificate)], check=True)
    subject = subprocess.check_output(
        [openssl, "x509", "-in", str(certificate), "-noout", "-subject", "-nameopt", "RFC2253"],
        text=True,
    ).partition("=")[2].strip()
    if not re.search(rf"(?:^|,)UID={re.escape(pass_type)}(?:,|$)", subject) or not re.search(
        rf"(?:^|,)OU={re.escape(team)}(?:,|$)", subject
    ):
        raise ValueError("Certificate Pass Type ID or Team ID differs from the prepared pass.")

    files["manifest.json"] = json_bytes({name: hashlib.sha1(data).hexdigest() for name, data in files.items()})
    with tempfile.TemporaryDirectory(prefix="SwissKnife-WalletSign-") as work:
        manifest = Path(work) / "manifest.json"
        signature = Path(work) / "signature"
        manifest.write_bytes(files["manifest.json"])
        subprocess.run(
            [openssl, "cms", "-sign", "-binary", "-in", str(manifest), "-signer", str(certificate),
             "-inkey", str(key), "-certfile", str(wwdr), "-md", "sha256", "-outform", "DER", "-out", str(signature)],
            check=True,
        )
        files["signature"] = read_bounded(signature, 64 * 1024)
    if not files["signature"]:
        raise ValueError("OpenSSL returned an empty signature.")
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for name, data in files.items():
            archive.writestr(name, data)
    with output.open("xb") as stream:
        stream.write(buffer.getbuffer())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    prep = commands.add_parser("prepare", help="write the unsigned source directory")
    for arg in ("project", "issuer", "icons", "output"):
        prep.add_argument(f"--{arg}", type=Path, required=True)
    signer = commands.add_parser("sign", help="produce a signed .pkpass using the issuer's certificate")
    for arg in ("source", "certificate", "key", "wwdr", "root", "output"):
        signer.add_argument(f"--{arg}", type=Path, required=True)
    signer.add_argument("--openssl", default="openssl")
    args = vars(parser.parse_args())
    command = args.pop("command")
    try:
        if command == "prepare":
            prepare(project_path=args["project"], issuer_path=args["issuer"], icons=args["icons"], output=args["output"])
        else:
            sign(**args)
    except (OSError, ValueError, TypeError, AttributeError, KeyError, zipfile.BadZipFile, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
