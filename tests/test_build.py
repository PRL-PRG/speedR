import io
import tarfile

import pytest

from speedr import build


def env(version):
    return build.environment(version)


def test_current_release_gets_only_settings_that_change_no_code():
    e = env("4.6.2")
    assert e["CC"] == "gcc -fpermissive -std=gnu23"
    assert e["FC"] == e["F77"] == "gfortran -fallow-argument-mismatch"
    assert e["r_cv_have_curl728"] == "yes"


@pytest.mark.parametrize("version, std", [
    ("3.0.0", "gnu89"), ("3.2.0", "gnu89"), ("3.2.1", "gnu11"), ("3.5.0", "gnu11"),
    ("3.5.1", "gnu17"), ("4.5.0", "gnu17"), ("4.5.1", "gnu23"),
])
def test_the_c_dialect_of_the_time(version, std):
    assert f"-std={std}" in env(version)["CC"].split()


def test_fcommon_only_up_to_3_6_1():
    assert "-fcommon" in env("3.6.1")["CC"].split()
    assert "-fcommon" not in env("3.6.2")["CC"].split()


def test_a_devel_snapshot_gets_the_rules_of_its_release():
    assert env("4.7.0 Under development (unstable)") == env("4.7.0")
    assert env("4.6.2 Patched (2026-11-20 r90950)") == env("4.6.2")


def test_bad_input(tmp_path):
    with pytest.raises(build.BuildError, match="not a version"):
        env("devel")
    p = tmp_path / "settings.toml"
    p.write_text('[[rule]]\ncflags = "-O3"\n')
    with pytest.raises(build.BuildError, match="unknown keys"):
        build.environment("4.6.2", p)


@pytest.mark.parametrize("version, target, headerpad, curl", [
    ("4.1.2", "11.0", True, True), ("4.2.0", "11.0", True, False), ("4.5.2", "11.0", True, False),
    ("4.6.2", "13.0", False, False), ("4.7.0 Under development (unstable)", "13.0", False, False),
])
def test_macos_cran_settings_by_version(version, target, headerpad, curl):
    e = build.macos_environment(version)
    assert e["MACOSX_DEPLOYMENT_TARGET"] == target
    assert ("MAIN_LDFLAGS" in e) == headerpad
    assert ("r_cv_have_curl728" in e) == curl


@pytest.mark.parametrize("version, older", [
    ("4.2.0", True), ("4.3.3", True), ("4.4.3", True), ("4.5.2", False), ("4.6.2", False),
    ("4.7.0 Under development (unstable)", False),
])
def test_windows_settings_by_version(version, older):
    e = build.macos_environment(version, build.WINDOWS_SETTINGS_FILE)
    a = build.appends(version)
    assert ("CURL_LIBS" in e) == older
    assert bool(a) == older   # R 4.5 and later: nothing, so their build ids stay
    if older:
        assert a["src/library/grDevices/src/Makefile.win"].startswith("PKG_LIBS = ")


def _tarball(path, files):
    with tarfile.open(path, "w:gz") as t:
        for name, text in files.items():
            data = text.encode()
            m = tarfile.TarInfo(f"R-4.3.3/{name}")
            m.size = len(data)
            t.addfile(m, io.BytesIO(data))


def test_append_to_source(tmp_path):
    src, out = tmp_path / "R.tar.gz", tmp_path / "out.tar.gz"
    _tarball(src, {"VERSION": "4.3.3\n", "src/a/Makefile.win": "X = 1"})
    build.append_to_source(src, out, {"src/a/Makefile.win": "X = 2\n"})
    with tarfile.open(out) as t:
        assert t.extractfile("R-4.3.3/src/a/Makefile.win").read() == b"X = 1\nX = 2\n"
        assert t.extractfile("R-4.3.3/VERSION").read() == b"4.3.3\n"


def test_append_to_source_missing_file(tmp_path):
    src, out = tmp_path / "R.tar.gz", tmp_path / "out.tar.gz"
    _tarball(src, {"VERSION": "4.3.3\n"})
    with pytest.raises(build.BuildError, match="no src/a/Makefile.win"):
        build.append_to_source(src, out, {"src/a/Makefile.win": "X = 2\n"})
    assert not out.exists()
