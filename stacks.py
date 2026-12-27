"""Stacks' worker: reads the shows and movies in the user's libraries, with the artwork already beside them, and
what doesn't add up, and keeps it all in the plugin's data folder so the window opens on it straight away.

Libraries are the ones the media server chosen in MediaFlo reports (Plex or Jellyfin), MediaFlo's save location,
and any folders added in Stacks' settings. Only names, folders, and artwork files are read, and covers inside MP4 and
MKV files when a title has none beside it; nothing is changed.

    action("scan", {"folders", "useSaveLocation", "embedded", "full", "mediaFolder"}, host)   reads the libraries
    query("library", {}, host)                                                 the saved library, as JSON, without
                                                                               each title's seasons and files
    query("title", {"key"}, host)                                              one title, with its seasons and files
    action("metadata", {"mode", "full", "libraries"}, host)                   then reads each video's tags and .nfo
                                                                               files, and what MediaFlo's fields lack,
                                                                               in the libraries listed (all without)
    query("cache", {}, host) / query("clearCache", {}, host)                   how big the cache is / empty it
"""

import concurrent.futures
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import threading
import time
import xml.etree.ElementTree as ET
from pathlib import Path

VERSION = 1
VIDEOS = {".mkv", ".mp4", ".m4v", ".avi", ".mov", ".ts", ".m2ts", ".wmv", ".webm", ".mpg", ".mpeg"}
IMAGES = (".jpg", ".jpeg", ".png", ".webp")
# Folders that hold no titles of their own.
SKIPPED = {"@eadir", "#recycle", "$recycle.bin", "lost+found", ".trash", "extras", "featurettes", "behind the scenes",
           "deleted scenes", "interviews", "scenes", "shorts", "trailers", "other", "subs", "subtitles", "sample", "samples"}
SPECIALS = "specials"
SEASON = re.compile(r"(?i)^(?:season|series|staffel|saison|temporada|s)[ ._-]*(\d{1,3})$")
EPISODE = re.compile(r"(?i)(?:^|[^a-z0-9])s(\d{1,3})[ ._-]?e(\d{1,4})(?:[ ._-]?-?[ ._-]?e?(\d{1,4}))?(?![0-9])"
                     r"|(?:^|[^0-9])(\d{1,2})x(\d{2,3})(?![0-9])")
YEAR = re.compile(r"[\(\[]((?:19|20)\d{2})[\)\]]")
LOOSE_YEAR = re.compile(r"(?:^|[ ._(\[])((?:19|20)\d{2})(?:[ ._)\]]|$)")
EXTRAS = re.compile(r"(?i)(?:^|[^a-z])(trailer|sample|featurette|behind ?the ?scenes|deleted ?scenes?|interview|extra"
                    r"|-other|-short|-scene)s?(?:[^a-z]|$)")
# Artwork names Plex, Jellyfin, Kodi, and MediaFlo write, without their extension.
SHOW_POSTERS = ("poster", "folder", "cover", "show", "default")
BACKDROPS = ("fanart", "backdrop", "background", "art")
LOGOS = ("clearlogo", "logo")
MOVIE_POSTERS = ("poster", "folder", "cover", "movie", "default")
ISSUES = {"duplicate": "Episode there twice", "quality": "In more than one quality", "gap": "Missing episodes", "season": "In another season's folder",
          "unnumbered": "No season and episode", "copies": "More than one copy", "year": "Year differs from its folder",
          "loose": "Not in a folder of its own"}
# Thumbnail widths, in pixels.
WIDTHS = {"poster": 360, "backdrop": 1280, "season": 240, "thumb": 400, "logo": 480}

# The fields MediaFlo fills in from TMDB, its default source, in the order its Metadata tab shows them, and their
# names there. A movie has the first ten; an episode has all of them.
MOVIE_FIELDS = ("title", "date", "description", "genre", "content_rating", "viewer_score", "directors", "producers", "cast", "studio")
EPISODE_FIELDS = ("title", "series", "season", "episode", "episode_id", "date", "description", "genre", "network", "content_rating",
                  "viewer_score", "directors", "producers", "cast", "studio")
FIELD_NAMES = {"title": "Title", "date": "Release date", "description": "Description", "genre": "Genres", "content_rating": "Content rating",
               "viewer_score": "Viewer score", "directors": "Directors", "producers": "Producers", "cast": "Cast",
               "studio": "Production studios", "series": "Series", "season": "Season", "episode": "Episode", "episode_id": "Episode ID",
               "network": "Network"}
# Tags as FFprobe names them in MKV files (as MediaFlo writes them) and MP4 files, upper-cased.
TAGS = {"TITLE": "title", "DATE_RELEASED": "date", "DATE": "date", "DESCRIPTION": "description", "SYNOPSIS": "description",
        "SUMMARY": "description", "GENRE": "genre", "LAW_RATING": "content_rating", "VIEWER_SCORE": "viewer_score",
        "VIEWERRATING": "viewer_score", "SHOW": "series", "SEASON_NUMBER": "season", "EPISODE_SORT": "episode",
        "EPISODE_ID": "episode_id", "NETWORK": "network", "DIRECTOR": "directors", "PRODUCER": "producers", "ACTOR": "cast",
        "PRODUCTION_STUDIO": "studio"}
# What a show's tvshow.nfo can give each of its episodes.
SHOW_NFO_FIELDS = ("series", "genre", "network", "content_rating", "studio", "cast")
METADATA_MODES = ("tags", "nfo", "both")

_lock = threading.Lock()
# MediaFlo's host.tr() for the scan running now: messages in MediaFlo's language, from locale/<language>.po.
_tr = [lambda text, count=None: text]


