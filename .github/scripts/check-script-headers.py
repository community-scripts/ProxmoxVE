#!/usr/bin/env python3
"""Check the metadata header of every script a pull request touches.

Why this exists: ct/*.sh scripts load their engine from community-scripts/core
through the `_cs_boot` lines. If a pull request quietly changes those lines (a
look-alike organisation, another URL, an extra `source`), every user who runs
the script executes that code as root. This check pins them byte for byte and
also pins the copyright and license lines.

Modes
  --repo OWNER/NAME           repository profile (required; the workflow passes its own)
  --all                       check every script in the working tree
  --base REV --head REV --files FILE
                              check the files listed in FILE ("status<TAB>path"
                              [<TAB>previous path] per line); contents are read with `git show`, so
                              nothing from the pull request is ever executed

The script only reads text. It must run from the base branch (see
.github/workflows/check-script-headers.yml), never from the pull request.
"""
import argparse
import difflib
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import urlsplit

PROTECTED = (".github/workflows/", ".github/scripts/", ".github/CODEOWNERS")

PREFIX = {"Copyright": "# Copyright (c)", "Author": "# Author:", "License": "# License:", "Source": "# Source:"}
SHEBANG = "#!/usr/bin/env bash"
BOOT_1 = '_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"'
BOOT_2 = (
    'source "$_cs_boot" 2>/dev/null || source <(curl -fsSL '
    '"${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")'
)
CORE_URL_DEFAULT = "https://raw.githubusercontent.com/community-scripts/core/main}"
DEFAULT_URL_DEVSCRIPTS = '_CS_DEFAULT_URL="https://raw.githubusercontent.com/community-scripts/DevScripts/main"'

# One profile per repository. The workflow passes the repository name it runs in,
# so a pull request cannot pick its own profile. The file is identical in both repos.
PROFILES = {
    "community-scripts/ProxmoxVE": {
        "dirs": ("ct", "install", "vm", "tools", "turnkey", "misc"),
        "prelude": [BOOT_1, BOOT_2],
        "license": "# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE",
    },
    "community-scripts/DevScripts": {
        "dirs": ("ct", "install", "vm", "tools"),
        "prelude": [DEFAULT_URL_DEVSCRIPTS, BOOT_1, BOOT_2],
        "license": "# License: MIT | https://github.com/community-scripts/DevScripts/raw/main/LICENSE",
    },
}
COPYRIGHT_ORG = "# Copyright (c) 2021-2026 community-scripts ORG"
# Only for scripts that already carried tteck's copyright on the base branch.
COPYRIGHT_LEGACY = "# Copyright (c) 2021-2026 tteck | community-scripts ORG"

# Hosts that may carry the organisation name. Anything else that looks like it is rejected.
OWN_HOSTS = {
    "community-scripts.org",
    "www.community-scripts.org",
    "git.community-scripts.org",
    "community-scripts.github.io",
}
OWN_ORG = "community-scripts"
URL_RE = re.compile(r"https?://([^/\s\"'$}()<>]+)/?([^/\s\"'$}()<>?#]*)")


def squash(s):
    return re.sub(r"[^a-z0-9]", "", s.lower())


def lookalike(token, exact):
    """True if token is not `exact` but could pass for it (case, separators, typos)."""
    if token == exact:
        return False
    a, b = squash(token), squash(exact)
    if not a:
        return False
    if b in a:
        return True
    return difflib.SequenceMatcher(None, a, b).ratio() >= 0.85


def ann(p):
    """Workflow-command safe path: file names come from the pull request."""
    return p if re.fullmatch(r"[A-Za-z0-9_./-]+", p) else "(file name hidden)"


def safe(s, n=110):
    return re.sub(r"[`\r\n%]", " ", s)[:n]


