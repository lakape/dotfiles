#!/usr/bin/env python3
"""Turns a PipePipe (or NewPipe) backup into a Flow backup that Flow for Android and
Flow Desktop both restore.

Flow imports a NewPipe zip only partly: its history and playlists, but not the
subscriptions, saved YouTube playlists or searches, and PipePipe's zip is not always
taken at all. This script writes Flow's own backup format instead (`app_data.json` in a
zip, as Flow for Android's "Export" makes it), with everything PipePipe knows:

- subscriptions (YouTube channels; other services are left out),
- watch history with each video's last watch time and saved position,
- local playlists in PipePipe's order; one named "watch later" becomes Flow's Watch Later,
- saved YouTube playlists (YouTube Mixes are left out: YouTube makes them anew each time),
- search history (Flow for Android keeps it; Flow Desktop does not import searches).

Usage: pipepipe-to-flow.py PipePipeData-YYYYMMDD_HHMMSS.zip [Flow-Backup.zip]

Field names and types follow Flow's BackupData (Flow for Android, BackupRepository.kt),
which Flow Desktop reads in src-tauri/src/backup/app_data.rs. Gson leaves a missing field
null instead of its Kotlin default, so every field is written.
"""

import io
import json
import re
import sqlite3
import sys
import tempfile
import time
import uuid
import zipfile
from pathlib import Path

YOUTUBE = 0  # service_id of YouTube in NewPipe and PipePipe
WATCH_LATER_ID = "watch_later"
VIDEO_ID = re.compile(r"(?:[?&]v=|youtu\.be/|/shorts/|/live/)([A-Za-z0-9_-]{11})")
CHANNEL_ID = re.compile(r"/channel/(UC[A-Za-z0-9_-]{22})")
PLAYLIST_ID = re.compile(r"[?&]list=([A-Za-z0-9_-]+)")


def video_id(url):
    match = VIDEO_ID.search(url or "")
    return match.group(1) if match else None


def channel_id(url):
    match = CHANNEL_ID.search(url or "")
    return match.group(1) if match else ""


def thumbnail(vid):
    # PipePipe stores signed thumbnail links that expire; this one does not.
    return f"https://i.ytimg.com/vi/{vid}/hqdefault.jpg"


def open_database(source, workdir):
    """The database of a backup zip, or a bare newpipe.db."""
    path = Path(source)
    if zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as archive:
            name = next(n for n in archive.namelist() if n.split("/")[-1] == "newpipe.db")
            target = Path(workdir) / "newpipe.db"
            target.write_bytes(archive.read(name))
            path = target
    db = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    db.row_factory = sqlite3.Row
    return db


def subscriptions(db, now):
    rows = db.execute(
        "SELECT uid, url, name, avatar_url FROM subscriptions WHERE service_id = ? ORDER BY uid",
        (YOUTUBE,),
    ).fetchall()
    out, seen = [], set()
    for index, row in enumerate(rows):
        cid = channel_id(row["url"])
        if not cid or cid in seen:
            continue
        seen.add(cid)
        out.append({
            "channelId": cid,
            "channelName": row["name"] or cid,
            "channelThumbnail": row["avatar_url"] or "",
            # PipePipe keeps no date; a second apart keeps PipePipe's order.
            "subscribedAt": now - (len(rows) - index) * 1000,
            "lastVideoId": None,
            "lastCheckTime": 0,
            "isNotificationEnabled": False,
            "isMusic": False,
            "lastFeedFetchAt": 0,
        })
    return out


def history(db):
    rows = db.execute(
        """SELECT s.url, s.title, s.duration, s.uploader, s.uploader_url,
                  MAX(h.access_date) AS watched, COALESCE(st.progress_time, 0) AS position
           FROM stream_history h
           JOIN streams s ON s.uid = h.stream_id
           LEFT JOIN stream_state st ON st.stream_id = s.uid
           WHERE s.service_id = ?
           GROUP BY s.uid
           ORDER BY watched DESC""",
        (YOUTUBE,),
    ).fetchall()
    out, seen = [], set()
    for row in rows:
        vid = video_id(row["url"])
        if not vid or vid in seen or not row["title"]:
            continue
        seen.add(vid)
        duration_ms = max(row["duration"] or 0, 0) * 1000
        position_ms = max(row["position"] or 0, 0)
        if duration_ms:
            position_ms = min(position_ms, duration_ms)
        out.append({
            "videoId": vid,
            "position": position_ms,
            "duration": duration_ms,
            "timestamp": row["watched"],
            "title": row["title"],
            "thumbnailUrl": thumbnail(vid),
            "channelName": row["uploader"] or "",
            "channelId": channel_id(row["uploader_url"]),
            "isMusic": False,
            "isShort": False,
            "isLocal": False,
        })
    return out


def video_entity(row, vid, now):
    return {
        "id": vid,
        "title": row["title"] or "",
        "channelName": row["uploader"] or "",
        "channelId": channel_id(row["uploader_url"]),
        "thumbnailUrl": thumbnail(vid),
        "duration": max(row["duration"] or 0, 0),
        "viewCount": max(row["view_count"] or 0, 0),
        "uploadDate": row["textual_upload_date"] or "",
        "description": "",
        "channelThumbnailUrl": "",
        "timestamp": now,
        "savedAt": now,
        "isMusic": False,
    }