def tr(text, count=None):
    return _tr[0](text, count)


def folder_season(name):
    """The season a folder holds: 1 for Season 01, Season 1, or S01, and 0 for Season 00 or Specials. None otherwise."""
    name = name.strip()
    if name.casefold() == SPECIALS:
        return 0
    found = SEASON.fullmatch(name)
    return int(found.group(1)) if found else None


def episode_numbers(name):
    """(season, [episodes]) from a file's name, or None: S01E02-E03 is season 1, episodes 2 and 3."""
    found = EPISODE.search(name)
    if not found:
        return None
    if found.group(1) is not None:
        season, first, last = int(found.group(1)), int(found.group(2)), found.group(3)
        last = int(last) if last is not None and int(last) > first and int(last) - first < 10 else first
        return season, list(range(first, last + 1))
    return int(found.group(4)), [int(found.group(5))]


# Quality labels in names, as rippers, Plex's multiple versions (Dune (2021) - 2160p), and MediaFlo's labels write them.
QUALITIES = (("2160p", r"2160[pi]|4k|uhd"), ("1440p", r"1440p"), ("1080p", r"1080[pi]|fhd"), ("720p", r"720p"),
             ("SD", r"576[pi]|480[pi]|sd|dvd(?:rip)?"))
QUALITY = [(label, re.compile(rf"(?i)(?:^|[^a-z0-9])(?:{pattern})(?:[^a-z0-9]|$)")) for label, pattern in QUALITIES]


def quality(name):
    """The quality a file's name gives, such as "2160p" for 4K or UHD, "1080p", or "SD"; "" when it gives none."""
    for label, pattern in QUALITY:
        if pattern.search(name):
            return label
    return ""


def quality_words(label):
    """A quality as people say it: 4K for 2160p, otherwise as it is, or "another quality" when not known."""
    return "4K" if label == "2160p" else label or tr("another quality")


def without_quality(name):
    """A name with its quality labels and the separators around them left out, to compare two versions' names."""
    for _, pattern in QUALITY:
        name = pattern.sub(" ", name)
    return re.sub(r"[^a-z0-9]+", " ", name.casefold()).strip()


def other_quality(kept, path):
    """Whether `path` is the same title as `kept` in another quality, rather than a second copy of it: both names give
    a quality and they differ, or only one gives one and the names are otherwise the same, as with Dune (2021) and
    Dune (2021) - 4K."""
    mine, theirs = quality(path.stem), quality(kept.stem)
    if mine and theirs:
        return mine != theirs
    return bool(mine or theirs) and without_quality(path.stem) == without_quality(kept.stem)


def title_and_year(name):
    """"Dune (2021)" from a folder or file name: ("Dune", "2021")."""
    found = YEAR.search(name)
    if found:
        title = name[:found.start()]
    else:
        found = LOOSE_YEAR.search(name)
        title = name[:found.start()] if found and found.start() > 0 else name
    title = re.sub(r"[\[{].*?[\]}]", "", title)
    title = re.sub(r"[._]+", " ", title).strip(" -")
    return (title or name).strip(), (found.group(1) if found else "")


def sort_title(title):
    words = title.casefold().split()
    return " ".join(words[1:] if words[:1] in (["the"], ["a"], ["an"]) and len(words) > 1 else words)


def is_video(path):
    return path.suffix.casefold() in VIDEOS and not path.name.startswith(".")


def listing(folder):
    """(folders, files) in `folder`, without hidden or skipped folders; empty when it can't be read."""
    try:
        entries = list(os.scandir(folder))
    except OSError:
        return [], []
    folders, files = [], []
    for entry in entries:
        if entry.name.startswith("."):
            continue
        try:
            if entry.is_dir(follow_symlinks=False):
                if entry.name.casefold() not in SKIPPED:
                    folders.append(Path(entry.path))
            elif entry.is_file():
                files.append(Path(entry.path))
        except OSError:
            continue
    return sorted(folders), sorted(files)


def signature(folder):
    """What changes when anything in a title's folder does: its own and its folders' modification times."""
    marks = []
    try:
        marks.append(os.stat(folder).st_mtime_ns)
        for child in listing(folder)[0]:
            marks.append(os.stat(child).st_mtime_ns)
    except OSError:
        pass
    return hashlib.sha1(json.dumps(marks).encode()).hexdigest()


def find_image(folder, stems, files=None):
    """The first of `stems` with an image extension in `folder`, ignoring case, or None."""
    files = files if files is not None else listing(folder)[1]
    named = {path.name.casefold(): path for path in files}
    for stem in stems:
        if not stem:
            continue
        for suffix in IMAGES:
            found = named.get(stem.casefold() + suffix)
            if found is not None:
                return found
    return None


def size_of(path):
    try:
        return path.stat().st_size
    except OSError:
        return 0


def newest(paths):
    times = []
    for path in paths:
        try:
            times.append(path.stat().st_mtime)
        except OSError:
            continue
    return max(times) if times else 0.0


