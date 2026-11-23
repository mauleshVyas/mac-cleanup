"""Read-only CoreSimulator device names and DeviceSupport folder formatting."""

from __future__ import annotations

import plistlib
import re
from pathlib import Path
from typing import Any, Iterable

from .messages import PolicyMessages


DEVICE_SUPPORT_NAME = re.compile(
    r"(?:(?P<model>\S+)\s+)?(?P<version>\d+(?:\.\d+)+)\s+"
    r"\([^)]+\)(?:\s+(?P<variant>.+))?"
)
DEVICE_MODEL_IDENTIFIER = re.compile(r"(?:iPhone|iPad|iPod|Watch|AppleTV|RealityDevice)\d+,\d+")
DEVICE_TYPE_ROOTS = (
    Path("/Library/Developer/CoreSimulator/Profiles/DeviceTypes"),
    *(Path("/Applications/Xcode.app/Contents/Developer/Platforms") / platform
      / "Library/Developer/CoreSimulator/Profiles/DeviceTypes"
      for platform in ("iPhoneOS.platform", "AppleTVOS.platform", "WatchOS.platform", "XROS.platform")),
)
MAX_DEVICE_TYPE_PROFILES = 512
MAX_DEVICE_TYPE_PLIST_BYTES = 1024 * 1024


def device_type_plist(path: Path) -> dict[str, Any]:
    """Optional, bounded display metadata; malformed catalogs must not break an audit."""
    try:
        if path.is_symlink() or not path.is_file():
            return {}
        with path.open("rb") as stream:
            data = stream.read(MAX_DEVICE_TYPE_PLIST_BYTES + 1)
        if len(data) > MAX_DEVICE_TYPE_PLIST_BYTES:
            return {}
        value = plistlib.loads(data)
        return value if isinstance(value, dict) else {}
    except Exception:
        # XML and binary plist decoders raise several different malformed-input
        # errors. This optional label source must never affect cleanup authority.
        return {}


def device_support_model_names(roots: Iterable[Path] | None = None) -> dict[str, str]:
    """Read Apple model names offline; ambiguous identifiers intentionally stay raw."""
    names: dict[str, set[str]] = {}
    for root in DEVICE_TYPE_ROOTS if roots is None else roots:
        try:
            entries = []
            for index, entry in enumerate(root.iterdir()):
                if index >= MAX_DEVICE_TYPE_PROFILES:
                    entries = []  # Do not resolve names from an incomplete catalog.
                    break
                entries.append(entry)
        except OSError:
            continue
        for entry in sorted(entries):
            try:
                if entry.suffix != ".simdevicetype" or entry.is_symlink():
                    continue
            except OSError:
                continue
            info = device_type_plist(entry / "Contents/Info.plist")
            profile = device_type_plist(entry / "Contents/Resources/profile.plist")
            name = info.get("CFBundleName")
            if (not isinstance(name, str) or not name.strip() or len(name) > 160
                    or any(ord(char) < 32 or ord(char) == 127 for char in name)):
                continue
            represented = profile.get("representedModelIdentifiers", [])
            models = represented if isinstance(represented, list) else []
            for model in [profile.get("modelIdentifier"), *models]:
                if isinstance(model, str) and DEVICE_MODEL_IDENTIFIER.fullmatch(model):
                    names.setdefault(model, set()).add(name.strip())
    return {model: next(iter(values)) for model, values in names.items() if len(values) == 1}


def device_support_label(platform: str, folder: str, model_names: dict[str, str]) -> str:
    match = DEVICE_SUPPORT_NAME.fullmatch(folder)
    if match and match["model"] in model_names:
        # Keep the original OS/build/variant suffix intact. This is display-only;
        # retention and mutation identity still use the original folder/model.
        return PolicyMessages.DEVICE_SUPPORT_LABEL.format(
            name=model_names[match["model"]], platform=platform,
            release=folder[match.end("model"):].strip(),
        )
    return PolicyMessages.DEVICE_SUPPORT_FALLBACK.format(platform=platform, folder=folder)