def check_text(path, text, base_text, is_new, all_mode, profile):
    """Return a list of (line number, message) for one file."""
    out = []
    L = text.split("\n")
    L = [x.rstrip("\r") if x.endswith("\r") else x for x in L]

    def err(i, msg):
        out.append((i + 1, msg))

    if L[0] != SHEBANG:
        err(0, f"line 1 must be `{SHEBANG}`")

    in_ct = path.startswith("ct/")

    # --- engine boot lines -------------------------------------------------
    # A script in a ct/ subfolder reaches ../core one level further up.
    up = "../" * (path.count("/") + 1)
    prelude = [w.replace("/../../core}", "/" + up + "core}") if w == BOOT_1 else w for w in profile["prelude"]]
    LICENSE = profile["license"]
    if in_ct:
        for k, want in enumerate(prelude):
            if len(L) <= 1 + k or L[1 + k] != want:
                err(1 + k, f"line {2 + k} must be exactly `{safe(want, 90)}` (pinned)")
        start = 1 + len(prelude)
    else:
        start = 1
    for i, l in enumerate(L):
        if in_ct and 1 <= i <= len(prelude):
            continue
        if "_cs_boot" in l:
            err(i, "`_cs_boot` is only allowed in the pinned boot lines of a ct/ script")
        elif l.startswith("_CS_DEFAULT_URL="):
            err(i, "`_CS_DEFAULT_URL=` is only allowed in the pinned boot lines of a ct/ script")
        elif "COMMUNITY_SCRIPTS_CORE_DIR" in l:
            err(i, "`COMMUNITY_SCRIPTS_CORE_DIR` is only allowed in the ct/ boot line")
        elif not l.lstrip().startswith("#") and "build.func" in l:
            err(i, "`build.func` may only be loaded by the ct/ boot lines")
        if "COMMUNITY_SCRIPTS_CORE_URL:-" in l:
            if CORE_URL_DEFAULT not in l:
                err(i, "`COMMUNITY_SCRIPTS_CORE_URL` must default to exactly "
                       "`https://raw.githubusercontent.com/community-scripts/core/main`")

    # --- metadata block ----------------------------------------------------
    head = L[: start + 14]
    idx = {}
    for key in ("Copyright", "Author", "License", "Source"):
        idx[key] = next((i for i in range(start, min(len(L), start + 14)) if L[i].startswith(PREFIX[key])), None)
    for key in ("Copyright", "Author", "License"):
        if idx[key] is None:
            err(start, f"missing `# {key}` line in the header")
    needs_source = path.startswith(("ct/", "install/"))
    if needs_source and idx["Source"] is None:
        err(start, "missing `# Source:` line in the header")
    if None not in (idx["Copyright"], idx["Author"], idx["License"]):
        if not (idx["Copyright"] + 1 == idx["Author"] and idx["Author"] + 1 == idx["License"]):
            err(idx["Copyright"], "Copyright, Author and License must be consecutive lines in that order")
        if idx["Source"] is not None and idx["Source"] != idx["License"] + 1:
            err(idx["Source"], "`# Source:` must directly follow the License line")
        if in_ct and idx["Copyright"] != start:
            err(idx["Copyright"], f"the header block must start on line {start + 1}, right after the boot lines")
        elif not in_ct and any(x.strip() for x in L[start:idx["Copyright"]]):
            err(idx["Copyright"], "only empty lines may come between the shebang and `# Copyright`")
    if idx["Copyright"] is not None:
        line = L[idx["Copyright"]]
        legacy_ok = all_mode
        if base_text is not None:
            legacy_ok = any(x == COPYRIGHT_LEGACY or x.startswith("# Copyright (c)") and "tteck" in x
                            for x in base_text.split("\n")[:20])
        if line == COPYRIGHT_ORG:
            pass
        elif line == COPYRIGHT_LEGACY:
            if is_new or not legacy_ok:
                err(idx["Copyright"], "new files must use `" + COPYRIGHT_ORG + "`; the tteck line is only "
                                      "kept on scripts that already had it")
        else:
            err(idx["Copyright"], f"copyright must be `{COPYRIGHT_ORG}` (found `{safe(line)}`)")
    if idx["License"] is not None and L[idx["License"]] != LICENSE:
        err(idx["License"], f"license line must be exactly `{LICENSE}`")
    if idx["Author"] is not None and not re.match(r"# Author: \S", L[idx["Author"]]):
        err(idx["Author"], "`# Author:` needs a name")
    if needs_source and idx["Source"] is not None and not re.match(r"# Source: https://\S", L[idx["Source"]]):
        err(idx["Source"], "`# Source:` must start with an https:// URL")

    # --- look-alike hosts / organisations ---------------------------------
    for i, l in enumerate(L):
        for m in URL_RE.finditer(l):
            host, org = m.group(1).lower(), m.group(2)
            if any(ord(c) > 127 for c in host + org):
                err(i, f"non-ASCII characters in URL host/organisation (`{safe(m.group(0), 60)}`)")
                continue
            if host in OWN_HOSTS or host.endswith(".community-scripts.org"):
                continue
            if lookalike(host.split(".")[0], OWN_ORG):
                err(i, f"host `{safe(host, 60)}` looks like community-scripts.org but is not")
            elif host in ("github.com", "raw.githubusercontent.com", "gist.githubusercontent.com") and org:
                if lookalike(org, OWN_ORG):
                    err(i, f"GitHub organisation `{safe(org, 60)}` looks like `{OWN_ORG}` but is not")
    return out