class Art:
    """Thumbnails of artwork in the data folder, named by the source and when it changed, so each is made once."""

    def __init__(self, folder, host=None, embedded=True):
        self.folder = Path(folder) / "art"
        self.folder.mkdir(parents=True, exist_ok=True)
        self.used = set()
        self.host = host
        self.embedded = embedded

    def name(self, source, kind):
        try:
            stamp = os.stat(source).st_mtime_ns
        except OSError:
            stamp = 0
        return hashlib.sha1(f"{source}|{stamp}|{kind}".encode()).hexdigest()[:20] + (".png" if kind == "logo" else ".jpg")

    def thumb(self, source, kind):
        """A thumbnail of the image at `source`, as a path in the data folder, or "" when it can't be read."""
        if source is None:
            return ""
        target = self.folder / self.name(source, kind)
        self.used.add(target.name)
        if target.exists():
            return str(target)
        try:
            data = Path(source).read_bytes()
        except OSError:
            return ""
        return self.save(data, target, kind)

    def save(self, data, target, kind):
        try:
            from PySide6.QtCore import QBuffer, QByteArray, QIODevice, QSize
            from PySide6.QtGui import QImageReader
        except ImportError:
            return ""
        # Read at the thumbnail's size: a JPEG is decoded straight to it, and QImageReader.read() lets go of Python
        # while it works. QImage.fromData() and scaling a whole 4K backdrop hold on to it, which kept MediaFlo's
        # window waiting on every image while a scan ran.
        buffer = QBuffer()
        buffer.setData(QByteArray(data))
        buffer.open(QIODevice.OpenModeFlag.ReadOnly)
        reader = QImageReader(buffer)
        size, width = reader.size(), WIDTHS[kind]
        if size.isValid() and size.width() > width:
            reader.setScaledSize(QSize(width, max(1, round(size.height() * width / size.width()))))
        image = reader.read()
        if image.isNull():
            return ""
        temporary = target.with_suffix(".part" + target.suffix)
        if not image.save(str(temporary), "PNG" if kind == "logo" else "JPG", -1 if kind == "logo" else 86):
            return ""
        os.replace(temporary, target)
        return str(target)

    def inside(self, video):
        """A thumbnail of the cover inside an MP4 or MKV, or ""."""
        if not self.embedded:
            return ""
        target = self.folder / self.name(video, "poster").replace(".jpg", "-in.jpg")
        self.used.add(target.name)
        if target.exists():
            return str(target)
        data = b""
        suffix = video.suffix.casefold()
        if suffix in (".mp4", ".m4v", ".mov"):
            try:
                from mutagen.mp4 import MP4
                covers = (MP4(str(video)).tags or {}).get("covr") or []
                data = bytes(covers[0]) if covers else b""
            except Exception:  # noqa: BLE001  Any unreadable file just has no cover.
                data = b""
        elif suffix == ".mkv":
            data = mkv_cover(video, self.host)
        return self.save(data, target, "poster") if data else ""

    def prune(self):
        """Remove thumbnails no title uses any more."""
        for path in self.folder.iterdir():
            if path.name not in self.used:
                try:
                    path.unlink()
                except OSError:
                    pass


def mkv_cover(video, host):
    """The bytes of an MKV's cover attachment, such as cover.jpg, or b"" when it has none or FFmpeg isn't there."""
    ffmpeg = host.tool("ffmpeg") if host is not None and hasattr(host, "tool") else shutil.which("ffmpeg")
    ffprobe = host.tool("ffprobe") if host is not None and hasattr(host, "tool") else shutil.which("ffprobe")
    if not ffmpeg or not ffprobe:
        return b""
    try:
        found = subprocess.run([ffprobe, "-v", "error", "-show_entries", "stream=index,codec_type:stream_tags=filename,mimetype",
                                "-of", "json", str(video)], capture_output=True, timeout=20)
        streams = json.loads(found.stdout or b"{}").get("streams", [])
    except (OSError, ValueError, subprocess.SubprocessError):
        return b""
    pictures = [stream for stream in streams if stream.get("codec_type") == "attachment"
                and str((stream.get("tags") or {}).get("mimetype", "")).startswith("image/")]
    pictures.sort(key=lambda stream: "cover" not in str((stream.get("tags") or {}).get("filename", "")).casefold())
    if not pictures:
        return b""
    try:
        made = subprocess.run([ffmpeg, "-v", "error", "-y", f"-dump_attachment:{pictures[0]['index']}", "pipe:1", "-i", str(video)],
                              capture_output=True, timeout=30)
        return made.stdout
    except (OSError, subprocess.SubprocessError):
        return b""