def playlist_entity(pid, name, description, thumb, created_at, count, position,
                    is_user_created, is_private=False):
    return {
        "id": pid,
        "name": name,
        "description": description,
        "thumbnailUrl": thumb,
        "isPrivate": is_private,
        "createdAt": created_at,
        "videoCount": count,
        "isMusic": False,
        "isUserCreated": is_user_created,
        "syncId": None,
        "position": position,
        "customCover": None,
    }


def local_playlists(db, now):
    playlists, cross_refs, videos = [], [], {}
    lists = db.execute(
        "SELECT uid, name FROM playlists ORDER BY display_index, uid"
    ).fetchall()
    for position, playlist in enumerate(lists):
        name = (playlist["name"] or "").strip() or "PipePipe"
        watch_later = name.lower() in ("watch later", "später ansehen")
        pid = WATCH_LATER_ID if watch_later else str(uuid.uuid4())
        created_at = now - (len(lists) - position) * 1000
        rows = db.execute(
            """SELECT s.* FROM playlist_stream_join j
               JOIN streams s ON s.uid = j.stream_id
               WHERE j.playlist_id = ? AND s.service_id = ?
               ORDER BY j.join_index""",
            (playlist["uid"], YOUTUBE),
        ).fetchall()
        members = []
        for row in rows:
            vid = video_id(row["url"])
            if vid and vid not in members:
                members.append(vid)
                videos.setdefault(vid, video_entity(row, vid, now))
        for index, vid in enumerate(members):
            cross_refs.append({
                "playlistId": pid,
                "videoId": vid,
                "position": index,
                # Older first, so a list sorted by date added keeps PipePipe's order.
                "addedAt": created_at + index,
            })
        playlists.append(playlist_entity(
            pid,
            "Watch Later" if watch_later else name,
            "Your watch later list" if watch_later else "",
            thumbnail(members[0]) if members and not watch_later else "",
            created_at,
            len(members),
            position,
            is_user_created=True,
            is_private=watch_later,
        ))
    return playlists, cross_refs, list(videos.values())


def saved_playlists(db, now, first_position):
    out, skipped = [], []
    rows = db.execute(
        "SELECT name, url, thumbnail_url, stream_count FROM remote_playlists"
        " WHERE service_id = ? ORDER BY display_index, uid",
        (YOUTUBE,),
    ).fetchall()
    for index, row in enumerate(rows):
        match = PLAYLIST_ID.search(row["url"] or "")
        if not match:
            continue
        list_id = match.group(1)
        if list_id.startswith("RD"):  # a Mix: YouTube makes it anew every time
            skipped.append(row["name"])
            continue
        out.append(playlist_entity(
            list_id,
            row["name"] or list_id,
            "",
            row["thumbnail_url"] or "",
            now - (len(rows) - index) * 1000,
            max(row["stream_count"] or 0, 0),
            first_position + index,
            is_user_created=False,
        ))
    return out, skipped


def searches(db):
    rows = db.execute(
        "SELECT search, creation_date FROM search_history WHERE service_id = ?"
        " ORDER BY creation_date DESC",
        (YOUTUBE,),
    ).fetchall()
    out, seen = [], set()
    for row in rows:
        query = (row["search"] or "").strip()
        if not query or query.lower() in seen:
            continue
        seen.add(query.lower())
        out.append({
            "id": str(uuid.uuid4()),
            "query": query,
            "timestamp": row["creation_date"] or 0,
            "type": "TEXT",
            "filters": None,
        })
    return out


def convert(source, target):
    now = int(time.time() * 1000)
    with tempfile.TemporaryDirectory() as workdir:
        db = open_database(source, workdir)
        subs = subscriptions(db, now)
        watched = history(db)
        playlists, cross_refs, videos = local_playlists(db, now)
        saved, skipped = saved_playlists(db, now, len(playlists))
        searched = searches(db)
        db.close()

    backup = {
        "version": 2,
        "timestamp": now,
        "viewHistory": watched,
        "searchHistory": searched,
        "musicSearchHistory": [],
        "subscriptions": subs,
        "playlists": playlists + saved,
        "playlistVideos": cross_refs,
        "videos": videos,
        "subscriptionGroups": [],
        "notes": [],
        "likedVideos": [],
        # Left out, so restoring keeps Flow's own settings and recommendation choices.
        "contentPreferences": None,
        "settings": None,
    }
    data = json.dumps(backup, ensure_ascii=False, indent=2).encode("utf-8")
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("app_data.json", data)

    print(f"{target}")
    print(f"  Abonnements:          {len(subs)}")
    print(f"  Verlauf (Videos):     {len(watched)}")
    print(f"  Eigene Playlists:     {len(playlists)} mit {len(cross_refs)} Videos")
    for playlist in playlists:
        print(f"    - {playlist['name']} ({playlist['videoCount']})")
    print(f"  Gespeicherte YouTube-Playlists: {len(saved)}")
    for playlist in saved:
        print(f"    - {playlist['name']}")
    for name in skipped:
        print(f"    (ausgelassen, YouTube-Mix: {name})")
    print(f"  Suchverlauf:          {len(searched)}")


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__.split("\n\n")[3])
    source = Path(sys.argv[1])
    target = Path(sys.argv[2]) if len(sys.argv) == 3 else source.with_name(
        f"Flow-Backup-aus-{source.stem}.zip")
    convert(source, target)


if __name__ == "__main__":
    main()
