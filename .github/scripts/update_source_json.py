#!/usr/bin/env python3
"""Update SideStore / AltStore 2.0 source.json with a new release entry."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import plistlib


def extract_privacy_permissions(info_plist_path: Path) -> dict[str, str]:
    """Extract NS*UsageDescription entries from Info.plist in sorted key order."""
    with info_plist_path.open("rb") as f:
        plist_data = plistlib.load(f)

    privacy: dict[str, str] = {}
    for key in sorted(plist_data):
        if key.startswith("NS") and key.endswith("UsageDescription"):
            value = plist_data[key]
            if isinstance(value, str) and value.strip():
                privacy[key] = value
    return privacy


def find_existing_versions(existing_path: Path, bundle_id: str) -> list[dict]:
    """Load existing versions array matching bundle_id (fallback to apps[0])."""
    if not existing_path.is_file():
        return []

    existing_data = json.loads(existing_path.read_text(encoding="utf-8"))
    apps = existing_data.get("apps")
    if not isinstance(apps, list) or not apps:
        return []

    matched = next(
        (app for app in apps if app.get("bundleIdentifier") == bundle_id),
        apps[0],
    )
    versions = matched.get("versions")
    return list(versions) if isinstance(versions, list) else []


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Prepend a release version entry to SideStore source.json."
    )
    parser.add_argument("--template", required=True, type=Path, help="Path to template source.json")
    parser.add_argument("--existing", type=Path, help="Path to existing gh-pages source.json")
    parser.add_argument("--output", required=True, type=Path, help="Output path for source.json")
    parser.add_argument("--info-plist", type=Path, help="Path to iOS Runner Info.plist")
    parser.add_argument("--version", required=True, help="Semantic version (e.g. 1.0.0)")
    parser.add_argument("--build-version", required=True, help="Build number (e.g. 1)")
    parser.add_argument("--download-url", required=True, help="Direct HTTPS URL to .ipa")
    parser.add_argument("--size", required=True, type=int, help=".ipa file size in bytes")
    parser.add_argument("--sha256", required=True, help="SHA-256 hex digest of .ipa")
    parser.add_argument("--min-os-version", default="15.0", help="Minimum iOS version")
    parser.add_argument("--date", default="", help="ISO 8601 release timestamp")
    parser.add_argument("--release-notes", default="", help="Release notes text")
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    data = json.loads(args.template.read_text(encoding="utf-8"))
    target_app = data["apps"][0]
    bundle_id = target_app["bundleIdentifier"]

    versions = find_existing_versions(args.existing, bundle_id) if args.existing else []

    permissions = target_app.setdefault("appPermissions", {})
    if not isinstance(permissions.get("entitlements"), list):
        permissions["entitlements"] = []
    if args.info_plist and args.info_plist.is_file():
        permissions["privacy"] = extract_privacy_permissions(args.info_plist)

    release_date = args.date.strip() or datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    notes = args.release_notes.strip() or f"Nexus {args.version} リリース"
    build_ver = str(args.build_version)

    new_version = {
        "version": args.version,
        "buildVersion": build_ver,
        "date": release_date,
        "localizedDescription": notes,
        "downloadURL": args.download_url,
        "size": args.size,
        "sha256": args.sha256.lower(),
        "minOSVersion": args.min_os_version,
    }

    filtered_versions = [
        entry
        for entry in versions
        if not (
            entry.get("version") == args.version
            and str(entry.get("buildVersion", "")) == build_ver
        )
    ]
    target_app["versions"] = [new_version, *filtered_versions]

    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(
        json.dumps(data, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