def read_show(folder, art):
    """A show's entry: its seasons and episodes, artwork, and problems."""
    folders, files = listing(folder)
    title, year = title_and_year(folder.name)
    seasons, issues, seen = {}, [], {}
    season_art = {}
    places = [(None, files)] + [(child, listing(child)[1]) for child in folders if folder_season(child.name) is not None]
    for child in folders:
        if folder_season(child.name) is None:
            # A folder inside a show that isn't a season, such as one disc's files, is read with the show.
            places.append((None, [path for path in listing(child)[1]]))
    found = []
    for place, names in places:
        held = folder_season(place.name) if place is not None else None
        if place is not None:
            season_art[held] = find_image(place, ("poster", "folder", "cover"), names)
        for path in names:
            if not is_video(path) or EXTRAS.search(path.stem):
                continue
            numbers = episode_numbers(path.stem)
            if numbers is None:
                issues.append({"kind": "unnumbered", "path": str(path), "details": tr("Its name has no season and episode, such as S01E02.")})
                continue
            found.append((path, numbers, held, names))
    # The copy in its own season's folder, with the plainest name, is the one kept; the others are flagged.
    found.sort(key=lambda entry: (entry[2] is not None and entry[2] != entry[1][0], len(entry[0].stem), entry[0].name))
    for path, (season, episodes), held, names in found:
        if held is not None and held != season:
            issues.append({"kind": "season", "path": str(path),
                           "details": tr("Season {season} by its name, in the folder for season {held}.").format(season=season, held=held)})
        entry = seasons.setdefault(season, {"number": season, "episodes": {}, "size": 0, "poster": ""})
        entry["size"] += size_of(path)
        thumb = find_image(path.parent, (path.stem + "-thumb", path.stem), names)
        for episode in episodes:
            first = seen.setdefault((season, episode), path)
            if first != path:
                if other_quality(first, path):
                    issues.append({"kind": "quality", "path": str(path),
                                   "details": tr("S{season:02d}E{episode:02d} is also here in {quality}.").format(
                                       season=season, episode=episode, quality=quality_words(quality(path.stem)))})
                    entry["episodes"][episode]["qualities"].append(quality(path.stem))
                else:
                    issues.append({"kind": "duplicate", "path": str(path),
                                   "details": tr("S{season:02d}E{episode:02d} is also {name}.").format(season=season, episode=episode, name=first.name)})
                    entry["episodes"][episode]["copies"] += 1
                continue
            entry["episodes"][episode] = {"number": episode, "path": str(path), "name": path.name, "size": size_of(path),
                                          "thumb": art.thumb(thumb, "thumb") if thumb else "", "copies": 1,
                                          "qualities": [quality(path.stem)] if quality(path.stem) else [],
                                          "double": len(episodes) > 1}
    for number, entry in seasons.items():
        poster = season_art.get(number) or find_image(folder, (f"season{number:02d}-poster", f"Season{number:02d}",
                                                               f"season{number}-poster", "season-specials-poster" if number == 0 else ""), files)
        entry["poster"] = art.thumb(poster, "season") if poster else ""
        have = sorted(entry["episodes"])
        entry["missing"] = sorted(set(range(1, max(have) + 1)) - set(have)) if have and number > 0 else []
        if entry["missing"]:
            shown = ", ".join(str(value) for value in entry["missing"][:12]) + ("…" if len(entry["missing"]) > 12 else "")
            issues.append({"kind": "gap", "path": str(folder), "season": number,
                           "details": (tr("Season {season} has no episodes {numbers}.") if len(entry["missing"]) > 1
                                       else tr("Season {season} has no episode {numbers}.")).format(season=number, numbers=shown)})
        entry["episodes"] = [entry["episodes"][key] for key in have]
    videos = [Path(episode["path"]) for season in seasons.values() for episode in season["episodes"]]
    poster = find_image(folder, SHOW_POSTERS, files)
    backdrop = find_image(folder, BACKDROPS, files)
    logo = find_image(folder, LOGOS, files)
    return {"kind": "show", "title": title, "year": year, "folder": str(folder),
            "poster": art.thumb(poster, "poster") if poster else "", "backdrop": art.thumb(backdrop, "backdrop") if backdrop else "",
            "logo": art.thumb(logo, "logo") if logo else "",
            "seasons": [seasons[key] for key in sorted(seasons)], "episodes": len(videos),
            "size": sum(season["size"] for season in seasons.values()), "added": newest(videos), "issues": issues}


def read_movie(folder, art, loose=None):
    """A movie's entry, from its folder, or from one video directly in the library when `loose` is that video."""
    folders, files = listing(folder) if loose is None else ([], [loose])
    title, year = title_and_year(folder.name if loose is None else loose.stem)
    issues = []
    copies = [path for path in files if is_video(path) and not EXTRAS.search(path.stem)]
    extras = [path for path in files if is_video(path) and EXTRAS.search(path.stem)]
    for child in folders:
        extras += [path for path in listing(child)[1] if is_video(path)]
    # The copy named like its folder is the one kept; the others are listed.
    copies.sort(key=lambda path: (title_and_year(path.stem) != (title, year), len(path.stem), path.name))
    for path in copies[1:]:
        if other_quality(copies[0], path):
            issues.append({"kind": "quality", "path": str(path),
                           "details": tr("{title} is also here in {quality}.").format(title=title, quality=quality_words(quality(path.stem)))})
        else:
            issues.append({"kind": "copies", "path": str(path), "details": tr("{folder} has {count} videos that aren't extras.").format(folder=folder.name, count=len(copies))})
    for path in copies:
        found = YEAR.search(path.stem) or LOOSE_YEAR.search(path.stem)
        if year and found and found.group(1) != year and loose is None:
            issues.append({"kind": "year", "path": str(path), "details": tr("{named} by its name, {year} by its folder.").format(named=found.group(1), year=year)})
    if loose is not None:
        issues.append({"kind": "loose", "path": str(loose), "details": tr("It sits directly in the library, not in a folder named for the movie.")})
    stem = copies[0].stem if copies else ""
    image_files = listing(folder)[1] if loose is not None else files
    poster = find_image(folder, ((stem + "-poster", stem) if stem else ()) + (() if loose is not None else MOVIE_POSTERS), image_files)
    backdrop = find_image(folder, ((stem + "-fanart", stem + "-backdrop") if stem else ()) + (() if loose is not None else BACKDROPS), image_files)
    logo = find_image(folder, ((stem + "-clearlogo",) if stem else ()) + (() if loose is not None else LOGOS), image_files)
    poster_thumb = art.thumb(poster, "poster") if poster else (art.inside(copies[0]) if copies else "")
    return {"kind": "movie", "title": title, "year": year, "folder": str(folder if loose is None else loose),
            "poster": poster_thumb, "backdrop": art.thumb(backdrop, "backdrop") if backdrop else "",
            "logo": art.thumb(logo, "logo") if logo else "",
            "files": [{"path": str(path), "name": path.name, "size": size_of(path), "extra": path in extras, "quality": quality(path.stem),
                       "otherQuality": index > 0 and path not in extras and other_quality(copies[0], path)}
                      for index, path in enumerate(copies + extras)],
            "size": sum(size_of(path) for path in copies), "added": newest(copies), "issues": issues}


