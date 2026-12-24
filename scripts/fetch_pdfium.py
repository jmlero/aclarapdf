#!/usr/bin/env python3
"""Download the pinned PDFium build for one platform and check its SHA-256.

Usage: fetch_pdfium.py [platform]     (default: this machine)
To update PDFium, change RELEASE and every checksum below together.
"""
import hashlib
import io
import platform
import shutil
import sys
import tarfile
import urllib.request
from pathlib import Path

RELEASE = "chromium/8230"
BASE_URL = "https://github.com/bblanchon/pdfium-binaries/releases/download"
ROOT = Path(__file__).resolve().parent.parent / "third_party" / "pdfium"

# Builds without V8 and XFA only. See THIRD_PARTY_NOTICES.md.
SHA256 = {
    "mac-arm64": "ff40366e606f1e8fc60a1bc263794f386ec6ce0c891f714d87f2e7c38e324110",
    "mac-x64": "2904d29403216a75542c0aa4e3a93854962f46d1ec5cbbc1dac4dd5a4c817a0d",
    "linux-arm64": "2aa7b6864f8640a3d529ccbb9658c57c43a95eb311e0e6eafcf663dd44ae5842",
    "linux-x64": "c6574db9540041abed514ec5ab51a764a281b9c36bee764b81397ac39ead63a8",
    "win-arm64": "30d2aa5c8f29a75bb3cb4c722c41231b4c81eb0712125f1fc36a19d08e6d5fe9",
    "win-x64": "87e9e231c61305fb571cd18e2fa19f9d95a2f3604bd2214a82153da9bfaebdfa",
    "android-arm64": "ed3c3ea004f2ebba30b1f9f3866a6fdf16895cf2be135a7d276441e10d07cae8",
    "android-x64": "922abf8b534ad141235f4b8ae42281782b48d7d9d17fc6f91bd290949bc4f1a1",
    "ios-device-arm64": "bedd4089567886416f432636da4f1e87e12e9e03667e0ac3713cb0d2a8bc21e5",
    "ios-simulator-arm64": "da5cd250258a373d9d8330da0506a659cae1d3be0b8e797a93b3c86dc37a21b2",
}


def host_platform():
    system = {"Darwin": "mac", "Linux": "linux", "Windows": "win"}[platform.system()]
    arm = platform.machine().lower() in ("arm64", "aarch64")
    return f"{system}-{'arm64' if arm else 'x64'}"


def main():
    name = sys.argv[1] if len(sys.argv) > 1 else host_platform()
    if name not in SHA256:
        sys.exit(f"unknown platform {name!r}, expected one of: {', '.join(SHA256)}")

    target = ROOT / name
    stamp = target / ".sha256"
    if stamp.is_file() and stamp.read_text() == SHA256[name]:
        print(f"PDFium {RELEASE} for {name} is up to date")
        return

    url = f"{BASE_URL}/{RELEASE}/pdfium-{name}.tgz"
    print(f"Downloading {url}")
    with urllib.request.urlopen(url, timeout=120) as response:
        data = response.read()
    digest = hashlib.sha256(data).hexdigest()
    if digest != SHA256[name]:
        sys.exit(f"checksum mismatch for {name}: expected {SHA256[name]}, got {digest}")

    shutil.rmtree(target, ignore_errors=True)
    target.mkdir(parents=True)
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
        archive.extractall(target)
    stamp.write_text(SHA256[name])
    print(f"Installed in {target}")


if __name__ == "__main__":
    main()
