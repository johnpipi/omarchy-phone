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
  plugin_tool.py match-junk
      Read NUL-separated paths on stdin; print (one per line) those lenient
      mode would leave out of a copy: a junk file name, or a path inside a
      __pycache__ directory.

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


def entries(root, mode):
    """{relative path: kind}; kind is "d" (directory), "f" (regular file),
    "l" (symlink) or "o" (anything else). Raises ToolError on any error."""
    out = {}
    for dirpath, dirnames, filenames in os.walk(root, onerror=_raise):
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


def compare(mode, a, b, la="repo", lb="installed"):
    if mode not in ("strict", "lenient"):
        raise ToolError("unknown mode %s" % show(mode))
    for d in (a, b):
        if not os.path.isdir(d) or os.path.islink(d):
            raise ToolError("not a directory: %s" % show(d))
    ea, eb = entries(a, mode), entries(b, mode)
    lines = []
    for rel in sorted(set(ea) | set(eb)):
        ka, kb = ea.get(rel), eb.get(rel)
        tag = "/" if "d" in (ka, kb) else ""
        if ka is None:
            lines.append("only in %s: %s%s" % (lb, show(rel), tag))
        elif kb is None:
            lines.append("only in %s: %s%s" % (la, show(rel), tag))
        elif ka == "l" or kb == "l":
            lines.append("symlink:  %s" % show(rel))
        elif ka != kb or ka == "o":
            lines.append("changed:  %s (file vs directory)" % show(rel) if ka != kb else "changed:  %s" % show(rel))
        elif ka == "f" and not same_file(os.path.join(a, rel), os.path.join(b, rel)):
            lines.append("changed:  %s" % show(rel))
    for line in lines[:MAX_LINES]:
        print("    " + line)
    if len(lines) > MAX_LINES:
        print("    ... and %d more" % (len(lines) - MAX_LINES))
    return 1 if lines else 0


def copy(src, dst):
    def ignore(dirpath, names):
        skip = []
        for n in names:
            full = os.path.join(dirpath, n)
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


def match_junk():
    data = sys.stdin.buffer.read().decode("utf-8", "surrogateescape")
    for path in filter(None, data.split("\0")):
        parts = path.split("/")
        if is_junk_file(parts[-1]) or PYCACHE in parts[:-1]:
            print(show(path))
    return 0


def main(argv):
    if len(argv) >= 4 and argv[0] == "compare":
        return compare(*argv[1:6])
    if len(argv) == 3 and argv[0] == "copy":
        return copy(argv[1], argv[2])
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
