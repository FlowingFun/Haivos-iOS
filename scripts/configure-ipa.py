"""Bind an unsigned CI archive to a deployment before signing or publishing."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
from urllib.parse import urlsplit
from zipfile import ZipFile


def configure(source, destination, origin):
    url = urlsplit(origin)
    if (not origin.startswith("https://") or not url.hostname or url.username is not None
            or any(c in origin for c in "?#\\") or any(c.isspace() for c in origin)
            or ".." in url.path.split("/") or url.port == 0):
        raise ValueError("Expected a trusted HTTPS base URL without credentials or parameters")
    info = "Payload/Haivos.app/Info.plist"
    with ZipFile(source) as archive:
        if archive.testzip() or archive.namelist().count(info) != 1:
            raise ValueError("Invalid archive")
        if any("_CodeSignature" in name or name.endswith(".mobileprovision") for name in archive.namelist()):
            raise ValueError("Configure only unsigned archives")
        config = plistlib.loads(archive.read(info))
        if config.get("CFBundleIdentifier") != "app.haivos.ios" or config.get("Server"):
            raise ValueError("Expected an unconfigured Haivos build")
        config["Server"] = origin.rstrip("/")
        with ZipFile(destination, "x") as output:
            for entry in archive.infolist():
                content = archive.read(entry)
                if entry.filename == info:
                    content = plistlib.dumps(config, fmt=plistlib.FMT_BINARY)
                output.writestr(entry, content)
    with ZipFile(destination) as packaged:
        if packaged.testzip() or plistlib.loads(packaged.read(info)) != config:
            raise ValueError("Package verification failed")
    print(hashlib.sha256(destination.read_bytes()).hexdigest(), destination.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    configure(args.source, args.destination, os.environ["HAIVOS_API_BASE_URL"])
