#!/usr/bin/env python3
"""Audit reclaimable Mac storage and apply only explicitly approved cleanups."""

from __future__ import annotations

import argparse
import contextvars
import dataclasses
import datetime as dt
import json
import os
import plistlib
import re
import signal
import stat
import shutil
import subprocess
import sys
import time
from pathlib import Path
from xml.parsers.expat import ExpatError
from typing import Any, Iterable
from xml.parsers.expat import ExpatError

# Resolve the sibling package in the resource bundle even in isolated Python.
# The scanner must never create bytecode caches inside a signed application.
sys.path.insert(0, str(Path(__file__).resolve().parent))
_previous_bytecode_setting = sys.dont_write_bytecode
sys.dont_write_bytecode = True
try:
    from cleanup_scanner import versioned_storage
    from cleanup_scanner.device_catalog import device_support_label, device_support_model_names
    from cleanup_scanner.messages import PolicyMessages
    from cleanup_scanner.xcode_locations import (SHARED_CACHES, archive_identity, archive_rank, crosses_xcode_root,
                                                recognizable_product, root_key, xcode_roots)
    from cleanup_scanner.reporting import gibibytes, markdown_report
finally:
    sys.dont_write_bytecode = _previous_bytecode_setting
    sys.path.pop(0)

SCHEMA_VERSION = 2
CONFIRMATION_PHRASE = "I_APPROVED_THE_SELECTED_ITEMS"
IRREVERSIBLE_PHRASE = "I_APPROVED_IRREVERSIBLE_SIMULATOR_DELETION"
XCODE_INSTALLER_PATTERN = re.compile(
    r"(?i)\bXcode(?:[_\s-]+)?(?P<version>\d+(?:\.\d+){0,2})?.*\.(?:dmg|xip|zip)$"
)
SKIP_SCAN_NAMES = {
    ".git",
    ".svn",
    "node_modules",
    "SourcePackages",
    "checkouts",
    "Pods",
    "Carthage",
}
BUILD_MCP_ROOTS = (
    ("mobilebuildmcp", "MobileBuildMCP"),
    ("xcodebuildmcp", "XcodeBuildMCP"),
)
COMPLETION_SUFFIX = ".mobilebuildmcp-completed"
MIN_COMPLETED_ARTIFACT_AGE_SECONDS = 60 * 60
MIN_VISIBLE_LOG_BYTES = 5 * 1024 * 1024
MIN_LARGE_FILE_BYTES = 2 * 1024 * 1024 * 1024
MIN_SUPPORT_BYTES = 512 * 1024 * 1024
MIN_INSTALLER_AGE_DAYS = 7
MAX_INVARIANT_MEASUREMENT_ENTRIES = 512
_ACTIVE_CHILD: subprocess.Popen[str] | None = None
_AUDIT_MEASUREMENTS: contextvars.ContextVar[dict[str, int | None] | None] = contextvars.ContextVar(
    "audit_measurements", default=None
)
_AUDIT_ISSUES: contextvars.ContextVar[list[dict[str, Any]] | None] = contextvars.ContextVar("audit_issues", default=None)
_INSPECTION_SIZES: contextvars.ContextVar[dict[Path, int | None] | None] = contextvars.ContextVar("inspection_sizes", default=None)
_PROCESS_SNAPSHOT: contextvars.ContextVar[dict[str, tuple[str, ...] | None] | None] = contextvars.ContextVar(
    "process_snapshot", default=None
)


class BusyCandidateError(RuntimeError):
    """A positively identified busy path/owner, not an inspection failure."""


def add_issue(kind: str, group: str, source: str, path: str | None, detail: str,
              *, candidate_id: str | None = None, workspace_id: str | None = None) -> None:
    issues = _AUDIT_ISSUES.get()
    if issues is None or len(issues) >= 1000:
        return
    identifier = f"{kind}:{candidate_id or workspace_id or path or group}"
    if not any(item["id"] == identifier for item in issues):
        issues.append({"id": identifier, "kind": kind, "group": group, "source": source,
                       "path": path, "detail": detail, "candidate_id": candidate_id,
                       "workspace_id": workspace_id})


def emit_stage(args: argparse.Namespace, stage: str) -> None:
    if getattr(args, "progress", False):
        print(f"MAC_CLEANUP_STAGE:{stage}", flush=True)


@dataclasses.dataclass
class Candidate:
    id: str
    category: str
    label: str
    path: str | None
    bytes: int
    risk: str
    action: str
    reason: str
    evidence: list[str]
    regeneration_cost: str
    identifier: str | None = None
    device_set: str | None = None
    fingerprint: dict[str, int] | None = None
    blocker: str | None = None
    xcode_owner: str | None = None

    def as_dict(self) -> dict[str, Any]:
        return dataclasses.asdict(self)


def run(
    command: list[str],
    *,
    check: bool = False,
    timeout: int = 30,
    env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    global _ACTIVE_CHILD
    process = subprocess.Popen(
        command,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        env=env,
    )
    _ACTIVE_CHILD = process
    try:
        stdout, stderr = process.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        process.kill()
        stdout, stderr = process.communicate()
        raise subprocess.TimeoutExpired(command, timeout, output=stdout, stderr=stderr)
    finally:
        _ACTIVE_CHILD = None
    completed = subprocess.CompletedProcess(command, process.returncode, stdout, stderr)
    if check and process.returncode != 0:
        raise subprocess.CalledProcessError(
            process.returncode,
            command,
            output=stdout,
            stderr=stderr,
        )
    return completed


def terminate_active_child(_signal: int, _frame: Any) -> None:
    child = _ACTIVE_CHILD
    if child is not None and child.poll() is None:
        child.terminate()
    raise SystemExit(143)


signal.signal(signal.SIGTERM, terminate_active_child)
signal.signal(signal.SIGINT, terminate_active_child)


def directory_measurement(path: Path) -> int | None:
    """A complete measurement, or unknown; never present partial du output as zero."""
    key = str(path.absolute())
    cache = _AUDIT_MEASUREMENTS.get()
    if cache is not None and key in cache:
        return cache[key]
    measured = None
    attempted = False
    try:
        if path.exists() and not path.is_symlink():
            attempted = True
            result = run(["/usr/bin/du", "-sk", str(path)], timeout=180)
            if result.returncode == 0 and result.stdout.strip():
                blocks = int(result.stdout.split()[0])
                if blocks >= 0:
                    measured = blocks * 1024
    except (OSError, ValueError, subprocess.TimeoutExpired):
        attempted = True
    if measured is None and attempted:
        add_issue("measurement", "access", path.name, str(path), PolicyMessages.MEASUREMENT_UNAVAILABLE)
    if cache is not None:
        cache[key] = measured
    return measured


def directory_size(path: Path) -> int:
    # Legacy candidate fields are nonnullable. New policy and history paths use
    # directory_measurement directly so an unavailable size never becomes zero.
    return directory_measurement(path) or 0


def fingerprint(path: Path, size: int | None = None) -> dict[str, int] | None:
    try:
        stat = path.lstat()
    except FileNotFoundError:
        return None
    measured_size = size
    if measured_size is None:
        measured_size = stat.st_size if path.is_file() else directory_measurement(path)
        if measured_size is None:
            return None
    return {
        "device": stat.st_dev,
        "inode": stat.st_ino,
        "uid": stat.st_uid,
        "modified_ns": stat.st_mtime_ns,
        "bytes": measured_size,
    }


def days_unchanged(path: Path, reference: dt.datetime | None = None) -> int | None:
    """Whole days since the given timestamp, or the path's own mtime."""
    moment = reference
    if moment is None:
        try:
            moment = dt.datetime.fromtimestamp(path.stat().st_mtime, dt.timezone.utc)
        except OSError:
            return None
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=dt.timezone.utc)
    return max(0, (dt.datetime.now(dt.timezone.utc) - moment).days)


def seconds_unchanged(path: Path) -> int | None:
    try:
        return max(0, int(time.time() - path.stat().st_mtime))
    except OSError:
        return None


def safe_plist(path: Path) -> dict[str, Any]:
    limit = 4 * 1024 * 1024
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
        try:
            meta = os.fstat(fd)
            if not stat.S_ISREG(meta.st_mode) or meta.st_size > limit:
                return {}
            with os.fdopen(fd, "rb", closefd=False) as stream:
                raw = stream.read(limit + 1)
            if len(raw) > limit:
                return {}
            value = plistlib.loads(raw)
            return value if isinstance(value, dict) else {}
        finally:
            os.close(fd)
    except (plistlib.InvalidFileException, OSError, ExpatError, ValueError, TypeError, OverflowError, IndexError, RecursionError):
        return {}


def candidate_for_path(
    *,
    candidate_id: str,
    category: str,
    label: str,
    path: Path,
    risk: str,
    action: str,
    reason: str,
    evidence: Iterable[str],
    regeneration_cost: str,
    measured_size: int | None = None,
    blocker: str | None = None,
    identifier: str | None = None,
    device_set: str | None = None,
    xcode_owner: str | None = None,
) -> Candidate:
    size = directory_measurement(path) if measured_size is None else measured_size
    # du measures allocation; an ordinary file's identity uses its logical length.
    # Directory fingerprints can reuse the measurement instead of walking twice.
    identity_size = measured_size if path.is_file() else size
    identity = fingerprint(path, identity_size) if size is not None else None
    if identity is None and action != "report-only":
        risk, action, reason = "preserve", "report-only", PolicyMessages.MEASUREMENT_UNAVAILABLE
    return Candidate(
        id=candidate_id,
        category=category,
        label=label,
        path=str(path.resolve(strict=False)),
        bytes=size if size is not None else 0,  # Required numeric report field, never an identity fallback.
        risk=risk,
        action=action,
        reason=reason,
        evidence=list(evidence),
        regeneration_cost=regeneration_cost,
        fingerprint=identity,
        blocker=blocker,
        xcode_owner=xcode_owner,
        identifier=identifier,
        device_set=device_set,
    )


def inspect_derived_data(home: Path, root: Path | None = None, only: Path | None = None) -> list[Candidate]:
    default = home / "Library/Developer/Xcode/DerivedData"
    root = root or default
    custom = root != default
    namespace = root_key(root) + ":" if custom else ""
    candidates: list[Candidate] = []
    if not root.is_dir() or root != root.resolve(strict=False):
        return candidates

    for entry in ([only] if only is not None else sorted(root.iterdir())):
        if (entry.parent != root or not entry.is_dir() or entry.is_symlink() or entry.name in SHARED_CACHES
                or (entry / "info.plist").is_symlink() or (entry / ".git").exists()):
            continue
        metadata = safe_plist(entry / "info.plist")
        workspace = metadata.get("WorkspacePath")
        last_accessed = metadata.get("LastAccessedDate")
        evidence = []
        age = days_unchanged(
            entry,
            last_accessed if isinstance(last_accessed, dt.datetime) else None,
        )
        if last_accessed:
            evidence.append(f"Last accessed: {last_accessed}")
        if age is not None:
            evidence.append(f"Unchanged for {age} days.")

        recognized = recognizable_product(entry, workspace)
        if custom and (not recognized or entry.stat().st_uid != os.getuid()
                       or (entry / "info.plist").lstat().st_uid != os.getuid()):
            continue
        if isinstance(workspace, str) and Path(workspace).is_absolute():
            workspace_path = Path(workspace).expanduser()
            evidence.append(f"Recorded workspace: {workspace}")
            if not workspace_path.exists():
                candidates.append(
                    candidate_for_path(
                        candidate_id=f"derived-missing:{namespace}{entry.name}",
                        xcode_owner=workspace,
                        category="DerivedData",
                        label=f"DerivedData for missing workspace: {entry.name}",
                        path=entry,
                        risk="destructive" if custom else "regenerable",
                        action="trash-path",
                        reason=PolicyMessages.CUSTOM_DERIVED_REASON if custom else "The recorded workspace no longer exists.",
                        evidence=evidence,
                        regeneration_cost="Rebuild and package resolution if the project returns.",
                    )
                )
                continue
            if recognized:
                candidates.append(candidate_for_path(
                    candidate_id=f"derived-project:{namespace}{entry.name}",
                    xcode_owner=workspace,
                    category=PolicyMessages.DERIVED_DATA,
                    label=PolicyMessages.PROJECT_DERIVED_LABEL.format(project=workspace_path.stem),
                    path=entry, risk="destructive", action="trash-path",
                    reason=PolicyMessages.PROJECT_DERIVED_REASON, evidence=evidence,
                    regeneration_cost=PolicyMessages.PROJECT_DERIVED_COST))
                continue

        if not metadata and entry.name not in {
            "ModuleCache.noindex",
            "SDKExplicitPrecompiledModules",
            "SDKStatCaches.noindex",
            "SymbolCache.noindex",
            "CompilationCache.noindex",
        }:
            children = {child.name for child in entry.iterdir()}
            if children and children.issubset({"SourcePackages", "Logs"}):
                package_age = days_unchanged(entry)
                package_evidence = [f"Contents: {', '.join(sorted(children))}"]
                if package_age is not None:
                    package_evidence.append(f"Unchanged for {package_age} days.")
                candidates.append(
                    candidate_for_path(
                        candidate_id=f"derived-packages-only:{entry.name}",
                        category="DerivedData",
                        label=f"Metadata-free package cache: {entry.name}",
                        path=entry,
                        risk="regenerable",
                        action="trash-path",
                        reason="No Xcode workspace metadata or build products were found.",
                        evidence=package_evidence,
                        regeneration_cost="Dependencies must be resolved or downloaded again.",
                    )
                )

    return candidates


def inspect_documentation(home: Path) -> list[Candidate]:
    root = home / versioned_storage.DOCUMENTATION
    return [
        candidate_for_path(
            candidate_id=f"documentation:{entry.relative_to(root)}",
            category=PolicyMessages.DOCUMENTATION_CACHE,
            label=PolicyMessages.DOCUMENTATION_OLDER.format(name=entry.relative_to(root)),
            path=entry,
            risk="regenerable",
            action="trash-path",
            reason=PolicyMessages.DOCUMENTATION_REASON.format(newest=newest),
            evidence=[PolicyMessages.DOCUMENTATION_NEWEST.format(newest=newest)],
            regeneration_cost=PolicyMessages.DOCUMENTATION_COST,
        )
        for entry, newest in versioned_storage.documentation(home).items()
    ]