def looks_like_show(folder):
    """Whether a folder is a show: it has season folders, or episodes named S01E02 directly in it."""
    folders, files = listing(folder)
    if any(folder_season(child.name) is not None for child in folders):
        return True
    return sum(1 for path in files if is_video(path) and episode_numbers(path.stem)) >= 1


def has_videos(folder):
    return any(is_video(path) for path in listing(folder)[1])


def titles_in(root, kind, collections, depth=0, collection=""):
    """(folder, kind, collection, loose video or None) for each title under a library folder. `kind` is "shows",
    "movies", or "mixed"; folders that hold only other folders, such as a collection's, are looked inside."""
    found = []
    folders, files = listing(root)
    for path in files:
        if is_video(path) and depth == 0 and kind != "shows" and not episode_numbers(path.stem) and not EXTRAS.search(path.stem):
            found.append((root, "movie", collection, path))
    for child in folders:
        if kind != "movies" and looks_like_show(child):
            found.append((child, "show", collection, None))
        elif kind != "shows" and has_videos(child):
            found.append((child, "movie", collection, None))
        elif depth < 2:
            # A collection's folder, such as Kids, or Movies inside a mixed library.
            known = {name.casefold(): name for name in collections}
            inner = known.get(child.name.casefold(), child.name if not collections and depth == 0 and kind != "mixed" else "")
            found += titles_in(child, kind, collections, depth + 1, collection or inner)
    return found


def on_this_computer(path, base):
    """The folder the media server calls `path`, under `base` on this computer: the deepest end of the path found
    there, so /volume1/video/movies/Anime is base/movies/Anime when base is where the video share is mounted.
    None when it isn't there."""
    if not base or not Path(base).is_dir():
        return None
    parts = [part for part in str(path).replace("\\", "/").split("/") if part and not part.endswith(":")]
    for start in range(len(parts)):
        candidate = Path(base).joinpath(*parts[start:])
        if candidate.is_dir():
            return str(candidate)
    return None


def libraries(host, options):
    """[{"id", "name", "kind", "source", "paths"}] for each library to read, and the server's error, if any."""
    found, error, server_name = [], "", ""
    if host is not None and hasattr(host, "libraries"):
        where = host.libraries()
        server = where.get("server") or {}
        error, server_name = server.get("error", ""), server.get("name", "")
        base = options.get("mediaFolder") or ""
        for library in server.get("libraries") or []:
            if library.get("kind") == "other" or not library.get("paths"):
                continue
            paths, missing = [], []
            for path in library["paths"]:
                local = path if Path(path).is_dir() else on_this_computer(path, base)
                if local:
                    paths.append(local)
                else:
                    missing.append(path)
            found.append({"name": library["name"], "kind": library["kind"], "source": server_name, "paths": paths,
                          "missing": missing})
        collections = where.get("collections") or []
        save = where.get("saveLocation") or ""
        covered = any(Path(save) == Path(path) or Path(path).is_relative_to(Path(save)) or Path(save).is_relative_to(Path(path))
                      for library in found for path in library["paths"]) if save else True
        if save and options.get("useSaveLocation", True) and not covered and Path(save).is_dir():
            found.append({"name": Path(save).name or save, "kind": "mixed", "source": "MediaFlo", "paths": [save], "missing": []})
    else:
        collections = []
    for path in options.get("folders") or []:
        if Path(path).is_dir() and not any(path in library["paths"] for library in found):
            found.append({"name": Path(path).name or path, "kind": "mixed", "source": "Stacks", "paths": [path], "missing": []})
    for library in found:
        library["id"] = hashlib.sha1(json.dumps([library["source"], library["name"], library["paths"]]).encode()).hexdigest()[:12]
    return found, error, server_name, collections


def cache_file(host):
    return Path(host.data_folder) / "library.json"


def load(host):
    try:
        data = json.loads(cache_file(host).read_text(encoding="utf-8"))
        return data if data.get("version") == VERSION else {}
    except (OSError, ValueError):
        return {}


def shelf_file(host):
    return Path(host.data_folder) / "shelf.json"


def slim(title):
    """A title as the poster wall and Needs a look show it: without its seasons, episodes, and files, which only its
    own page needs. They make up most of a large library, and the window reads the whole shelf at once."""
    entry = {key: value for key, value in title.items() if key not in ("seasons", "files", "signature", "backdrop", "logo")}
    if title.get("metadata"):
        entry["metadata"] = {"percent": title["metadata"]["percent"], "missing": len(title["metadata"]["missing"])}
    if title.get("kind") == "show":
        entry["seasonCount"] = sum(1 for season in title.get("seasons") or [] if season.get("number", 0) > 0)
    return entry


def write(path, data):
    """Save `data` (text, or what JSON can hold) in place of `path` at once. JSON is written in pieces, which lets
    MediaFlo's window run between them; json.dumps() of a large library holds it for the whole time."""
    temporary = path.with_suffix(".part")
    with open(temporary, "w", encoding="utf-8") as file:
        if isinstance(data, str):
            file.write(data)
        else:
            json.dump(data, file, ensure_ascii=False)
    os.replace(temporary, path)


def store(host, data):
    write(cache_file(host), data)
    write(shelf_file(host), {**data, "titles": [slim(title) for title in data.get("titles", [])]})
    _full.clear()


# The whole library as last read, with the file's time and size, so opening titles one after another reads it once.
_full = {}


