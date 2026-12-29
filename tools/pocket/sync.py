#!/usr/bin/env python3
"""Incremental media importer for DJI Osmo Pocket 4 volumes.

Scans <volume>/DCIM/ for video and photo files (whitelist), skips low-res .LRF
and sidecar files, organizes into <dest>/YYYY-MM-DD/, and records imported
fingerprints in a local state file without touching the camera card.
"""

from __future__ import annotations

import argparse
import datetime
import json
import os
import re
import shutil
import sys
from pathlib import Path
from typing import Any

ALLOWED_EXTENSIONS = {".mp4", ".mov", ".jpg", ".jpeg", ".dng"}
DEFAULT_VOLUME = "/Volumes/Pocket4"
DEFAULT_DEST = "~/Movies/Pocket"
DJI_DATE_RE = re.compile(r"DJI_(\d{4})(\d{2})(\d{2})\d{6}", re.IGNORECASE)


def resolve_dest(dest: str | None) -> Path:
    raw = (dest or "").strip() or DEFAULT_DEST
    return Path(os.path.expanduser(raw)).resolve()


def display_dest(dest: str | None) -> str:
    raw = (dest or "").strip() or DEFAULT_DEST
    expanded = os.path.expanduser(raw)
    home = os.path.expanduser("~")
    if expanded == home:
        return "~"
    if expanded.startswith(home + os.sep):
        return "~" + expanded[len(home):]
    return expanded


def extract_date(filename: str, mtime: float) -> str:
    match = DJI_DATE_RE.search(filename)
    if match:
        year, month, day = (int(match.group(1)), int(match.group(2)), int(match.group(3)))
        try:
            return datetime.date(year, month, day).isoformat()
        except ValueError:
            pass
    return datetime.datetime.fromtimestamp(mtime).strftime("%Y-%m-%d")


def make_fingerprint(filename: str, size: int, date_str: str) -> str:
    return f"{filename}|{size}|{date_str}"


