"""How every R version is built (build/settings.toml; on macOS
build/settings-macos.toml, on Windows build/settings-windows.toml): the build
environment of one version is the settings of the rules whose range contains
it, in order.

A version is what a source tree's VERSION file declares, e.g. "4.6.2" or
"4.7.0 Under development (unstable)"; only its number counts, so a snapshot of
R-devel gets the rules of the release it leads up to."""

import io
import re
import tarfile
import tomllib
from pathlib import Path

from . import REPO_ROOT

SETTINGS_FILE = REPO_ROOT / "build" / "settings.toml"
MACOS_SETTINGS_FILE = REPO_ROOT / "build" / "settings-macos.toml"
WINDOWS_SETTINGS_FILE = REPO_ROOT / "build" / "settings-windows.toml"
COMPILERS = {"cc": "gcc", "cxx": "g++", "fc": "gfortran"}
KEYS = {"why", "from", "until", "configure", "env", "append", *COMPILERS}


class BuildError(ValueError):
    pass


def key(version: str) -> tuple[int, ...]:
    m = re.match(r"\s*(\d+(?:\.\d+)*)", version)
    if not m:
        raise BuildError(f"not a version: {version!r}")
    return tuple(int(x) for x in m[1].split("."))


def rules(path: Path = SETTINGS_FILE) -> list[dict]:
    rs = tomllib.loads(path.read_text())["rule"]
    for r in rs:
        if unknown := set(r) - KEYS:
            raise BuildError(f"{path}: unknown keys {sorted(unknown)} in a rule")
    return rs


def applying(version: str, path: Path) -> list[dict]:
    v = key(version)
    return [r for r in rules(path)
            if not (("from" in r and v < key(r["from"])) or ("until" in r and v > key(r["until"])))]


def macos_environment(version: str, path: Path = MACOS_SETTINGS_FILE) -> dict[str, str]:
    """This version's build environment on macOS (the compilers are CRAN's,
    build/build-r-macos.sh), or on Windows (Rtools45's, with path
    WINDOWS_SETTINGS_FILE): later rules override earlier ones."""
    out: dict[str, str] = {}
    for r in applying(version, path):
        out |= r.get("env", {})
    return out


def appends(version: str, path: Path = WINDOWS_SETTINGS_FILE) -> dict[str, str]:
    """The lines this version's source tree gets added to its files (Windows):
    path in the tree -> lines, in rule order."""
    out: dict[str, str] = {}
    for r in applying(version, path):
        for f, text in r.get("append", {}).items():
            out[f] = out.get(f, "") + text.rstrip("\n") + "\n"
    return out


def append_to_source(tarball: Path, out: Path, added: dict[str, str]) -> None:
    """A copy of a source tarball (one top directory) with `added`'s lines at
    the end of its files; every file must be there."""
    left = dict(added)
    with (tarfile.open(tarball, "r:gz") as src,
          tarfile.open(out, "w:gz", format=tarfile.PAX_FORMAT) as dst):
        for m in src:
            f = m.name.split("/", 1)[-1]
            if m.isfile() and f in left:
                data = src.extractfile(m).read()
                data += (b"" if data.endswith(b"\n") else b"\n") + left.pop(f).encode()
                m.size = len(data)
                dst.addfile(m, io.BytesIO(data))
            else:
                dst.addfile(m, src.extractfile(m) if m.isfile() else None)
    if left:
        out.unlink()
        raise BuildError(f"{tarball}: no {', '.join(sorted(left))}")


def environment(version: str, path: Path = SETTINGS_FILE) -> dict[str, str]:
    """The compilers (CC CXX FC F77) with this version's options, and its
    configure answers."""
    opts: dict[str, list[str]] = {k: [] for k in COMPILERS}
    answers: dict[str, str] = {}
    for r in applying(version, path):
        for k in COMPILERS:
            if k in r:
                opts[k].append(r[k])
        for a in r.get("configure", []):
            name, _, value = a.partition("=")
            answers[name] = value
    cc, cxx, fc = (" ".join([COMPILERS[k], *opts[k]]) for k in ("cc", "cxx", "fc"))
    return {"CC": cc, "CXX": cxx, "FC": fc, "F77": fc, **answers}
