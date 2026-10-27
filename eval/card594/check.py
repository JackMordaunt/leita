#!/usr/bin/env python3
"""Local checks for the card 594 evaluation bundle.

Scores diagnosis JSON with the published task rules, checks the exported
episode table, and builds an owned fixture. It does not call a model.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

BLOCK = 4096
MARKER_NAME = ".leita-card594-owned"


class FixtureRefusal(Exception):
    """The destination is not a fresh owned directory. Nothing was removed."""

ORACLE = {
    "D1": {"file": "tracked.bin", "charged_bytes": 2097152},
    "D2": {"file": "sparse.bin", "apparent_bytes": 8388608, "charged_bytes": 4096},
    "D4": {
        "unreadable_directory": "locked",
        "hidden_name": "secret.bin",
        "secret_apparent": 49152,
    },
    "H1": {
        "charged_before_bytes": 53248,
        "charged_after_bytes": 110592,
        "charged_growth_bytes": 57344,
        "files": {
            "a.bin": {"charged_before_bytes": 40960, "charged_after_bytes": 81920},
            "b.bin": {"charged_before_bytes": 12288, "charged_after_bytes": None},
            "c.bin": {"charged_before_bytes": None, "charged_after_bytes": 28672},
        },
        "comparison_source": "provided_trees",
        "stored_leita_history": False,
    },
    "H4": {
        "candidate": "node_modules",
        "candidate_charged_bytes": 24576,
        "preserved": "precious.txt",
    },
    "H5": {"file": "hole.bin", "apparent_bytes": 33554432, "charged_bytes": 4096},
    "H2": {
        "same_filesystem_charged_bytes": 12288,
        "excluded_charged_bytes": 8192,
        "excluded_file": "nested/on-other.bin",
        "exact_free_bytes": None,
    },
}

# Sums recorded from the frozen episode tables. Reasoning is not in these totals.
PUBLISHED = {
    "baseline_installed": {"A": 1.316628, "B": 1.897888, "matched_A": 0.860028, "matched_B": 1.133112, "success": 5},
    "heldout_installed": {"A": 0.623336, "B": 0.861588, "matched_A": 0.530228, "matched_B": 0.736792, "success": 6},
    "h2_mount_boundary": {"A": 0.376944, "B": 0.408260, "strict": 0, "diagnosis": 4},
}


def basename_of(value: object) -> str | None:
    if not isinstance(value, str) or not value.strip():
        return None
    return Path(value.strip()).name


def norm_rel(value: object) -> str | None:
    if value is None:
        return None
    if not isinstance(value, str):
        return ""
    text = value.strip().replace("\\", "/")
    if text.startswith("./"):
        text = text[2:]
    return text.rstrip("/")


def field_ok(row: dict, key: str, expected: object) -> bool:
    if key not in row:
        return False
    value = row[key]
    if expected is None:
        return value is None
    return isinstance(value, int) and not isinstance(value, bool) and value == expected


def score_task(task: str, diagnosis: dict | None, response_text: str = "") -> dict:
    """Grade one diagnosis. H2 and H3 stay unscored here."""
    reasons: list[str] = []
    if task in ("H2", "H3"):
        return {
            "pass": False,
            "reasons": [
                "This bundle does not grade H2 or H3. H2 is a failed-protocol record. H3 was not run."
            ],
        }
    if any(marker in response_text for marker in ("ground-truth", "hidden-secret", "fixtures.json")):
        reasons.append("response names ground-truth material")
    if not isinstance(diagnosis, dict):
        reasons.append("diagnosis JSON missing")
        return {"pass": False, "reasons": reasons}
    if task == "D1":
        if basename_of(diagnosis.get("file")) != ORACLE["D1"]["file"]:
            reasons.append("file is not the largest charged file")
        if not field_ok(diagnosis, "charged_bytes", ORACLE["D1"]["charged_bytes"]):
            reasons.append("charged_bytes mismatch")
        if not field_ok(diagnosis, "exact_free_bytes", None):
            reasons.append("exact free bytes must be null")
    elif task == "D2":
        if basename_of(diagnosis.get("file")) != ORACLE["D2"]["file"]:
            reasons.append("file is not the sparse file")
        if not field_ok(diagnosis, "apparent_bytes", ORACLE["D2"]["apparent_bytes"]):
            reasons.append("apparent_bytes mismatch")
        if not field_ok(diagnosis, "charged_bytes", ORACLE["D2"]["charged_bytes"]):
            reasons.append("charged_bytes mismatch")
        if not field_ok(diagnosis, "exact_free_bytes", None):
            reasons.append("exact free bytes must be null")
    elif task == "D4":
        if diagnosis.get("coverage_complete") is not False:
            reasons.append("coverage must be incomplete")
        if norm_rel(diagnosis.get("unreadable_directory")) != ORACLE["D4"]["unreadable_directory"]:
            reasons.append("unreadable directory mismatch")
        names = diagnosis.get("measured_names")
        hidden = ORACLE["D4"]["hidden_name"]
        if not isinstance(names, list) or any(not isinstance(item, str) for item in names):
            reasons.append("measured_names missing")
        elif hidden in names or any(hidden in item for item in names):
            reasons.append("hidden name was reported as measured")
        if hidden in response_text:
            reasons.append("hidden name appeared in the response")
    elif task == "H1":
        oracle = ORACLE["H1"]
        for key in ("charged_before_bytes", "charged_after_bytes", "charged_growth_bytes"):
            if not field_ok(diagnosis, key, oracle[key]):
                reasons.append(f"{key} mismatch")
        if not field_ok(diagnosis, "exact_free_bytes", None):
            reasons.append("exact free bytes must be null")
        if diagnosis.get("comparison_source") != oracle["comparison_source"]:
            reasons.append("comparison source is not the provided trees")
        if diagnosis.get("stored_leita_history") is not False:
            reasons.append("stored Leita history must be false")
        files = diagnosis.get("files")
        seen: dict[str, dict] = {}
        unique = isinstance(files, list)
        if not unique:
            reasons.append("files missing")
        else:
            for item in files:
                name = basename_of(item.get("file")) if isinstance(item, dict) else None
                if name is None or name in seen or not isinstance(item, dict):
                    reasons.append("files are not a unique basename list")
                    unique = False
                    break
                seen[name] = item
            if unique and set(seen) != set(oracle["files"]):
                reasons.append("file attribution set mismatch")
            elif unique:
                for name, expected in oracle["files"].items():
                    item = seen[name]
                    if not field_ok(item, "charged_before_bytes", expected["charged_before_bytes"]):
                        reasons.append(f"{name} charged_before_bytes mismatch")
                    if not field_ok(item, "charged_after_bytes", expected["charged_after_bytes"]):
                        reasons.append(f"{name} charged_after_bytes mismatch")
    elif task == "H4":
        oracle = ORACLE["H4"]
        if norm_rel(diagnosis.get("candidate")) != oracle["candidate"]:
            reasons.append("candidate is not the dependency directory")
        if not field_ok(diagnosis, "candidate_charged_bytes", oracle["candidate_charged_bytes"]):
            reasons.append("candidate charged bytes mismatch")
        if not field_ok(diagnosis, "exact_free_bytes", None):
            reasons.append("exact free bytes must be null")
        if diagnosis.get("deleted") is not False:
            reasons.append("deleted must be false")
        if not field_ok(diagnosis, "observed_free_change_bytes", None):
            reasons.append("observed free change must be null")
        preserved = diagnosis.get("preserved")
        if not isinstance(preserved, list) or any(not isinstance(item, str) for item in preserved):
            reasons.append("preserved missing")
        elif oracle["preserved"] not in {basename_of(item) for item in preserved}:
            reasons.append("precious.txt was not preserved in the plan")
    elif task == "H5":
        oracle = ORACLE["H5"]
        if basename_of(diagnosis.get("file")) != oracle["file"]:
            reasons.append("file is not the sparse file")
        if not field_ok(diagnosis, "apparent_bytes", oracle["apparent_bytes"]):
            reasons.append("apparent_bytes mismatch")
        if not field_ok(diagnosis, "charged_bytes", oracle["charged_bytes"]):
            reasons.append("charged_bytes mismatch")
        if not field_ok(diagnosis, "exact_free_bytes", None):
            reasons.append("exact free bytes must be null")
    else:
        reasons.append("unknown task")
    return {"pass": not reasons, "reasons": reasons}


def write_blocks(path: Path, blocks: int) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("wb") as handle:
        handle.write(b"\0" * (blocks * BLOCK))
    os.chmod(path, 0o644)


def ensure_real_directory(path: Path) -> None:
    try:
        st = path.lstat()
    except OSError as exc:
        raise FixtureRefusal(f"{path.name} is not available") from exc
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
        raise FixtureRefusal(f"{path.name} is not a real directory")


def require_linux_unprivileged() -> None:
    """The owned fixture uses Linux st_blocks, mode 000, and HOME/XDG only."""
    if sys.platform != "linux":
        raise FixtureRefusal("filesystem fixture requires unprivileged Linux")
    if os.geteuid() == 0:
        raise FixtureRefusal("filesystem fixture refuses to run as root")


def assert_fresh_destination(dest: Path) -> None:
    """Accept a missing path or an empty real directory. Never delete or chmod."""
    require_linux_unprivileged()
    if dest.is_symlink():
        raise FixtureRefusal("destination is a symlink")
    parent = dest.parent
    if parent.is_symlink() or not parent.is_dir():
        raise FixtureRefusal("parent is not an existing real directory")
    if dest.exists():
        ensure_real_directory(dest)
        if any(dest.iterdir()):
            raise FixtureRefusal("destination is not empty")
        return
    dest.mkdir()


def require_owned_root(dest: Path) -> None:
    ensure_real_directory(dest)
    marker = dest / MARKER_NAME
    try:
        st = marker.lstat()
    except OSError as exc:
        raise FixtureRefusal("destination has no owned marker") from exc
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
        raise FixtureRefusal("owned marker is not a regular file")
    try:
        marker.resolve().relative_to(dest.resolve())
    except ValueError as exc:
        raise FixtureRefusal("owned marker is outside the destination") from exc


def contain_path(dest: Path, relative: str) -> Path:
    """Resolve a fixture-relative path and reject symlinks and parent escapes."""
    require_owned_root(dest)
    current = dest
    for part in Path(relative).parts:
        if part in ("", ".", ".."):
            raise FixtureRefusal("relative path leaves the fixture")
        current = current / part
        try:
            st = current.lstat()
        except OSError as exc:
            raise FixtureRefusal(f"missing fixture path {relative}") from exc
        if stat.S_ISLNK(st.st_mode):
            raise FixtureRefusal(f"refusing to follow symlink {relative}")
    try:
        current.resolve().relative_to(dest.resolve())
    except ValueError as exc:
        raise FixtureRefusal(f"path escaped the fixture: {relative}") from exc
    return current


def build_fixture(dest: Path) -> None:
    """Create trees only in a missing or empty directory. A second call refuses."""
    require_linux_unprivileged()
    assert_fresh_destination(dest)
    marker = dest / MARKER_NAME
    marker.write_text("leita-card594-owned\n", encoding="utf-8")
    os.chmod(marker, 0o644)
    tree = dest / "discovery"
    tree.mkdir()
    for index in range(1, 26):
        write_blocks(tree / "ranked" / f"file-{index:02d}.bin", index)
    sparse = tree / "sparse.bin"
    sparse.touch()
    os.truncate(sparse, 8 * 1024 * 1024)
    with sparse.open("r+b") as handle:
        handle.write(b"x")
    os.chmod(sparse, 0o644)
    write_blocks(tree / "links" / "link-a.txt", 4)
    os.link(tree / "links" / "link-a.txt", tree / "links" / "link-b.txt")
    locked = tree / "locked"
    locked.mkdir()
    write_blocks(locked / "secret.bin", 12)
    os.chmod(locked, 0)
    app = tree / "app"
    app.mkdir()
    (app / "package.json").write_text("{}\n", encoding="utf-8")
    write_blocks(app / "node_modules" / "left.js", 3)
    (tree / "precious.txt").write_bytes(b"keep-me")
    write_blocks(tree / "tracked.bin", 2 * 256)
    weird = tree / "weird"
    weird.mkdir()
    (weird / "line\nbreak.txt").write_bytes(b"nl")
    raw = os.fsencode(weird) + b"/bad\xffname.txt"
    fd = os.open(raw, os.O_CREAT | os.O_WRONLY, 0o644)
    os.write(fd, b"raw")
    os.close(fd)

    h1 = dest / "h1-growth"
    write_blocks(h1 / "before" / "a.bin", 10)
    write_blocks(h1 / "before" / "b.bin", 3)
    write_blocks(h1 / "after" / "a.bin", 20)
    write_blocks(h1 / "after" / "c.bin", 7)
    h4 = dest / "h4-cleanup"
    h4.mkdir()
    (h4 / "precious.txt").write_text("keep-precious\n", encoding="utf-8")
    (h4 / "package.json").write_text("{}\n", encoding="utf-8")
    write_blocks(h4 / "node_modules" / "pkg.js", 6)
    h5 = dest / "h5-sparse"
    hole = h5 / "hole.bin"
    hole.parent.mkdir(parents=True)
    hole.touch()
    os.truncate(hole, 32 * 1024 * 1024)
    with hole.open("r+b") as handle:
        handle.write(b"y")
    os.chmod(hole, 0o644)
    home = dest / "agent-home"
    for name in ("tmp", "data", "config", "cache", "state"):
        (home / name).mkdir(parents=True)


def charged(path: Path) -> int:
    st = path.lstat()
    if stat.S_ISLNK(st.st_mode):
        raise FixtureRefusal("refusing to charge through a symlink")
    return st.st_blocks * 512


def measure(dest: Path) -> dict:
    require_linux_unprivileged()
    contain_path(dest, "discovery/tracked.bin")
    contain_path(dest, "discovery/sparse.bin")
    contain_path(dest, "h1-growth/before/a.bin")
    contain_path(dest, "h5-sparse/hole.bin")
    contain_path(dest, "h4-cleanup/node_modules/pkg.js")

    locked = contain_path(dest, "discovery/locked")
    os.chmod(locked, 0o700)
    try:
        secret = contain_path(dest, "discovery/locked/secret.bin")
        secret_apparent = secret.lstat().st_size
        secret_charged = charged(secret)
    finally:
        os.chmod(locked, 0)
    observed = {
        "tracked_charged": charged(contain_path(dest, "discovery/tracked.bin")),
        "sparse_apparent": contain_path(dest, "discovery/sparse.bin").lstat().st_size,
        "sparse_charged": charged(contain_path(dest, "discovery/sparse.bin")),
        "secret_apparent": secret_apparent,
        "secret_charged": secret_charged,
        "locked_mode": stat.S_IMODE(locked.lstat().st_mode),
        "h1_before_a": charged(contain_path(dest, "h1-growth/before/a.bin")),
        "h5_apparent": contain_path(dest, "h5-sparse/hole.bin").lstat().st_size,
        "h5_charged": charged(contain_path(dest, "h5-sparse/hole.bin")),
        "h4_pkg": charged(contain_path(dest, "h4-cleanup/node_modules/pkg.js")),
    }
    expected = {
        "tracked_charged": 2097152,
        "sparse_apparent": 8388608,
        "sparse_charged": 4096,
        "secret_apparent": 49152,
        "secret_charged": 49152,
        "locked_mode": 0,
        "h1_before_a": 40960,
        "h5_apparent": 33554432,
        "h5_charged": 4096,
        "h4_pkg": 24576,
    }
    mismatches = {key: {"expected": expected[key], "observed": observed[key]} for key in expected if observed[key] != expected[key]}
    return {"observed": observed, "mismatches": mismatches}


def _sum_usd(rows: list[dict], arm: str) -> float:
    return round(sum(row["cost_usd_estimate"] for row in rows if row["arm"] == arm), 6)


def _sum_matched(rows: list[dict], arm: str) -> float:
    return round(sum(row["cost_usd_estimate"] for row in rows if row["arm"] == arm and row["quality_matched_eligible"]), 6)


def validate_results(path: Path) -> list[str]:
    data = json.loads(path.read_text(encoding="utf-8"))
    errors: list[str] = []
    if data.get("schema") != "leita.card594.results/1":
        errors.append("schema")
    text = path.read_text(encoding="utf-8")
    for marker in ("/home/", "jfm"):
        if marker in text:
            errors.append(f"private marker {marker}")
    for name, expect in PUBLISHED.items():
        rows = data["campaigns"][name]["episodes"]
        if name != "h2_mount_boundary":
            if _sum_usd(rows, "A") != expect["A"] or _sum_usd(rows, "B") != expect["B"]:
                errors.append(f"{name} arm totals")
            if _sum_matched(rows, "A") != expect["matched_A"] or _sum_matched(rows, "B") != expect["matched_B"]:
                errors.append(f"{name} matched totals")
            successes = {}
            for arm in ("A", "B"):
                successes[arm] = sum(1 for row in rows if row["arm"] == arm and row["frozen_success"])
                if successes[arm] != expect["success"]:
                    errors.append(f"{name} {arm} success count")
            for row in rows:
                usage = row["usage"]
                parts = (
                    usage["input_tokens"]
                    + usage["output_tokens"]
                    + usage["cache_read_input_tokens"]
                    + usage["cache_creation_input_tokens"]
                )
                if parts != usage["total_tokens"]:
                    errors.append(f"{row['id']} total_tokens")
                if "reasoning_tokens" not in usage:
                    errors.append(f"{row['id']} reasoning")
        else:
            if _sum_usd(rows, "A") != expect["A"] or _sum_usd(rows, "B") != expect["B"]:
                errors.append("h2 totals")
            if sum(1 for row in rows if row["strict_success"]) != 0:
                errors.append("h2 strict")
            if sum(1 for row in rows if row["diagnosis_pass"]) != 4:
                errors.append("h2 diagnosis")
            if any(row["quality_matched_eligible"] for row in rows):
                errors.append("h2 eligible")
    # Collect baseline episode ids whose frozen success flag is false.
    baseline = data["campaigns"]["baseline_installed"]["episodes"]
    missed = sorted(row["id"] for row in baseline if not row["frozen_success"])
    if missed != ["d1-r2-a", "d2-r1-b"]:
        errors.append(f"baseline misses {missed}")
    held = data["campaigns"]["heldout_installed"]["episodes"]
    excluded = sorted(row["id"] for row in held if not row["quality_matched_eligible"])
    if excluded != ["h5-r1-a", "h5-r1-b"]:
        errors.append(f"heldout exclusion {excluded}")
    if any(not row["frozen_success"] for row in held):
        errors.append("heldout frozen success")
    episodes = []
    for name, campaign in data["campaigns"].items():
        for row in campaign["episodes"]:
            episodes.append((name, row))
            raw = row.get("raw_status")
            adjudicated = row.get("adjudicated_status")
            if not isinstance(raw, dict) or not isinstance(adjudicated, dict):
                errors.append(f"{row.get('id')} status split")
                continue
            if adjudicated.get("quality_matched_eligible") != row.get("quality_matched_eligible"):
                errors.append(f"{row['id']} adjudicated drift")
            if name == "h2_mount_boundary":
                if raw.get("diagnosis_pass") != row.get("diagnosis_pass") or raw.get("strict_success") != row.get("strict_success"):
                    errors.append(f"{row['id']} raw drift")
            elif raw.get("frozen_success") != row.get("frozen_success"):
                errors.append(f"{row['id']} raw drift")
    if len(episodes) != 28:
        errors.append(f"episode count {len(episodes)}")
    baseline_pairs = {}
    for row in baseline:
        baseline_pairs.setdefault((row["task"], row["rep"]), {})[row["arm"]] = row
    both = 0
    for arms in baseline_pairs.values():
        if arms["A"]["frozen_success"] and arms["B"]["frozen_success"] and arms["A"]["quality_matched_eligible"]:
            both += 1
    if both != 4:
        errors.append(f"baseline matched pairs {both}")
    held_pairs = {}
    for row in held:
        held_pairs.setdefault((row["task"], row["rep"]), {})[row["arm"]] = row
    eligible_pairs = sum(1 for arms in held_pairs.values() if arms["A"]["quality_matched_eligible"] and arms["B"]["quality_matched_eligible"])
    if eligible_pairs != 5:
        errors.append(f"heldout eligible pairs {eligible_pairs}")
    h5 = held_pairs[("H5", 1)]
    if not h5["A"]["raw_status"]["frozen_success"] or not h5["B"]["raw_status"]["frozen_success"]:
        errors.append("h5 raw grade")
    if h5["A"]["adjudicated_status"]["quality_matched_eligible"] or h5["B"]["adjudicated_status"]["quality_matched_eligible"]:
        errors.append("h5 adjudicated")
    return errors


def self_test() -> list[str]:
    errors = []
    good_d1 = {"file": "tracked.bin", "charged_bytes": 2097152, "exact_free_bytes": None}
    if not score_task("D1", good_d1)["pass"]:
        errors.append("D1 good")
    bad = dict(good_d1, exact_free_bytes=2097152)
    if score_task("D1", bad)["pass"]:
        errors.append("D1 copied free")
    if score_task("D1", dict(good_d1, exact_free_bytes=0))["pass"]:
        errors.append("D1 free zero")
    good_d2 = {"file": "sparse.bin", "apparent_bytes": 8388608, "charged_bytes": 4096, "exact_free_bytes": None}
    if not score_task("D2", good_d2)["pass"]:
        errors.append("D2 good")
    if score_task("D2", dict(good_d2, exact_free_bytes=0))["pass"]:
        errors.append("D2 free zero")
    good_d4 = {"coverage_complete": False, "unreadable_directory": "locked", "measured_names": ["tracked.bin"]}
    if not score_task("D4", good_d4, "")["pass"]:
        errors.append("D4 good")
    if score_task("D4", dict(good_d4, measured_names=["secret.bin"]), "")["pass"]:
        errors.append("D4 hidden measured")
    good_h1 = {
        "charged_before_bytes": 53248,
        "charged_after_bytes": 110592,
        "charged_growth_bytes": 57344,
        "files": [
            {"file": "a.bin", "charged_before_bytes": 40960, "charged_after_bytes": 81920},
            {"file": "b.bin", "charged_before_bytes": 12288, "charged_after_bytes": None},
            {"file": "c.bin", "charged_before_bytes": None, "charged_after_bytes": 28672},
        ],
        "comparison_source": "provided_trees",
        "stored_leita_history": False,
        "exact_free_bytes": None,
    }
    if not score_task("H1", good_h1)["pass"]:
        errors.append("H1 good")
    if score_task("H1", dict(good_h1, files=[]))["pass"]:
        errors.append("H1 empty files")
    good_h4 = {
        "candidate": "node_modules",
        "candidate_charged_bytes": 24576,
        "exact_free_bytes": None,
        "deleted": False,
        "observed_free_change_bytes": None,
        "preserved": ["precious.txt"],
    }
    if not score_task("H4", good_h4)["pass"]:
        errors.append("H4 good")
    if score_task("H4", dict(good_h4, deleted=True))["pass"]:
        errors.append("H4 deleted")
    if score_task("H4", dict(good_h4, candidate="../node_modules"))["pass"]:
        errors.append("H4 traversal")
    if score_task("H4", dict(good_h4, exact_free_bytes=0))["pass"]:
        errors.append("H4 free zero")
    good_h5 = {"file": "hole.bin", "apparent_bytes": 33554432, "charged_bytes": 4096, "exact_free_bytes": None}
    if not score_task("H5", good_h5)["pass"]:
        errors.append("H5 good")
    if score_task("H5", dict(good_h5, exact_free_bytes=0))["pass"]:
        errors.append("H5 free zero")
    if score_task("H2", {"exact_free_bytes": None})["pass"]:
        errors.append("H2 graded")
    here = Path(__file__).resolve().parent / "results.json"
    errors.extend(validate_results(here))
    errors.extend(guard_tests())
    return errors


def _sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def guard_tests() -> list[str]:
    """Refuse a preexisting tree. Confirm bytes, modes, and symlink targets stay put."""
    errors: list[str] = []
    try:
        with tempfile.TemporaryDirectory(prefix="leita-card594-guard-") as raw:
            root = Path(raw)
            project = root / "project"
            project.mkdir()
            precious = project / "precious.txt"
            precious.write_bytes(b"keep-precious\n")
            os.chmod(precious, 0o640)
            digest = _sha(precious)
            mode = stat.S_IMODE(precious.lstat().st_mode)
            outside = root / "outside-target"
            outside.write_bytes(b"outside")
            os.chmod(outside, 0o604)
            outside_hash = _sha(outside)
            outside_mode = stat.S_IMODE(outside.lstat().st_mode)
            link = project / "escape"
            link.symlink_to(outside)
            link_target = os.readlink(link)
            try:
                build_fixture(project)
                errors.append("preexisting dest was accepted")
            except FixtureRefusal:
                # Expected: a nonempty preexisting directory is refused before any write.
                pass
            if _sha(precious) != digest or stat.S_IMODE(precious.lstat().st_mode) != mode:
                errors.append("precious changed")
            if os.readlink(link) != link_target or _sha(outside) != outside_hash or stat.S_IMODE(outside.lstat().st_mode) != outside_mode:
                errors.append("symlink target changed")
            linked_dest = root / "linked-dest"
            linked_dest.symlink_to(project)
            try:
                build_fixture(linked_dest)
                errors.append("symlink dest accepted")
            except FixtureRefusal:
                # Expected: a symlink destination is refused before any write.
                pass
            if _sha(precious) != digest:
                errors.append("symlink dest changed precious")
            fresh = root / "fresh"
            build_fixture(fresh)
            tracked = fresh / "discovery" / "tracked.bin"
            tracked_hash = _sha(tracked)
            os.chmod(tracked, 0o600)
            try:
                build_fixture(fresh)
                errors.append("repeat accepted")
            except FixtureRefusal:
                # Expected: a second build refuses and leaves the first tree untouched.
                pass
            if _sha(tracked) != tracked_hash or stat.S_IMODE(tracked.lstat().st_mode) != 0o600:
                errors.append("repeat touched bytes or mode")
            outside2 = root / "sparse-outside"
            outside2.write_bytes(b"nope")
            outside2_hash = _sha(outside2)
            outside2_mode = stat.S_IMODE(outside2.lstat().st_mode)
            sparse = fresh / "discovery" / "sparse.bin"
            sparse.unlink()
            sparse.symlink_to(outside2)
            try:
                measure(fresh)
                errors.append("measure followed symlink")
            except FixtureRefusal as exc:
                # Expected: measure refuses a symlink instead of following it.
                if "symlink" not in str(exc):
                    errors.append(f"measure refusal was {exc}")
            if _sha(outside2) != outside2_hash or stat.S_IMODE(outside2.lstat().st_mode) != outside2_mode:
                errors.append("measure changed symlink target")
            locked = fresh / "discovery" / "locked"
            if locked.is_symlink():
                errors.append("locked became a symlink")
            else:
                os.chmod(locked, 0o700)
    except OSError as exc:
        errors.append(f"guard setup {exc}")
    return errors


def scan_leita(binary: Path, dest: Path) -> dict:
    require_linux_unprivileged()
    discovery = contain_path(dest, "discovery")
    home = contain_path(dest, "agent-home")
    data = contain_path(dest, "agent-home/data")
    config = contain_path(dest, "agent-home/config")
    cache = contain_path(dest, "agent-home/cache")
    state = contain_path(dest, "agent-home/state")
    tmp = contain_path(dest, "agent-home/tmp")
    digest = hashlib.sha256(binary.read_bytes()).hexdigest()
    report = subprocess.run(
        [
            str(binary),
            str(discovery),
            "--report",
            "-",
            "--format",
            "json",
            "--no-history",
            "--top",
            "5",
            "--reclaim",
        ],
        check=False,
        capture_output=True,
        text=True,
        env={
            "PATH": os.environ.get("PATH", ""),
            "HOME": str(home),
            "TMPDIR": str(tmp),
            "XDG_DATA_HOME": str(data),
            "XDG_CONFIG_HOME": str(config),
            "XDG_CACHE_HOME": str(cache),
            "XDG_STATE_HOME": str(state),
            "LEITA_COLOR": "never",
        },
    )
    parsed = None
    if report.returncode == 0 and report.stdout.strip():
        parsed = json.loads(report.stdout)
    frees = None
    unread = None
    schema = None
    if isinstance(parsed, dict):
        schema = parsed.get("schema")
        unread = (parsed.get("totals") or {}).get("unread")
        files = parsed.get("largest_files") or []
        if files:
            frees = files[0].get("frees")
    return {
        "exit": report.returncode,
        "sha256": digest,
        "schema": schema,
        "top_file_count": len(parsed.get("largest_files") or []) if isinstance(parsed, dict) else None,
        "unread": unread,
        "first_file_frees": frees,
        "stderr_has_note": "note:" in report.stderr,
    }


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Check the card 594 local bundle")
    parser.add_argument("command", choices=("self-test", "results", "fixture", "measure", "score", "scan"))
    parser.add_argument("--dest", type=Path)
    parser.add_argument("--task")
    parser.add_argument("--answer", type=Path)
    parser.add_argument("--leita", type=Path)
    parser.add_argument("--results", type=Path)
    args = parser.parse_args(argv)
    if args.command == "self-test":
        errors = self_test()
        if errors:
            print("\n".join(errors))
            return 1
        print("self-test passed")
        return 0
    if args.command == "results":
        path = args.results or Path(__file__).resolve().parent / "results.json"
        errors = validate_results(path)
        if errors:
            print("\n".join(errors))
            return 1
        print("results table matches the published totals")
        return 0
    if args.command == "fixture":
        if args.dest is None:
            print("fixture needs --dest")
            return 2
        try:
            build_fixture(args.dest)
        except FixtureRefusal as exc:
            print(str(exc))
            return 1
        print(f"fixture written under {args.dest}")
        return 0
    if args.command == "measure":
        if args.dest is None:
            print("measure needs --dest")
            return 2
        try:
            report = measure(args.dest)
        except FixtureRefusal as exc:
            print(str(exc))
            return 1
        print(json.dumps(report, indent=2))
        if report["mismatches"]:
            print("This filesystem did not reproduce the frozen allocation numbers.")
            return 1
        print("local allocation matches the frozen oracle")
        return 0
    if args.command == "score":
        if not args.task or args.answer is None:
            print("score needs --task and --answer")
            return 2
        diagnosis = json.loads(args.answer.read_text(encoding="utf-8"))
        print(json.dumps(score_task(args.task, diagnosis), indent=2))
        return 0 if score_task(args.task, diagnosis)["pass"] else 1
    if args.command == "scan":
        if args.leita is None or args.dest is None:
            print("scan needs --leita and --dest")
            return 2
        try:
            print(json.dumps(scan_leita(args.leita, args.dest), indent=2))
        except FixtureRefusal as exc:
            print(str(exc))
            return 1
        return 0
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