def full_library(host):
    path = cache_file(host)
    try:
        stat = path.stat()
    except OSError:
        return {}
    mark = (str(path), stat.st_mtime_ns, stat.st_size)
    if _full.get("mark") != mark:
        _full.clear()
        _full.update(mark=mark, data=load(host), keys=None)
    if _full["keys"] is None:
        _full["keys"] = {title["key"]: title for title in _full["data"].get("titles", [])}
    return _full


def scan(host, options):
    """Read every library, reusing what is saved for titles whose folders haven't changed. Returns the library."""
    saved = load(host)
    previous = {} if options.get("full") else {title["key"]: title for title in saved.get("titles", [])}
    _tr[0] = host.tr if hasattr(host, "tr") else (lambda text, count=None: text)
    # Problems are written in MediaFlo's language, so a scan in another one reads everything again.
    marker = tr("Missing episodes")
    if saved.get("marker", marker) != marker:
        previous = {}
    del saved
    host.report(tr("Finding your libraries…"), 0.0)
    found, error, server_name, collections = libraries(host, options)
    art = Art(host.data_folder, host, options.get("embedded", True))
    candidates = []
    for library in found:
        for root in library["paths"]:
            if host.cancelled.is_set():
                return None
            host.report(tr("Looking through {name}…").format(name=library["name"]), 0.0)
            for folder, kind, collection, loose in titles_in(Path(root), library["kind"], collections):
                candidates.append((library, Path(root), folder, kind, collection, loose))
    titles, reused, started = [], 0, time.monotonic()
    for number, (library, root, folder, kind, collection, loose) in enumerate(candidates):
        if host.cancelled.is_set():
            return None
        key = hashlib.sha1(f"{library['id']}|{loose or folder}".encode()).hexdigest()[:16]
        mark = signature(folder) if loose is None else str(newest([loose]))
        old = previous.get(key)
        if old is not None and old.get("signature") == mark and all(
                not value or Path(value).exists() for value in (old.get("poster"), old.get("backdrop"))):
            entry = old
            reused += 1
            for value in [old.get("poster"), old.get("backdrop"), old.get("logo")] + [season.get("poster") for season in old.get("seasons", [])] \
                    + [episode.get("thumb") for season in old.get("seasons", []) for episode in season.get("episodes", [])]:
                if value:
                    art.used.add(Path(value).name)
        else:
            if time.monotonic() - started > 0.2 or number == 0:
                host.report(tr("Reading {name} · {number} of {total}").format(name=folder.name if loose is None else loose.name,
                                                                               number=number + 1, total=len(candidates)),
                            number / max(1, len(candidates)))
                started = time.monotonic()
            entry = read_show(folder, art) if kind == "show" else read_movie(root if loose else folder, art, loose)
            if old is not None and old.get("metadata"):
                # What was read for its files stays until the metadata is read again, after this scan.
                read = {video["path"]: video["metadata"] for video in videos_of(old) if video.get("metadata")}
                attach(entry, {path: read[path] for path in read if any(video["path"] == path for video in videos_of(entry))})
        entry = {**entry, "key": key, "signature": mark, "library": library["id"], "collection": collection,
                 "sort": sort_title(entry["title"])}
        titles.append(entry)
    art.prune()
    data = {"version": VERSION, "scanned": time.time(), "marker": marker, "server": server_name, "serverError": error, "collections": collections,
            "libraries": [{key: library[key] for key in ("id", "name", "kind", "source", "paths", "missing")} for library in found],
            "titles": titles, "reused": reused}
    with _lock:
        store(host, data)
    host.report(tr("Done"), 1.0)
    return data


