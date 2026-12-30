"""Print the CAO version to test next, or nothing: find-release.py README <pypi.json

That is the newest stable release that is newer than the one README names and has
been on PyPI for at least 5 days. Reads PyPI's JSON for the package on stdin.
"""

import datetime
import json
import re
import sys

MIN_AGE = datetime.timedelta(days=5)


def key(version):
    return tuple(int(part) for part in version.split("."))


with open(sys.argv[1], encoding="utf-8") as file:
    match = re.search(r"Written against CAO (\d+\.\d+\.\d+)", file.read())
if not match:
    sys.exit(f"no supported CAO version found in {sys.argv[1]}")
supported = match.group(1)

now = datetime.datetime.now(datetime.timezone.utc)
candidates = []
for version, files in json.load(sys.stdin)["releases"].items():
    # Skips pre-releases, which have a suffix such as "rc1".
    if not re.fullmatch(r"\d+\.\d+\.\d+", version) or key(version) <= key(supported):
        continue
    uploads = [
        datetime.datetime.fromisoformat(f["upload_time_iso_8601"].replace("Z", "+00:00"))
        for f in files
        if not f["yanked"]
    ]
    if uploads and now - min(uploads) >= MIN_AGE:
        candidates.append(version)

if candidates:
    print(max(candidates, key=key))
