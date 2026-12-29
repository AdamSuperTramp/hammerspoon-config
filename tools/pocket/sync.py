#!/usr/bin/env python3
"""Incremental media importer for DJI Osmo Pocket 4 volumes.

Scans <volume>/DCIM/ for video and photo files (whitelist), skips low-res .LRF
and sidecar files, preserves original filenames, organizes into
<dest>/YYYY-MM-DD_N/ folders, supports native macOS Finder copy (progress bar)
or direct atomic copy, and records imported fingerprints in a local state file.
"""

from __future__ import annotations

import argparse
import datetime
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any

ALLOWED_EXTENSIONS = {".mp4", ".mov", ".jpg", ".jpeg", ".dng"}
SIDECAR_EXTENSIONS = {".lrf", ".srt"}
DEFAULT_VOLUME = "/Volumes/Pocket4"
DEFAULT_DEST = "~/Movies/Pocket"
DJI_DATE_RE = re.compile(r"DJI_(\d{4})(\d{2})(\d{2})\d{6}", re.IGNORECASE)
DATE_DIR_RE = re.compile(r"^(\d{4}-\d{2}-\d{2})(?:_(\d+))?$")
HS_PLIST = Path.home() / "Library/Preferences/org.hammerspoon.Hammerspoon.plist"

FINDER_COPY_SCRIPT = r"""
on run argv
    set destRoot to POSIX file (item 1 of argv) as alias
    set openRoot to (item 2 of argv) is "1"
    set destFolder to POSIX file (item 3 of argv) as alias
    set srcItems to {}
    repeat with i from 4 to count of argv
        set end of srcItems to (POSIX file (item i of argv) as alias)
    end repeat
    tell application "Finder"
        activate
        if openRoot then
            open destRoot
        end if
        duplicate srcItems to destFolder
    end tell
end run
"""


def read_hs_prefs() -> dict[str, Any]:
    result: dict[str, Any] = {
        "pocketSync": True,
        "pocketDest": DEFAULT_DEST,
        "pocketAutoEject": 60,
    }
    try:
        with HS_PLIST.open("rb") as fh:
            data = plistlib.load(fh)
        prefs = data.get("airCenter.v1")
        if isinstance(prefs, dict):
            if isinstance(prefs.get("pocketSync"), bool):
                result["pocketSync"] = prefs["pocketSync"]
            dest = prefs.get("pocketDest")
            if isinstance(dest, str) and dest.strip():
                result["pocketDest"] = dest.strip()
            eject = prefs.get("pocketAutoEject")
            if isinstance(eject, int) and eject in {0, 1, 30, 60, 180, 300}:
                result["pocketAutoEject"] = eject
    except (OSError, plistlib.InvalidFileException, ValueError):
        pass
    return result


def read_hs_dest() -> str:
    return read_hs_prefs()["pocketDest"]


def resolve_dest_raw(dest: str | None) -> str:
    raw = (dest or "").strip()
    if not raw or raw == "auto":
        return read_hs_dest()
    return raw


def resolve_dest(dest: str | None) -> Path:
    return Path(os.path.expanduser(resolve_dest_raw(dest))).resolve()


def display_dest(dest: str | None) -> str:
    raw = resolve_dest_raw(dest)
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


def inspect_dest_date_dirs(dest: Path) -> tuple[dict[str, Path], int]:
    """Return existing date_str -> folder map and highest numeric _N suffix."""
    date_dirs: dict[str, Path] = {}
    max_index = 0
    if not dest.is_dir():
        return date_dirs, max_index
    try:
        entries = sorted(dest.iterdir(), key=lambda p: p.name)
    except OSError:
        return date_dirs, max_index
    for entry in entries:
        if not entry.is_dir() or entry.name.startswith("."):
            continue
        match = DATE_DIR_RE.match(entry.name)
        if not match:
            continue
        date_str = match.group(1)
        idx_str = match.group(2)
        if idx_str is not None:
            idx = int(idx_str)
            if idx > max_index:
                max_index = idx
            date_dirs[date_str] = entry
        elif date_str not in date_dirs:
            date_dirs[date_str] = entry
    return date_dirs, max_index


def scan_media(volume: Path, dest: Path, state: dict[str, Any]) -> tuple[list[dict[str, Any]], int]:
    dcim = volume / "DCIM"
    if not dcim.is_dir():
        return [], 0

    imported = state.get("imported", {})
    existing_date_dirs, _ = inspect_dest_date_dirs(dest)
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
            already_on_dest = False
            existing_dir = existing_date_dirs.get(date_str)
            if existing_dir is not None:
                candidate = existing_dir / name
                try:
                    if candidate.is_file() and candidate.stat().st_size == size:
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


