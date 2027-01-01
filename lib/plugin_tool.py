#!/usr/bin/env python3
"""Compare or copy a plugin folder. Used by lib/plugin.sh.

  plugin_tool.py compare strict|lenient A B [LABEL-A LABEL-B]
      Exit 0 only if A and B are proven to hold the same entries; otherwise
      print a short summary (one line per difference, at most 12) and exit 1,
      or exit 2 on any error (an unreadable folder or file). Anything but 0
      means "not the same".
        strict   every entry counts: files, symlinks and directories
                 (empty ones included); nothing is excluded.
        lenient  junk FILES are left out, matched by file name only (see
                 JUNK_FILES). Directories are never skipped because of their
                 name, with one exception: a __pycache__ directory whose
                 contents are all *.pyc / *.pyo files.
  plugin_tool.py copy SRC DST
      Copy SRC to the new directory DST, leaving out what lenient mode
      ignores, then set DST's modification time to now. Symlinks are copied as
      symlinks (the caller refuses them). Exit 0 on success, 2 on any error.
  plugin_tool.py copy-payload REPO DST
      Like copy, but only the payload: the top-level entries of the
      repository that make up the plugin (see PAYLOAD).
  plugin_tool.py payload-names REPO
      Read NUL-separated git-tracked paths on stdin; print, NUL-separated, the
      top-level payload names found in REPO or among those paths.
  plugin_tool.py changed-top SRC REPO
      Print, NUL-separated, the top-level names whose content differs
      (lenient) between the plugin folder SRC and REPO's payload. An error if
      SRC holds a name that is not payload.
  plugin_tool.py unknown-top DIR
      Print (one per line) the top-level names in the plugin folder DIR that
      are not in PAYLOAD. Junk files are not listed.
  plugin_tool.py match-junk
      Read NUL-separated repository paths on stdin; print (one per line) the
      payload paths lenient mode would leave out of a copy: a junk file name,
      or a path inside a __pycache__ directory.

Nothing here parses `diff` output: names with spaces or any other character
are handled; non-printable characters are shown as "?".
"""
import filecmp
import fnmatch
import os
import shutil
import stat
import sys

JUNK_FILES = ["*.pyc", "*.pyo", "*.swp", "*.swo", "*~", ".DS_Store",
              ".*.bak.*", ".*.new.*"]
PYCACHE = "__pycache__"
BYTECODE = ["*.pyc", "*.pyo"]
MAX_LINES = 12

# The one definition of which top-level repository entries are the plugin (the
# "payload"). Everything else in the repository is never copied, compared,
# moved or backed up. A new plugin file or folder at the top level has to be
# added here; below the top level (i18n/...) nothing needs listing.
PAYLOAD = {"manifest.json", "BarWidget.qml", "PhonePanel.qml", "PhoneModel.js",
           "i18n"}

# Only for the layout check in tests/test_install.sh, which fails when git
# tracks a top-level name that is in neither set, so that a new file can't be
# left out of the plugin unnoticed. The scripts never look at this.
REPO_ONLY = {".gitignore", "README.md", "LICENSE", "docs", "preview.png",
             "preview-light.png", "bin", "lib", "systemd", "tests",
             "install.sh", "uninstall.sh", "sync-plugin.sh"}


def is_payload(name):
    return name in PAYLOAD


class ToolError(Exception):
    pass


def is_junk_file(name):
    return any(fnmatch.fnmatchcase(name, p) for p in JUNK_FILES)


def _raise(err):
    raise ToolError("cannot read %s: %s" % (show(err.filename or "?"), err.strerror or err))


def is_junk_pycache(path):
    """A __pycache__ directory holding only *.pyc / *.pyo regular files."""
    if os.path.basename(path) != PYCACHE or os.path.islink(path):
        return False
    try:
        names = os.listdir(path)
    except OSError as e:
        _raise(e)
    for n in names:
        full = os.path.join(path, n)
        if os.path.islink(full) or not os.path.isfile(full):
            return False
        if not any(fnmatch.fnmatchcase(n, p) for p in BYTECODE):
            return False
    return True


def entries(root, mode, payload_only=False):
    """{relative path: kind}; kind is "d" (directory), "f" (regular file),
    "l" (symlink) or "o" (anything else). With payload_only, root is the
    repository and other top-level entries are not even looked into. Raises
    ToolError on any error."""
    out = {}
    for dirpath, dirnames, filenames in os.walk(root, onerror=_raise):
        if payload_only and dirpath == root:
            dirnames[:] = filter(is_payload, dirnames)
            filenames = list(filter(is_payload, filenames))
        keep = []
        for d in dirnames:
            full = os.path.join(dirpath, d)
            rel = os.path.relpath(full, root)
            if os.path.islink(full):        # a symlink to a directory
                out[rel] = "l"
                continue
            if mode == "lenient" and is_junk_pycache(full):
                continue
            out[rel] = "d"
            keep.append(d)
        dirnames[:] = sorted(keep)
        for f in filenames:
            full = os.path.join(dirpath, f)
            rel = os.path.relpath(full, root)
            try:
                st = os.lstat(full)
            except OSError as e:
                _raise(e)
            if stat.S_ISLNK(st.st_mode):
                out[rel] = "l"
            elif stat.S_ISREG(st.st_mode):
                if mode == "lenient" and is_junk_file(f):
                    continue
                out[rel] = "f"
            else:
                out[rel] = "o"
    return out


