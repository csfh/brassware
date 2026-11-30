#!/usr/bin/env python3
"""Writes (or checks) wam/THIRD-PARTY-LICENSES.txt: the licence of every crate a wam binary is built from.

A binary that is handed to other people must carry the licences of what it contains. This reads the crates Cargo resolved
(`cargo metadata --locked`, for every platform, so the Windows-only crates are included) and takes each crate's own licence
files from the sources Cargo downloaded, so ring's three files are shipped whole. A crate that ships no licence file (nine
at the time of writing) gets the standard text of the MIT or BSD-3-Clause licence it declares, with the copyright holder
taken from its Cargo.toml authors, and is marked as such in the list.

    scripts/third-party-licenses.py            write wam/THIRD-PARTY-LICENSES.txt
    scripts/third-party-licenses.py --check    fail if it is missing a crate or out of date with Cargo.lock
    --notices FILE                             use FILE instead of wam/THIRD-PARTY-LICENSES.txt
"""
import argparse
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
MANIFEST = os.path.join(ROOT, "wam", "Cargo.toml")
DEFAULT_NOTICES = os.path.join(ROOT, "wam", "THIRD-PARTY-LICENSES.txt")
LICENSE_FILE = re.compile(r"^(LICEN[CS]E|COPYING|UNLICENSE|NOTICE|COPYRIGHT)([-_. ].*)?$", re.I)

MIT = """MIT License

Copyright (c) {holder}

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
"""

BSD3 = """BSD 3-Clause License

Copyright (c) {holder}
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

3. Neither the name of the copyright holder nor the names of its
   contributors may be used to endorse or promote products derived from
   this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
"""

STANDARD = [("MIT", MIT), ("BSD-3-Clause", BSD3)]


def normalise(text):
    return text.replace("\r\n", "\n").replace("\r", "\n").rstrip() + "\n"


def packages():
    out = subprocess.run(
        ["cargo", "metadata", "--format-version", "1", "--locked", "--manifest-path", MANIFEST],
        check=True, capture_output=True, text=True,
    ).stdout
    meta = json.loads(out)
    root_ids = set(meta["workspace_members"])
    return [p for p in meta["packages"] if p["id"] not in root_ids]


def licence_texts(package):
    """(label, text) pairs for a crate: its own licence files, else the standard text of the licence it declares."""
    directory = os.path.dirname(package["manifest_path"])
    files = sorted(f for f in os.listdir(directory) if LICENSE_FILE.match(f) and os.path.isfile(os.path.join(directory, f)))
    texts = []
    for name in files:
        with open(os.path.join(directory, name), encoding="utf-8", errors="replace") as handle:
            texts.append((name, normalise(handle.read())))
    if texts:
        return texts, False
    declared = package.get("license") or ""
    options = [o.strip() for o in re.split(r"\s+OR\s+|/", declared)]
    authors = ", ".join(a.split("<")[0].strip() for a in package.get("authors") or []) or "the authors of " + package["name"]
    for spdx, template in STANDARD:
        if spdx in options:
            return [(spdx + " (standard text)", normalise(template.format(holder=authors)))], True
    sys.exit(f"third-party-licenses: {package['name']} {package['version']} ships no licence file and declares '{declared}', "
             "for which no standard text is built in: add one here or a file to the crate")


def generate():
    entries = []
    for package in sorted(packages(), key=lambda p: (p["name"], p["version"])):
        texts, fallback = licence_texts(package)
        entries.append((package, texts, fallback))

    lines = [
        "THIRD-PARTY LICENSES",
        "",
        "wam is MIT-licensed (see LICENSE). It is built from the crates below; each is under the licence it declares, and the",
        "licence texts follow the list. This file is generated by scripts/third-party-licenses.py from the crates Cargo resolved.",
        "",
        "== Crates ==",
        "",
    ]
    for package, _, fallback in entries:
        note = "   [no licence file shipped: standard text, holder from Cargo.toml authors]" if fallback else ""
        lines.append(f"{package['name']} {package['version']}: {package.get('license') or 'see its licence files'}{note}")
    lines += ["", "== Licence texts ==", ""]

    groups = {}
    for package, texts, _ in entries:
        for label, text in texts:
            groups.setdefault(text, []).append((package["name"], package["version"], label))
    for number, (text, users) in enumerate(sorted(groups.items(), key=lambda kv: (kv[1][0][0], kv[1][0][1], kv[0])), start=1):
        lines.append(f"-------- licence text {number} --------")
        lines.append(text.rstrip("\n"))
        lines.append("")
        lines.append("Used by: " + ", ".join(sorted({f"{n} {v} ({label})" for n, v, label in users})))
        lines.append("")
    return "\n".join(lines).rstrip("\n") + "\n", entries


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="fail if the notices miss a crate or are out of date")
    parser.add_argument("--notices", default=DEFAULT_NOTICES, help="the notices file to write or check")
    args = parser.parse_args()

    text, entries = generate()
    if not args.check:
        with open(args.notices, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(text)
        print(f"wrote {args.notices}: {len(entries)} crates")
        return 0

    try:
        with open(args.notices, encoding="utf-8") as handle:
            committed = handle.read()
    except OSError as error:
        print(f"third-party-licenses: {error}", file=sys.stderr)
        return 1
    listed = {line.split(":", 1)[0] for line in committed.splitlines() if re.match(r"^[A-Za-z0-9_.+-]+ \d", line)}
    missing = [f"{p['name']} {p['version']}" for p, _, _ in entries if f"{p['name']} {p['version']}" not in listed]
    if missing:
        print("third-party-licenses: the notices miss " + ", ".join(missing), file=sys.stderr)
        return 1
    if committed != text:
        print("third-party-licenses: the notices are out of date with Cargo.lock: run scripts/third-party-licenses.py", file=sys.stderr)
        return 1
    print(f"the notices cover all {len(entries)} crates and are current")
    return 0


if __name__ == "__main__":
    sys.exit(main())
