"""Bounded, user-selected Xcode locations. A selected root is never a cleanup item."""

import hashlib
import os
import re
from pathlib import Path

from .messages import PolicyMessages


SHARED_CACHES = frozenset({"ModuleCache", "ModuleCache.noindex", "SDKExplicitPrecompiledModules",
                           "SDKStatCaches.noindex", "SymbolCache.noindex", "CompilationCache.noindex"})
GENERATED = frozenset({"Build", "Index", "Index.noindex", "Logs", "ModuleCache.noindex", "SourcePackages",
                       "TextIndex", "IndexDataStore", "SourceControl", "BuildProfile", "SymbolCache.noindex",
                       "CompilationCache.noindex", "SDKStatCaches.noindex", "SDKExplicitPrecompiledModules"})


def overlaps(a, b):
    return a == b or a in b.parents or b in a.parents


def xcode_roots(home, derived=None, archives=None):
    default = home / "Library/Developer/Xcode"
    result = {"derived": [default / "DerivedData"], "archives": [default / "Archives"]}
    reserved = [*result["derived"], *result["archives"]]
    for kind, value in (("derived", derived), ("archives", archives)):
        if value is None:
            continue
        if not isinstance(value, str) or not value:
            raise RuntimeError(PolicyMessages.INVALID_XCODE_ROOT.format(path=value))
        root = Path(value)
        if root == result[kind][0]:
            continue
        # Support dedicated folders in the user's home or on a mounted volume,
        # never a volume root, project tree root, system directory, or symlink.
        external = len(root.parts) >= 4 and root.parts[:2] == ("/", "Volumes")
        broad = {home / name for name in ("Library", "Desktop", "Documents", "Downloads", "Developer",
                                          "Applications", "Movies", "Music", "Pictures", "Public")}
        valid = (root.is_absolute() and (home in root.parents or external)
                 and root not in broad and not any(overlaps(root, path) for path in reserved)
                 and not any(part.startswith(".") or part.endswith((".app", ".xcarchive", ".xcodeproj", ".xcworkspace"))
                             for part in root.parts)
                 and root == root.resolve(strict=False) and root.is_dir() and root.stat().st_uid == os.getuid()
                 and not (root / ".git").exists() and not (root / "Package.swift").exists())
        if not valid:
            raise RuntimeError(PolicyMessages.INVALID_XCODE_ROOT.format(path=root))
        result[kind].append(root)
        reserved.append(root)
    return result


def root_key(root):
    return hashlib.sha256(os.fsencode(root)).hexdigest()


def archive_rank(entry):
    def numeric(value):
        parts = [int(n) for n in value.split(".")]
        while len(parts) > 1 and parts[-1] == 0:
            parts.pop()
        return tuple(parts)
    return numeric(entry["version"]), numeric(entry["build"])


def crosses_xcode_root(path, candidate_id, locations):
    """A general cache or log action cannot bypass the protections of a custom root."""
    if not path or not any(len(roots) > 1 for roots in locations.values()):
        return False
    try:
        target = Path(path).resolve(strict=False)
    except (OSError, RuntimeError):
        return True  # Can't prove this candidate is outside a protected location.
    for kind, roots in locations.items():
        for root in roots[1:]:
            if not overlaps(target, root):
                continue
            prefix = candidate_id.partition(":")[0]
            if kind == "derived" and prefix in {"derived-project", "derived-missing"} and target.parent == root:
                continue
            if kind == "archives" and prefix in {"archive", "archive-orphan"} and target.parent.parent == root:
                continue
            return True
    return False


def recognizable_product(path, workspace):
    """Require actual project metadata plus a generated layout, not just a folder name."""
    if (not isinstance(workspace, str) or not workspace or not Path(workspace).is_absolute()
            or (Path(workspace).suffix not in {".xcodeproj", ".xcworkspace"} and Path(workspace).name != "Package.swift")
            or overlaps(path, Path(workspace).resolve(strict=False))
            or path.name in SHARED_CACHES or not (path / "info.plist").is_file()
            or (path / "info.plist").is_symlink()):
        return False
    try:
        children = list(path.iterdir())
    except OSError:
        return False
    return (any(p.name in GENERATED and p.is_dir() and not p.is_symlink() for p in children)
            and all(not p.is_symlink() and p.name in GENERATED | {"info.plist", ".DS_Store"}
                    for p in children))


def archive_identity(info):
    props = info.get("ApplicationProperties")
    return (isinstance(props, dict) and isinstance(props.get("CFBundleIdentifier"), str)
            and bool(props["CFBundleIdentifier"].strip())
            and all(re.fullmatch(r"[0-9]{1,15}(?:\.[0-9]{1,15}){0,5}", str(props.get(key, ""))) is not None
                    for key in ("CFBundleShortVersionString", "CFBundleVersion"))
            and ("Distributions" not in info or isinstance(info["Distributions"], list)))