def scan_cleanable(volume: Path, dest: Path, state: dict[str, Any]) -> tuple[list[dict[str, Any]], int]:
    """Find media on <volume>/DCIM that are BOTH in the ledger AND verified on Mac dest."""
    dcim = volume / "DCIM"
    if not dcim.is_dir():
        return [], 0

    imported = state.get("imported", {})
    existing_date_dirs, _ = inspect_dest_date_dirs(dest)
    cleanable: list[dict[str, Any]] = []
    total_bytes = 0

    for root, dirs, files in os.walk(dcim):
        dirs[:] = sorted(d for d in dirs if not d.startswith("."))
        root_path = Path(root)
        by_stem: dict[str, list[Path]] = {}
        for name in files:
            if name.startswith("."):
                continue
            p = root_path / name
            if p.suffix.lower() in SIDECAR_EXTENSIONS:
                by_stem.setdefault(p.stem.lower(), []).append(p)

        for name in sorted(files):
            if name.startswith("."):
                continue
            src = root_path / name
            if src.suffix.lower() not in ALLOWED_EXTENSIONS:
                continue
            try:
                st = src.stat()
            except OSError:
                continue
            if not src.is_file():
                continue
            size = st.st_size
            date_str = extract_date(name, st.st_mtime)
            fp = make_fingerprint(name, size, date_str)
            if fp not in imported:
                continue

            # Double-check: the synced copy MUST actually exist on Mac dest with exact size.
            verified_on_mac = False
            rel = imported.get(fp, {}).get("rel") if isinstance(imported.get(fp), dict) else None
            candidates: list[Path] = []
            if isinstance(rel, str) and rel:
                candidates.append(dest / rel)
            existing_dir = existing_date_dirs.get(date_str)
            if existing_dir is not None:
                candidates.append(existing_dir / name)
            for cand in candidates:
                try:
                    if cand.is_file() and cand.stat().st_size == size:
                        verified_on_mac = True
                        break
                except OSError:
                    continue
            if not verified_on_mac:
                continue

            sidecars: list[Path] = []
            sidecar_bytes = 0
            for sc in sorted(by_stem.get(src.stem.lower(), [])):
                try:
                    if sc.is_file():
                        sidecars.append(sc)
                        sidecar_bytes += sc.stat().st_size
                except OSError:
                    continue

            cleanable.append({
                "src": src,
                "name": name,
                "size": size,
                "sidecars": sidecars,
                "sidecarBytes": sidecar_bytes,
            })
            total_bytes += size + sidecar_bytes

    return cleanable, total_bytes


def safe_unlink_within(path: Path, allowed_root: Path) -> bool:
    """Strictly refuse to delete anything outside allowed_root (never touches Mac dest)."""
    resolved_root = allowed_root.resolve()
    resolved_path = path.resolve()
    if resolved_path == resolved_root or not is_subpath(resolved_path, resolved_root):
        return False
    if resolved_path.is_file() or resolved_path.is_symlink():
        resolved_path.unlink()
        return True
    return False


def clear_volume_trashes(volume: Path) -> int:
    """Reclaim space trapped in <volume>/.Trashes without touching anything outside volume."""
    trashes = volume / ".Trashes"
    if not trashes.is_dir():
        return 0
    freed = 0
    resolved_trashes = trashes.resolve()
    for root, dirs, files in os.walk(trashes, topdown=False):
        root_path = Path(root)
        for name in files:
            p = root_path / name
            try:
                if not is_subpath(p, resolved_trashes):
                    continue
                size = p.stat().st_size if p.is_file() and not p.is_symlink() else 0
                p.unlink()
                freed += size
            except OSError:
                pass
        for name in dirs:
            d = root_path / name
            try:
                if d.resolve() != resolved_trashes and is_subpath(d, resolved_trashes):
                    d.rmdir()
            except OSError:
                pass
    return freed


def is_subpath(child: Path, parent: Path) -> bool:
    try:
        child.resolve().relative_to(parent.resolve())
        return True
    except ValueError:
        return False


def plan_day_dirs(dest: Path, pending: list[dict[str, Any]]) -> dict[str, Path]:
    existing_date_dirs, max_index = inspect_dest_date_dirs(dest)
    planned: dict[str, Path] = {}
    for date_str in sorted({item["date"] for item in pending}):
        if date_str in existing_date_dirs:
            planned[date_str] = existing_date_dirs[date_str]
        else:
            max_index += 1
            planned[date_str] = dest / f"{date_str}_{max_index}"
    return planned