def simctl_json(arguments: list[str], *, device_set: str | None = None) -> dict[str, Any]:
    command = ["/usr/bin/xcrun", "simctl"]
    if device_set:
        command.extend(["--set", device_set])
    result = run([*command, *arguments], timeout=60)
    if result.returncode != 0:
        return {}
    try:
        value = json.loads(result.stdout)
        return value if isinstance(value, dict) else {}
    except json.JSONDecodeError:
        return {}


def inspect_simulators(home: Path) -> list[Candidate]:
    candidates: list[Candidate] = []
    for device_set in (None, "previews"):
        payload = simctl_json(
            ["list", "--json", "devices"],
            device_set=device_set,
        )
        devices = payload.get("devices", {})
        if not isinstance(devices, dict):
            continue
        device_root = home / "Library/Developer/CoreSimulator/Devices"
        for runtime, entries in devices.items():
            if not isinstance(entries, list):
                continue
            for item in entries:
                if not isinstance(item, dict) or item.get("isAvailable", True):
                    continue
                udid = item.get("udid")
                if not isinstance(udid, str):
                    continue
                reported_path = item.get("dataPath")
                path = (
                    Path(reported_path)
                    if isinstance(reported_path, str)
                    else device_root / udid
                )
                set_label = "SwiftUI Previews" if device_set else "default"
                candidates.append(
                    candidate_for_path(
                        candidate_id=f"simulator-unavailable:{device_set or 'default'}:{udid}",
                        category="Unavailable simulator",
                        label=f"{item.get('name', 'Simulator')} ({runtime.rsplit('.', 1)[-1]})",
                        path=path,
                        risk="destructive",
                        action="simctl-delete-device",
                        reason="The device runtime is unavailable, so this simulator cannot boot.",
                        evidence=[
                            f"UDID: {udid}",
                            f"Device set: {set_label}",
                            f"State: {item.get('state', 'Unknown')}",
                            f"Runtime: {runtime}",
                        ],
                        regeneration_cost="Installed apps, app data, keychain, and settings are permanently lost.",
                        identifier=udid,
                        device_set=device_set,
                    )
                )
    return candidates


def runtime_inventory() -> list[dict[str, Any]]:
    """Installed runtimes from `simctl runtime list -j`, keyed entries flattened."""
    payload = simctl_json(["runtime", "list", "-j"])
    runtimes: list[dict[str, Any]] = []
    for uuid, entry in payload.items():
        if not isinstance(entry, dict):
            continue
        entry = dict(entry)
        entry.setdefault("identifier", uuid)
        runtimes.append(entry)
    return runtimes


CHOSEN_RUNTIME_LINE = re.compile(r"Chosen Runtime:\s*(.+)")
CHOSEN_RUNTIME_BUILD = re.compile(r"\([\d.]+\s*-\s*(\S+)\)")
SDK_VERSION_LINE = re.compile(r"SDK Version:\s*(\S+)")
PLATFORM_LINE = re.compile(r"Platform:\s*(\S+)")


def platform_fragment(identifier: str) -> str:
    """Normalize SDK and simulator platform identifiers to a comparable stem."""
    name = identifier.rsplit(".", 1)[-1].lower()
    for suffix in ("simulator", "os"):
        name = name.removesuffix(suffix)
    return name


def sdk_runtime_matches(installations: list[dict[str, Any]]) -> list[dict[str, str]]:
    """SDK-to-runtime resolutions from `simctl runtime match list` per installed Xcode.

    The `Chosen Runtime` line has two formats: `<name> (<version> - <build>) - <id>`
    when an installed runtime matched, or a bare build when only the SDK default
    applies. Both carry evidence, so return structured entries instead of raw builds.
    """
    matches: list[dict[str, str]] = []
    for item in installations:
        developer_dir = Path(item["path"]) / "Contents/Developer"
        if not developer_dir.is_dir():
            return []
        result = run(
            ["/usr/bin/xcrun", "simctl", "runtime", "match", "list"],
            timeout=60,
            env={**os.environ, "DEVELOPER_DIR": str(developer_dir)},
        )
        if result.returncode != 0:
            return []
        prior_count = len(matches)
        sdk_version = ""
        platform = ""
        for line in result.stdout.splitlines():
            if version_match := SDK_VERSION_LINE.search(line):
                sdk_version = version_match.group(1)
                continue
            if platform_match := PLATFORM_LINE.search(line):
                platform = platform_match.group(1)
                continue
            chosen_match = CHOSEN_RUNTIME_LINE.search(line)
            if not chosen_match:
                continue
            chosen = chosen_match.group(1).strip()
            build_match = CHOSEN_RUNTIME_BUILD.search(chosen)
            build = build_match.group(1) if build_match else chosen
            if build and build != "(null)":
                matches.append(
                    {
                        "platform": platform_fragment(platform),
                        "sdk_version": sdk_version,
                        "build": build,
                    }
                )
        if len(matches) == prior_count:
            return []
    return matches


def version_tuple(version: str) -> tuple[int, ...]:
    return tuple(int(piece) for piece in re.findall(r"\d+", version)) or (0,)


def inspect_runtimes(
    runtimes: list[dict[str, Any]],
    installations: list[dict[str, Any]],
) -> list[Candidate]:
    matches = sdk_runtime_matches(installations)
    installed_builds = {str(runtime.get("build", "")) for runtime in runtimes}
    resolved_builds = {
        entry["build"] for entry in matches if entry["build"] in installed_builds
    }
    # When an SDK's chosen build matches no installed runtime, `simctl` fell
    # back to the SDK default. The SDK still needs a runtime of that platform
    # and marketing version, so protect all matching runtimes conservatively.
    unresolved_platform_versions = {
        (entry["platform"], version_tuple(entry["sdk_version"])[:2])
        for entry in matches
        if entry["build"] not in installed_builds
    }

    candidates: list[Candidate] = []
    for runtime in runtimes:
        identifier = runtime.get("identifier")
        if not isinstance(identifier, str):
            continue
        platform = str(runtime.get("platformIdentifier", "unknown"))
        version = str(runtime.get("version", "0"))
        build = str(runtime.get("build", ""))
        size = runtime.get("sizeBytes")
        size = size if isinstance(size, int) else 0
        deletable = bool(runtime.get("deletable", False))
        chosen = build in resolved_builds
        version_protected = (
            platform_fragment(platform),
            version_tuple(version)[:2],
        ) in unresolved_platform_versions

        siblings = [
            other
            for other in runtimes
            if other is not runtime
            and other.get("platformIdentifier") == platform
        ]
        newer_version = next(
            (
                other
                for other in siblings
                if version_tuple(str(other.get("version", "0"))) > version_tuple(version)
            ),
            None,
        )
        chosen_sibling_same_version = next(
            (
                other
                for other in siblings
                if str(other.get("version", "")) == version
                and str(other.get("build", "")) in resolved_builds
                and str(other.get("build", "")) != build
            ),
            None,
        )

        evidence = [
            f"Runtime: {runtime.get('runtimeIdentifier', identifier)}",
            f"Version: {version} ({build})",
            f"Platform: {platform}",
            f"Last used: {runtime.get('lastUsedAt', 'unknown')}",
            f"Deletable via simctl: {deletable}",
        ]

        # A runtime is stale only with positive evidence: no installed SDK
        # chooses it or needs its platform version, and either a newer version
        # exists for the platform or a same-version sibling (the newer beta
        # case) is the one SDKs resolve to.
        stale = (
            deletable
            and matches
            and not chosen
            and not version_protected
            and (newer_version is not None or chosen_sibling_same_version is not None)
        )
        if stale:
            superseder = chosen_sibling_same_version or newer_version
            evidence.append(
                "Superseded by "
                f"{superseder.get('version', '?')} ({superseder.get('build', '?')}) "
                "on the same platform."
            )
            evidence.append("No installed Xcode SDK resolves to this runtime build.")
            candidates.append(
                Candidate(
                    id=f"runtime-stale:{identifier}",
                    category="Stale simulator runtime",
                    label=f"{platform.rsplit('.', 1)[-1]} {version} ({build})",
                    path=None,
                    bytes=size,
                    risk="destructive",
                    action="simctl-runtime-delete",
                    reason="No installed Xcode SDK uses this runtime and a newer one is installed.",
                    evidence=evidence,
                    regeneration_cost=(
                        "Devices on this runtime stop booting, and restoring it "
                        "requires a multi-gigabyte download."
                    ),
                    identifier=identifier,
                )
            )
            continue

        if chosen:
            evidence.append("Chosen by an installed Xcode SDK.")
        elif version_protected:
            evidence.append(
                "An installed SDK targets this platform version without an exact "
                "runtime build match; protected conservatively."
            )
        elif not matches:
            evidence.append("SDK match information unavailable; treating as in use.")
        candidates.append(
            Candidate(
                id=f"runtime:{identifier}",
                category="Simulator runtime",
                label=f"{platform.rsplit('.', 1)[-1]} {version} ({build})",
                path=None,
                bytes=size,
                risk="preserve",
                action="report-only",
                reason="An installed Xcode SDK may rely on this runtime.",
                evidence=evidence,
                regeneration_cost="The platform runtime must be downloaded again before compatible simulators can boot.",
                identifier=identifier,
            )
        )
    return candidates


def inspect_orphan_runtime_volumes(runtimes: list[dict[str, Any]]) -> list[Candidate]:
    volumes = Path("/Library/Developer/CoreSimulator/Volumes")
    if not volumes.is_dir():
        return []
    known_mounts = {
        str(runtime.get("mountPath", ""))
        for runtime in runtimes
    }
    candidates: list[Candidate] = []
    for entry in sorted(volumes.iterdir()):
        if not entry.is_dir():
            continue
        if str(entry) in known_mounts:
            continue
        candidates.append(
            Candidate(
                id=f"runtime-orphan-volume:{entry.name}",
                category="Orphan runtime volume",
                label=entry.name,
                path=str(entry),
                bytes=directory_size(entry),
                risk="preserve",
                action="report-only",
                reason="This mounted runtime volume is not reported by `simctl runtime list`.",
                evidence=[
                    "Run `xcrun simctl runtime scan-and-mount`, then delete the runtime by UUID.",
                    "Never unmount or remove runtime volumes manually.",
                ],
                regeneration_cost="Recovered runtimes may be deletable through simctl afterwards.",
            )
        )
    return candidates


def inspect_dyld_caches(home: Path, runtimes: list[dict[str, Any]]) -> list[Candidate]:
    root = home / "Library/Developer/CoreSimulator/Caches/dyld"
    if not root.is_dir():
        return []
    installed = {
        f"{runtime.get('runtimeIdentifier', '')}.{runtime.get('build', '')}"
        for runtime in runtimes
    }
    candidates: list[Candidate] = []
    for host_dir in sorted(root.iterdir()):
        if not host_dir.is_dir():
            continue
        for cache in sorted(host_dir.iterdir()):
            if not cache.is_dir() or not cache.name.startswith("com.apple.CoreSimulator.SimRuntime."):
                continue
            if cache.name in installed:
                continue
            candidates.append(
                candidate_for_path(
                    candidate_id=f"dyld-cache:{host_dir.name}:{cache.name}",
                    category="Simulator dyld cache",
                    label=cache.name,
                    path=cache,
                    risk="regenerable",
                    action="trash-path",
                    reason="No installed runtime matches this cached dyld image.",
                    evidence=[f"Installed runtimes do not include {cache.name}."],
                    regeneration_cost="Caches rebuild automatically when a matching runtime boots.",
                )
            )
    return candidates


DEVELOPER_ASSET_KEYWORDS = (
    "MetalToolchain",
    "DeveloperDocumentation",
    "DeveloperTools",
    "CoreDevice",
)


def inspect_managed_components() -> list[Candidate]:
    assets_root = Path("/System/Library/AssetsV2")
    if not assets_root.is_dir():
        return []
    candidates: list[Candidate] = []
    for entry in sorted(assets_root.glob("com_apple_MobileAsset_*")):
        if not entry.is_dir() or "SimulatorRuntime" in entry.name:
            continue
        if not any(keyword in entry.name for keyword in DEVELOPER_ASSET_KEYWORDS):
            continue
        component = entry.name.removeprefix("com_apple_MobileAsset_")
        candidates.append(
            Candidate(
                id=f"managed-component:{component}",
                category="Xcode-managed component",
                label=component,
                path=str(entry),
                bytes=directory_size(entry),
                risk="preserve",
                action="report-only",
                reason="Managed by Xcode and macOS asset services.",
                evidence=["Remove through Xcode Settings → Components, never from disk."],
                regeneration_cost="Xcode redownloads components on demand.",
            )
        )
    return candidates


def installed_xcodes(applications: Path) -> list[dict[str, Any]]:
    results: list[dict[str, Any]] = []
    paths = set(applications.glob("Xcode*.app"))
    spotlight = run(
        [
            "/usr/bin/mdfind",
            "kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'",
        ],
        timeout=60,
    )
    if spotlight.returncode == 0:
        paths.update(
            Path(line)
            for line in spotlight.stdout.splitlines()
            if line.endswith(".app") and Path(line).is_dir()
        )
    for path in sorted(paths):
        info = safe_plist(path / "Contents/Info.plist")
        if info.get("CFBundleIdentifier") != "com.apple.dt.Xcode":
            continue
        version = info.get("CFBundleShortVersionString")
        build = info.get("ProductBuildVersion") or info.get("DTXcodeBuild")
        mdls = run(
            [
                "/usr/bin/mdls",
                "-raw",
                "-name",
                "kMDItemLastUsedDate",
                str(path),
            ]
        )
        last_used = mdls.stdout.strip() if mdls.returncode == 0 else "(unknown)"
        results.append(
            {
                "path": path,
                "version": str(version) if version else None,
                "build": str(build) if build else None,
                "last_used": last_used,
                "bytes": directory_size(path),
            }
        )
    return results


def selected_xcode() -> str | None:
    result = run(["/usr/bin/xcode-select", "--print-path"])
    if result.returncode != 0:
        return None
    developer = Path(result.stdout.strip())
    return str(developer.parent.parent) if developer.name == "Developer" else str(developer)


