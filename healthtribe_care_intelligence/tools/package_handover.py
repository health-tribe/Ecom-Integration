#!/usr/bin/env python3
"""
Packages HealthTribe_Care_Intelligence_V1.2_Developer_Source.zip and
HealthTribe_Care_Intelligence_V1.2_Technical_Resources.zip under
Handover/HealthTribe_Care_Intelligence_V1.2/, writes HANDOVER_MANIFEST.json
with SHA-256 hashes, and verifies archive integrity.
Preserves V1.0 and V1.1 handover folders untouched.
"""
import hashlib
import json
import pathlib
import subprocess
import zipfile

PKG_ROOT = pathlib.Path(__file__).resolve().parent.parent
WORKSPACE = PKG_ROOT.parent
HANDOVER = WORKSPACE / "Handover" / "HealthTribe_Care_Intelligence_V1.2"
HANDOVER.mkdir(parents=True, exist_ok=True)

EXCLUDE_PARTS = {
    ".dart_tool",
    "build",
    "Pods",
    ".symlinks",
    "ephemeral",
    ".gradle",
    ".git",
    "__pycache__",
}


def sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while chunk := f.read(65536):
            h.update(chunk)
    return h.hexdigest()


def current_git_head() -> str:
    res = subprocess.run(
        ["git", "-C", str(PKG_ROOT), "rev-parse", "HEAD"],
        capture_output=True,
        text=True,
        check=True,
    )
    return res.stdout.strip()


def build_developer_source_zip() -> pathlib.Path:
    out_zip = HANDOVER / "HealthTribe_Care_Intelligence_V1.2_Developer_Source.zip"
    with zipfile.ZipFile(out_zip, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for path in sorted(PKG_ROOT.rglob("*")):
            if not path.is_file():
                continue
            rel = path.relative_to(PKG_ROOT)
            if any(part in EXCLUDE_PARTS for part in rel.parts) or path.name == ".DS_Store":
                continue
            zf.write(path, arcname=str(pathlib.Path("healthtribe_care_intelligence") / rel))
    return out_zip


def build_technical_resources_zip() -> pathlib.Path:
    out_zip = HANDOVER / "HealthTribe_Care_Intelligence_V1.2_Technical_Resources.zip"
    with zipfile.ZipFile(out_zip, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for folder in ("docs", "contracts", "integration"):
            base = PKG_ROOT / folder
            for path in sorted(base.rglob("*")):
                if path.is_file() and path.name != ".DS_Store":
                    rel = path.relative_to(PKG_ROOT)
                    zf.write(path, arcname=str(pathlib.Path("resources") / rel))
        for path in sorted(HANDOVER.iterdir()):
            if path.is_file() and not path.name.endswith(".zip") and path.name != "HANDOVER_MANIFEST.json":
                zf.write(path, arcname=str(pathlib.Path("handover_docs") / path.name))
    return out_zip


def verify_zip(path: pathlib.Path) -> int:
    with zipfile.ZipFile(path, "r") as zf:
        bad = zf.testzip()
        if bad is not None:
            raise RuntimeError(f"Corrupted entry in {path}: {bad}")
        return len(zf.namelist())


def main():
    dev_zip = build_developer_source_zip()
    tech_zip = build_technical_resources_zip()

    dev_entries = verify_zip(dev_zip)
    tech_entries = verify_zip(tech_zip)

    files_manifest = []
    for path in sorted(HANDOVER.iterdir()):
        if path.is_file() and path.name != "HANDOVER_MANIFEST.json":
            files_manifest.append({
                "filename": path.name,
                "size_bytes": path.stat().st_size,
                "sha256": sha256_file(path),
            })

    manifest = {
        "package": "healthtribe_care_intelligence",
        "version": "1.2.0",
        "v1_0_baseline_tag": "v1.0",
        "v1_1_baseline_tag": "v1.1",
        "package_git_commit": current_git_head(),
        "parent_baseline_git_commit": "9078266ab73b069905aba0c6d9acecf8f24f0ef2",
        "archives": {
            dev_zip.name: {
                "entry_count": dev_entries,
                "size_bytes": dev_zip.stat().st_size,
                "sha256": sha256_file(dev_zip),
            },
            tech_zip.name: {
                "entry_count": tech_entries,
                "size_bytes": tech_zip.stat().st_size,
                "sha256": sha256_file(tech_zip),
            },
        },
        "deliverables": files_manifest,
    }
    (HANDOVER / "HANDOVER_MANIFEST.json").write_text(json.dumps(manifest, indent=2))
    print(
        "Packaged & verified:",
        dev_zip.name,
        f"({dev_entries} entries)",
        tech_zip.name,
        f"({tech_entries} entries)",
    )


if __name__ == "__main__":
    main()