def copy_group_direct(
    day_dir: Path,
    items: list[dict[str, Any]],
    state: dict[str, Any],
    state_path: Path,
) -> tuple[int, int, int, list[str]]:
    copied = 0
    copied_bytes = 0
    skipped = 0
    errors: list[str] = []

    day_dir.mkdir(parents=True, exist_ok=True)
    for item in items:
        src: Path = item["src"]
        name: str = item["name"]
        size: int = item["size"]
        fp: str = item["fingerprint"]
        target = day_dir / name
        if target.exists():
            try:
                if target.is_file() and target.stat().st_size == size:
                    skipped += 1
                    state["imported"][fp] = {
                        "at": datetime.datetime.now().isoformat(timespec="seconds"),
                        "rel": f"{day_dir.name}/{name}",
                    }
                    save_state(state_path, state)
                    continue
            except OSError:
                pass
            errors.append(f"{name}: 目标目录已存在同名但大小不同的文件，已跳过")
            continue

        tmp_path = day_dir / f".{name}.part.{os.getpid()}"
        try:
            shutil.copy2(src, tmp_path)
            if tmp_path.stat().st_size != size:
                raise OSError(f"文件大小校验不一致: {name}")
            os.replace(tmp_path, target)
            tmp_path = None
            copied += 1
            copied_bytes += size
            state["imported"][fp] = {
                "at": datetime.datetime.now().isoformat(timespec="seconds"),
                "rel": f"{day_dir.name}/{name}",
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

    return copied, copied_bytes, skipped, errors


def copy_group_finder(
    dest_root: Path,
    open_root: bool,
    day_dir: Path,
    items: list[dict[str, Any]],
    state: dict[str, Any],
    state_path: Path,
) -> tuple[int, int, int, list[str], bool]:
    copied = 0
    copied_bytes = 0
    skipped = 0
    errors: list[str] = []
    canceled = False

    day_dir.mkdir(parents=True, exist_ok=True)
    to_copy: list[dict[str, Any]] = []
    for item in items:
        name: str = item["name"]
        size: int = item["size"]
        fp: str = item["fingerprint"]
        target = day_dir / name
        if target.exists():
            try:
                if target.is_file() and target.stat().st_size == size:
                    skipped += 1
                    state["imported"][fp] = {
                        "at": datetime.datetime.now().isoformat(timespec="seconds"),
                        "rel": f"{day_dir.name}/{name}",
                    }
                    save_state(state_path, state)
                    continue
            except OSError:
                pass
            errors.append(f"{name}: 目标目录已存在同名但大小不同的文件，已跳过")
            continue
        to_copy.append(item)

    if not to_copy:
        return copied, copied_bytes, skipped, errors, canceled

    argv = [str(dest_root), "1" if open_root else "0", str(day_dir)] + [str(item["src"]) for item in to_copy]
    proc = subprocess.run(
        ["/usr/bin/osascript", "-e", FINDER_COPY_SCRIPT, *argv],
        capture_output=True,
        text=True,
        check=False,
    )
    stderr = (proc.stderr or "").strip()
    if proc.returncode != 0:
        if "-1743" in stderr or "Not authorized" in stderr:
            errors.append("请在「系统设置 → 隐私与安全性 → 自动化」中允许控制访达（Finder）")
        elif "-128" in stderr or "User canceled" in stderr:
            canceled = True
        else:
            errors.append(stderr or "访达拷贝未完成")

    for item in to_copy:
        name = item["name"]
        size = item["size"]
        fp = item["fingerprint"]
        target = day_dir / name
        try:
            if target.is_file() and target.stat().st_size == size:
                copied += 1
                copied_bytes += size
                state["imported"][fp] = {
                    "at": datetime.datetime.now().isoformat(timespec="seconds"),
                    "rel": f"{day_dir.name}/{name}",
                }
        except OSError:
            pass

    if copied > 0:
        save_state(state_path, state)
    return copied, copied_bytes, skipped, errors, canceled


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
            "cleanableCount": 0,
            "cleanableBytes": 0,
            "importedCount": len(state.get("imported", {})),
            "lastSync": state.get("lastSync"),
        }
    pending, skipped = scan_media(volume, dest, state)
    cleanable, cleanable_bytes = scan_cleanable(volume, dest, state)
    return {
        "mounted": True,
        "volume": str(volume),
        "dest": display_dest(dest_raw),
        "totalCount": len(pending) + skipped,
        "pendingCount": len(pending),
        "pendingBytes": sum(item["size"] for item in pending),
        "skippedCount": skipped,
        "cleanableCount": len(cleanable),
        "cleanableBytes": cleanable_bytes,
        "importedCount": len(state.get("imported", {})),
        "lastSync": state.get("lastSync"),
    }