def load_state(state_path: Path) -> dict[str, Any]:
    try:
        data = json.loads(state_path.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            imported = data.get("imported")
            if not isinstance(imported, dict):
                imported = {}
            last_sync = data.get("lastSync")
            if not isinstance(last_sync, dict):
                last_sync = None
            return {"imported": imported, "lastSync": last_sync}
    except (OSError, json.JSONDecodeError):
        pass
    return {"imported": {}, "lastSync": None}


def save_state(state_path: Path, state: dict[str, Any]) -> None:
    state_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = state_path.with_name(f".{state_path.name}.tmp.{os.getpid()}")
    try:
        tmp_path.write_text(
            json.dumps(state, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        os.replace(tmp_path, state_path)
    finally:
        if tmp_path.exists():
            try:
                tmp_path.unlink()
            except OSError:
                pass


def scan_media(volume: Path, dest: Path, state: dict[str, Any]) -> tuple[list[dict[str, Any]], int]:
    dcim = volume / "DCIM"
    if not dcim.is_dir():
        return [], 0

    imported = state.get("imported", {})
    pending: list[dict[str, Any]] = []
    skipped = 0

    for root, dirs, files in os.walk(dcim):
        dirs[:] = sorted(d for d in dirs if not d.startswith("."))
        for name in sorted(files):
            if name.startswith("."):
                continue
            ext = Path(name).suffix.lower()
            if ext not in ALLOWED_EXTENSIONS:
                continue
            src = Path(root) / name
            try:
                st = src.stat()
            except OSError:
                continue
            if not os.path.isfile(src):
                continue
            size = st.st_size
            date_str = extract_date(name, st.st_mtime)
            fp = make_fingerprint(name, size, date_str)
            existing = dest / date_str / name
            already_on_dest = False
            try:
                if existing.is_file() and existing.stat().st_size == size:
                    already_on_dest = True
            except OSError:
                pass
            if fp in imported or already_on_dest:
                skipped += 1
                continue
            pending.append({
                "src": src,
                "name": name,
                "size": size,
                "date": date_str,
                "fingerprint": fp,
            })

    return pending, skipped


def is_subpath(child: Path, parent: Path) -> bool:
    try:
        child.resolve().relative_to(parent.resolve())
        return True
    except ValueError:
        return False


def choose_target_path(day_dir: Path, name: str, size: int) -> Path | None:
    candidate = day_dir / name
    if not candidate.exists():
        return candidate
    try:
        if candidate.is_file() and candidate.stat().st_size == size:
            return None
    except OSError:
        pass
    stem = Path(name).stem
    suffix = Path(name).suffix
    index = 1
    while True:
        alt = day_dir / f"{stem}_{index}{suffix}"
        if not alt.exists():
            return alt
        try:
            if alt.is_file() and alt.stat().st_size == size:
                return None
        except OSError:
            pass
        index += 1


def cmd_status(volume: Path, dest_raw: str | None, state_path: Path) -> dict[str, Any]:
    dest = resolve_dest(dest_raw)
    state = load_state(state_path)
    dcim = volume / "DCIM"
    mounted = volume.is_dir() and dcim.is_dir()
    if not mounted:
        return {
            "mounted": False,
            "volume": str(volume),
            "dest": display_dest(dest_raw),
            "totalCount": 0,
            "pendingCount": 0,
            "pendingBytes": 0,
            "skippedCount": 0,
            "lastSync": state.get("lastSync"),
        }
    pending, skipped = scan_media(volume, dest, state)
    return {
        "mounted": True,
        "volume": str(volume),
        "dest": display_dest(dest_raw),
        "totalCount": len(pending) + skipped,
        "pendingCount": len(pending),
        "pendingBytes": sum(item["size"] for item in pending),
        "skippedCount": skipped,
        "lastSync": state.get("lastSync"),
    }


def cmd_sync(volume: Path, dest_raw: str | None, state_path: Path) -> dict[str, Any]:
    dest = resolve_dest(dest_raw)
    state = load_state(state_path)
    dcim = volume / "DCIM"
    if not (volume.is_dir() and dcim.is_dir()):
        return {
            "ok": False,
            "mounted": False,
            "dest": display_dest(dest_raw),
            "error": "未检测到 Pocket 4 磁盘，请先插线并选择文件传输",
            "lastSync": state.get("lastSync"),
        }
    if is_subpath(dest, volume):
        return {
            "ok": False,
            "mounted": True,
            "dest": display_dest(dest_raw),
            "error": "目标目录不能位于 Pocket 4 磁盘内",
            "lastSync": state.get("lastSync"),
        }

    pending, skipped = scan_media(volume, dest, state)
    copied = 0
    copied_bytes = 0
    errors: list[str] = []

    for item in pending:
        src: Path = item["src"]
        name: str = item["name"]
        size: int = item["size"]
        date_str: str = item["date"]
        fp: str = item["fingerprint"]
        day_dir = dest / date_str
        tmp_path: Path | None = None
        try:
            day_dir.mkdir(parents=True, exist_ok=True)
            target = choose_target_path(day_dir, name, size)
            if target is None:
                skipped += 1
                state["imported"][fp] = {
                    "at": datetime.datetime.now().isoformat(timespec="seconds"),
                    "rel": f"{date_str}/{name}",
                }
                save_state(state_path, state)
                continue
            tmp_path = day_dir / f".{target.name}.part.{os.getpid()}"
            shutil.copy2(src, tmp_path)
            if tmp_path.stat().st_size != size:
                raise OSError(f"文件大小校验不一致: {name}")
            os.replace(tmp_path, target)
            tmp_path = None
            copied += 1
            copied_bytes += size
            state["imported"][fp] = {
                "at": datetime.datetime.now().isoformat(timespec="seconds"),
                "rel": f"{date_str}/{target.name}",
            }
            save_state(state_path, state)
        except OSError as exc:
            errors.append(f"{name}: {exc}")
        finally:
            if tmp_path is not None and tmp_path.exists():
                try:
                    tmp_path.unlink()
                except OSError:
                    pass

    last_sync = {
        "at": datetime.datetime.now().strftime("%Y-%m-%d %H:%M"),
        "copied": copied,
        "skipped": skipped,
        "bytes": copied_bytes,
        "dest": display_dest(dest_raw),
    }
    if not errors or copied > 0:
        state["lastSync"] = last_sync
        save_state(state_path, state)

    remaining_pending, remaining_skipped = scan_media(volume, dest, state)
    result: dict[str, Any] = {
        "ok": len(errors) == 0,
        "mounted": True,
        "volume": str(volume),
        "dest": display_dest(dest_raw),
        "copied": copied,
        "copiedBytes": copied_bytes,
        "totalCount": len(remaining_pending) + remaining_skipped,
        "pendingCount": len(remaining_pending),
        "pendingBytes": sum(item["size"] for item in remaining_pending),
        "skippedCount": remaining_skipped,
        "lastSync": state.get("lastSync"),
    }
    if errors:
        result["error"] = "部分文件同步失败：" + "; ".join(errors[:2])
    return result


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Pocket 4 incremental media importer")
    parser.add_argument("action", choices=("status", "sync"))
    parser.add_argument("--volume", default=DEFAULT_VOLUME)
    parser.add_argument("--dest", default=DEFAULT_DEST)
    parser.add_argument("--state", required=True)
    args = parser.parse_args(argv)

    volume = Path(args.volume)
    state_path = Path(os.path.expanduser(args.state))
    if args.action == "status":
        payload = cmd_status(volume, args.dest, state_path)
    else:
        payload = cmd_sync(volume, args.dest, state_path)
    print(json.dumps(payload, ensure_ascii=False))
    return 0 if payload.get("ok", True) else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