def discover_installers(home: Path) -> set[Path]:
    found: set[Path] = set()
    query = (
        "(kMDItemFSName == 'Xcode*.xip'cd || "
        "kMDItemFSName == 'Xcode*.dmg'cd || "
        "kMDItemFSName == 'Xcode*.zip'cd)"
    )
    spotlight = run(["/usr/bin/mdfind", query], timeout=60)
    if spotlight.returncode == 0:
        for line in spotlight.stdout.splitlines():
            path = Path(line)
            if path.is_file():
                found.add(path)
        return found

    # Spotlight can be disabled, but opening cloud-backed Downloads/Desktop
    # directly can block indefinitely. Keep the fallback bounded in a child
    # process so one slow folder cannot stall the entire app scan.
    for root in (home / "Downloads", home / "Desktop"):
        for pattern in ("Xcode*.xip", "Xcode*.dmg", "Xcode*.zip"):
            try:
                fallback = run(
                    [
                        "/usr/bin/find",
                        str(root),
                        "-maxdepth",
                        "1",
                        "-type",
                        "f",
                        "-name",
                        pattern,
                    ],
                    timeout=5,
                )
            except (OSError, subprocess.TimeoutExpired):
                continue
            if fallback.returncode == 0:
                found.update(
                    Path(line)
                    for line in fallback.stdout.splitlines()
                    if Path(line).is_file()
                )
    return found


def inspect_xcodes(
    home: Path,
    applications: Path,
    installations: list[dict[str, Any]] | None = None,
) -> list[Candidate]:
    if installations is None:
        installations = installed_xcodes(applications)
    selected = selected_xcode()
    candidates: list[Candidate] = []
    versions = {item["version"] for item in installations if item["version"]}

    for installer in sorted(discover_installers(home)):
        match = XCODE_INSTALLER_PATTERN.search(installer.name)
        parsed_version = match.group("version") if match else None
        evidence = [f"Installer filename: {installer.name}"]
        exact_match = parsed_version in versions if parsed_version else False
        if exact_match:
            evidence.append(f"Matching installed Xcode version: {parsed_version}")
        else:
            evidence.append("No exact installed version could be proven from the filename.")
        size = installer.stat().st_size
        candidates.append(
            Candidate(
                id=f"xcode-installer:{installer.name}:{installer.stat().st_ino}",
                category="Xcode installer",
                label=installer.name,
                path=str(installer.resolve()),
                bytes=size,
                risk="destructive" if exact_match else "preserve",
                action="trash-path" if exact_match else "report-only",
                reason=(
                    "An Xcode with the same parsed version is installed."
                    if exact_match
                    else "Installer identity could not be matched confidently."
                ),
                evidence=evidence,
                regeneration_cost="Offline reinstall is lost; the installer may be hard to download later.",
                fingerprint=fingerprint(installer, size),
            )
        )

    newest_stable = max(
        (
            item
            for item in installations
            if item["version"] and "beta" not in item["path"].name.lower()
        ),
        key=lambda item: tuple(int(piece) for piece in re.findall(r"\d+", item["version"])),
        default=None,
    )
    for item in installations:
        path = item["path"]
        evidence = [
            f"Version: {item['version'] or 'unknown'}",
            f"Build: {item['build'] or 'unknown'}",
            f"Spotlight last used: {item['last_used']}",
        ]
        if str(path.resolve()) == str(Path(selected).resolve()) if selected else False:
            evidence.append("Protected: selected by xcode-select.")
            action = "report-only"
            reason = "This is the active command-line Xcode."
        elif newest_stable and path != newest_stable["path"] and "beta" not in path.name.lower():
            evidence.append(f"Newer stable installation: {newest_stable['path'].name}")
            action = "report-only"
            reason = "Potentially superseded, but command-line or project-specific use cannot be ruled out."
        else:
            continue
        candidates.append(
            Candidate(
                id=f"xcode-app:{path.name}",
                category="Installed Xcode",
                label=path.name,
                path=str(path.resolve()),
                bytes=item["bytes"],
                risk="preserve",
                action=action,
                reason=reason,
                evidence=evidence,
                regeneration_cost="SDKs and toolchains may be unavailable until this exact Xcode is reinstalled.",
                fingerprint=fingerprint(path, item["bytes"]),
            )
        )
    return candidates


def archive_distribution_summary(info: dict[str, Any]) -> str | None:
    """Human-readable summary of the archive's Organizer distribution history."""
    distributions = info.get("Distributions")
    if not isinstance(distributions, list) or not distributions:
        return None
    summaries: list[str] = []
    for entry in distributions:
        if not isinstance(entry, dict):
            continue
        destination = entry.get("uploadDestination") or entry.get("destination", "unknown")
        event = entry.get("uploadEvent") or entry.get("exportEvent") or {}
        date = event.get("date", "") if isinstance(event, dict) else ""
        summaries.append(f"{destination} {date}".strip())
    return "; ".join(summaries) if summaries else "recorded"