def cmd_clean(volume: Path, dest_raw: str | None, state_path: Path) -> dict[str, Any]:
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
    if is_subpath(dest, volume) or is_subpath(volume, dest):
        return {
            "ok": False,
            "mounted": True,
            "dest": display_dest(dest_raw),
            "error": "目标目录与 Pocket 4 路径重叠，已中止清理",
            "lastSync": state.get("lastSync"),
        }

    cleanable, _ = scan_cleanable(volume, dest, state)
    deleted_media = 0
    deleted_sidecars = 0
    freed_bytes = 0
    errors: list[str] = []

    for item in cleanable:
        src: Path = item["src"]
        size: int = item["size"]
        try:
            if safe_unlink_within(src, dcim):
                deleted_media += 1
                freed_bytes += size
                for sc in item["sidecars"]:
                    try:
                        sc_size = sc.stat().st_size if sc.is_file() else 0
                        if safe_unlink_within(sc, dcim):
                            deleted_sidecars += 1
                            freed_bytes += sc_size
                    except OSError as exc:
                        errors.append(f"{sc.name}: {exc}")
        except OSError as exc:
            errors.append(f"{item['name']}: {exc}")

    trashes_freed = clear_volume_trashes(volume)
    freed_bytes += trashes_freed

    status_after = cmd_status(volume, dest_raw, state_path)
    status_after.update({
        "ok": len(errors) == 0,
        "cleaned": True,
        "deletedMedia": deleted_media,
        "deletedSidecars": deleted_sidecars,
        "trashesFreedBytes": trashes_freed,
        "freedBytes": freed_bytes,
    })
    if errors:
        status_after["error"] = "部分文件清理失败：" + "；".join(errors[:2])
    return status_after


def cmd_reset(volume: Path, dest_raw: str | None, state_path: Path) -> dict[str, Any]:
    save_state(state_path, {"imported": {}, "lastSync": None})
    payload = cmd_status(volume, dest_raw, state_path)
    payload["reset"] = True
    return payload


def cmd_prefs(
    state_path: Path,
    set_sync: int | None,
    set_dest: str | None,
    set_auto_eject: int | None,
) -> dict[str, Any]:
    patch_parts: list[str] = []
    if set_sync is not None:
        patch_parts.append(f"pocketSync={'true' if set_sync else 'false'}")
    if set_dest is not None:
        normalized = "" if set_dest.strip() in ("", DEFAULT_DEST) else display_dest(set_dest)
        escaped = normalized.replace("\\", "\\\\").replace('"', '\\"')
        patch_parts.append(f'pocketDest="{escaped}"')
    if set_auto_eject is not None:
        patch_parts.append(f"pocketAutoEject={set_auto_eject}")

    ok = True
    error: str | None = None
    if patch_parts:
        hs_bin = "/Applications/Hammerspoon.app/Contents/Frameworks/hs/hs"
        if not os.path.isfile(hs_bin):
            hs_bin = shutil.which("hs") or hs_bin
        lua_expr = f"print(updatePocketPrefs and updatePocketPrefs({{{', '.join(patch_parts)}}}) and 'OK' or 'FAIL')"
        proc = subprocess.run([hs_bin, "-c", lua_expr], capture_output=True, text=True, check=False)
        if proc.returncode != 0 or "OK" not in (proc.stdout or ""):
            ok = False
            error = "未能写入 Hammerspoon 配置，请确认 Hammerspoon 正在运行"

    prefs = read_hs_prefs()
    state = load_state(state_path)
    payload: dict[str, Any] = {
        "ok": ok,
        "pocketSync": prefs["pocketSync"],
        "pocketDest": display_dest(prefs["pocketDest"]),
        "pocketAutoEject": prefs["pocketAutoEject"],
        "importedCount": len(state.get("imported", {})),
        "lastSync": state.get("lastSync"),
    }
    if error:
        payload["error"] = error
    return payload


