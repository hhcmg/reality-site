#!/usr/bin/env python3
"""Build the versioned runtime archive and standalone Bash launcher."""

import argparse
import gzip
import hashlib
import io
from pathlib import Path
import re
import sys
import tarfile


ROOT = Path(__file__).resolve().parents[1]


def build_payload():
    members = [*ROOT.glob("lib/*.sh"), ROOT / "assets" / "index.html"]
    if ROOT / "lib" / "manager.sh" not in members:
        raise ValueError("Missing lib/manager.sh")
    output = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=output, mtime=0, compresslevel=9) as compressed:
        with tarfile.open(fileobj=compressed, mode="w|", format=tarfile.USTAR_FORMAT) as archive:
            for path in sorted(members, key=lambda item: item.relative_to(ROOT).as_posix()):
                if path.is_symlink() or not path.is_file():
                    raise ValueError(f"Expected a regular release file: {path}")
                content = path.read_bytes().replace(b"\r\n", b"\n")
                entry = tarfile.TarInfo(path.relative_to(ROOT).as_posix())
                entry.size = len(content)
                entry.mode = 0o644
                archive.addfile(entry, io.BytesIO(content))
    return output.getvalue()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="Directory for GitHub Release assets")
    parser.add_argument("--pin-launcher", action="store_true",
                        help="Update the SHA-256 in the source launcher before packaging")
    args = parser.parse_args()

    launcher_path = ROOT / "reality-site.sh"
    launcher = launcher_path.read_bytes().replace(b"\r\n", b"\n")
    version = re.search(rb"^RELEASE_VERSION='(\d+\.\d+\.\d+)'$", launcher, re.MULTILINE)
    pin = re.search(rb"^PAYLOAD_SHA256='([0-9a-f]{64})'$", launcher, re.MULTILINE)
    if not version or not pin:
        parser.error("The launcher must declare RELEASE_VERSION and PAYLOAD_SHA256")

    payload = build_payload()
    digest = hashlib.sha256(payload).hexdigest()
    if pin.group(1).decode("ascii") != digest:
        if not args.pin_launcher:
            parser.error("Runtime digest changed. Use --pin-launcher to update the launcher.")
        launcher = launcher[:pin.start(1)] + digest.encode("ascii") + launcher[pin.end(1):]
        launcher_path.write_bytes(launcher)

    args.output.mkdir(parents=True, exist_ok=True)
    archive_name = f"reality-site-{version.group(1).decode('ascii')}.tar.gz"
    (args.output / archive_name).write_bytes(payload)
    (args.output / (archive_name + ".sha256")).write_bytes(f"{digest}  {archive_name}\n".encode("ascii"))
    if (args.output / launcher_path.name).resolve() != launcher_path:
        (args.output / launcher_path.name).write_bytes(launcher)
    print(f"{digest}  {archive_name}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as error:
        sys.exit(str(error))