def show(name):
    return "".join(c if c.isprintable() else "?" for c in str(name))


def same_file(a, b):
    try:
        return filecmp.cmp(a, b, shallow=False)
    except OSError as e:
        _raise(e)


def need_dirs(*dirs):
    for d in dirs:
        if not os.path.isdir(d) or os.path.islink(d):
            raise ToolError("not a directory: %s" % show(d))


def differences(ea, eb, a, b, la, lb):
    """[(relative path, summary line)] for two entries() results."""
    lines = []
    for rel in sorted(set(ea) | set(eb)):
        ka, kb = ea.get(rel), eb.get(rel)
        tag = "/" if "d" in (ka, kb) else ""
        if ka is None:
            lines.append((rel, "only in %s: %s%s" % (lb, show(rel), tag)))
        elif kb is None:
            lines.append((rel, "only in %s: %s%s" % (la, show(rel), tag)))
        elif ka == "l" or kb == "l":
            lines.append((rel, "symlink:  %s" % show(rel)))
        elif ka != kb or ka == "o":
            lines.append((rel, "changed:  %s (file vs directory)" % show(rel) if ka != kb else "changed:  %s" % show(rel)))
        elif ka == "f" and not same_file(os.path.join(a, rel), os.path.join(b, rel)):
            lines.append((rel, "changed:  %s" % show(rel)))
    return lines


def compare(mode, a, b, la="repo", lb="installed"):
    if mode not in ("strict", "lenient"):
        raise ToolError("unknown mode %s" % show(mode))
    need_dirs(a, b)
    lines = differences(entries(a, mode), entries(b, mode), a, b, la, lb)
    for _, line in lines[:MAX_LINES]:
        print("    " + line)
    if len(lines) > MAX_LINES:
        print("    ... and %d more" % (len(lines) - MAX_LINES))
    return 1 if lines else 0


def print_names(names):
    sys.stdout.buffer.write(b"".join(os.fsencode(n) + b"\0" for n in sorted(names)))
    return 0


def tops(rels):
    return {rel.split(os.sep, 1)[0] for rel in rels}


def changed_top(src, repo):
    need_dirs(src, repo)
    ea = entries(src, "lenient")
    bad = sorted(n for n in tops(ea) if not is_payload(n))
    if bad:
        raise ToolError("not in PAYLOAD: %s" % ", ".join(map(show, bad)))
    eb = entries(repo, "lenient", payload_only=True)
    return print_names(tops(rel for rel, _ in differences(ea, eb, src, repo, "", "")))


def unknown_top(path):
    need_dirs(path)
    for name in sorted(n for n in tops(entries(path, "lenient")) if not is_payload(n)):
        print(show(name))
    return 0


def payload_names(repo):
    need_dirs(repo)
    return print_names(tops(entries(repo, "lenient", payload_only=True))
                       | {n for n in tops(stdin_paths()) if is_payload(n)})


def copy(src, dst, payload_only=False):
    def ignore(dirpath, names):
        skip = []
        for n in names:
            full = os.path.join(dirpath, n)
            if payload_only and dirpath == src and not is_payload(n):
                skip.append(n)
                continue
            if os.path.islink(full):
                continue
            if os.path.isdir(full):
                if is_junk_pycache(full):
                    skip.append(n)
            elif is_junk_file(n):
                skip.append(n)
        return skip
    try:
        shutil.copytree(src, dst, symlinks=True, ignore=ignore)
    except shutil.Error as e:
        raise ToolError("copy failed: %s" % show(e.args[0][:3] if e.args else e))
    # copytree gives DST the source's mtime; the staging-folder cleanup judges
    # age by mtime, so a fresh copy must look fresh.
    os.utime(dst)
    return 0


def stdin_paths():
    return [p for p in os.fsdecode(sys.stdin.buffer.read()).split("\0") if p]


def match_junk():
    for path in stdin_paths():
        parts = path.split("/")
        if not is_payload(parts[0]):
            continue
        if is_junk_file(parts[-1]) or PYCACHE in parts[:-1]:
            print(show(path))
    return 0


def main(argv):
    if len(argv) >= 4 and argv[0] == "compare":
        return compare(*argv[1:6])
    if len(argv) == 3 and argv[0] == "copy":
        return copy(argv[1], argv[2])
    if len(argv) == 3 and argv[0] == "copy-payload":
        return copy(argv[1], argv[2], payload_only=True)
    if len(argv) == 2 and argv[0] == "payload-names":
        return payload_names(argv[1])
    if len(argv) == 3 and argv[0] == "changed-top":
        return changed_top(argv[1], argv[2])
    if len(argv) == 2 and argv[0] == "unknown-top":
        return unknown_top(argv[1])
    if argv == ["match-junk"]:
        return match_junk()
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (ToolError, OSError) as e:
        # Printed on stdout so it shows up in the difference summary.
        print("    error: %s" % (e if isinstance(e, ToolError) else show(e)))
        sys.exit(2)
    except Exception as e:  # anything unexpected still means "not the same"
        print("    error: %s: %s" % (type(e).__name__, show(e)))
        sys.exit(2)