def cmd_sync(volume: Path, dest_raw: str | None, state_path: Path, via: str) -> dict[str, Any]:
    dest = resolve_dest(dest_raw)
    state = load_state(state_path)
    dcim = volume / "DCIM"
    if not (volume.is_dir() and dcim.is_dir()):
        return {
            "ok": False,
            "mounted": False,
            "dest": display_dest(dest_raw),
            "error": "未检测到 Pocket 4 磁盘，请先插线并选择文件传输",
            "importedCount": len(state.get("imported", {})),
            "lastSync": state.get("lastSync"),
        }
    if is_subpath(dest, volume):
        return {
            "ok": False,
            "mounted": True,
            "dest": display_dest(dest_raw),
            "error": "目标目录不能位于 Pocket 4 磁盘内",
            "importedCount": len(state.get("imported", {})),
            "lastSync": state.get("lastSync"),
        }

    pending, skipped = scan_media(volume, dest, state)
    planned_dirs = plan_day_dirs(dest, pending)
    grouped: dict[str, list[dict[str, Any]]] = {}
    for item in pending:
        grouped.setdefault(item["date"], []).append(item)

    copied = 0
    copied_bytes = 0
    errors: list[str] = []
    canceled = False

    opened_finder = False
    for date_str in sorted(grouped.keys()):
        day_dir = planned_dirs[date_str]
        if via == "finder":
            c, b, s, errs, was_canceled = copy_group_finder(
                dest, not opened_finder, day_dir, grouped[date_str], state, state_path
            )
            opened_finder = True
            copied += c
            copied_bytes += b
            skipped += s
            errors.extend(errs)
            if was_canceled:
                canceled = True
                break
        else:
            c, b, s, errs = copy_group_direct(day_dir, grouped[date_str], state, state_path)
            copied += c
            copied_bytes += b
            skipped += s
            errors.extend(errs)

    last_sync = {
        "at": datetime.datetime.now().strftime("%Y-%m-%d %H:%M"),
        "copied": copied,
        "skipped": skipped,
        "bytes": copied_bytes,
        "dest": display_dest(dest_raw),
    }
    if (not errors and not canceled) or copied > 0:
        state["lastSync"] = last_sync
        save_state(state_path, state)

    remaining_pending, remaining_skipped = scan_media(volume, dest, state)
    cleanable, cleanable_bytes = scan_cleanable(volume, dest, state)
    result: dict[str, Any] = {
        "ok": len(errors) == 0 and not canceled,
        "canceled": canceled,
        "mounted": True,
        "volume": str(volume),
        "dest": display_dest(dest_raw),
        "copied": copied,
        "copiedBytes": copied_bytes,
        "folders": [planned_dirs[d].name for d in sorted(grouped.keys())],
        "totalCount": len(remaining_pending) + remaining_skipped,
        "pendingCount": len(remaining_pending),
        "pendingBytes": sum(item["size"] for item in remaining_pending),
        "skippedCount": remaining_skipped,
        "cleanableCount": len(cleanable),
        "cleanableBytes": cleanable_bytes,
        "importedCount": len(state.get("imported", {})),
        "lastSync": state.get("lastSync"),
    }
    if errors:
        result["error"] = "；".join(errors[:2])
    return result


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Pocket 4 incremental media importer")
    parser.add_argument("action", choices=("status", "sync", "reset", "clean", "prefs"))
    parser.add_argument("--volume", default=DEFAULT_VOLUME)
    parser.add_argument("--dest", default="auto")
    parser.add_argument("--state", required=True)
    parser.add_argument("--via", choices=("finder", "direct"), default="finder")
    parser.add_argument("--set-sync", type=int, choices=(0, 1), default=None)
    parser.add_argument("--set-dest", default=None)
    parser.add_argument("--set-auto-eject", type=int, choices=(0, 1, 30, 60, 180, 300), default=None)
    args = parser.parse_args(argv)

    volume = Path(args.volume)
    state_path = Path(os.path.expanduser(args.state))
    if args.action == "status":
        payload = cmd_status(volume, args.dest, state_path)
    elif args.action == "reset":
        payload = cmd_reset(volume, args.dest, state_path)
    elif args.action == "clean":
        payload = cmd_clean(volume, args.dest, state_path)
    elif args.action == "prefs":
        payload = cmd_prefs(state_path, args.set_sync, args.set_dest, args.set_auto_eject)
    else:
        payload = cmd_sync(volume, args.dest, state_path, args.via)
    print(json.dumps(payload, ensure_ascii=False))
    return 0 if payload.get("ok", True) else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
