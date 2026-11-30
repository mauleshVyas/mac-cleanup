"""Classify versioned Xcode storage without measuring or mutating any files."""

from __future__ import annotations

import os
import re
import stat
from collections import Counter
from dataclasses import dataclass
from pathlib import Path

from .device_catalog import DEVICE_SUPPORT_NAME


DOCUMENTATION = Path("Library/Developer/Xcode/DocumentationCache")
DEVICE_LOGS = Path("Library/Developer/Xcode/iOS Device Logs")
PLATFORMS = ("iOS", "macOS", "watchOS", "tvOS", "visionOS", "XROS")
VERSION_PATTERN = r"[0-9]{1,3}(?:\.[0-9]{1,3}){0,3}"
VERSION = re.compile(VERSION_PATTERN)
# Only known Apple documentation namespaces can contain nested version leaves.
DOC_GROUP = re.compile(r"com\.apple\.[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*")
# A version in a device name or an arbitrary filename is not Xcode-version evidence.
DEVICE_LOG = re.compile(
    rf"(?:(?:iOS )?Device Logs?(?: Xcode)?|Xcode(?: (?:iOS )?Device Logs?)?|"
    rf"(?:iOS )?Device Crashpoints?|Crashpoints?) (?P<version>{VERSION_PATTERN})"
    rf"(?P<suffix>\.(?:sqlite3?|db|log|crashpoint))?", re.IGNORECASE,
)
MAX_ENTRIES = 1024


def numeric_version(value: str) -> tuple[int, ...] | None:
    if not VERSION.fullmatch(value):
        return None
    pieces = [int(part) for part in value.split(".")]
    while len(pieces) > 1 and pieces[-1] == 0:
        pieces.pop()
    return tuple(pieces)


def children(root: Path) -> list[Path] | None:
    """Skip redirected roots and incomplete inventories, never infer from a prefix."""
    try:
        if root.resolve() != root or not root.is_dir():
            return None
        entries = []
        for entry in root.iterdir():
            if len(entries) == MAX_ENTRIES:
                return None
            entries.append(entry)
        return sorted(entries)
    except (OSError, RuntimeError):
        return None


def kind(path: Path) -> str | None:
    try:
        mode = path.lstat().st_mode
    except OSError:
        return None
    if stat.S_ISDIR(mode):
        return "directory"
    if stat.S_ISREG(mode):
        return "file"
    if stat.S_ISLNK(mode):
        return "link"
    return None


def link_targets(entries: list[Path]) -> set[Path]:
    """Keep referenced siblings (e.g. Current -> 15.0); never traverse a link."""
    targets = set()
    for entry in entries:
        if kind(entry) != "link":
            continue
        try:
            target = Path(os.path.normpath(entry.parent / os.readlink(entry)))
            if target.is_relative_to(entry.parent):
                targets.add(target)
        except OSError:
            return set(entries)
    return targets


def referenced(path: Path, targets: set[Path]) -> bool:
    return any(target.is_relative_to(path) for target in targets)


def documentation(home: Path, group: Path | None = None) -> dict[Path, str]:
    root = home / DOCUMENTATION
    entries = children(root)
    if entries is None:
        return {}
    groups = {root: entries}
    for entry in entries:
        if DOC_GROUP.fullmatch(entry.name) and kind(entry) == "directory" and group in (None, entry):
            groups[entry] = children(entry) or []
    outdated = {}
    root_links = link_targets(entries)
    for parent, siblings in groups.items():
        if group is not None and group != parent:
            continue
        versions = {}
        for path in siblings:
            version = numeric_version(path.name)
            if version is None or kind(path) != "directory":
                continue
            # A numeric group is neither a leaf to move nor evidence that
            # another cache is stale. Never traverse a numeric child's links.
            contents = children(path)
            if contents is not None and not any(numeric_version(p.name) is not None and kind(p) in
                                                ("directory", "link", None) for p in contents):
                versions[path] = version
        if not versions:
            continue
        newest = max(versions, key=versions.get)
        copies = Counter(versions.values())
        protected = root_links | link_targets(siblings)
        for entry, version in versions.items():
            if version >= versions[newest] or copies[version] > 1 or referenced(entry, protected):
                continue
            outdated[entry] = newest.name
    return outdated


@dataclass(frozen=True)
class DeviceLog:
    version: str | None
    newest: str | None
    old: bool


def device_logs(home: Path, current: set[tuple[int, ...]]) -> dict[Path, DeviceLog]:
    entries = children(home / DEVICE_LOGS) or []
    matches = {}
    for path in entries:
        entry_kind = kind(path)
        if entry_kind not in ("directory", "file"):
            continue
        match = DEVICE_LOG.fullmatch(path.name)
        # Bare version-marked names denote directories; file extensions carry
        # positive evidence about the type of a diagnostic store.
        if match and entry_kind == "file" and not match["suffix"]:
            match = None
        matches[path] = match
    by_path = {path: numeric_version(m["version"]) for path, m in matches.items() if m}
    newest_path = max(by_path, key=by_path.get, default=None)
    newest = by_path.get(newest_path)
    newest_name = matches[newest_path]["version"] if newest_path else None
    protected = link_targets(entries)
    names = {p.name.casefold() for p in entries}
    result = {}
    for path, match in matches.items():
        # Do not separate a database from any rollback journal or WAL sidecar.
        companions = any(path.name.casefold() + suffix in names for suffix in ("-wal", "-shm", "-journal"))
        version = by_path.get(path)
        # A store labelled 16.1 may also be the current 16.1.2 store. Compare
        # only the components the store actually supplies; 16.1.0 == 16.1.
        marked = tuple(int(p) for p in match["version"].split(".")) if match else ()
        possibly_current = any((release + (0,) * len(marked))[:len(marked)] == marked for release in current)
        old = bool(version is not None and current and not possibly_current and version < newest
                   and not companions and not referenced(path, protected))
        result[path] = DeviceLog(match["version"] if match else None, newest_name, old)
    return result


@dataclass(frozen=True)
class Support:
    version: tuple[int, ...] | None
    model: str | None
    variant: str | None
    newest: tuple[int, ...] | None
    old: bool


def device_support(home: Path, platform: str) -> dict[Path, Support]:
    entries = children(home / f"Library/Developer/Xcode/{platform} DeviceSupport") or []
    protected = link_targets(entries)
    parsed, latest = {}, {}
    for path in entries:
        if kind(path) != "directory":
            continue
        match = DEVICE_SUPPORT_NAME.fullmatch(path.name)
        model_variant = (match["model"], match["variant"]) if match else (None, None)
        version = numeric_version(match["version"]) if match else (
            numeric_version(path.name) if platform == "macOS" else None)
        parsed[path] = (version, model_variant)
        if version is not None:
            latest[model_variant] = max(version, latest.get(model_variant, ()))
    return {
        path: Support(version, *group, latest.get(group),
                      version is not None and version < latest[group] and not referenced(path, protected))
        for path, (version, group) in parsed.items()
    }