def tags_of(path, ffprobe):
    """MediaFlo's fields from the tags inside a video, as FFprobe reads them. {} when it can't be read."""
    if not ffprobe:
        return {}
    try:
        done = subprocess.run([ffprobe, "-v", "error", "-show_entries", "format_tags", "-of", "json", str(path)],
                              capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=60,
                              creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        tags = (json.loads(done.stdout or "{}").get("format") or {}).get("tags") or {}
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return {}
    values = {}
    for key, value in tags.items():
        value, upper = str(value).strip(), key.upper()
        if not value:
            continue
        if upper == "ITUNEXTC":
            # us-tv|TV-14|500|
            parts = value.split("|")
            if len(parts) > 1 and parts[1].strip():
                values.setdefault("content_rating", parts[1].strip())
        elif upper == "ITUNMOVI":
            try:
                movie = plistlib.loads(value.encode("utf-8"))
            except Exception:
                continue
            for field in ("directors", "producers", "cast"):
                names = [entry.get("name", "") for entry in movie.get(field) or [] if isinstance(entry, dict) and entry.get("name")]
                if names:
                    values.setdefault(field, ", ".join(names))
            if isinstance(movie.get("studio"), str) and movie["studio"].strip():
                values.setdefault("studio", movie["studio"].strip())
        elif upper in TAGS:
            values.setdefault(TAGS[upper], value)
    return values


def nfo_of(path):
    """MediaFlo's fields from a Kodi .nfo file, as MediaFlo, Kodi, Plex, and Jellyfin write them. {} when it can't be read."""
    try:
        if path.stat().st_size > 2_000_000:
            return {}
        root = ET.parse(path).getroot()
    except (OSError, ET.ParseError):
        return {}

    def texts(tag):
        return [element.text.strip() for element in root.iter(tag) if element.text and element.text.strip()]

    def first(*tags):
        for tag in tags:
            found = root.find(tag)
            if found is not None and found.text and found.text.strip():
                return found.text.strip()
        return ""

    values = {"title": first("title"), "date": first("premiered", "aired", "year"), "description": first("plot", "outline"),
              "genre": ", ".join(texts("genre")), "content_rating": first("mpaa", "certification"),
              "directors": ", ".join(texts("director")), "producers": ", ".join(texts("producer")),
              "cast": ", ".join(name for actor in root.iter("actor") for name in [actor.findtext("name", "").strip()] if name),
              "studio": ", ".join(texts("studio"))}
    score = root.find("ratings/rating[@default='true']/value")
    score = score if score is not None else root.find("ratings/rating/value")
    values["viewer_score"] = score.text.strip() if score is not None and score.text else first("rating")
    if root.tag == "episodedetails":
        values.update(series=first("showtitle"), season=first("season"), episode=first("episode"))
        # MediaFlo writes an episode's network as its studio when it has no studios.
        values["network"] = values["studio"]
    elif root.tag == "tvshow":
        values = {"series": values["title"], "genre": values["genre"], "network": values["studio"], "studio": values["studio"],
                  "content_rating": values["content_rating"], "cast": values["cast"], "description": values["description"]}
    return {key: value for key, value in values.items() if value}


def nfo_files(video, kind, show_folder=None):
    """The .nfo files that can describe `video`: its own, movie.nfo beside a movie, and its show's tvshow.nfo."""
    video = Path(video)
    own = [video.with_suffix(".nfo")] + ([video.parent / "movie.nfo"] if kind == "movie" else [])
    show = [Path(show_folder) / "tvshow.nfo"] if kind == "show" and show_folder else []
    return own, show


def stamp(path):
    try:
        found = os.stat(path)
        return [found.st_size, found.st_mtime_ns]
    except OSError:
        return None


def read_one(video, kind, show_folder, mode, ffprobe):
    """{"values", "sources"} for one video: the tags inside it and its .nfo files, tags first."""
    values, sources = {}, []
    if mode in ("tags", "both"):
        found = tags_of(video, ffprobe)
        if found:
            values.update(found)
            sources.append("tags")
    if mode in ("nfo", "both"):
        own, show = nfo_files(video, kind, show_folder)
        for path in own:
            found = nfo_of(path) if path.is_file() else {}
            if found:
                for key, value in found.items():
                    values.setdefault(key, value)
                sources.append("nfo")
                break
        for path in show:
            found = nfo_of(path) if path.is_file() else {}
            for key in SHOW_NFO_FIELDS:
                if found.get(key):
                    values.setdefault(key, found[key])
    return {"values": values, "sources": sources}


def missing_fields(values, kind):
    fields = EPISODE_FIELDS if kind == "show" else MOVIE_FIELDS
    have = {key for key, value in values.items() if value}
    # An episode's ID is SxxEyy, so an episode whose season and episode are known has it.
    if kind == "show" and {"season", "episode"} <= have:
        have.add("episode_id")
    return [field for field in fields if field not in have], len(fields)


def percent(part, whole):
    return round(100 * part / whole) if whole else 0


def field_names(fields):
    return ", ".join(tr(FIELD_NAMES[field]) for field in fields)


def meta_file(host):
    return Path(host.data_folder) / "metadata.json"


def read_metadata(host, options):
    """Read the tags and .nfo files of every movie and episode in the saved library, or in the libraries whose ids
    `options["libraries"]` lists, reusing what was read for files and .nfo files that haven't changed, and note what
    MediaFlo's fields lack. Titles in other libraries keep what they had. Returns the library, or None when stopped
    or there is none."""
    mode = options.get("mode") or "both"
    if mode not in METADATA_MODES:
        return None
    _tr[0] = host.tr if hasattr(host, "tr") else (lambda text, count=None: text)
    data = load(host)
    if not data.get("titles"):
        return None
    try:
        saved = json.loads(meta_file(host).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        saved = {}
    known = {} if options.get("full") else saved
    ffprobe = host.tool("ffprobe") if hasattr(host, "tool") and mode in ("tags", "both") else ""
    chosen = options.get("libraries")
    chosen = None if chosen is None else {str(library) for library in chosen}
    titles = [title for title in data["titles"] if chosen is None or title.get("library") in chosen]
    jobs = []
    for title in titles:
        if title["kind"] == "movie":
            jobs += [(file["path"], "movie", None) for file in title.get("files", []) if not file.get("extra")]
        else:
            jobs += [(episode["path"], "show", title["folder"]) for season in title.get("seasons", []) for episode in season.get("episodes", [])]
    host.report(tr("Reading metadata…"), 0.0)
    results, todo = {}, []
    for path, kind, show_folder in jobs:
        own, show = nfo_files(path, kind, show_folder)
        mark = [mode, stamp(path)] + [stamp(nfo) for nfo in own + show]
        old = known.get(path)
        if old is not None and old.get("mark") == mark:
            results[path] = old
        else:
            todo.append((path, kind, show_folder, mark))
    started, done = time.monotonic(), 0
    # A few at a time: over a network each video waits mostly on its first bytes, and FFprobe runs on its own.
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        waiting = {pool.submit(read_one, path, kind, show_folder, mode, ffprobe): (path, mark) for path, kind, show_folder, mark in todo}
        for future in concurrent.futures.as_completed(waiting):
            if host.cancelled.is_set():
                for other in waiting:
                    other.cancel()
                return None
            path, mark = waiting[future]
            try:
                results[path] = {**future.result(), "mark": mark}
            except Exception:
                results[path] = {"values": {}, "sources": [], "mark": mark}
            done += 1
            if time.monotonic() - started > 0.2:
                host.report(tr("Reading metadata · {number} of {total}").format(number=done, total=len(todo)), done / max(1, len(todo)))
                started = time.monotonic()
    for title in titles:
        attach(title, results)
    with _lock:
        # A file scan saved since this one began keeps its titles; what was read is used next time.
        if load(host).get("scanned") == data.get("scanned"):
            store(host, data)
        # What was read for other libraries stays for when they are read again.
        write(meta_file(host), {**(saved if chosen is not None else {}), **results})
    host.report(tr("Done"), 1.0)
    return data


def videos_of(title):
    """A movie's copies, without extras, or a show's episodes."""
    if title["kind"] == "movie":
        return [file for file in title.get("files", []) if not file.get("extra")]
    return [episode for season in title.get("seasons", []) for episode in season.get("episodes", [])]


def attach(title, results):
    """Put what was read on a title's files and episodes, a summary on the title, and a problem when MediaFlo's fields
    aren't all there."""
    title["issues"] = [issue for issue in title.get("issues", []) if issue["kind"] != "metadata"]
    kind = title["kind"]
    videos = videos_of(title)
    lacking, total_missing, total_fields = [], 0, 0
    for video in videos:
        found = results.get(video["path"]) or {"values": {}, "sources": []}
        missing, fields = missing_fields(found["values"], kind)
        video["metadata"] = {"values": found["values"], "sources": found["sources"], "missing": missing, "fields": fields}
        total_missing += len(missing)
        total_fields += fields
        if missing:
            lacking.append(video)
    if not videos:
        title.pop("metadata", None)
        return
    if kind == "movie":
        main = videos[0]["metadata"]
        details = dict(main["values"])
        title["metadata"] = {"missing": main["missing"], "fields": main["fields"], "percent": percent(len(main["missing"]), main["fields"]),
                             "sources": main["sources"], "details": details}
        if main["missing"]:
            title["issues"].append({"kind": "metadata", "path": videos[0]["path"], "percent": title["metadata"]["percent"],
                                    "details": tr("None of MediaFlo's {total} fields are there.").format(total=main["fields"])
                                    if len(main["missing"]) == main["fields"] else
                                    tr("{count} of {total} fields missing ({percent}%): {names}").format(
                                        count=len(main["missing"]), total=main["fields"], percent=title["metadata"]["percent"],
                                        names=field_names(main["missing"]))})
        return
    # A show: what its episodes share, from the first that has each, and how much of every episode is missing.
    details = {}
    for video in videos:
        for key in ("series", "genre", "network", "content_rating", "studio", "cast"):
            if video["metadata"]["values"].get(key) and key not in details:
                details[key] = video["metadata"]["values"][key]
    counts = {}
    for video in lacking:
        for field in video["metadata"]["missing"]:
            counts[field] = counts.get(field, 0) + 1
    title["metadata"] = {"missing": sorted(counts, key=lambda field: EPISODE_FIELDS.index(field)), "fields": len(EPISODE_FIELDS),
                         "percent": percent(total_missing, total_fields), "lacking": len(lacking), "episodes": len(videos),
                         "counts": counts, "details": details,
                         "sources": sorted({source for video in videos for source in video["metadata"]["sources"]})}
    if lacking:
        title["issues"].append({"kind": "metadata", "path": title["folder"], "paths": [video["path"] for video in lacking],
                                "percent": title["metadata"]["percent"],
                                "details": tr("None of its {total} episodes has any of MediaFlo's fields.").format(total=len(videos))
                                if total_missing == total_fields else
                                tr("{count} of {total} episodes are missing fields ({percent}% of all their fields): {names}").format(
                                    count=len(lacking), total=len(videos), percent=title["metadata"]["percent"],
                                    names=field_names(title["metadata"]["missing"]))})


def summary(data):
    shows = sum(1 for title in data["titles"] if title["kind"] == "show")
    movies = len(data["titles"]) - shows
    problems = sum(len(title["issues"]) for title in data["titles"])
    return json.dumps({"shows": shows, "movies": movies, "problems": problems, "reused": data.get("reused", 0)})


def action(name, options, host):
    if name not in ("scan", "metadata"):
        raise ValueError(f"Stacks has no action {name}.")
    words = "Scanning your library" if name == "scan" else "Reading metadata"
    host.activity(host.tr(words) if hasattr(host, "tr") else words, 0)
    try:
        data = scan(host, options or {}) if name == "scan" else read_metadata(host, options or {})
    finally:
        host.activity("")
    if data is None:
        return json.dumps({"stopped": True})
    return summary(data)


def cache_size(host):
    total = count = 0
    for path in Path(host.data_folder).rglob("*"):
        if path.is_file():
            total += size_of(path)
            count += 1
    return total, count


def query(name, options, host):
    if name == "library":
        with _lock:
            try:
                return shelf_file(host).read_text(encoding="utf-8")
            except OSError:
                pass
            # Saved by Stacks 0.1.0, before the shelf was kept beside the library.
            data = load(host)
            if not data:
                return "{}"
            text = json.dumps({**data, "titles": [slim(title) for title in data.get("titles", [])]}, ensure_ascii=False)
            try:
                write(shelf_file(host), text)
            except OSError:
                pass
            return text
    if name == "title":
        with _lock:
            title = full_library(host)["keys"].get(str((options or {}).get("key", ""))) if cache_file(host).exists() else None
        return json.dumps(title, ensure_ascii=False) if title else ""
    if name == "cache":
        total, count = cache_size(host)
        return json.dumps({"bytes": total, "files": count})
    if name == "clearCache":
        with _lock:
            shutil.rmtree(Path(host.data_folder) / "art", ignore_errors=True)
            for path in (cache_file(host), shelf_file(host), meta_file(host)):
                try:
                    path.unlink()
                except OSError:
                    pass
            _full.clear()
        return "{}"
    return ""