def inspect_archives(home: Path, root: Path | None = None, only: Path | None = None) -> list[Candidate]:
    default = home / "Library/Developer/Xcode/Archives"
    root = root or default
    namespace = root_key(root) + ":" if root != default else ""
    if not root.is_dir() or root != root.resolve(strict=False):
        return []

    entries: list[dict[str, Any]] = []
    dated = (day for day in sorted(root.iterdir()) if not day.is_symlink() and day.is_dir()
             and (root == default or re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", day.name)))
    for archive in (a for day in dated for a in sorted(day.glob("*.xcarchive"))):
        if (not archive.is_dir() or archive != archive.resolve(strict=False)
                or (archive / "Info.plist").is_symlink()):
            continue
        info = safe_plist(archive / "Info.plist")
        properties = info.get("ApplicationProperties", {})
        if not isinstance(properties, dict):
            properties = {}
        creation = info.get("CreationDate")
        entries.append(
            {
                "path": archive,
                "app_key": properties.get("CFBundleIdentifier")
                or str(info.get("Name", archive.stem)),
                "name": str(info.get("Name", archive.stem)),
                "version": str(properties.get("CFBundleShortVersionString", "?")),
                "build": str(properties.get("CFBundleVersion", "?")),
                "creation": creation if isinstance(creation, dt.datetime) else None,
                "distribution": archive_distribution_summary(info),
                "identified": bool(archive_identity(info)) and not (archive / ".git").exists()
                and (root == default or all(p.lstat().st_uid == os.getuid() for p in
                                            (archive.parent, archive, archive / "Info.plist"))
                     and (archive / "Products").is_dir() and not (archive / "Products").is_symlink()),
            }
        )

    newest_by_app: dict[str, dict[str, Any]] = {}
    for entry in entries:
        if not entry["identified"]:
            continue
        current = newest_by_app.get(entry["app_key"])
        if current is None or archive_rank(entry) > archive_rank(current):
            newest_by_app[entry["app_key"]] = entry

    candidates: list[Candidate] = []
    for entry in entries:
        archive = entry["path"]
        if only is not None and archive != only:
            continue
        label = f"{entry['name']} {entry['version']} ({entry['build']})"
        key = f"{namespace}{archive.parent.name}:{archive.name}"
        if not entry["identified"]:
            candidates.append(candidate_for_path(
                candidate_id=f"archive:{key}", category="Archive", label=label, path=archive,
                risk="preserve", action="report-only", reason=PolicyMessages.ARCHIVE_UNCERTAIN,
                evidence=[], regeneration_cost=PolicyMessages.ARCHIVE_SYMBOL_COST))
            continue
        newest = newest_by_app[entry["app_key"]]
        superseded = archive_rank(entry) < archive_rank(newest)
        evidence = [f"Archive: {archive.name}"]
        if entry["creation"]:
            evidence.append(f"Archived: {entry['creation']:%Y-%m-%d}")

        if entry["distribution"]:
            evidence.append(f"Distributed: {entry['distribution']}")
            if superseded:
                evidence.append(
                    f"A newer archive exists ({newest['version']} ({newest['build']}))."
                )
            candidates.append(
                candidate_for_path(
                    candidate_id=f"archive:{key}",
                    category="Archive",
                    label=label,
                    path=archive,
                    risk="preserve",
                    action="report-only",
                    reason="This build was uploaded or exported; its dSYMs may be needed for crash symbolication.",
                    evidence=evidence,
                    regeneration_cost="Irreplaceable for a distributed build unless an immutable backup exists.",
                )
            )
            continue

        evidence.append(PolicyMessages.NO_LOCAL_DISTRIBUTION)
        if superseded:
            evidence.append(
                f"Superseded by {newest['version']} ({newest['build']})"
                + (
                    f" archived {newest['creation']:%Y-%m-%d}."
                    if newest["creation"]
                    else "."
                )
            )
            candidates.append(
                candidate_for_path(
                    candidate_id=f"archive-orphan:{key}",
                    xcode_owner=json.dumps([entry["app_key"], entry["version"], entry["build"]]),
                    category="Orphan archive",
                    label=label,
                    path=archive,
                    risk="destructive",
                    action="trash-path",
                    reason=PolicyMessages.ARCHIVE_SUPERSEDED,
                    evidence=evidence,
                    regeneration_cost=PolicyMessages.ARCHIVE_SYMBOL_COST,
                )
            )
            continue

        candidates.append(
            candidate_for_path(
                candidate_id=f"archive:{key}",
                category="Archive",
                label=label,
                path=archive,
                risk="preserve",
                action="report-only",
                reason=PolicyMessages.KEEP_NEWEST_ARCHIVE,
                evidence=evidence,
                regeneration_cost="Irreplaceable if a distribution is still planned from this exact build.",
            )
        )
    return candidates


def inspect_device_support(home: Path, model_names: dict[str, str] | None = None) -> list[Candidate]:
    candidates: list[Candidate] = []
    names = device_support_model_names() if model_names is None else model_names
    for platform in versioned_storage.PLATFORMS:
        for entry, release in versioned_storage.device_support(home, platform).items():
            label = device_support_label(platform, entry.name, names)
            model_evidence = ([PolicyMessages.DEVICE_MODEL_IDENTIFIER.format(model=release.model)]
                              if release.model else [])
            if not release.old:
                candidates.append(
                    candidate_for_path(
                        candidate_id=f"device-support:{platform}:{entry.name}",
                        category=PolicyMessages.DEVICE_SUPPORT,
                        label=label,
                        path=entry,
                        risk="preserve",
                        action="report-only",
                        reason=(
                            PolicyMessages.DEVICE_SUPPORT_UNKNOWN if release.version is None
                            else PolicyMessages.DEVICE_SUPPORT_NEWEST if release.version == release.newest
                            else PolicyMessages.DEVICE_SUPPORT_PROTECTED
                        ),
                        evidence=[PolicyMessages.DEVICE_SUPPORT_RETAINED, *model_evidence],
                        regeneration_cost=PolicyMessages.DEVICE_SUPPORT_RECONNECT,
                    )
                )
                continue
            candidates.append(
                candidate_for_path(
                    candidate_id=f"device-support:{platform}:{entry.name}",
                    category=PolicyMessages.DEVICE_SUPPORT,
                    label=label,
                    path=entry,
                    risk="destructive",
                    action="trash-path",
                    reason=PolicyMessages.DEVICE_SUPPORT_OLDER,
                    evidence=[
                        PolicyMessages.DEVICE_SUPPORT_LATEST_VERSION.format(version='.'.join(map(str, release.newest))),
                        PolicyMessages.DEVICE_SUPPORT_SYMBOLS,
                        *model_evidence,
                    ],
                    regeneration_cost=PolicyMessages.DEVICE_SUPPORT_COST,
                )
            )
    return candidates


def current_xcode_versions() -> set[tuple[int, ...]]:
    """Protect both xcode-select's choice and a DEVELOPER_DIR override, or fail closed."""
    try:
        env = os.environ.copy()
        override = env.pop("DEVELOPER_DIR", None)
        selected = run(["/usr/bin/xcode-select", "--print-path"], env=env)
        if selected.returncode or not selected.stdout.strip():
            return set()
        choices = {Path(selected.stdout.strip())}
        if override:
            choices.add(Path(override))
        versions = set()
        for path in choices:
            choice = path.parent.parent if path.name == "Developer" else path
            info = safe_plist(choice / "Contents/Info.plist")
            value = info.get("CFBundleShortVersionString")
            if info.get("CFBundleIdentifier") != "com.apple.dt.Xcode" or not isinstance(value, str):
                return set()
            version = versioned_storage.numeric_version(value)
            if not version:
                return set()
            versions.add(version)
        return versions
    except (OSError, ValueError, ExpatError, subprocess.TimeoutExpired):
        return set()


def inspect_logs(home: Path) -> list[Candidate]:
    candidates: list[Candidate] = []
    path = home / "Library/Logs/CoreSimulator"
    if path.is_dir() and path == path.resolve():
        candidates.append(
            candidate_for_path(
                candidate_id="logs:coresimulator-logs",
                category=PolicyMessages.DIAGNOSTIC_LOGS,
                label=PolicyMessages.DIAGNOSTIC_CORESIMULATOR,
                path=path,
                risk="regenerable",
                action="trash-path",
                reason=PolicyMessages.DIAGNOSTIC_REASON,
                evidence=[PolicyMessages.DIAGNOSTIC_KEEP],
                regeneration_cost=PolicyMessages.DIAGNOSTIC_COST,
            )
        )
    log_root = home / versioned_storage.DEVICE_LOGS
    if log_root.is_dir() and not log_root.is_symlink():
        for path, history in versioned_storage.device_logs(home, current_xcode_versions()).items():
            candidates.append(candidate_for_path(
                candidate_id=f"logs:ios-device-logs:{path.name}", category=PolicyMessages.DIAGNOSTIC_LOGS,
                label=path.name, path=path, risk="destructive" if history.old else "preserve",
                action="trash-path" if history.old else "report-only",
                reason=PolicyMessages.DEVICE_LOG_OLD if history.old else PolicyMessages.DEVICE_LOG_RETAIN,
                evidence=([PolicyMessages.DEVICE_LOG_NEWEST.format(newest=history.newest)] if history.newest else []),
                regeneration_cost=PolicyMessages.DEVICE_LOG_COST,
            ))
    return candidates


def inspect_xctest_devices(home: Path) -> list[Candidate]:
    root = home / "Library/Developer/XCTestDevices"
    if not root.is_dir():
        return []
    return [
        candidate_for_path(
            candidate_id="xctest-devices",
            category="XCTest devices",
            label="Cloned simulators from test runs",
            path=root,
            risk="regenerable",
            action="trash-path",
            reason="Test-run simulator clones are recreated on the next test run.",
            evidence=["Skip while a test run is in progress."],
            regeneration_cost="The next parallel test run re-clones its simulators.",
        )
    ]


def inspect_legacy_docsets(home: Path) -> list[Candidate]:
    root = home / "Library/Developer/Shared/Documentation/DocSets"
    if not root.is_dir():
        return []
    return [
        candidate_for_path(
            candidate_id=f"docset:{entry.name}",
            category="Legacy DocSet",
            label=entry.name,
            path=entry,
            risk="preserve",
            action="report-only",
            reason="The scan cannot distinguish custom or irreplaceable offline documentation from downloadable DocSets.",
            evidence=["Kept for offline documentation and custom content."],
            regeneration_cost="Old DocSets may be impossible to download again.",
        )
        for entry in sorted(root.iterdir())
        if entry.is_dir() and not entry.is_symlink()
    ]


def inspect_cocoapods(home: Path) -> list[Candidate]:
    root = home / "Library/Caches/CocoaPods"
    if not root.is_dir():
        return []
    return [
        candidate_for_path(
            candidate_id="cocoapods:cache",
            category="CocoaPods cache",
            label="CocoaPods download cache",
            path=root,
            risk="regenerable",
            action="trash-path",
            reason="Pod downloads are re-fetched by `pod install` when needed.",
            evidence=["Project Pods/ directories are untouched."],
            regeneration_cost="Pods must be downloaded again on the next install.",
        )
    ]


def completed_artifact_candidates(
    *,
    root: Path,
    provider_id: str,
    provider_name: str,
    workspace_name: str,
    artifact_suffix: str,
    category: str,
    id_component: str,
    risk: str,
    reason: str,
    regeneration_cost: str,
    keep_latest: int = 0,
    minimum_age_hours: int = 1,
    maximum_bytes: int | None = None,
    excluded_paths: list[str] | None = None,
    completed_moves: dict[str, tuple[int, int]] | None = None,
    keeping: dict[str, str] | None = None,
) -> list[Candidate]:
    if not root.is_dir() or root.is_symlink():
        return []

    artifacts = sorted(
        path
        for path in root.iterdir()
        if path.is_dir() and not path.is_symlink() and path.name.endswith(artifact_suffix)
    )
    completed: list[tuple[Path, int]] = []
    for artifact in artifacts:
        marker = Path(str(artifact) + COMPLETION_SUFFIX)
        age = seconds_unchanged(marker)
        artifact_age = seconds_unchanged(artifact)
        if marker.is_file() and not marker.is_symlink() and age is not None and artifact_age is not None:
            completed.append((artifact, min(age, artifact_age)))

    # Protect the newest completed bundles even if they are already old. Never
    # count incomplete artifacts toward the number of retained usable bundles.
    completed.sort(key=lambda pair: (pair[1], pair[0].name))
    exclusions = excluded_paths or []
    if _AUDIT_ISSUES.get() is not None:
        protections = {
            "incomplete": len(artifacts) - len(completed),
            "retained": len(completed[:max(0, keep_latest)]),
            "recent": sum(age < max(MIN_COMPLETED_ARTIFACT_AGE_SECONDS, minimum_age_hours * 3600)
                          for _, age in completed[max(0, keep_latest):]),
            "excluded": sum(path_is_excluded(str(path), exclusions) for path, _ in completed),
        }
        for kind, count in protections.items():
            if count:
                add_issue(kind, "bundles", f"{provider_name}: {workspace_name}", str(root),
                          PolicyMessages.BUNDLE_PROTECTION.format(count=count, kind=getattr(PolicyMessages, kind.upper())),
                          workspace_id=f"{provider_id}:{workspace_name}")
    eligible = [
        pair for pair in completed[max(0, keep_latest):]
        if pair[1] >= max(MIN_COMPLETED_ARTIFACT_AGE_SECONDS, minimum_age_hours * 3600)
        and not path_is_excluded(str(pair[0]), exclusions)
    ]
    # Explanations only, never an input to apply. Reuse this exact inventory;
    # do not walk the workspace again or infer safety from a folder name.
    if keeping is not None:
        keeping.update((artifact.name, "incomplete") for artifact in artifacts)
        for index, (artifact, age) in enumerate(completed):
            keeping[artifact.name] = (
                "excluded" if path_is_excluded(str(artifact), exclusions) else
                "retained" if index < keep_latest else
                "recent" if age < max(MIN_COMPLETED_ARTIFACT_AGE_SECONDS, minimum_age_hours * 3600)
                else "unverified"
            )

    if not eligible:
        return []

    known_names = {path.name for path in artifacts} | {path.name + COMPLETION_SUFFIX for path in artifacts}
    if (maximum_bytes is None and not path_is_excluded(str(root), exclusions)
            and len(eligible) == len(artifacts)
            and all(path.name in known_names for path in root.iterdir())):
        oldest_age = max(age for _, age in eligible)
        newest_age = min(age for _, age in eligible)
        return [
            candidate_for_path(
                candidate_id=f"{provider_id}:{id_component}:{workspace_name}",
                category=category,
                label=f"{category}: {workspace_name}",
                path=root,
                risk=risk,
                action="trash-path",
                reason=reason,
                evidence=[
                    PolicyMessages.COMPLETED_COUNT.format(count=len(eligible)),
                    PolicyMessages.AGE_RANGE.format(newest=newest_age // 3600, oldest=oldest_age // 3600),
                    PolicyMessages.NO_YOUNGER_SIBLINGS.format(hours=minimum_age_hours),
                ],
                regeneration_cost=regeneration_cost,
            )
        ]

    measured_artifacts: dict[Path, int] = {}
    if maximum_bytes is not None:
        total = directory_measurement(root)
        if total is None:
            return []
        for artifact, _ in eligible:
            measured = directory_measurement(artifact)
            if measured is None:
                return []
            measured_artifacts[artifact] = measured
        # Reconstitute only successful moves from this exact approved batch for
        # budget accounting. Current age/count/completion protections above are
        # still mandatory. This keeps arbitrary approved move ordering safe
        # without inventing replacement candidates after an earlier move.
        ranked = [(artifact, age, measured_artifacts[artifact], False) for artifact, age in eligible]
        for moved_path, (moved_bytes, completed_ns) in (completed_moves or {}).items():
            moved = Path(moved_path)
            if moved.parent == root and not moved.exists():
                moved_age = max(0, (time.time_ns() - completed_ns) // 1_000_000_000)
                ranked.append((moved, moved_age, moved_bytes, True))
                total += moved_bytes
        selected: list[tuple[Path, int]] = []
        for artifact, age, size, already_moved in sorted(ranked, key=lambda row: (-row[1], row[0].name)):
            if total <= maximum_bytes:
                break
            total = max(0, total - size)
            if not already_moved:
                selected.append((artifact, age))
        eligible = selected
        if keeping is not None:
            for artifact in measured_artifacts:
                keeping[artifact.name] = "withinBudget"

    candidates: list[Candidate] = []
    for artifact, age in eligible:
        if keeping is not None:
            keeping.pop(artifact.name, None)
        evidence = [
            PolicyMessages.COMPLETION_MARKER,
            PolicyMessages.UNCHANGED_AGE.format(hours=age // 3600),
            PolicyMessages.PROTECTED_SIBLINGS,
            PolicyMessages.RETENTION_DETAIL.format(count=keep_latest, hours=minimum_age_hours),
        ]
        if maximum_bytes is not None:
            evidence.append(PolicyMessages.BUDGET_DETAIL.format(budget=gibibytes(maximum_bytes)))
        candidates.append(
            candidate_for_path(
                candidate_id=f"{provider_id}:{id_component}:{workspace_name}:{artifact.name}",
                category=category,
                label=f"{provider_name} completed artifact: {artifact.name}",
                path=artifact,
                risk=risk,
                action="trash-path",
                reason=reason,
                evidence=evidence,
                regeneration_cost=regeneration_cost,
                measured_size=measured_artifacts.get(artifact),
            )
        )
    return candidates


def inspect_build_mcp(
    home: Path, *, keep_latest: int = 0, minimum_age_hours: int = 1,
    project_policies: dict[str, dict[str, Any]] | None = None,
    excluded_paths: list[str] | None = None,
    workspace_summaries: list[dict[str, Any]] | None = None,
    kept_by_workspace: dict[str, dict[str, str]] | None = None,
) -> list[Candidate]:
    candidates: list[Candidate] = []
    projects = validate_project_policies({} if project_policies is None else project_policies)
    developer_root = home / "Library/Developer"
    for provider_id, provider_name in BUILD_MCP_ROOTS:
        workspaces = developer_root / provider_name / "workspaces"
        if not workspaces.is_dir() or workspaces.is_symlink() or workspaces.parent.is_symlink():
            continue
        for workspace in sorted(workspaces.iterdir()):
            if not workspace.is_dir() or workspace.is_symlink():
                continue
            name = workspace.name
            project_id = f"{provider_id}:{name}"
            effective = projects.get(project_id, {
                "keep_latest": keep_latest, "minimum_age_hours": minimum_age_hours, "maximum_bytes": None,
            })
            derived_data = workspace / "DerivedData"
            if derived_data.is_dir() and not derived_data.is_symlink():
                age = days_unchanged(derived_data)
                evidence = ["Generated build products owned by the MCP workspace."]
                if age is not None:
                    evidence.append(f"Unchanged for {age} days.")
                evidence.append("Open handles are checked again before cleanup.")
                candidates.append(
                    candidate_for_path(
                        candidate_id=f"{provider_id}:derived-data:{name}",
                        category=f"{provider_name} DerivedData",
                        label=f"{provider_name} DerivedData: {name}",
                        path=derived_data,
                        risk="regenerable",
                        action="trash-path",
                        reason="MCP-managed DerivedData is rebuilt by the next build.",
                        evidence=evidence,
                        regeneration_cost="The workspace must rebuild and may resolve packages again.",
                    )
                )

            test_root = workspace / "test-products"
            keeping = {} if kept_by_workspace is not None and effective["maximum_bytes"] is not None else None
            test_candidates = completed_artifact_candidates(
                    root=test_root,
                    provider_id=provider_id,
                    provider_name=provider_name,
                    workspace_name=name,
                    artifact_suffix=".xctestproducts",
                    category=f"{provider_name} test products",
                    id_component="test-products",
                    risk="regenerable",
                    reason="Completed prepared test bundles are regenerated by build-for-testing.",
                    regeneration_cost="The next test must rebuild its test products before running.",
                    keep_latest=effective["keep_latest"],
                    minimum_age_hours=effective["minimum_age_hours"],
                    maximum_bytes=effective["maximum_bytes"],
                    excluded_paths=excluded_paths,
                    keeping=keeping,
                )
            if keeping is not None:
                kept_by_workspace[project_id] = keeping
            candidates.extend(test_candidates)
            if workspace_summaries is not None and not test_root.is_symlink():
                measured = directory_measurement(test_root)
                eligible_bytes = sum(item.bytes for item in test_candidates)
                workspace_summaries.append({
                    "id": project_id, "provider": provider_name, "name": name,
                    "path": str(test_root), "bytes": measured,
                    **effective, "eligible_bytes": eligible_bytes,
                    "remaining_bytes": max(0, measured - eligible_bytes) if measured is not None else None,
                })
            candidates.extend(
                completed_artifact_candidates(
                    root=workspace / "result-bundles",
                    provider_id=provider_id,
                    provider_name=provider_name,
                    workspace_name=name,
                    artifact_suffix=".xcresult",
                    category=f"{provider_name} result bundles",
                    id_component="result-bundles",
                    risk="destructive",
                    reason="Completed test result bundles are no longer needed for execution.",
                    regeneration_cost="Historical diagnostics, attachments, and exact test evidence are lost.",
                )
            )

            logs = workspace / "logs"
            if logs.is_dir() and not logs.is_symlink() and any(logs.iterdir()):
                candidates.append(
                    candidate_for_path(
                        candidate_id=f"{provider_id}:logs:{name}",
                        category=f"{provider_name} logs",
                        label=f"{provider_name} logs: {name}",
                        path=logs,
                        risk="regenerable",
                        action="trash-path",
                        reason="Build and test logs are regenerated by later MCP operations.",
                        evidence=[
                            "Workspace state, locks, and result evidence are outside this candidate.",
                            "Open handles are checked again before cleanup.",
                        ],
                        regeneration_cost="Historical plain-text build and device logs are lost.",
                    )
                )

            evidence_root = workspace / "verification-evidence"
            if evidence_root.is_dir() and not evidence_root.is_symlink():
                candidates.append(
                    candidate_for_path(
                        candidate_id=f"{provider_id}:verification-evidence:{name}",
                        category=f"{provider_name} verification evidence",
                        label=f"Protected verification evidence: {name}",
                        path=evidence_root,
                        risk="preserve",
                        action="report-only",
                        reason="Screenshots and recorded acceptance evidence are user artifacts, not caches.",
                        evidence=["This app never selects verification evidence automatically."],
                        regeneration_cost="The exact historical verification record cannot be reproduced reliably.",
                    )
                )
    return candidates


def inspect_codex_storage(home: Path, codex_running: bool | None = None) -> list[Candidate]:
    candidates: list[Candidate] = []
    if codex_running is None:
        codex_running = codex_is_running()
    cache_specs = (
        (
            "codex:cache:browser",
            "Codex browser cache",
            home / "Library/Caches/Codex",
            "Browser and code caches are downloaded or generated again.",
        ),
        (
            "codex:cache:app",
            "Codex app cache",
            home / "Library/Caches/com.openai.codex",
            "Application caches and update downloads are fetched again when needed.",
        ),
        (
            "codex:logs",
            "Codex logs",
            home / "Library/Logs/com.openai.codex",
            "Diagnostic logs are recreated after Codex starts.",
        ),
        (
            "codex:cache:agent",
            "Codex agent cache",
            home / ".codex/cache",
            "Plugin catalog and app-tool metadata caches are fetched again.",
        ),
        (
            "codex:temporary-data",
            "Codex temporary data",
            home / ".codex/.tmp",
            "Temporary plugin and marketplace staging data is recreated on demand.",
        ),
    )
    for candidate_id, label, path, regeneration_cost in cache_specs:
        if not path.exists() or path.is_symlink():
            continue
        candidates.append(
            candidate_for_path(
                candidate_id=candidate_id,
                category="Codex cache",
                label=label,
                path=path,
                risk="preserve" if codex_running else "regenerable",
                action="report-only" if codex_running else "trash-path",
                blocker="activity" if codex_running else None,
                reason=(
                    "Codex is running, so its cache and log paths are locked until a fresh scan after quitting."
                    if codex_running
                    else "This path contains cache, log, or temporary data rather than conversations or configuration."
                ),
                evidence=[
                    "Codex conversations, attachments, worktrees, skills, memories, settings, and credentials are untouched.",
                    (
                        "Quit Codex and scan again to make this candidate actionable."
                        if codex_running
                        else "Open handles are checked again before cleanup."
                    ),
                ],
                regeneration_cost=regeneration_cost,
            )
        )

    preserve_specs = (
        ("codex:preserve:sessions", "Codex conversations", home / ".codex/sessions"),
        ("codex:preserve:thread-history", "Codex thread history", home / ".codex/thread_history_1.sqlite"),
        ("codex:preserve:visualizations", "Codex visualizations", home / ".codex/visualizations"),
        ("codex:preserve:worktrees", "Codex worktrees", home / ".codex/worktrees"),
        ("codex:preserve:attachments", "Codex attachments", home / ".codex/attachments"),
        ("codex:preserve:skills", "Codex skills", home / ".codex/skills"),
        ("codex:preserve:memories", "Codex memories", home / ".codex/memories"),
        ("codex:preserve:configuration", "Codex configuration", home / ".codex/config.toml"),
        ("codex:preserve:credentials", "Codex credentials", home / ".codex/auth.json"),
    )
    for candidate_id, label, path in preserve_specs:
        if not path.exists() or path.is_symlink():
            continue
        candidates.append(
            candidate_for_path(
                candidate_id=candidate_id,
                category="Protected Codex data",
                label=label,
                path=path,
                risk="preserve",
                action="report-only",
                reason="This path contains user data or configuration rather than disposable cache data.",
                evidence=["Locked by design and excluded from Select All."],
                regeneration_cost="Deletion could permanently lose user history, artifacts, setup, or access.",
            )
        )
    return candidates


def process_commands() -> tuple[str, ...] | None:
    """One process snapshot per audit/preflight; unknown is never an idle state."""
    snapshot = _PROCESS_SNAPSHOT.get()
    if snapshot is not None and "commands" in snapshot:
        return snapshot["commands"]
    try:
        result = run(["/bin/ps", "-axo", "command="])
        commands = tuple(result.stdout.splitlines()) if result.returncode == 0 else None
    except (OSError, subprocess.TimeoutExpired):
        commands = None
    if snapshot is not None:
        snapshot["commands"] = commands
    return commands


def any_process_matches(markers: tuple[str, ...]) -> bool:
    """Fail closed when process state cannot be established."""
    snapshot = process_commands()
    if snapshot is None:
        return True
    commands = "\n".join(snapshot).lower()
    return any(marker.lower() in commands for marker in markers)


def known_cache_specs(home: Path) -> tuple:
    return (
        (
            "cache:homebrew",
            "Developer cache",
            "Homebrew download cache",
            home / "Library/Caches/Homebrew",
            ("/brew ", " homebrew"),
            "Formula and cask downloads are fetched again when needed.",
        ),
        (
            "cache:npm",
            "Developer cache",
            "npm content cache",
            home / ".npm/_cacache",
            (" npm ", "/npm "),
            "Packages are downloaded again by npm.",
        ),
        (
            "cache:yarn",
            "Developer cache",
            "Yarn package cache",
            home / "Library/Caches/Yarn",
            (" yarn ", "/yarn "),
            "Packages are downloaded again by Yarn.",
        ),
        (
            "cache:pnpm",
            "Developer cache",
            "pnpm package store",
            home / "Library/pnpm/store",
            (" pnpm ", "/pnpm "),
            "Packages are restored to the content-addressed store on demand.",
        ),
        (
            "cache:pip",
            "Developer cache",
            "Python package cache",
            home / "Library/Caches/pip",
            (" pip ", "/pip "),
            "Python packages and wheels are downloaded again by pip.",
        ),
        (
            "cache:gradle",
            "Developer cache",
            "Gradle cache",
            home / ".gradle/caches",
            ("gradle", "gradle daemon"),
            "Dependencies and build metadata are regenerated by Gradle.",
        ),
        (
            "cache:chrome",
            "Browser cache",
            "Google Chrome cache",
            home / "Library/Caches/Google/Chrome",
            ("/google chrome.app/", "google chrome helper"),
            "Web resources are downloaded again while browsing.",
        ),
        (
            "cache:edge",
            "Browser cache",
            "Microsoft Edge cache",
            home / "Library/Caches/Microsoft Edge",
            ("/microsoft edge.app/", "microsoft edge helper"),
            "Web resources are downloaded again while browsing.",
        ),
        (
            "cache:firefox",
            "Browser cache",
            "Firefox cache",
            home / "Library/Caches/Firefox",
            ("/firefox.app/", "firefox -contentproc"),
            "Web resources are downloaded again while browsing.",
        ),
        (
            "cache:spotify",
            "Media cache",
            "Spotify media cache",
            home / "Library/Caches/com.spotify.client",
            ("/spotify.app/", "spotify helper"),
            "Streamed media and artwork are cached again on demand.",
        ),
    )


def inspect_known_caches(home: Path) -> list[Candidate]:
    """Known regenerable caches with an explicit active-tool lock."""
    candidates: list[Candidate] = []
    for candidate_id, category, label, path, markers, regeneration_cost in known_cache_specs(home):
        if not path.exists() or path.is_symlink():
            continue
        active = any_process_matches(markers)
        candidate = candidate_for_path(
            candidate_id=candidate_id,
            category=category,
            label=label,
            path=path,
            risk="preserve" if active else "regenerable",
            action="report-only" if active else "trash-path",
            blocker="activity" if active else None,
            reason=(
                "The owning app or tool is running, so this cache is locked until a fresh scan after it quits."
                if active
                else "This is a known download or media cache, not user-authored content."
            ),
            evidence=[
                "The exact path is revalidated for identity, contents, and open handles before cleanup.",
                "Quit the owning app and scan again to unlock it." if active else "No owning process was detected during this scan.",
            ],
            regeneration_cost=regeneration_cost,
        )
        if candidate.bytes > 0:
            candidates.append(candidate)
    return candidates


def inspect_user_logs(home: Path, open_paths: set[str] | None) -> list[Candidate]:
    root = home / "Library/Logs"
    if not root.is_dir():
        return []
    excluded = {"CoreSimulator", "com.openai.codex"}
    candidates: list[Candidate] = []
    for entry in sorted(root.iterdir()):
        if entry.name in excluded or entry.is_symlink():
            continue
        size = directory_size(entry)
        if size < MIN_VISIBLE_LOG_BYTES:
            continue
        locked = open_paths is None or path_has_open_handle(entry, open_paths)
        candidates.append(
            Candidate(
                id=f"user-log:{entry.name}:{entry.stat().st_ino}",
                category="Application logs",
                label=f"{entry.name} logs",
                path=str(entry.resolve(strict=False)),
                bytes=size,
                risk="preserve" if locked else "destructive",
                action="report-only" if locked else "trash-path",
                reason=(
                    PolicyMessages.BLOCKED_OPEN_LOG
                    if locked
                    else "These are historical application diagnostics rather than cache data."
                ),
                evidence=[
                    "Review before removal if an active support or crash investigation depends on these logs."
                ],
                regeneration_cost="Historical diagnostics are lost; new logs are created automatically.",
                fingerprint=fingerprint(entry),
                blocker="open-log" if locked else None,
            )
        )
    return candidates


def spotlight_files(roots: Iterable[Path], query: str, timeout: int = 60) -> set[Path]:
    """Use metadata only; never fall back to opening cloud-backed folders."""
    found: set[Path] = set()
    allowed_roots = tuple(str(root.resolve(strict=False)) for root in roots)
    try:
        result = run(["/usr/bin/mdfind", query], timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        return found
    if result.returncode != 0:
        return found
    for line in result.stdout.splitlines():
        path = Path(line)
        normalized = str(path.resolve(strict=False))
        if not any(
            normalized == root or normalized.startswith(root + os.sep)
            for root in allowed_roots
        ):
            continue
        try:
            if path.is_file() and not path.is_symlink():
                found.add(path)
        except OSError:
            continue
    return found


def inspect_old_installers(home: Path) -> list[Candidate]:
    query = (
        "(kMDItemFSName == '*.dmg'cd || kMDItemFSName == '*.pkg'cd || "
        "kMDItemFSName == '*.xip'cd)"
    )
    files = spotlight_files((home / "Downloads", home / "Desktop"), query, timeout=5)
    candidates: list[Candidate] = []
    for path in sorted(files):
        if XCODE_INSTALLER_PATTERN.search(path.name):
            continue
        age = days_unchanged(path)
        if age is None or age < MIN_INSTALLER_AGE_DAYS:
            continue
        try:
            stat = path.stat()
        except OSError:
            continue
        candidates.append(
            Candidate(
                id=f"installer:{path.name}:{stat.st_ino}",
                category="Old installers",
                label=path.name,
                path=str(path.resolve(strict=False)),
                bytes=stat.st_size,
                risk="destructive",
                action="trash-path",
                reason=f"This installer has been unchanged for {age} days.",
                evidence=[f"Location: {path.parent}", "The installed application is not removed."],
                regeneration_cost="The installer must be downloaded again if it is needed later.",
                fingerprint=fingerprint(path, stat.st_size),
            )
        )
    return candidates


def inspect_large_files(home: Path) -> list[Candidate]:
    query = f"kMDItemFSSize >= {MIN_LARGE_FILE_BYTES}"
    files = spotlight_files((home,), query, timeout=8)
    candidates: list[Candidate] = []
    for path in sorted(files):
        try:
            relative = path.resolve(strict=False).relative_to(home)
            stat = path.stat()
        except (OSError, ValueError):
            continue
        if not relative.parts or relative.parts[0] in {"Library", ".Trash", ".codex"}:
            continue
        candidates.append(
            Candidate(
                id=f"large-file:{stat.st_dev}:{stat.st_ino}",
                category="Large files",
                label=path.name,
                path=str(path.resolve(strict=False)),
                bytes=stat.st_size,
                risk="preserve",
                action="report-only",
                reason="Large personal files are surfaced for review but are never selected for automatic cleanup.",
                evidence=[f"Location: ~/{relative}", "Use Reveal in Finder to inspect the file."],
                regeneration_cost="This may be irreplaceable user-authored content.",
                fingerprint=fingerprint(path, stat.st_size),
            )
        )
    return sorted(candidates, key=lambda item: -item.bytes)[:100]


def sizes_for_paths(paths: Iterable[Path], timeout: int = 300) -> dict[Path, int]:
    existing = [path for path in paths if path.exists() and not path.is_symlink()]
    if not existing:
        return {}
    # Keep complete inspection evidence separate from eligibility, raw candidate
    # estimates, and stored growth history. Partial du output is not a reading.
    inspection = _INSPECTION_SIZES.get()
    if inspection is not None:
        inspection.update(dict.fromkeys(existing))
    try:
        result = run(["/usr/bin/du", "-sk", *map(str, existing)], timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        return {}
    sizes: dict[Path, int] = {}
    duplicate = set()
    for line in result.stdout.splitlines():
        fields = line.split("\t", 1)
        if len(fields) != 2:
            fields = line.split(maxsplit=1)
        if len(fields) != 2:
            continue
        try:
            path, blocks = Path(fields[1]), int(fields[0])
            if path in sizes:
                duplicate.add(path)
            if blocks >= 0:
                sizes[path] = blocks * 1024
        except ValueError:
            continue
    if inspection is not None and result.returncode == 0 and not result.stderr.strip():
        for path in existing:
            if path not in duplicate and path in sizes:
                inspection[path] = sizes[path]
    return sizes


def inspection_measurements(candidates: list[Candidate], history: list[dict[str, Any]],
                            warnings: list[str], exclusions: list[str]) -> list[dict[str, Any]]:
    sizes = _INSPECTION_SIZES.get() or {}
    if any(size is None and not path_is_excluded(str(path), exclusions) for path, size in sizes.items()):
        warnings.append(PolicyMessages.INSPECTION_PARTIAL)
    known = {row["path"] for row in history}
    rows = []
    for item in candidates:
        if (not item.path or item.path in known or not item.id.startswith(("personal:", "app-support:"))
                or path_is_excluded(item.path, exclusions)):
            continue
        size = sizes.get(Path(item.path))
        if size is not None:
            rows.append({"id": "storage:" + item.path, "label": item.label, "category": item.category,
                         "path": item.path, "bytes": size, "project": None})
    return rows


def inspect_installed_apps(home: Path, applications: Path) -> list[Candidate]:
    apps: list[Path] = []
    for root in dict.fromkeys((applications, home / "Applications")):
        if not root.is_dir() or root.is_symlink():
            continue
        try:
            apps.extend(entry for entry in root.iterdir() if entry.suffix.lower() == ".app"
                        and not entry.is_symlink() and entry.is_dir() and not entry.name.lower().startswith("xcode"))
        except OSError:
            add_issue("measurement", "access", root.name, str(root), PolicyMessages.MEASUREMENT_UNAVAILABLE)
    candidates = []
    for path, size in sizes_for_paths(apps).items():
        try:
            identity = fingerprint(path, size)
            if identity is None or path.is_symlink() or not path.is_dir():
                continue
            contents = path / "Contents"
            info = contents / "Info.plist"
            identifier = None
            if not contents.is_symlink() and not info.is_symlink() and info.is_file() and info.stat().st_size <= 4_194_304:
                with info.open("rb") as stream:
                    metadata = plistlib.load(stream)
                if isinstance(metadata, dict) and metadata.get("CFBundlePackageType") == "APPL":
                    value = metadata.get("CFBundleIdentifier")
                    identifier = value if isinstance(value, str) and value.strip() else None
        except (ValueError, TypeError, OverflowError, OSError, plistlib.InvalidFileException, ExpatError):
            continue
        candidates.append(Candidate(
            id=f"installed-app:{path.name}:{identity['inode']}",
            category=PolicyMessages.INSTALLED_APPS,
            label=path.stem,
            path=str(path),
            bytes=size,
            risk="preserve",
            action="report-only",
            reason=PolicyMessages.APP_INSPECTION,
            evidence=[PolicyMessages.APP_DATA_RETAINED],
            regeneration_cost=PolicyMessages.APP_REINSTALL,
            identifier=identifier,
            fingerprint=identity,
        ))
    return sorted(candidates, key=lambda item: (-item.bytes, item.id))


def inspect_large_support_data(home: Path) -> list[Candidate]:
    root = home / "Library/Application Support"
    children = (
        [
            entry
            for entry in root.iterdir()
            if not entry.is_symlink() and entry.name != "MobileSync"
        ]
        if root.is_dir()
        else []
    )
    sizes = sizes_for_paths(children)
    candidates: list[Candidate] = []
    for path, size in sizes.items():
        if size < MIN_SUPPORT_BYTES:
            continue
        candidates.append(
            Candidate(
                id=f"app-support:{path.name}:{path.stat().st_ino}",
                category="Application support",
                label=path.name,
                path=str(path.resolve(strict=False)),
                bytes=size,
                risk="preserve",
                action="report-only",
                reason="Application Support can contain databases, downloads, projects, and user-authored content—not just cache data.",
                evidence=["Shown to explain storage use; never included in Smart Cleanup or Select All."],
                regeneration_cost="Removal can reset an app or permanently destroy local data.",
                fingerprint=fingerprint(path, size),
            )
        )
    return sorted(candidates, key=lambda item: -item.bytes)[:50]


def inspect_protected_personal_data(home: Path) -> list[Candidate]:
    specs = (
        ("personal:ios-backups", "iPhone and iPad backups", home / "Library/Application Support/MobileSync/Backup"),
        ("personal:mail", "Mail data", home / "Library/Mail"),
        ("personal:messages", "Messages data", home / "Library/Messages"),
        ("personal:icloud", "iCloud Drive local data", home / "Library/Mobile Documents"),
        ("personal:photos", "Photos library", home / "Pictures/Photos Library.photoslibrary"),
    )
    by_path = sizes_for_paths((path for _, _, path in specs), timeout=8)
    candidates: list[Candidate] = []
    for candidate_id, label, path in specs:
        if not path.exists() or path.is_symlink():
            continue
        size = by_path.get(path, 0)
        candidates.append(
            Candidate(
                id=candidate_id,
                category="Protected personal data",
                label=label,
                path=str(path.resolve(strict=False)),
                bytes=size,
                risk="preserve",
                action="report-only",
                reason="This is personal content managed by a dedicated Apple app or service.",
                evidence=[
                    "The cleanup engine never deletes this path.",
                    (
                        "The displayed size is a bounded readable measurement."
                        if size > 0
                        else "Size was unavailable within the bounded scan window."
                    ),
                ],
                regeneration_cost="Deletion can permanently lose personal data or synchronized local state.",
                fingerprint=fingerprint(path, size),
            )
        )
    return candidates


def inspect_user_trash(home: Path) -> list[Candidate]:
    path = home / ".Trash"
    if not path.is_dir() or path.is_symlink():
        return []
    candidate = candidate_for_path(
        candidate_id="user-trash:review",
        category="Trash",
        label="Items already in Trash",
        path=path,
        risk="preserve",
        action="report-only",
        reason="Trash can contain recoverable personal files and is not emptied automatically.",
        evidence=["Only exact items staged by this app can be permanently deleted from inside the app."],
        regeneration_cost="Emptying Trash is irreversible.",
    )
    return [candidate] if candidate.bytes > 0 else []


def inspect_project_builds(scan_roots: list[Path], home: Path) -> list[Candidate]:
    candidates: list[Candidate] = []
    seen: set[Path] = set()
    for root in scan_roots:
        root = root.expanduser().resolve(strict=False)
        if not root.is_dir():
            continue
        for current, directories, _ in os.walk(root, followlinks=False):
            current_path = Path(current)
            depth = len(current_path.relative_to(root).parts)
            directories[:] = [
                name
                for name in directories
                if name not in SKIP_SCAN_NAMES and not (current_path / name).is_symlink()
            ]
            if depth > 5:
                directories[:] = []
                continue
            for name in list(directories):
                if name not in {".build", ".derived-data"}:
                    continue
                path = (current_path / name).resolve(strict=False)
                if path in seen:
                    continue
                seen.add(path)
                try:
                    relative = path.relative_to(home)
                except ValueError:
                    relative = path
                candidates.append(
                    candidate_for_path(
                        candidate_id=f"project-build:{str(relative).replace('/', ':')}",
                        category="Project-local build data",
                        label=str(relative),
                        path=path,
                        risk="regenerable",
                        action="trash-path",
                        reason="Generated project-local build or DerivedData directory.",
                        evidence=[f"Discovered under scan root: {root}"],
                        regeneration_cost="The project or package must rebuild and resolve dependencies.",
                    )
                )
                directories.remove(name)
    return candidates


def storage_measurements(
    home: Path, candidates: list[Candidate], workspaces: list[dict[str, Any]], exclusions: list[str],
    warnings: list[str] | None = None,
) -> list[dict[str, Any]]:
    """Stable, nonoverlapping measurements of bounded known storage locations."""
    records: list[tuple[int, dict[str, Any]]] = []
    cache = _AUDIT_MEASUREMENTS.get() or {}
    mcp_invariant_roots: list[Path] = []

    def add(path: Path, label: str, category: str, project: str | None, *, invariant: bool) -> None:
        path = path.absolute()
        if path.is_symlink() or path_is_excluded(str(path), exclusions):
            return
        # Invariant paths can be measured regardless of cleanup eligibility.
        # Other candidates only reuse a successful measurement from this audit;
        # never walk extra personal/source paths just to populate history.
        size = directory_measurement(path) if invariant else cache.get(str(path))
        if size is None:
            return
        records.append((0 if invariant else 1, {
            "id": f"storage:{path}", "label": label, "category": category,
            "project": project, "path": str(path), "bytes": size,
        }))

    for workspace in workspaces:
        test_root = Path(workspace["path"])
        provider, name = workspace["provider"], workspace["name"]
        for path, category in (
            (test_root, PolicyMessages.TEST_PRODUCTS.format(provider=provider)),
            (test_root.parent / "DerivedData", PolicyMessages.MCP_DERIVED_DATA.format(provider=provider)),
            (test_root.parent / "logs", PolicyMessages.MCP_LOGS.format(provider=provider)),
        ):
            mcp_invariant_roots.append(path)
            add(path, PolicyMessages.MEASUREMENT_LABEL.format(name=name, category=category),
                category, name, invariant=True)

    def children(root: Path) -> list[Path]:
        try:
            if not root.is_dir() or root.is_symlink():
                return []
            paths = []
            with os.scandir(root) as entries:
                for index, entry in enumerate(entries):
                    if index == MAX_INVARIANT_MEASUREMENT_ENTRIES:
                        if warnings is not None:
                            warnings.append(PolicyMessages.MEASUREMENT_LIMIT.format(
                                limit=MAX_INVARIANT_MEASUREMENT_ENTRIES, path=root))
                        break
                    paths.append(Path(entry.path))
            return sorted(paths)
        except OSError:
            return []

    shared_compiler_caches = {"ModuleCache.noindex", "SDKExplicitPrecompiledModules", "SDKStatCaches.noindex",
                              "SymbolCache.noindex", "CompilationCache.noindex"}
    for path in children(home / "Library/Developer/Xcode/DerivedData"):
        if path.name in shared_compiler_caches or path.is_symlink() or not path.is_dir():
            continue
        workspace_path = safe_plist(path / "info.plist").get("WorkspacePath")
        project = Path(workspace_path).stem if isinstance(workspace_path, str) else path.name
        add(path, PolicyMessages.MEASUREMENT_LABEL.format(name=project, category=PolicyMessages.DERIVED_DATA),
            PolicyMessages.DERIVED_DATA, project, invariant=True)
    for path in children(home / "Library/Logs"):
        add(path, PolicyMessages.MEASUREMENT_LABEL.format(name=path.name, category=PolicyMessages.APPLICATION_LOGS),
            PolicyMessages.APPLICATION_LOGS, None, invariant=True)
    device_logs = home / "Library/Developer/Xcode/iOS Device Logs"
    add(device_logs, device_logs.name, PolicyMessages.DIAGNOSTIC_LOGS, None, invariant=True)
    for candidate in candidates:
        if candidate.path:
            path = Path(candidate.path)
            if any(path == root or root in path.parents or path in root.parents for root in mcp_invariant_roots):
                continue
            add(path, candidate.label, candidate.category, None, invariant=False)

    # Prefer invariant rows, then the broadest already-measured location. No
    # row can double-count bytes covered by an ancestor or descendant row.
    result: list[dict[str, Any]] = []
    chosen: list[Path] = []
    for _, record in sorted(records, key=lambda pair: (pair[0], len(Path(pair[1]["path"]).parts), pair[1]["path"])):
        path = Path(record["path"])
        if any(path == other or path in other.parents or other in path.parents for other in chosen):
            continue
        chosen.append(path)
        result.append(record)
    return sorted(result, key=lambda row: row["id"])


def audit(args: argparse.Namespace) -> dict[str, Any]:
    # Measurement reuse is scoped to this read-only audit only. Never carry a
    # cached size into preflight or across any cleanup mutation.
    token = _AUDIT_MEASUREMENTS.set({})
    inspection_token = _INSPECTION_SIZES.set({})
    issue_token = _AUDIT_ISSUES.set([])
    process_token = _PROCESS_SNAPSHOT.set({})
    try:
        if getattr(args, "recheck_group", None):
            return perform_recheck(args)
        return perform_audit(args)
    finally:
        _INSPECTION_SIZES.reset(inspection_token)
        _AUDIT_MEASUREMENTS.reset(token)
        _AUDIT_ISSUES.reset(issue_token)
        _PROCESS_SNAPSHOT.reset(process_token)


def protect_busy_candidates(candidates: list[Candidate], open_paths: set[str] | None) -> None:
    """Only demote actionable paths; never unlock an existing protection."""
    commands = process_commands()
    for item in candidates:
        if item.action != "trash-path" or not item.path:
            continue
        path = Path(item.path)
        unknown = open_paths is None or commands is None
        if not unknown and not (process_uses_path(path) or path_has_open_handle(path, open_paths)):
            continue
        item.action = "report-only"
        item.risk = "preserve"
        item.blocker = "open-log" if item.category in {"Application logs", "Diagnostic logs"} else "open-path"
        item.reason = (PolicyMessages.INSPECTION_UNAVAILABLE if unknown
                       else PolicyMessages.BUSY_PATH.format(path=path))


def record_candidate_issues(candidates: list[Candidate]) -> None:
    for item in candidates:
        if not item.blocker:
            continue
        group = ("codex" if item.id.startswith("codex:") else "logs" if item.blocker == "open-log"
                 else "paths" if item.blocker == "open-path" else "caches")
        detail = (PolicyMessages.BLOCKED_OPEN_LOG if item.blocker == "open-log"
                  else PolicyMessages.BLOCKED_OPEN_PATH if item.blocker == "open-path"
                  else PolicyMessages.BLOCKED_ACTIVITY)
        add_issue(item.blocker, group, item.label, item.path, detail, candidate_id=item.id)


def perform_recheck(args: argparse.Namespace) -> dict[str, Any]:
    """A bounded diagnostic only. This payload can never be passed to apply."""
    home = Path(args.home).expanduser().resolve()
    policy = cleanup_policy(args)
    group = args.recheck_group
    emit_stage(args, "measurements" if group == "access" else "caches" if group in {"logs", "paths"} else group)
    candidates: list[Candidate] = []
    if group == "caches":
        candidates = inspect_known_caches(home)
    elif group == "codex":
        candidates = inspect_codex_storage(home)
    elif group == "logs":
        open_paths = open_file_paths()
        candidates = [*inspect_user_logs(home, open_paths), *inspect_logs(home)]
        protect_busy_candidates(candidates, open_paths)
    elif group == "bundles":
        candidates = inspect_build_mcp(home, keep_latest=policy["keep_latest"],
                                      minimum_age_hours=policy["minimum_age_hours"],
                                      project_policies=policy["project_policies"], excluded_paths=policy["excluded_paths"])
    elif group == "activity":
        if developer_tools_busy():
            add_issue("activity", "activity", PolicyMessages.DEVELOPER_TOOLS, None, PolicyMessages.TOOLS_BLOCKED)
    elif group in {"access", "paths"}:
        path = Path(getattr(args, "recheck_path", "") or "/").absolute()
        if not path.is_relative_to(home) or path == home or path.is_symlink() or path.resolve(strict=False) != path:
            raise RuntimeError(PolicyMessages.RECHECK_INVALID)
        if not path.exists():
            if group == "paths":
                add_issue("open-path", "paths", path.name, str(path), PolicyMessages.INSPECTION_UNAVAILABLE)
            else:
                add_issue("measurement", "access", path.name, str(path), PolicyMessages.MEASUREMENT_UNAVAILABLE)
        elif group == "access":
            directory_measurement(path)
        else:
            open_paths = open_file_paths()
            if open_paths is None or process_commands() is None or process_uses_path(path) or path_has_open_handle(path, open_paths):
                add_issue("open-path", "paths", path.name, str(path), PolicyMessages.BLOCKED_OPEN_PATH)
    if group in {"caches", "codex", "bundles"}:
        protect_busy_candidates(candidates, open_file_paths())
    record_candidate_issues(candidates)
    return {"recheck": True, "group": group, "scan_issues": _AUDIT_ISSUES.get() or []}


def perform_audit(args: argparse.Namespace) -> dict[str, Any]:
    emit_stage(args, "preparing")
    home = Path(args.home).expanduser().resolve()
    applications = Path(args.applications).expanduser().resolve()
    scan_roots = [Path(value) for value in args.scan_root]
    policy = cleanup_policy(args)
    locations = xcode_roots(home, policy["derived_data_root"], policy["archives_root"])
    emit_stage(args, "activity")
    busy = developer_tools_busy()
    if getattr(args, "require_idle", False) and busy:
        raise RuntimeError(PolicyMessages.SCHEDULED_DEFERRED)
    if busy:
        add_issue("activity", "activity", PolicyMessages.DEVELOPER_TOOLS, None, PolicyMessages.TOOLS_BLOCKED)
    installations = installed_xcodes(applications)
    runtimes = runtime_inventory()
    open_paths = open_file_paths()
    workspaces: list[dict[str, Any]] = []
    kept_by_workspace: dict[str, dict[str, str]] = {}
    emit_stage(args, "caches")
    candidates = [
        *inspect_known_caches(home),
        *inspect_user_logs(home, open_paths),
        *inspect_old_installers(home),
    ]
    emit_stage(args, "storage")
    candidates += [
        *inspect_large_files(home),
        *inspect_installed_apps(home, applications),
        *inspect_large_support_data(home),
        *inspect_protected_personal_data(home),
        *inspect_user_trash(home),
    ]
    emit_stage(args, "xcode")
    candidates += [
        *(item for root in locations["derived"] for item in inspect_derived_data(home, root)),
        *inspect_documentation(home),
    ]
    emit_stage(args, "simulators")
    candidates += [
        *inspect_simulators(home),
        *inspect_runtimes(runtimes, installations),
        *inspect_orphan_runtime_volumes(runtimes),
        *inspect_dyld_caches(home, runtimes),
        *inspect_managed_components(),
        *inspect_xcodes(home, applications, installations),
        *(item for root in locations["archives"] for item in inspect_archives(home, root)),
        *inspect_device_support(home),
        *inspect_logs(home),
        *inspect_xctest_devices(home),
        *inspect_legacy_docsets(home),
        *inspect_cocoapods(home),
    ]
    emit_stage(args, "bundles")
    candidates += [
        *inspect_build_mcp(home, keep_latest=policy["keep_latest"], minimum_age_hours=policy["minimum_age_hours"],
                           project_policies=policy["project_policies"], excluded_paths=policy["excluded_paths"],
                           workspace_summaries=workspaces, kept_by_workspace=kept_by_workspace),
        *inspect_project_builds(scan_roots, home),
    ]
    emit_stage(args, "codex")
    candidates += inspect_codex_storage(home)
    external_roots = [root for roots in locations.values() for root in roots[1:]
                      if root.stat().st_dev != home.stat().st_dev]
    for candidate in candidates:
        if crosses_xcode_root(candidate.path, candidate.id, locations):
            candidate.risk, candidate.action = "preserve", "report-only"
            candidate.reason = PolicyMessages.OVERLAPPING_XCODE_LOCATION
        elif candidate.path and any(root in Path(candidate.path).parents for root in external_roots):
            candidate.risk, candidate.action = "preserve", "report-only"
            candidate.reason = PolicyMessages.EXTERNAL_XCODE_VOLUME
    if busy:
        for candidate in candidates:
            if candidate.id.startswith("derived-project:") and candidate.action == "trash-path":
                candidate.risk, candidate.action = "preserve", "report-only"
                candidate.reason, candidate.blocker = PolicyMessages.TOOLS_BLOCKED, "activity"
    candidates = [item for item in candidates if not path_is_excluded(item.path, policy["excluded_paths"])]
    protect_busy_candidates(candidates, open_paths)
    candidates.sort(key=lambda item: (-item.bytes, item.category, item.id))
    bytes_by_risk = {
        risk: sum(item.bytes for item in candidates if item.risk == risk)
        for risk in ("regenerable", "destructive", "preserve")
    }
    record_candidate_issues(candidates)
    emit_stage(args, "measurements")
    measurement_warnings: list[str] = []
    measurements = storage_measurements(home, candidates, workspaces, policy["excluded_paths"], measurement_warnings)
    return {
        "schema_version": SCHEMA_VERSION,
        "created_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "host": os.uname().nodename,
        "home": str(home),
        "applications": str(applications),
        "cleanup_policy": policy,
        "test_product_workspaces": workspaces,
        "kept_test_bundles": kept_by_workspace,
        "storage_measurements": measurements,
        "inspection_measurements": inspection_measurements(candidates, measurements, measurement_warnings, policy["excluded_paths"]),
        "measurement_warnings": measurement_warnings,
        "scan_issues": _AUDIT_ISSUES.get() or [],
        "candidate_bytes": sum(item.bytes for item in candidates),
        "actionable_bytes": sum(
            item.bytes for item in candidates if item.action != "report-only"
        ),
        "bytes_by_risk": bytes_by_risk,
        "candidates": [item.as_dict() for item in candidates],
    }


def process_uses_path(path: Path) -> bool:
    commands = process_commands()
    if commands is None:
        return True
    needle = str(path)
    # Match a path or descendant, not a sibling that merely shares its prefix.
    pattern = re.compile(r"(?<![\w/.-])" + re.escape(needle) + r"(?=$|[/\s\"'])")
    return any(pattern.search(line) for line in commands)


def codex_is_running() -> bool:
    return any_process_matches((
            "/applications/codex.app/",
            "com.openai.codex",
            "/codex app-server",
    ))


def open_file_paths() -> set[str] | None:
    lsof = Path("/usr/sbin/lsof")
    if not lsof.is_file():
        return None
    try:
        result = run([str(lsof), "-Fn"], timeout=120)
    except (OSError, subprocess.TimeoutExpired):
        return None
    if result.returncode not in (0, 1):
        return None
    return {
        line[1:]
        for line in result.stdout.splitlines()
        if line.startswith("n") and len(line) > 1
    }


def path_has_open_handle(path: Path, open_paths: set[str]) -> bool:
    needle = str(path.resolve(strict=False))
    prefix = needle + os.sep
    canonical_open_paths = {
        str(Path(opened).resolve(strict=False))
        for opened in open_paths
        if opened.startswith(os.sep)
    }
    return any(
        opened == needle or opened.startswith(prefix)
        for opened in canonical_open_paths
    )


def validate_fingerprint(path: Path, expected: dict[str, int] | None) -> None:
    if expected is None:
        raise RuntimeError(f"No audit fingerprint for {path}")
    if path.is_symlink():
        raise RuntimeError(f"Refusing symlink candidate: {path}")
    current = fingerprint(path)
    if current is None:
        if path.exists():
            raise RuntimeError(PolicyMessages.MEASUREMENT_UNAVAILABLE)
        raise RuntimeError(f"Candidate no longer exists: {path}")
    for key in ("device", "inode", "uid", "modified_ns", "bytes"):
        if key not in expected:
            raise RuntimeError(f"Incomplete audit fingerprint for {path}: missing {key}")
        if current[key] != expected[key]:
            raise RuntimeError(f"Candidate identity or contents changed since audit: {path}")


def trash(path: Path, trash_root: Path) -> Path:
    trash_root.mkdir(parents=True, exist_ok=True)
    if trash_root.is_symlink() or trash_root != trash_root.resolve(strict=True):
        raise RuntimeError("Refusing to move items to a redirected Trash folder.")
    destination = trash_root / path.name
    if os.path.lexists(destination):
        stamp = dt.datetime.now().strftime("%Y%m%d-%H%M%S-%f")
        destination = trash_root / f"{path.name}-{stamp}"
        suffix = 2
        while os.path.lexists(destination):
            destination = trash_root / f"{path.name}-{stamp}-{suffix}"
            suffix += 1
    # A same-volume rename keeps the identity that was approved. Do not fall
    # back to copy-and-delete if the destination is on another filesystem.
    os.rename(path, destination)
    return destination


def validate_apply_identity(item: dict[str, Any]) -> None:
    """Structural and identity failures cannot be downgraded to busy skips."""
    action = item["action"]
    path = Path(item["path"]) if item.get("path") else None
    if action not in {"trash-path", "simctl-delete-device", "simctl-runtime-delete"}:
        raise RuntimeError(PolicyMessages.UNSUPPORTED_ACTION.format(action=action))
    if item["id"].startswith("docset:"):
        raise RuntimeError(PolicyMessages.PROTECTED_DOCSETS)
    if path:
        if path != path.resolve(strict=False):
            raise RuntimeError(PolicyMessages.REDIRECTED_CANDIDATE.format(path=path))
        validate_fingerprint(path, item.get("fingerprint"))
    if action == "trash-path" and path is None:
        raise RuntimeError(PolicyMessages.MISSING_CANDIDATE_PATH.format(id=item["id"]))


def validate_versioned_item(item: dict[str, Any], path: Path | None, home: Path) -> None:
    """Never grant a broad legacy row or stale sibling comparison authority to move data."""
    item_id = item["id"]
    docs, logs = home / versioned_storage.DOCUMENTATION, home / versioned_storage.DEVICE_LOGS
    valid = True
    if item_id.startswith("documentation:") or (path and path.is_relative_to(docs)):
        valid = bool(path and path != docs and path.is_relative_to(docs)
                     and item_id == f"documentation:{path.relative_to(docs)}"
                     and item["action"] == "trash-path" and item["risk"] == "regenerable"
                     and path in versioned_storage.documentation(home, path.parent))
    elif item_id.startswith("logs:ios-device-logs") or (path and path.is_relative_to(logs)):
        valid = bool(path and path.parent == logs and item_id == f"logs:ios-device-logs:{path.name}"
                     and item["action"] == "trash-path" and item["risk"] == "destructive"
                     and (history := versioned_storage.device_logs(home, current_xcode_versions()).get(path))
                     and history.old)
    else:
        for platform in versioned_storage.PLATFORMS:
            root = home / f"Library/Developer/Xcode/{platform} DeviceSupport"
            if path and path.is_relative_to(root):
                valid = bool(path.parent == root and item_id == f"device-support:{platform}:{path.name}"
                             and item["action"] == "trash-path" and item["risk"] == "destructive"
                             and (release := versioned_storage.device_support(home, platform).get(path))
                             and release.old)
                break
        else:
            valid = not item_id.startswith("device-support:")
    if not valid:
        raise RuntimeError(PolicyMessages.VERSION_POLICY_CHANGED)


def validate_apply_item(
    item: dict[str, Any],
    open_paths: set[str],
    cache_owners: dict[str, tuple[str, ...]],
    applications: Path,
    *,
    identity_checked: bool = False,
    audit_home: Path | None = None,
) -> None:
    action = item["action"]
    identifier = item.get("identifier")
    path = Path(item["path"]) if item.get("path") else None
    if not identity_checked:
        validate_apply_identity(item)
    validate_versioned_item(item, path, audit_home if audit_home is not None else Path.home())
    if path or item["id"].startswith("codex:") or item["id"] in cache_owners:
        if process_commands() is None:
            raise RuntimeError(PolicyMessages.PROCESS_INSPECTION_FAILED)
    if item["id"].startswith("codex:") and codex_is_running():
        raise BusyCandidateError(PolicyMessages.BUSY_CODEX)
    if markers := cache_owners.get(item["id"]):
        if any_process_matches(markers):
            raise BusyCandidateError(PolicyMessages.BUSY_OWNER.format(id=item["id"]))
    if item["id"].startswith("derived-project:") and developer_tools_busy():
        raise BusyCandidateError(PolicyMessages.TOOLS_BLOCKED)
    if path and (process_uses_path(path) or path_has_open_handle(path, open_paths)):
        raise BusyCandidateError(PolicyMessages.BUSY_PATH.format(path=path))
    if action == "simctl-delete-device":
        payload = simctl_json(["list", "--json", "devices"], device_set=item.get("device_set"))
        devices = payload.get("devices", {})
        if not identifier or not isinstance(devices, dict) or not any(
            device.get("udid") == identifier
            and device.get("isAvailable") is False
            and device.get("state") == "Shutdown"
            for entries in devices.values() if isinstance(entries, list)
            for device in entries if isinstance(device, dict)
        ):
            raise RuntimeError(f"Simulator is no longer confirmed unavailable and shut down: {identifier}")
    if action == "simctl-runtime-delete":
        live = inspect_runtimes(runtime_inventory(), installed_xcodes(applications))
        if not identifier or not any(
            candidate.identifier == identifier and candidate.action == action for candidate in live
        ):
            raise RuntimeError(f"Runtime is no longer confirmed stale and deletable: {identifier}")


def cleanup_policy(args: argparse.Namespace) -> dict[str, Any]:
    raw_projects = getattr(args, "test_products_project_policies", "{}")
    def unique_object(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
        value: dict[str, Any] = {}
        for key, item in pairs:
            if key in value:
                raise RuntimeError(PolicyMessages.INVALID_PROJECT_POLICIES)
            value[key] = item
        return value
    try:
        projects = json.loads(raw_projects, object_pairs_hook=unique_object) if isinstance(raw_projects, str) else raw_projects
    except (json.JSONDecodeError, TypeError):
        raise RuntimeError(PolicyMessages.INVALID_PROJECT_POLICIES)
    return {
        "keep_latest": max(0, min(100, getattr(args, "test_products_keep_latest", 0))),
        "minimum_age_hours": max(1, min(8760, getattr(args, "test_products_min_age_hours", 1))),
        "excluded_paths": sorted({str(Path(path).expanduser().resolve(strict=False))
                                  for path in getattr(args, "exclude_path", [])}),
        "derived_data_root": getattr(args, "derived_data_root", None),
        "archives_root": getattr(args, "archives_root", None),
        "project_policies": validate_project_policies(projects),
    }


def validate_project_policies(value: Any) -> dict[str, dict[str, Any]]:
    if not isinstance(value, dict):
        raise RuntimeError(PolicyMessages.INVALID_PROJECT_POLICIES)
    for key, policy in value.items():
        if not isinstance(key, str):
            raise RuntimeError(PolicyMessages.INVALID_PROJECT_POLICIES)
        provider, separator, workspace = key.partition(":")
        if (provider not in dict(BUILD_MCP_ROOTS) or not separator or not workspace
                or workspace in {".", ".."} or "/" in workspace
                or any(ord(character) < 32 or ord(character) == 127 for character in workspace)):
            raise RuntimeError(PolicyMessages.INVALID_PROJECT_POLICIES)
        if not isinstance(policy, dict) or set(policy) != {"keep_latest", "minimum_age_hours", "maximum_bytes"}:
            raise RuntimeError(PolicyMessages.INVALID_PROJECT_POLICIES)
        keep, age, maximum = policy["keep_latest"], policy["minimum_age_hours"], policy["maximum_bytes"]
        if (type(keep) is not int or not 0 <= keep <= 100
                or type(age) is not int or not 1 <= age <= 8760
                or maximum is not None and (type(maximum) is not int or not 1 <= maximum <= 1024 ** 5)):
            raise RuntimeError(PolicyMessages.INVALID_PROJECT_POLICIES)
    return value


def path_is_excluded(path: str | None, exclusions: list[str]) -> bool:
    if not path:
        return False
    candidate = Path(path).resolve(strict=False)
    for value in exclusions:
        excluded = Path(value).resolve(strict=False)
        # A parent candidate would also delete the excluded child. Exclude both
        # directions, with component boundaries (not naive string prefixes).
        if candidate == excluded or candidate in excluded.parents or excluded in candidate.parents:
            return True
    return False


def developer_tools_busy() -> bool:
    return any_process_matches((
        "xcodebuild", "/xctest", "/swift-frontend", "/swiftc ", "swift build", "swift test",
        "/contents/macos/xcode", "/contents/macos/simulator",
    ))


def validate_policy_item(
    item: dict[str, Any], payload: dict[str, Any],
    completed_moves: dict[str, tuple[int, int]] | None = None,
) -> None:
    policy = payload.get("cleanup_policy")
    if policy and path_is_excluded(item.get("path"), policy.get("excluded_paths", [])):
        raise RuntimeError(PolicyMessages.EXCLUDED_FOLDER)
    if policy and (policy.get("derived_data_root") or policy.get("archives_root")):
        locations = xcode_roots(Path(payload["home"]), policy.get("derived_data_root"), policy.get("archives_root"))
        if crosses_xcode_root(item.get("path"), item["id"], locations):
            raise RuntimeError(PolicyMessages.OVERLAPPING_XCODE_LOCATION)
    prefix = item["id"].partition(":")[0]
    if prefix in {"derived-project", "derived-missing", "derived-packages-only", "archive-orphan"}:
        home = Path(payload["home"])
        saved = policy or {}
        locations = xcode_roots(home, saved.get("derived_data_root"), saved.get("archives_root"))
        path = Path(item["path"])
        archive = prefix == "archive-orphan"
        root = path.parent.parent if archive else path.parent
        if root not in locations["archives" if archive else "derived"] or root.stat().st_dev != home.stat().st_dev:
            raise RuntimeError(PolicyMessages.XCODE_POLICY_CHANGED)
        scan = inspect_archives if archive else inspect_derived_data
        if not any(row.id == item["id"] and row.path == str(path) and row.action == item["action"]
                   and row.risk == item["risk"] and row.xcode_owner == item.get("xcode_owner")
                   for row in scan(home, root, only=path)):
            raise RuntimeError(PolicyMessages.XCODE_POLICY_CHANGED)
    if not policy:
        return  # Legacy audits retain their existing approval contract.
    parts = item["id"].split(":")
    if len(parts) < 3 or parts[0] not in {entry[0] for entry in BUILD_MCP_ROOTS} or parts[1] != "test-products":
        return
    home = Path(payload["home"])
    provider_name = dict(BUILD_MCP_ROOTS)[parts[0]]
    workspace_root = home / "Library/Developer" / provider_name / "workspaces"
    try:
        relative = Path(item["path"]).relative_to(workspace_root)
    except (ValueError, TypeError):
        raise RuntimeError(PolicyMessages.OUTSIDE_WORKSPACE)
    if len(relative.parts) not in (2, 3) or relative.parts[1] != "test-products":
        raise RuntimeError(PolicyMessages.UNEXPECTED_LOCATION)
    workspace_name = relative.parts[0]
    root = workspace_root / workspace_name / "test-products"
    projects = validate_project_policies(policy.get("project_policies", {}))
    effective = projects.get(f"{parts[0]}:{workspace_name}", {
        "keep_latest": policy["keep_latest"], "minimum_age_hours": policy["minimum_age_hours"], "maximum_bytes": None,
    })
    live = completed_artifact_candidates(
        root=root, provider_id=parts[0], provider_name=provider_name, workspace_name=workspace_name,
        artifact_suffix=".xctestproducts", category=item["category"], id_component="test-products",
        risk="regenerable", reason=item["reason"], regeneration_cost=item["regeneration_cost"],
        keep_latest=int(effective["keep_latest"]), minimum_age_hours=int(effective["minimum_age_hours"]),
        maximum_bytes=effective["maximum_bytes"], excluded_paths=policy.get("excluded_paths", []),
        completed_moves=completed_moves,
    )
    if not any(candidate.id == item["id"] and candidate.path == item["path"] for candidate in live):
        raise RuntimeError(PolicyMessages.STATE_CHANGED)


def apply_item(item: dict[str, Any], trash_root: Path) -> dict[str, Any]:
    action = item["action"]
    identifier = item.get("identifier")
    if action == "trash-path":
        destination = trash(Path(item["path"]), trash_root)
        return {"id": item["id"], "result": "moved-to-trash", "path": str(destination)}

    command = ["/usr/bin/xcrun", "simctl"]
    if action == "simctl-delete-device":
        if item.get("device_set"):
            command.extend(["--set", item["device_set"]])
        command.extend(["delete", identifier])
        success = "deleted-by-simctl"
        timeout = 60
    else:
        command.extend(["runtime", "delete", identifier])
        success = "runtime-deleted-by-simctl"
        timeout = 300
    result = run(command, timeout=timeout)
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or f"simctl failed for {identifier}")
    return {"id": item["id"], "result": success}


def available_bytes(path: Path) -> int | None:
    """A failed capacity observation must not discard a completed operation's receipt."""
    try:
        return shutil.disk_usage(path).free
    except OSError:
        return None


def apply_cleanup(args: argparse.Namespace) -> dict[str, Any]:
    if args.confirm != CONFIRMATION_PHRASE:
        raise RuntimeError(
            "Explicit confirmation is required. The agent must first show the itemized audit."
        )
    payload = json.loads(Path(args.audit_file).read_text())
    if payload.get("recheck"):
        raise RuntimeError(PolicyMessages.RECHECK_NO_AUTHORITY)
    by_id = {item["id"]: item for item in payload.get("candidates", [])}
    requested = list(dict.fromkeys(args.ids))
    if not requested:
        raise RuntimeError("At least one exact candidate ID is required.")
    unknown = [item_id for item_id in requested if item_id not in by_id]
    if unknown:
        raise RuntimeError(f"Unknown candidate IDs: {', '.join(unknown)}")

    selected = [by_id[item_id] for item_id in requested]
    blocked = [item["id"] for item in selected if item["action"] == "report-only" or item.get("risk") == "preserve"]
    if blocked:
        raise RuntimeError(f"Report-only candidates cannot be applied: {', '.join(blocked)}")

    irreversible = [item for item in selected if item["action"].startswith("simctl-")]
    if irreversible and args.confirm_irreversible != IRREVERSIBLE_PHRASE:
        raise RuntimeError("Simulator deletion requires separate irreversible confirmation.")

    skip_busy = getattr(args, "skip_busy", False)
    home = Path(payload.get("home", str(Path.home())))
    applications = Path(payload.get("applications", "/Applications"))
    cache_owners = {spec[0]: spec[4] for spec in known_cache_specs(home)}
    trash_root = Path(args.trash_dir).expanduser().absolute()
    results: list[dict[str, Any]] = []
    skipped: list[dict[str, Any]] = []
    skipped_ids: set[str] = set()
    completed_moves: dict[str, tuple[int, int]] = {}
    failure = None
    before = available_bytes(Path.home())

    def record_skip(item: dict[str, Any], error: BusyCandidateError) -> None:
        skipped.append({"id": item["id"], "label": item.get("label", item["id"]),
                        "path": item.get("path"), "kind": "busy", "reason": str(error)})
        skipped_ids.add(item["id"])

    process_token = _PROCESS_SNAPSHOT.set({})
    preflight_id = None
    try:
        # Validate EVERY selected identity and policy before consulting activity.
        # A busy item must not hide a changed path or an unapproved selection.
        for item in selected:
            preflight_id = item["id"]
            validate_policy_item(item, payload)
            validate_apply_identity(item)
        preflight_id = None
        open_paths = open_file_paths()
        if open_paths is None:
            raise RuntimeError(PolicyMessages.OPEN_INSPECTION_FAILED)
        for item in selected:
            preflight_id = item["id"]
            try:
                validate_apply_item(item, open_paths, cache_owners, applications, identity_checked=True, audit_home=home)
            except BusyCandidateError as error:
                if not skip_busy or item["action"] != "trash-path":
                    raise
                record_skip(item, error)
    except (RuntimeError, OSError, subprocess.TimeoutExpired) as error:
        if not skip_busy:
            raise
        failure = f"{preflight_id}: {error}" if preflight_id else str(error)
    finally:
        _PROCESS_SNAPSHOT.reset(process_token)

    for item in selected if failure is None else []:
        if item["id"] in skipped_ids:
            continue  # Never retry a preflight skip, even if it becomes idle.
        process_token = _PROCESS_SNAPSHOT.set({})
        try:
            fresh_paths = open_file_paths() if item.get("path") else open_paths
            if fresh_paths is None:
                raise RuntimeError(PolicyMessages.OPEN_INSPECTION_FAILED)
            validate_policy_item(item, payload, completed_moves)
            validate_apply_item(item, fresh_paths, cache_owners, applications, audit_home=home)
            completed_artifact = None
            if item.get("path") and ":test-products:" in item["id"]:
                path = Path(item["path"])
                if path.name.endswith(".xctestproducts"):
                    marker = Path(str(path) + COMPLETION_SUFFIX)
                    completed_artifact = (item["bytes"], max(path.stat().st_mtime_ns, marker.stat().st_mtime_ns))
            results.append(apply_item(item, trash_root))
            if completed_artifact is not None:
                completed_moves[item["path"]] = completed_artifact
        except BusyCandidateError as error:
            if skip_busy and item["action"] == "trash-path":
                record_skip(item, error)
                continue
            failure = f"{item['id']}: {error}"
            break
        except (RuntimeError, OSError, subprocess.TimeoutExpired) as error:
            failure = f"{item['id']}: {error}"
            break
        finally:
            _PROCESS_SNAPSHOT.reset(process_token)

    after = available_bytes(Path.home())
    resolved_ids = skipped_ids | {item["id"] for item in results}
    return {
        "applied_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "results": results,
        "skipped": skipped,
        "not_attempted_ids": [item_id for item_id in requested if item_id not in resolved_ids],
        "free_bytes_before": before,
        "free_bytes_after": after,
        "immediate_reclaimed_bytes": max(0, after - before) if before is not None and after is not None else None,
        "failure": failure,
        "note": PolicyMessages.TRASH_NOTE,
    }


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    audit_parser = subparsers.add_parser("audit", help="Run a read-only storage audit.")
    audit_parser.add_argument("--home", default=str(Path.home()))
    audit_parser.add_argument("--applications", default="/Applications")
    audit_parser.add_argument("--scan-root", action="append", default=[])
    audit_parser.add_argument("--derived-data-root")
    audit_parser.add_argument("--archives-root")
    audit_parser.add_argument("--output-dir", default=".xcode-disk-cleanup-audit")
    audit_parser.add_argument("--test-products-keep-latest", type=int, default=0)
    audit_parser.add_argument("--test-products-min-age-hours", type=int, default=1)
    audit_parser.add_argument("--test-products-project-policies", default="{}")
    audit_parser.add_argument("--exclude-path", action="append", default=[])
    audit_parser.add_argument("--require-idle", action="store_true")
    audit_parser.add_argument("--progress", action="store_true")
    audit_parser.add_argument("--recheck-group", choices=["caches", "logs", "bundles", "codex", "access", "activity", "paths"])
    audit_parser.add_argument("--recheck-path")

    apply_parser = subparsers.add_parser("apply", help="Apply exact approved candidate IDs.")
    apply_parser.add_argument("--audit-file", required=True)
    apply_parser.add_argument("--ids", nargs="+", required=True)
    apply_parser.add_argument("--confirm", required=True)
    apply_parser.add_argument("--confirm-irreversible")
    apply_parser.add_argument("--skip-busy", action="store_true", help=PolicyMessages.SKIP_BUSY_HELP)
    apply_parser.add_argument("--trash-dir", default=str(Path.home() / ".Trash"))
    apply_parser.add_argument("--output")
    return parser


def main() -> int:
    args = build_parser().parse_args()
    try:
        if args.command == "audit":
            payload = audit(args)
            output_dir = Path(args.output_dir)
            output_dir.mkdir(parents=True, exist_ok=True)
            json_path = output_dir / "audit.json"
            markdown_path = output_dir / "report.md"
            json_path.write_text(json.dumps(payload, indent=2) + "\n")
            if payload.get("recheck"):
                return 0
            emit_stage(args, "finishing")
            markdown_path.write_text(markdown_report(payload))
            print(markdown_path)
            return 0

        result = apply_cleanup(args)
        rendered = json.dumps(result, indent=2) + "\n"
        if args.output:
            Path(args.output).write_text(rendered)
        if not args.output:
            print(rendered, end="")
        if result["failure"]:
            print(f"error: {result['failure']}", file=sys.stderr)
            return 2
        return 0
    except (RuntimeError, OSError, json.JSONDecodeError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
