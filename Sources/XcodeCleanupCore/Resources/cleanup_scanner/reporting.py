"""Render an existing audit without inspecting or changing the file system."""

from __future__ import annotations

from typing import Any


def gibibytes(value: int) -> str:
    return f"{value / (1024 ** 3):.2f} GiB"


def markdown_report(payload: dict[str, Any]) -> str:
    candidates = payload["candidates"]
    lines = [
        "# Mac cleanup audit",
        "",
        f"Created: {payload['created_at']}",
        "",
        "No cleanup has been performed. Candidate sizes are not additive on APFS.",
        "",
        "| ID | Category | Risk | Recoverable | Candidate | Action |",
        "|---|---|---:|---:|---|---|",
    ]
    for item in candidates:
        lines.append(
            f"| `{item['id']}` | {item['category']} | {item['risk']} | "
            f"{gibibytes(item['bytes'])} | {item['label']} | {item['action']} |"
        )
    lines.extend(
        [
            "",
            f"Actionable candidate size: **{gibibytes(payload.get('actionable_bytes', 0))}**",
            f"Preserve/review size: **{gibibytes(payload.get('bytes_by_risk', {}).get('preserve', 0))}**",
            "",
            "Review each item’s evidence and regeneration cost before approving exact IDs.",
        ]
    )
    return "\n".join(lines) + "\n"