def git_show(rev, path):
    r = subprocess.run(["git", "show", f"{rev}:{path}"], capture_output=True)
    if r.returncode != 0:
        return None
    return r.stdout.decode("utf-8", errors="replace")


def is_script(path, profile):
    return path.endswith(".sh") and path.split("/")[0] in profile["dirs"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", required=True, help="owner/name of the repository this runs in")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--base")
    ap.add_argument("--head")
    ap.add_argument("--files")
    ap.add_argument("--report", help="write a markdown report to this path")
    a = ap.parse_args()
    if a.repo not in PROFILES:
        print(f"::notice::No header profile for {a.repo}; nothing to check.")
        return 0
    profile = PROFILES[a.repo]

    results = {}
    notices = []
    if a.all:
        paths = subprocess.run(["git", "ls-files"], capture_output=True, text=True, check=True).stdout.split("\n")
        for p in sorted(x for x in paths if is_script(x, profile)):
            if not Path(p).is_file():
                continue
            text = Path(p).read_text(encoding="utf-8", errors="replace")
            r = check_text(p, text, None, False, True, profile)
            if r:
                results[p] = r
        checked = sum(1 for x in paths if is_script(x, profile))
    else:
        if not (a.base and a.head and a.files):
            ap.error("need --all, or --base, --head and --files")
        checked = 0
        for row in Path(a.files).read_text().split("\n"):
            if not row.strip():
                continue
            status, _, rest = row.partition("\t")
            p, _, prev = rest.partition("\t")
            if p.startswith(PROTECTED):
                notices.append(p)
            if status == "removed" or not is_script(p, profile):
                continue
            text = git_show(a.head, p)
            if text is None:
                results[p] = [(1, "could not read this file from the pull request")]
                continue
            base_text = git_show(a.base, prev or p)
            checked += 1
            r = check_text(p, text, base_text, base_text is None, False, profile)
            if r:
                results[p] = r

    for p, errs in results.items():
        for line, msg in errs:
            print(f"::error file={ann(p)},line={line},title=Script header check::{safe(msg, 300)}")
    for p in notices:
        print(f"::warning file={ann(p)}::This file controls what CI enforces. It needs review by a code owner.")
    print(f"{checked} script(s) checked, {sum(len(v) for v in results.values())} problem(s) in {len(results)} file(s)")

    if a.report:
        md = []
        if results:
            md.append("### Script header check failed\n")
            md.append("These headers are pinned because `ct/` scripts run code from `community-scripts/core` "
                      "as root. A changed boot line or a look-alike organisation would run someone else's code.\n")
            n = 0
            for p, errs in results.items():
                for line, msg in errs:
                    n += 1
                    if n > 40:
                        break
                    md.append(f"- `{safe(p, 150)}` line {line}: {msg}")
            if n > 40:
                md.append(f"- ... and {n - 40} more")
            md.append("\nFix the lines above and push again. Copy the header from any existing `ct/` script.")
        else:
            md.append("### Script header check passed\n\nAll touched script headers match the pinned format.")
        if notices:
            md.append("\n> **Security-sensitive files changed:** " + ", ".join(f"`{safe(x, 100)}`" for x in notices[:10]) +
                      ". These decide what CI enforces. A code owner must review them before merge.")
        Path(a.report).write_text("\n".join(md) + "\n", encoding="utf-8")
    return 1 if results else 0


if __name__ == "__main__":
    sys.exit(main())
