"""Stacks: reading a library, keeping it, and its window in MediaFlo's plugin host.

The window tests need MediaFlo 1.19.4 or later, found beside this checkout or at $MEDIAFLO; skipped otherwise.
Run with: QT_QPA_PLATFORM=offscreen python -m unittest discover -s tests"""
import json
import os
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
import stacks  # noqa: E402


def make_library(root):
    """A small library: two shows, three movies, and a few things that don't add up."""
    files = [
        "TV/Harbor Lights (2019)/Season 01/Harbor Lights - S01E01.mkv",
        "TV/Harbor Lights (2019)/Season 01/Harbor Lights - S01E02.mkv",
        "TV/Harbor Lights (2019)/Season 01/Harbor Lights - S01E05.mkv",
        "TV/Harbor Lights (2019)/Season 01/Harbor Lights - S01E02 (1).mkv",
        "TV/Harbor Lights (2019)/Season 01/Harbor Lights - S02E01.mkv",
        "TV/Harbor Lights (2019)/Season 02/Harbor Lights - S02E01-E02.mkv",
        "TV/Kids/Bluey (2018)/Season 01/Bluey - S01E01.mkv",
        "TV/Kids/Bluey (2018)/Pilot.mkv",
        "Movies/Arrival (2016)/Arrival (2016).mkv",
        "Movies/Arrival (2016)/Arrival (2016) trailer.mkv",
        "Movies/Kids/Dune (2021)/Dune (2021).mp4",
        "Movies/Kids/Dune (2021)/Dune (1984).mkv",
        "Movies/Lantern.Bay.2011.1080p.mkv",
        "Movies/Arrival (2016)/Arrival (2016) - 4K.mkv",
        "TV/Kids/Bluey (2018)/Season 01/Bluey - S01E01 1080p.mkv",
        "TV/Kids/Bluey (2018)/Season 01/Bluey - S01E01 2160p.mkv",
    ]
    for name in files:
        (root / name).parent.mkdir(parents=True, exist_ok=True)
        (root / name).write_bytes(b"x" * 10)


def poster(path, color="#3366aa"):
    from PySide6.QtGui import QColor, QImage
    image = QImage(60, 90, QImage.Format.Format_RGB32)
    image.fill(QColor(color))
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(str(path))


class Host:
    """What MediaFlo gives the worker, with the libraries a Plex server would report."""

    def __init__(self, folder, root):
        self.data_folder = Path(folder)
        self.cancelled = threading.Event()
        self.reports = []
        self.root = root

    def report(self, text, fraction=None, speed=""):
        self.reports.append((text, fraction))

    def activity(self, text, progress=None):
        pass

    def tool(self, name):
        return ""

    def libraries(self):
        return {"saveLocation": "", "collections": ["Kids"], "server": {"kind": "plex", "name": "Plex", "error": "", "libraries": [
            {"name": "Films", "kind": "movies", "paths": [str(self.root / "Movies")]},
            {"name": "TV Shows", "kind": "shows", "paths": [str(self.root / "TV")]},
            {"name": "Music", "kind": "other", "paths": [str(self.root / "Music")]}]}}


class ScanTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # A QApplication, not a QGuiApplication, so the window tests can make widgets in the same run.
        from PySide6.QtWidgets import QApplication
        cls.app = QApplication.instance() or QApplication([])

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name) / "library"
        make_library(self.root)
        poster(self.root / "TV/Harbor Lights (2019)/poster.jpg")
        poster(self.root / "TV/Harbor Lights (2019)/Season 01/poster.jpg", "#aa3366")
        poster(self.root / "Movies/Arrival (2016)/poster.jpg")
        self.host = Host(Path(folder.name) / "data", self.root)
        self.host.data_folder.mkdir()

    def library(self):
        return json.loads(stacks.query("library", {}, self.host))

    def title(self, name):
        """A title with its seasons and files, as its own page asks for it."""
        key = next(title["key"] for title in self.library()["titles"] if title["title"] == name)
        return json.loads(stacks.query("title", {"key": key}, self.host))

    def test_shows_and_movies_are_read_with_their_libraries_and_collections(self):
        self.assertEqual(json.loads(stacks.action("scan", {}, self.host)), {"shows": 2, "movies": 3, "problems": 11, "reused": 0})
        data = self.library()
        self.assertEqual([library["name"] for library in data["libraries"]], ["Films", "TV Shows"])
        harbor = self.title("Harbor Lights")
        self.assertEqual((harbor["kind"], harbor["year"], harbor["collection"]), ("show", "2019", ""))
        self.assertEqual([season["number"] for season in harbor["seasons"]], [1, 2])
        self.assertEqual([episode["number"] for episode in harbor["seasons"][1]["episodes"]], [1, 2])
        self.assertEqual(harbor["seasons"][0]["missing"], [3, 4])
        self.assertEqual(self.title("Bluey")["collection"], "Kids")
        self.assertEqual(self.title("Dune")["collection"], "Kids")
        self.assertEqual(self.title("Lantern Bay")["year"], "2011")
        # The trailer is an extra of Arrival, not a movie of its own.
        self.assertEqual([(file["extra"], file["quality"]) for file in self.title("Arrival")["files"]],
                         [(False, ""), (False, "2160p"), (True, "")])
        self.assertEqual(self.title("Arrival")["issues"][0]["details"], "Arrival is also here in 4K.")

    def test_what_doesnt_add_up_names_the_stray_file(self):
        stacks.action("scan", {}, self.host)
        harbor = {(Path(issue["path"]).name, issue["kind"]) for issue in self.title("Harbor Lights")["issues"]}
        self.assertEqual(harbor, {("Harbor Lights - S01E02 (1).mkv", "duplicate"), ("Harbor Lights - S02E01.mkv", "season"),
                                  ("Harbor Lights - S02E01.mkv", "duplicate"), ("Harbor Lights (2019)", "gap")})
        bluey = {(Path(issue["path"]).name, issue["kind"]) for issue in self.title("Bluey")["issues"]}
        self.assertIn(("Pilot.mkv", "unnumbered"), bluey)
        # The same episode in 1080p and 2160p, and Arrival beside its 4K version, are versions, not duplicates.
        self.assertIn(("Bluey - S01E01 2160p.mkv", "quality"), bluey)
        self.assertIn(("Bluey - S01E01 1080p.mkv", "quality"), bluey)
        self.assertNotIn("duplicate", {kind for _, kind in bluey})
        self.assertEqual({issue["kind"] for issue in self.title("Arrival")["issues"]}, {"quality"})
        self.assertEqual({(Path(issue["path"]).name, issue["kind"]) for issue in self.title("Dune")["issues"]},
                         {("Dune (1984).mkv", "copies"), ("Dune (1984).mkv", "year")})
        self.assertEqual({issue["kind"] for issue in self.title("Lantern Bay")["issues"]}, {"loose"})

    def test_artwork_is_kept_as_small_copies(self):
        stacks.action("scan", {}, self.host)
        harbor = self.title("Harbor Lights")
        for path in (harbor["poster"], harbor["seasons"][0]["poster"]):
            self.assertTrue(path.startswith(str(self.host.data_folder)))
            self.assertTrue(Path(path).is_file())
        # A season without its own poster has none; the window shows the show's.
        self.assertEqual(harbor["seasons"][1]["poster"], "")
        self.assertEqual(self.title("Dune")["poster"], "")

    def test_a_second_scan_reads_only_what_changed(self):
        stacks.action("scan", {}, self.host)
        self.assertEqual(json.loads(stacks.action("scan", {}, self.host))["reused"], 5)
        time.sleep(0.02)
        (self.root / "TV/Harbor Lights (2019)/Season 01/Harbor Lights - S01E03.mkv").write_bytes(b"x")
        os.utime(self.root / "TV/Harbor Lights (2019)/Season 01", None)
        self.assertEqual(json.loads(stacks.action("scan", {}, self.host))["reused"], 4)
        self.assertEqual(self.title("Harbor Lights")["seasons"][0]["missing"], [4])
        self.assertEqual(json.loads(stacks.action("scan", {"full": True}, self.host))["reused"], 0)

    def test_a_stopped_scan_keeps_the_last_one(self):
        stacks.action("scan", {}, self.host)
        before = self.library()["scanned"]
        self.host.cancelled.set()
        self.assertEqual(json.loads(stacks.action("scan", {}, self.host)), {"stopped": True})
        self.assertEqual(self.library()["scanned"], before)

    def test_the_cache_says_its_size_and_clears(self):
        stacks.action("scan", {}, self.host)
        cache = json.loads(stacks.query("cache", {}, self.host))
        self.assertGreater(cache["bytes"], 0)
        # The three artwork copies and the database.
        self.assertEqual(cache["files"], 4)
        stacks.query("clearCache", {}, self.host)
        self.assertEqual(json.loads(stacks.query("cache", {}, self.host))["files"], 0)
        self.assertEqual(stacks.query("library", {}, self.host), "{}")

    def test_the_shelf_leaves_out_seasons_and_files_until_a_title_opens(self):
        stacks.action("scan", {}, self.host)
        harbor = next(title for title in self.library()["titles"] if title["title"] == "Harbor Lights")
        self.assertFalse({"seasons", "files", "backdrop", "logo", "signature"} & set(harbor))
        self.assertEqual((harbor["seasonCount"], harbor["episodes"]), (2, len([1 for season in self.title("Harbor Lights")["seasons"] for _ in season["episodes"]])))
        self.assertEqual(len(self.title("Harbor Lights")["seasons"]), 2)
        self.assertEqual(stacks.query("title", {"key": "no such title"}, self.host), "")

    def test_a_library_saved_in_json_by_0_1_2_moves_into_the_database(self):
        stacks.action("scan", {}, self.host)
        stacks.action("metadata", {"mode": "nfo"}, self.host)
        data, found = stacks.load(self.host), stacks.readings(self.host)
        for suffix in ("", "-wal", "-shm"):
            Path(str(stacks.database_file(self.host)) + suffix).unlink(missing_ok=True)
        (self.host.data_folder / "library.json").write_text(json.dumps(data), encoding="utf-8")
        (self.host.data_folder / "shelf.json").write_text("{}", encoding="utf-8")
        (self.host.data_folder / "metadata.json").write_text(json.dumps(found), encoding="utf-8")
        self.assertEqual(len(self.library()["titles"]), 5)
        self.assertNotIn("seasons", self.library()["titles"][0])
        self.assertEqual(stacks.readings(self.host), found)
        self.assertEqual(sorted(path.name for path in self.host.data_folder.iterdir() if path.suffix == ".json"), [])
        self.assertEqual(json.loads(stacks.action("scan", {}, self.host))["reused"], 5)

    def test_server_folders_are_found_under_the_folder_chosen_for_them(self):
        # The server sees the share at /volume1/video; this computer has it mounted at <root>.
        self.host.libraries = lambda: {"saveLocation": "", "collections": [], "server": {"kind": "plex", "name": "Plex", "error": "", "libraries": [
            {"name": "Films", "kind": "movies", "paths": ["/volume1/video/Movies"]},
            {"name": "TV Shows", "kind": "shows", "paths": ["/volume1/video/TV"]}]}}
        stacks.action("scan", {}, self.host)
        self.assertEqual([(library["paths"], library["missing"]) for library in self.library()["libraries"]],
                         [([], ["/volume1/video/Movies"]), ([], ["/volume1/video/TV"])])
        self.assertEqual(self.library()["titles"], [])
        stacks.action("scan", {"mediaFolder": str(self.root)}, self.host)
        data = self.library()
        self.assertEqual([(library["paths"], library["missing"]) for library in data["libraries"]],
                         [([str(self.root / "Movies")], []), ([str(self.root / "TV")], [])])
        films = data["libraries"][0]["id"]
        self.assertEqual(sorted(title["title"] for title in data["titles"] if title["library"] == films), ["Arrival", "Dune", "Lantern Bay"])
        # A Windows server's paths, and a folder chosen one level up, work too.
        self.assertEqual(stacks.on_this_computer("D:\\Media\\Movies", str(self.root)), str(self.root / "Movies"))
        self.assertEqual(stacks.on_this_computer("/volume1/video/library/TV", str(self.root.parent)), str(self.root / "TV"))
        self.assertIsNone(stacks.on_this_computer("/volume1/video/Music", str(self.root)))
        self.assertIsNone(stacks.on_this_computer("/volume1/video/Movies", ""))

    def test_tags_are_read_as_mediaflo_writes_them(self):
        # FFprobe's answers for an MP4 and an MKV MediaFlo tagged with every field.
        for name in ("ffprobe-mp4.json", "ffprobe-mkv.json"):
            answer = SimpleNamespace(stdout=(HERE / "tests/fixtures" / name).read_text(encoding="utf-8"))
            with patch("stacks.subprocess.run", return_value=answer):
                values = stacks.tags_of("video", "ffprobe")
            self.assertEqual(stacks.missing_fields(values, "show"), ([], 15), name)
            self.assertEqual((values["content_rating"], values["cast"], values["studio"], values["series"]),
                             ("TV-14", "Nathan Fillion, Gina Torres", "Mutant Enemy", "Firefly"), name)
        self.assertEqual(stacks.tags_of("video", ""), {})

    def test_nfo_files_are_read_as_mediaflo_and_kodi_write_them(self):
        show = self.root / "TV/Harbor Lights (2019)"
        (show / "tvshow.nfo").write_text("<tvshow><title>Harbor Lights</title><genre>Drama</genre><studio>BBC</studio>"
                                         "<mpaa>TV-MA</mpaa><actor><name>Ann Lee</name></actor></tvshow>", encoding="utf-8")
        episode = show / "Season 01/Harbor Lights - S01E01.mkv"
        episode.with_suffix(".nfo").write_text(
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<episodedetails><title>Pilot</title><showtitle>Harbor Lights</showtitle>'
            "<season>1</season><episode>1</episode><aired>2019-03-01</aired><plot>It begins.</plot><director>Kim Park</director>"
            '<ratings><rating name="viewer" max="10" default="true"><value>7.9</value></rating></ratings></episodedetails>', encoding="utf-8")
        found = stacks.read_one(str(episode), "show", str(show), "nfo", "")
        self.assertEqual(found["sources"], ["nfo"])
        self.assertEqual({key: found["values"][key] for key in ("title", "series", "date", "viewer_score", "genre", "network", "cast")},
                         {"title": "Pilot", "series": "Harbor Lights", "date": "2019-03-01", "viewer_score": "7.9", "genre": "Drama",
                          "network": "BBC", "cast": "Ann Lee"})
        self.assertEqual(stacks.missing_fields(found["values"], "show")[0], ["producers"])
        (show / "broken.nfo").write_text("<movie><title>", encoding="utf-8")
        self.assertEqual(stacks.nfo_of(show / "broken.nfo"), {})

    def test_metadata_is_read_after_the_scan_and_what_lacks_mediaflos_fields_is_flagged(self):
        stacks.action("scan", {}, self.host)
        arrival = self.root / "Movies/Arrival (2016)/Arrival (2016).mkv"
        arrival.with_suffix(".nfo").write_text(
            "<movie><title>Arrival</title><premiered>2016-11-11</premiered><plot>Linguists meet visitors.</plot><genre>Drama</genre>"
            "<genre>Sci-Fi</genre><mpaa>PG-13</mpaa><rating>7.6</rating><director>Denis Villeneuve</director><producer>Shawn Levy</producer>"
            "<actor><name>Amy Adams</name></actor><studio>Lava Bear</studio></movie>", encoding="utf-8")
        dune = self.root / "Movies/Kids/Dune (2021)/Dune (2021).mp4"
        dune.with_suffix(".nfo").write_text("<movie><title>Dune</title><year>2021</year></movie>", encoding="utf-8")
        result = json.loads(stacks.action("metadata", {"mode": "nfo"}, self.host))
        self.assertGreater(result["problems"], 11)
        arrival_title = self.title("Arrival")
        self.assertEqual((arrival_title["metadata"]["percent"], arrival_title["metadata"]["details"]["genre"]), (0, "Drama, Sci-Fi"))
        self.assertNotIn("metadata", {issue["kind"] for issue in arrival_title["issues"]})
        dune_issue = next(issue for issue in self.title("Dune")["issues"] if issue["kind"] == "metadata")
        self.assertEqual((dune_issue["percent"], dune_issue["path"]), (80, str(dune)))
        self.assertTrue(dune_issue["details"].startswith("8 of 10 fields missing (80%): Description, Genres"))
        harbor = next(issue for issue in self.title("Harbor Lights")["issues"] if issue["kind"] == "metadata")
        self.assertEqual((harbor["percent"], len(harbor["paths"]), harbor["details"]),
                         (100, 5, "None of its 5 episodes has any of MediaFlo's fields."))
        # The shelf keeps how much is missing, not what was read.
        shelf = next(title for title in self.library()["titles"] if title["title"] == "Dune")
        self.assertEqual(shelf["metadata"], {"percent": 80, "missing": 8})
        # Read again, only changed .nfo files are read.
        read = []
        real = stacks.read_one
        with patch("stacks.read_one", lambda *args: read.append(args[0]) or real(*args)):
            stacks.action("metadata", {"mode": "nfo"}, self.host)
            self.assertEqual(read, [])
            time.sleep(0.02)
            dune.with_suffix(".nfo").write_text("<movie><title>Dune</title><year>2021</year><plot>Spice.</plot></movie>", encoding="utf-8")
            stacks.action("metadata", {"mode": "nfo"}, self.host)
            self.assertEqual(read, [str(dune)])
        self.assertEqual(self.title("Dune")["metadata"]["percent"], 70)
        # A file scan afterwards keeps what was read for the titles it reuses.
        stacks.action("scan", {}, self.host)
        self.assertEqual(self.title("Dune")["metadata"]["percent"], 70)

    def test_metadata_can_be_read_for_some_libraries(self):
        stacks.action("scan", {}, self.host)
        films, shows = [library["id"] for library in self.library()["libraries"]]
        stacks.action("metadata", {"mode": "nfo", "libraries": [films]}, self.host)
        self.assertIn("metadata", self.title("Dune"))
        self.assertNotIn("metadata", self.title("Harbor Lights"))
        stacks.action("metadata", {"mode": "nfo", "libraries": [shows]}, self.host)
        # Reading the shows left what was read for the films.
        self.assertIn("metadata", self.title("Dune"))
        self.assertIn("metadata", self.title("Harbor Lights"))
        saved = stacks.readings(self.host)
        self.assertIn(str(self.root / "Movies/Kids/Dune (2021)/Dune (2021).mp4"), saved)
        self.assertIn(str(self.root / "TV/Harbor Lights (2019)/Season 01/Harbor Lights - S01E01.mkv"), saved)

    def test_a_library_folder_named_for_a_collection_is_that_collection(self):
        # Plex's Movies library in two folders, movies/General and movies/Additional, both MediaFlo collections.
        for name in ("General/Arrival (2016)/Arrival (2016).mkv", "General/Dune (2021)/Dune (2021).mkv",
                     "Additional/Heat (1995)/Heat (1995).mkv"):
            (self.root / "movies" / name).parent.mkdir(parents=True, exist_ok=True)
            (self.root / "movies" / name).write_bytes(b"x")
        self.host.libraries = lambda: {"saveLocation": "", "collections": ["General", "Additional"], "server": {
            "kind": "plex", "name": "Plex", "error": "", "libraries": [
                {"name": "Movies", "kind": "movies", "paths": [str(self.root / "movies/General"), str(self.root / "movies/Additional")]}]}}
        stacks.action("scan", {}, self.host)
        self.assertEqual(sorted((title["title"], title["collection"]) for title in self.library()["titles"]),
                         [("Arrival", "General"), ("Dune", "General"), ("Heat", "Additional")])

    def test_backups_open_by_address_on_every_system(self):
        address = stacks.read_only(self.host.data_folder / "backups" / "stacks-1.db")
        self.assertTrue(address.startswith("file:///") and address.endswith("/backups/stacks-1.db?mode=ro"), address)

    def test_a_scan_backs_up_the_library_before_it_saves_at_most_once_an_hour(self):
        stacks.action("scan", {}, self.host)
        self.assertEqual(stacks.backup_files(self.host), [])
        stacks.action("scan", {}, self.host)
        self.assertEqual(len(stacks.backup_files(self.host)), 1)
        stacks.action("scan", {}, self.host)
        self.assertEqual(len(stacks.backup_files(self.host)), 1)
        stacks.action("scan", {"backups": False}, self.host)
        with patch("stacks.BACKUP_EVERY", 0):
            stacks.action("scan", {"backups": False}, self.host)
            self.assertEqual(len(stacks.backup_files(self.host)), 1)
            stacks.action("scan", {}, self.host)
        self.assertEqual(len(stacks.backup_files(self.host)), 2)
        listed = json.loads(stacks.query("backups", {}, self.host))
        self.assertEqual([(entry["shows"], entry["movies"]) for entry in listed["backups"]], [(2, 3), (2, 3)])
        self.assertGreater(listed["bytes"], 0)

    def test_backups_keep_the_newest_or_those_young_enough(self):
        stacks.action("scan", {}, self.host)
        for _ in range(4):
            stacks.backup(self.host, "count:3")
        self.assertEqual(len(stacks.backup_files(self.host)), 3)
        old = stacks.backup_files(self.host)[-1]
        os.utime(old, (time.time() - 10 * 86400,) * 2)
        stacks.backup(self.host, "days:7")
        self.assertNotIn(old, stacks.backup_files(self.host))
        self.assertEqual(len(stacks.backup_files(self.host)), 3)
        self.assertEqual((stacks.keep_rule("days:30"), stacks.keep_rule("junk"), stacks.keep_rule("count:0")),
                         (("days", 30), ("count", 10), ("count", 1)))

    def test_a_backup_is_restored_after_the_library_as_it_is_is_backed_up(self):
        stacks.action("scan", {}, self.host)
        stacks.action("metadata", {"mode": "nfo"}, self.host)
        made = json.loads(stacks.action("backup", {}, self.host))["backup"]
        # The NAS wasn't there: the next scan finds nothing.
        self.host.libraries = lambda: {"saveLocation": "", "collections": [], "server": {"kind": "plex", "name": "Plex", "error": "",
                                       "libraries": [{"name": "Films", "kind": "movies", "paths": ["/volume1/video/Movies"]}]}}
        stacks.action("scan", {"backups": False}, self.host)
        self.assertEqual(self.library()["titles"], [])
        result = json.loads(stacks.action("restore", {"name": made}, self.host))
        self.assertEqual(result["restored"], made)
        self.assertEqual(len(self.library()["titles"]), 5)
        self.assertIn("metadata", self.title("Dune"))
        # The empty library it replaced is a backup of its own, so the restore can be undone.
        self.assertEqual(len(stacks.backup_files(self.host)), 1 + (result["backup"] != ""))
        for name in ("../stacks.db", "nothing.db"):
            with self.assertRaises(ValueError):
                stacks.action("restore", {"name": name}, self.host)

    def test_titles_saved_since_a_time_are_asked_for(self):
        stacks.action("scan", {}, self.host)
        since = json.loads(stacks.query("library", {}, self.host))["now"]
        self.assertEqual(json.loads(stacks.query("changes", {"since": since}, self.host))["titles"], [])
        dune = self.title("Dune")
        dune["year"] = "2024"
        time.sleep(0.01)
        stacks.update_titles(self.host, [dune])
        changed = json.loads(stacks.query("changes", {"since": since}, self.host))["titles"]
        self.assertEqual([(title["title"], title["year"]) for title in changed], [("Dune", "2024")])

    def test_tracks_are_read_as_mediaflo_names_them(self):
        data = json.loads((HERE / "tests/fixtures/ffprobe-streams.json").read_text(encoding="utf-8"))
        media = stacks.media_of(data)
        self.assertEqual({key: media["video"][key] for key in ("codec", "resolution", "bitDepth", "hdr")},
                         {"codec": "H265", "resolution": "2160p", "bitDepth": 10, "hdr": ""})
        self.assertEqual([(track["codec"], track["channels"], track["language"], track["default"]) for track in media["audio"]],
                         [("Dolby Digital Plus (E-AC-3)", "5.1", "ENG", True), ("AAC", "1.0", "FRA", False)])
        self.assertEqual([(track["format"], track["language"]) for track in media["subtitles"]], [("SRT", "SPA")])
        self.assertEqual(stacks.audio_name({"codec_name": "truehd", "profile": "Dolby TrueHD + Dolby Atmos"}), "Dolby TrueHD + Atmos")
        self.assertEqual(stacks.audio_name({"codec_name": "dts", "profile": "DTS-HD MA"}), "DTS-HD Master Audio")
        hdr = {"streams": [{"codec_type": "video", "codec_name": "hevc", "width": 1920, "height": 800, "color_transfer": "smpte2084",
                            "side_data_list": [{"side_data_type": "DOVI configuration record"}]}]}
        self.assertEqual((stacks.media_of(hdr)["video"]["resolution"], stacks.media_of(hdr)["video"]["hdr"]), ("1080p", "Dolby Vision"))

    def test_subtitle_files_beside_a_video_are_found_with_their_languages(self):
        folder = self.root / "Movies/Arrival (2016)"
        for name in ("Arrival (2016).en.srt", "Arrival (2016).eng.forced.srt", "Arrival (2016).French.SDH.ass", "Other.de.srt",
                     "Subs/Arrival (2016).es.srt"):
            (folder / name).parent.mkdir(parents=True, exist_ok=True)
            (folder / name).write_text("1", encoding="utf-8")
        found = stacks.sidecars(folder / "Arrival (2016).mkv", {})
        self.assertEqual([(entry["name"], entry["language"], entry["forced"], entry["sdh"]) for entry in found],
                         [("Arrival (2016).en.srt", "ENG", False, False), ("Arrival (2016).eng.forced.srt", "ENG", True, False),
                          ("Arrival (2016).es.srt", "SPA", False, False), ("Arrival (2016).French.SDH.ass", "FRA", False, True)])

    def test_details_are_read_without_metadata_and_summed_up_for_filters(self):
        stacks.action("scan", {}, self.host)
        (self.root / "Movies/Arrival (2016)/Arrival (2016).en.srt").write_text("1", encoding="utf-8")
        answer = json.loads((HERE / "tests/fixtures/ffprobe-streams.json").read_text(encoding="utf-8"))
        self.host.tool = lambda name: "ffprobe"
        with patch("stacks.probe", return_value=answer) as probed:
            stacks.action("metadata", {"mode": "off", "details": True}, self.host)
        self.assertTrue(all(call.kwargs.get("streams") for call in probed.call_args_list))
        arrival = self.title("Arrival")
        self.assertNotIn("metadata", arrival)
        self.assertNotIn("metadata", {issue["kind"] for issue in arrival["issues"]})
        self.assertEqual(arrival["files"][0]["media"]["video"]["codec"], "H265")
        self.assertEqual([entry["name"] for entry in arrival["files"][0]["sidecars"]], ["Arrival (2016).en.srt"])
        shelf = next(title for title in self.library()["titles"] if title["title"] == "Arrival")
        self.assertEqual({key: shelf["tech"][key] for key in ("resolutions", "videoCodecs", "audioLanguages", "subtitleLanguages", "sidecars", "best")},
                         {"resolutions": ["2160p"], "videoCodecs": ["H265"], "audioLanguages": ["ENG", "FRA"],
                          "subtitleLanguages": ["ENG", "SPA"], "sidecars": 1, "best": stacks.RESOLUTION_RANK["2160p"]})
        # Nothing to read: neither metadata nor details.
        self.assertEqual(json.loads(stacks.action("metadata", {"mode": "off", "details": False}, self.host)), {"stopped": True})

    def test_without_sqlite_stacks_says_to_update_mediaflo(self):
        stacks.action("scan", {}, self.host)
        with patch("stacks.sqlite3", None):
            with self.assertRaises(ValueError) as raised:
                stacks.action("scan", {}, self.host)
            self.assertIn("MediaFlo 1.19.5", str(raised.exception))
            self.assertIn("MediaFlo 1.19.5", json.loads(stacks.query("library", {}, self.host))["error"])
            self.assertEqual(stacks.query("title", {"key": "x"}, self.host), "")

    def test_titles_split_into_parts_are_one_title_not_copies(self):
        for name in ("Movies/Heat (1995)/Heat (1995) - pt1.mkv", "Movies/Heat (1995)/Heat (1995) - pt2.mkv",
                     "TV/Harbor Lights (2019)/Season 01/Harbor Lights - S01E05 - part2.mkv"):
            (self.root / name).parent.mkdir(parents=True, exist_ok=True)
            (self.root / name).write_bytes(b"x")
        (self.root / "TV/Harbor Lights (2019)/Season 01/Harbor Lights - S01E05.mkv").unlink(missing_ok=True)
        (self.root / "TV/Harbor Lights (2019)/Season 01/Harbor Lights - S01E05 - part1.mkv").write_bytes(b"x")
        stacks.action("scan", {}, self.host)
        heat = self.title("Heat")
        self.assertEqual([(file["name"], file["part"]) for file in heat["files"]],
                         [("Heat (1995) - pt1.mkv", 1), ("Heat (1995) - pt2.mkv", 2)])
        self.assertEqual([(issue["kind"], Path(issue["path"]).name) for issue in heat["issues"]], [("parts", "Heat (1995) - pt2.mkv")])
        harbor = {(issue["kind"], Path(issue["path"]).name) for issue in self.title("Harbor Lights")["issues"]}
        self.assertIn(("parts", "Harbor Lights - S01E05 - part2.mkv"), harbor)
        self.assertNotIn("Harbor Lights - S01E05 - part2.mkv", {name for kind, name in harbor if kind == "duplicate"})

    def test_fast_start_is_told_from_where_the_index_is(self):
        def mp4(name, boxes):
            path = self.root / name
            path.write_bytes(b"".join(len(body).to_bytes(4, "big") if False else (8 + len(body)).to_bytes(4, "big") + kind + body
                                      for kind, body in boxes))
            return path
        self.assertTrue(stacks.fast_start(mp4("fast.mp4", [(b"ftyp", b"isom"), (b"moov", b"x" * 20), (b"mdat", b"y" * 100)])))
        self.assertFalse(stacks.fast_start(mp4("slow.mp4", [(b"ftyp", b"isom"), (b"mdat", b"y" * 100), (b"moov", b"x" * 20)])))
        self.assertIsNone(stacks.fast_start(mp4("broken.mp4", [(b"ftyp", b"isom")]) .with_suffix(".mkv")))
        self.assertIsNone(stacks.fast_start(mp4("odd.mp4", [(b"ftyp", b"isom"), (b"mdat", b"y")])))

    def test_what_is_shown_is_exported_as_a_csv_file(self):
        import csv as csv_module
        stacks.action("scan", {}, self.host)
        titles = self.library()["titles"]
        movies = [title["key"] for title in titles if title["kind"] == "movie"]
        out = self.root.parent / "exports"
        out.mkdir()
        first = json.loads(stacks.query("export", {"folder": str(out), "tab": "movies", "keys": movies}, self.host))
        second = json.loads(stacks.query("export", {"folder": str(out), "tab": "movies", "keys": movies[:1]}, self.host))
        self.assertEqual((first["rows"], second["rows"]), (3, 1))
        self.assertNotEqual(first["path"], second["path"])
        self.assertTrue(Path(first["path"]).read_bytes().startswith(b"\xef\xbb\xbf"))
        with open(first["path"], encoding="utf-8-sig", newline="") as file:
            rows = list(csv_module.reader(file))
        self.assertEqual(rows[0][:4], ["Title", "Year", "Library", "Collection"])
        self.assertEqual(sorted(row[0] for row in rows[1:]), ["Arrival", "Dune", "Lantern Bay"])
        dune = next(title for title in titles if title["title"] == "Dune")
        problems = json.loads(stacks.query("export", {"folder": str(out), "tab": "problems", "problems": [
            {"key": dune["key"], "kind": "copies", "name": "More than one copy", "details": "Two videos", "path": "/x/Dune (1984).mkv"}]}, self.host))
        with open(problems["path"], encoding="utf-8-sig", newline="") as file:
            self.assertEqual(list(csv_module.reader(file))[1], ["Dune", "2021", "More than one copy", "Two videos", "/x/Dune (1984).mkv", "Films"])
        self.assertIn("error", json.loads(stacks.query("export", {"folder": str(out / "nope"), "tab": "movies", "keys": movies}, self.host)))

    def test_without_a_server_the_save_location_and_added_folders_are_read(self):
        self.host.libraries = lambda: {"saveLocation": str(self.root / "Movies"), "collections": [],
                                       "server": {"kind": "", "name": "", "error": "", "libraries": []}}
        stacks.action("scan", {"folders": [str(self.root / "TV")]}, self.host)
        names = [(library["name"], library["source"]) for library in self.library()["libraries"]]
        self.assertEqual(names, [("Movies", "MediaFlo"), ("TV", "Stacks")])
        self.assertEqual(len(self.library()["titles"]), 5)

    def test_versions_are_told_from_copies(self):
        kept = Path("Dune (2021).mkv")
        self.assertTrue(stacks.other_quality(kept, Path("Dune (2021) - 4K.mkv")))
        self.assertTrue(stacks.other_quality(Path("Dune.2021.1080p.mkv"), Path("Dune.2021.2160p.mkv")))
        self.assertFalse(stacks.other_quality(kept, Path("Dune (1984).mkv")))
        self.assertFalse(stacks.other_quality(Path("Dune 1080p.mkv"), Path("Dune 1080p copy.mkv")))
        self.assertEqual(stacks.quality("Old.Movie.DVDRip"), "SD")

    def test_names_read_plainly(self):
        self.assertEqual(stacks.title_and_year("Dune (2021)"), ("Dune", "2021"))
        self.assertEqual(stacks.title_and_year("Lantern.Bay.2011.1080p"), ("Lantern Bay", "2011"))
        self.assertEqual(stacks.episode_numbers("Show - S01E02-E03"), (1, [2, 3]))
        self.assertEqual(stacks.folder_season("Specials"), 0)
        self.assertEqual(stacks.sort_title("The Expanse"), "expanse")


try:
    sys.path.insert(0, os.environ.get("MEDIAFLO", str(HERE.parent / "MediaFlo")))
    from tests import isolation  # noqa: F401  MediaFlo's: settings and app data go to a scratch folder.
    from PySide6.QtCore import QSettings
    from PySide6.QtQml import QQmlEngine, QQmlExpression
    from PySide6.QtTest import QTest
    from PySide6.QtWidgets import QApplication
    from mediaflo.plugins import load_plugin
    from mediaflo.plugin_upload import UploadHost
    from mediaflo.transcode import TranscoderDialog
    WINDOW = hasattr(UploadHost, "libraries")
except ImportError:
    WINDOW = False


def walk(item):
    yield item
    for child in item.childItems():
        yield from walk(child)


@unittest.skipUnless(WINDOW, "MediaFlo 1.19.4 or later is not available")
class WindowTests(unittest.TestCase):
    def setUp(self):
        self.app = QApplication.instance() or QApplication([])
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name) / "library"
        make_library(self.root)
        state = patch("mediaflo.appsettings.state_root", return_value=Path(folder.name) / "state")
        state.start()
        self.addCleanup(state.stop)
        libraries = patch.object(UploadHost, "libraries", lambda host: Host(folder.name, self.root).libraries())
        libraries.start()
        self.addCleanup(libraries.stop)
        self.added = []
        settings = QSettings(str(Path(folder.name) / "settings.ini"), QSettings.Format.IniFormat)
        # Each test starts without the library, its backups, or its artwork from the one before.
        import shutil
        shutil.rmtree(UploadHost(load_plugin(HERE)).data_folder, ignore_errors=True)
        self.dialog = TranscoderDialog(load_plugin(HERE), settings)
        self.dialog.owner = SimpleNamespace(add_paths=self.added.extend, busy=False)
        self.addCleanup(self.dialog.deleteLater)
        top = self.dialog.view.rootObject()
        self.root_item = next((item for item in walk(top) if item.property("library") is not None), top)

    def dialog_data(self):
        """The plugin's data folder, where its worker keeps the library."""
        return UploadHost(load_plugin(HERE)).data_folder

    def evaluate(self, expression):
        value = QQmlExpression(QQmlEngine.contextForObject(self.root_item), self.root_item, expression).evaluate()
        value = value[0] if isinstance(value, tuple) else value
        return value.toVariant() if hasattr(value, "toVariant") else value

    def item(self, name):
        return next(item for item in walk(self.root_item) if item.objectName() == name)

    def pump(self, seconds):
        """Run the window for a while, letting go of Python as MediaFlo's event loop does, so the plugin's worker
        runs; QTest.qWait() keeps hold of it and the worker waits for each turn."""
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            self.app.processEvents()
            time.sleep(0.005)

    def wait_for_scan(self):
        deadline = time.monotonic() + 20
        self.pump(0.1)
        while self.evaluate("root.scanning") and time.monotonic() < deadline:
            self.pump(0.02)
        self.pump(0.1)

    def test_the_first_open_scans_and_shows_the_posters(self):
        self.wait_for_scan()
        self.assertEqual(self.evaluate("root.shows.length"), 2)
        self.assertEqual(self.evaluate("root.movies.length"), 3)
        self.assertEqual(self.item("posterWall").property("count"), 3)
        self.assertIn("2 shows", self.item("stacksSummary").property("text"))

    def test_library_and_collection_filters(self):
        self.wait_for_scan()
        films = self.evaluate("root.libraries.find(entry => entry.name === 'Films').id")
        self.evaluate(f"root.libraryFilter = {films!r}")
        self.assertEqual((self.evaluate("root.shows.length"), self.evaluate("root.movies.length")), (0, 3))
        self.evaluate("root.collectionFilter = 'Kids'")
        self.assertEqual(self.evaluate("root.movies.map(title => title.title)"), ["Dune"])
        self.evaluate("root.collectionFilter = ''")
        self.assertEqual(self.evaluate("root.movies.map(title => title.title)"), ["Arrival", "Lantern Bay"])
        self.evaluate("root.libraryFilter = ''; root.collectionFilter = '*'; root.search = 'harbor'")
        self.assertEqual(self.evaluate("root.shows.map(title => title.title)"), ["Harbor Lights"])

    def test_problems_go_to_mediaflo_and_a_title_opens(self):
        self.wait_for_scan()
        self.evaluate("root.page = 2")
        self.assertEqual(self.evaluate("root.problems.length"), 11)
        # Turned off, copies in another quality aren't problems.
        self.evaluate("root.save({ flagQualities: false })")
        QTest.qWait(30)
        self.assertEqual(self.evaluate("root.problems.length"), 8)
        self.assertFalse(any(row["issue"]["kind"] == "quality" for row in self.evaluate("root.problems")))
        self.item("sendAllProblems").clicked.emit()
        self.assertIn(str(self.root / "Movies/Kids/Dune (2021)/Dune (1984).mkv"), self.added)
        self.assertNotIn(str(self.root / "TV/Harbor Lights (2019)"), self.added)
        key = self.evaluate("root.titles.find(title => title.title === 'Harbor Lights').key")
        self.evaluate(f"root.openKey = {key!r}")
        QTest.qWait(50)
        self.assertTrue(self.item("titleDetail").isVisible())
        self.assertEqual(self.item("detailTitle").property("text"), "Harbor Lights")
        self.assertTrue(self.item("season_1").isVisible())
        # The shelf has no seasons; the open title was fetched with them.
        self.assertFalse(self.evaluate("root.titles.some(title => 'seasons' in title)"))
        self.assertEqual(self.evaluate("root.openTitle.seasons.length"), 2)

    def test_a_library_this_computer_cant_open_says_so_and_isnt_a_filter(self):
        reported = Host("", self.root).libraries()
        reported["server"]["libraries"].append({"name": "Anime", "kind": "shows", "paths": ["/volume1/video/Anime"]})
        with patch.object(UploadHost, "libraries", lambda host: reported):
            self.evaluate("root.scan(true)")
            self.wait_for_scan()
        labels = [option["label"] for option in self.item("libraryFilter").property("model")]
        self.assertEqual(labels, ["All libraries", "Films · Plex", "TV Shows · Plex"])
        self.evaluate("root.showSettings = true")
        QTest.qWait(50)
        missing = [item.property("text") for item in walk(self.root_item) if item.objectName() == "libraryMissing" and item.isVisible()]
        self.assertEqual(missing, ["Plex keeps this library in /volume1/video/Anime, which this computer can't open. Mount it here, "
                                   "or choose where the media server's folders are below."])

    def test_the_first_open_asks_about_metadata_which_follows_the_file_scan(self):
        (self.root / "Movies/Kids/Dune (2021)/Dune (2021).nfo").write_text("<movie><title>Dune</title><year>2021</year></movie>", encoding="utf-8")
        self.wait_for_scan()
        self.assertTrue(self.item("metadataChoice").isVisible())
        self.item("metadataChoice_nfo").clicked.emit()
        self.wait_for_scan()
        self.wait_for_scan()
        self.assertEqual(self.evaluate("root.saved.metadata"), "nfo")
        self.assertFalse(self.item("metadataChoice").isVisible())
        rows = [row for row in self.evaluate("root.problems") if row["issue"]["kind"] == "metadata"]
        self.assertEqual(sorted(row["title"]["title"] for row in rows), ["Arrival", "Bluey", "Dune", "Harbor Lights", "Lantern Bay"])
        self.assertIn("% of MediaFlo's fields filled", self.item("stacksSummary").property("text"))
        key = self.evaluate("root.titles.find(title => title.title === 'Dune').key")
        self.evaluate(f"root.openKey = {key!r}")
        QTest.qWait(50)
        self.assertTrue(self.item("detailMetadata").isVisible())
        self.assertEqual(self.item("metadataPercent").property("label"), "80% of fields missing")
        self.assertTrue(self.item("metadataMissing").property("text").startswith("Missing: Description, Genres"))
        # Turned off, nothing about metadata shows, and the next scan reads none.
        self.evaluate("root.openKey = ''; root.chooseMetadata('off')")
        QTest.qWait(30)
        self.assertFalse(any(row["issue"]["kind"] == "metadata" for row in self.evaluate("root.problems")))
        self.assertNotIn("fields filled", self.item("stacksSummary").property("text"))

    def test_the_libraries_metadata_is_read_for_are_chosen_in_a_table(self):
        self.wait_for_scan()
        self.evaluate("root.save({ metadata: 'nfo', metadataSkipped: root.libraries.map(entry => entry.id) })")
        self.evaluate("root.showSettings = true")
        QTest.qWait(50)
        self.assertEqual(self.item("metadataLibraryStatus_0").property("text"), "Not read")
        # Choosing Films reads just its metadata.
        switch = self.item("metadataLibrarySwitch_0")
        switch.setProperty("checked", True)
        switch.toggled.emit()
        self.wait_for_scan()
        films = self.evaluate("root.libraries[0].id")
        self.assertEqual((self.evaluate("root.metadataLibraries"), self.evaluate("root.metadataSkipped.length")), ([films], 1))
        self.assertEqual(sorted(row["title"]["title"] for row in self.evaluate("root.problems") if row["issue"]["kind"] == "metadata"),
                         ["Arrival", "Dune", "Lantern Bay"])
        self.assertTrue(self.item("metadataLibraryStatus_0").property("text").endswith("% of MediaFlo's fields filled"))
        self.assertFalse(self.item("readLibraryMetadata_1").property("enabled"))
        # With both chosen, it's every library again, including any added later.
        switch = self.item("metadataLibrarySwitch_1")
        switch.setProperty("checked", True)
        switch.toggled.emit()
        self.wait_for_scan()
        self.assertIsNone(self.evaluate("root.metadataLibraries"))
        self.assertIn("Harbor Lights", [row["title"]["title"] for row in self.evaluate("root.problems") if row["issue"]["kind"] == "metadata"])
        # Turned off for Films, its titles aren't flagged, and what was read stays for when it's back on.
        switch = self.item("metadataLibrarySwitch_0")
        switch.setProperty("checked", False)
        switch.toggled.emit()
        QTest.qWait(30)
        self.assertNotIn("Dune", [row["title"]["title"] for row in self.evaluate("root.problems") if row["issue"]["kind"] == "metadata"])
        self.assertTrue(self.evaluate("root.titles.find(title => title.title === 'Dune').metadata !== undefined"))

    def test_backups_are_made_listed_and_restored_from_settings(self):
        self.wait_for_scan()
        self.evaluate("root.showSettings = true; root.loadBackups()")
        self.pump(0.05)
        self.assertTrue(self.item("backupsCard").isVisible())
        # An earlier test's scan may still be ending, and back up the library as it goes.
        before = len(self.evaluate("root.backups.backups"))
        self.item("backUpNow").clicked.emit()
        self.wait_for_scan()
        self.assertEqual(len(self.evaluate("root.backups.backups")), before + 1)
        self.evaluate("root.library = ({ titles: [], libraries: [], collections: [] })")
        self.pump(0.05)
        self.item("restoreBackup_0").clicked.emit()
        self.pump(0.05)
        self.item("restoreBackupNow_0").clicked.emit()
        self.wait_for_scan()
        self.assertEqual(self.evaluate("root.titles.length"), 5)

    def test_metadata_shows_as_it_is_read(self):
        self.wait_for_scan()
        self.evaluate("root.fetchChanges()")
        dune = json.loads(stacks.full_title(SimpleNamespace(data_folder=self.dialog_data()), self.evaluate("root.titles.find(title => title.title === 'Dune').key")))
        dune["year"] = "2024"
        time.sleep(0.01)
        stacks.update_titles(SimpleNamespace(data_folder=self.dialog_data()), [dune])
        self.evaluate("root.fetchChanges()")
        self.assertEqual(self.evaluate("root.titles.find(title => title.title === 'Dune').year"), "2024")

    def put_details(self):
        """Give Arrival a 4K HDR10 video and Dune a 1080p one, as the details pass would."""
        folder = self.dialog_data()
        host = SimpleNamespace(data_folder=folder)
        for name, resolution, hdr, audio in (("Arrival", "2160p", ["HDR10"], ["ENG"]), ("Dune", "1080p", [], ["ENG", "JPN"])):
            key = self.evaluate(f"root.titles.find(title => title.title === '{name}').key")
            title = json.loads(stacks.full_title(host, key))
            title["tech"] = {"resolutions": [resolution], "videoCodecs": ["H265"], "hdr": hdr, "audioCodecs": ["AAC"], "audioLanguages": audio,
                             "subtitleLanguages": [], "sidecars": 0, "subtitles": 0, "best": stacks.RESOLUTION_RANK[resolution]}
            title["metadata"] = {"percent": 40 if name == "Dune" else 0, "missing": [], "fields": 10, "sources": [], "details": {}}
            stacks.update_titles(host, [title])
        self.evaluate("root.load()")

    def test_details_filter_every_tab_and_show_on_posters(self):
        self.wait_for_scan()
        self.evaluate("root.save({ metadata: 'nfo' })")
        self.put_details()
        self.pump(0.05)
        # The details filters wait behind Advanced, so the filters take one line.
        self.assertTrue(self.item("advancedFilters").isVisible())
        self.assertFalse(self.item("detailsFilters").isVisible())
        self.item("advancedFilters").clicked.emit()
        self.pump(0.05)
        self.assertTrue(self.item("detailsFilters").isVisible())
        self.assertTrue(self.item("exportCsv").isVisible())
        self.evaluate("root.resolutionFilter = '2160p'")
        self.assertEqual(self.evaluate("root.movies.map(title => title.title)"), ["Arrival"])
        self.item("advancedFilters").clicked.emit()
        self.pump(0.05)
        # Short of room it's just its icon and how many are set; in a wide window it names itself.
        self.dialog.show()
        self.dialog.resize(900, 800)
        self.pump(0.1)
        self.assertEqual(self.item("advancedFilters").property("text"), "1")
        self.dialog.resize(1400, 800)
        self.pump(0.1)
        self.assertEqual(self.item("advancedFilters").property("text"), "Advanced (1)")
        self.assertFalse(self.item("detailsFilters").isVisible())
        self.item("advancedFilters").clicked.emit()
        self.assertEqual(self.evaluate("root.shows.length"), 0)
        self.assertEqual(sorted({row["title"]["title"] for row in self.evaluate("root.problems")}), ["Arrival"])
        self.evaluate("root.resolutionFilter = ''; root.hdrFilter = 'none'")
        self.assertEqual(self.evaluate("root.movies.map(title => title.title)"), ["Dune"])
        self.evaluate("root.hdrFilter = ''; root.audioLanguageFilter = 'JPN'")
        self.assertEqual(self.evaluate("root.movies.map(title => title.title)"), ["Dune"])
        self.evaluate("root.audioLanguageFilter = ''; root.sortBy = 'resolution'")
        self.assertEqual(self.evaluate("root.movies.map(title => title.title)")[:2], ["Arrival", "Dune"])
        self.pump(0.05)
        badges = [item for item in walk(self.root_item) if item.objectName() == "qualityBadge" and item.isVisible()]
        self.assertEqual(len(badges), 2)
        rings = [item.property("percent") for item in walk(self.root_item) if item.objectName() == "metadataRing" and item.isVisible()]
        self.assertEqual(sorted(rings), [60, 100])
        # The warning badge can be turned off; Needs a look still lists the problems.
        self.assertTrue(any(item.isVisible() for item in walk(self.root_item) if item.objectName() == "issueBadge"))
        self.evaluate("root.save({ issueBadges: false })")
        self.pump(0.05)
        self.assertFalse(any(item.isVisible() for item in walk(self.root_item) if item.objectName() == "issueBadge"))
        self.assertGreater(len(self.evaluate("root.problems")), 0)
        key = self.evaluate("root.titles.find(title => title.title === 'Arrival').key")
        self.evaluate(f"root.openKey = {key!r}")
        self.pump(0.05)
        # A movie's video and audio are on each of its files; the summary across videos is for shows.
        self.assertFalse(self.item("detailTech").isVisible())
        # Turned off, the details aren't shown or filtered by.
        self.evaluate("root.openKey = ''; root.resolutionFilter = '2160p'; root.save({ mediaDetails: false })")
        self.pump(0.05)
        self.assertEqual(len(self.evaluate("root.movies")), 3)
        self.assertFalse(self.item("detailsFilters").isVisible())

    def test_a_worker_that_cant_answer_says_so(self):
        self.wait_for_scan()
        self.assertFalse(self.item("workerError").isVisible())
        self.evaluate("root.workerError = 'Stacks needs MediaFlo 1.19.5 or later.'")
        self.pump(0.05)
        self.assertTrue(self.item("workerError").isVisible())
        self.evaluate("root.cache = ({ bytes: -1, files: 0, unknown: true }); root.showSettings = true")
        self.pump(0.05)
        self.assertEqual(self.item("cacheSize").property("text"), "Can't tell how much space it takes")

    def test_files_and_episodes_show_their_facts_as_tiles(self):
        self.wait_for_scan()
        host = SimpleNamespace(data_folder=self.dialog_data())
        media = {"video": {"codec": "H265", "resolution": "2160p", "hdr": "HDR10", "bitDepth": 10, "width": 3840, "height": 2160},
                 "audio": [{"codec": "Dolby TrueHD + Atmos", "channels": "7.1", "language": "ENG", "default": True},
                           {"codec": "AAC", "channels": "2.0", "language": "FRA", "default": False}],
                 "subtitles": [], "duration": 6960, "bitrate": 52000000, "fastStart": False}
        for name in ("Dune", "Harbor Lights"):
            key = self.evaluate(f"root.titles.find(title => title.title === '{name}').key")
            title = json.loads(stacks.full_title(host, key))
            for video in stacks.videos_of(title):
                video["media"] = media
                video["sidecars"] = [{"name": "x.en.srt", "path": "x.en.srt", "format": "SRT", "language": "ENG", "forced": False, "sdh": False}]
            stacks.attach_details(title, {}, {})
            stacks.update_titles(host, [title])
        self.evaluate("root.load()")
        key = self.evaluate("root.titles.find(title => title.title === 'Dune').key")
        self.evaluate(f"root.openKey = {key!r}")
        self.pump(0.05)
        tiles = {item.property("label"): (item.property("value"), item.property("badge"))
                 for item in walk(self.root_item) if item.objectName().startswith("fact_") and item.isVisible()}
        self.assertEqual(tiles["Video"], ("2160p · H265 · HDR10 · 10-bit", "Not fast start"))
        self.assertEqual(tiles["Audio"], ("Dolby TrueHD + Atmos 7.1 +1", ""))
        self.assertEqual(tiles["Language"], ("ENG +1", ""))
        self.assertEqual(tiles["Subtitles"], ("ENG", "1 file"))
        self.assertEqual((tiles["Length"][0], tiles["Bitrate"][0]), ("1 h 56 min", "52 Mb/s"))
        # A show's episode opens in a card of its own beside its season.
        key = self.evaluate("root.titles.find(title => title.title === 'Harbor Lights').key")
        self.evaluate(f"root.openKey = {key!r}")
        self.pump(0.05)
        self.assertFalse(any(item.isVisible() for item in walk(self.root_item) if item.objectName() == "episodeCard"))
        self.evaluate("root.openEpisode = root.openTitle.seasons[0].episodes[0].path")
        self.pump(0.05)
        cards = [item for item in walk(self.root_item) if item.objectName() == "episodeCard" and item.isVisible()]
        self.assertEqual(len(cards), 1)
        self.assertTrue(self.item("episodeTitle").property("text").startswith("S01E01"))

    def test_needs_a_look_shows_one_kind_of_problem_at_a_time(self):
        self.wait_for_scan()
        self.evaluate("root.page = 2")
        self.pump(0.05)
        self.assertTrue(self.item("problemKinds").isVisible())
        everything = len(self.evaluate("root.problems"))
        kind = self.evaluate("root.problemKinds[0].kind")
        self.evaluate(f"root.issueKind = {kind!r}")
        shown = self.evaluate("root.problemsShown")
        self.assertTrue(0 < len(shown) < everything)
        self.assertEqual({row["issue"]["kind"] for row in shown}, {kind})
        self.assertEqual(self.item("problemList").property("count"), len(shown))

    def test_episode_stills_scroll_with_the_wheel_arrows_and_a_scroll_bar(self):
        season = self.root / "TV/Stills (2020)/Season 01"
        for number in range(1, 13):
            (season / f"Stills - S01E{number:02d}.mkv").parent.mkdir(parents=True, exist_ok=True)
            (season / f"Stills - S01E{number:02d}.mkv").write_bytes(b"x")
            poster(season / f"Stills - S01E{number:02d}-thumb.jpg")
        self.wait_for_scan()
        self.dialog.resize(900, 900)
        key = self.evaluate("root.titles.find(title => title.title === 'Stills').key")
        self.evaluate(f"root.openKey = {key!r}")
        self.pump(0.3)
        strip = self.item("stillStrip")
        self.assertGreater(strip.property("contentWidth"), strip.property("width"))
        self.assertEqual(strip.property("contentX"), 0)
        self.assertFalse(self.item("stillsBack").property("enabled"))
        # An arrow moves it most of its width; the wheel's step is bigger than Qt Quick's few pixels.
        self.evaluate("root.openKey !== ''")
        step = QQmlExpression(QQmlEngine.contextForObject(strip), strip, "step(width * 0.8); width * 0.8").evaluate()
        self.pump(0.4)
        moved = strip.property("contentX")
        self.assertGreater(moved, 300)
        self.assertIsNotNone(self.item("stillScrollBar"))
        QQmlExpression(QQmlEngine.contextForObject(strip), strip, "step(100000)").evaluate()
        self.pump(0.4)
        self.assertAlmostEqual(strip.property("contentX"), strip.property("farthest"), delta=1)
        self.assertFalse(strip.property("canOn"))

    def test_parts_can_be_left_unflagged(self):
        for name in ("Movies/Heat (1995)/Heat (1995) - pt1.mkv", "Movies/Heat (1995)/Heat (1995) - pt2.mkv"):
            (self.root / name).parent.mkdir(parents=True, exist_ok=True)
            (self.root / name).write_bytes(b"x")
        self.evaluate("root.scan(true)")
        self.wait_for_scan()
        self.assertIn("parts", [row["issue"]["kind"] for row in self.evaluate("root.problems")])
        self.evaluate("root.save({ flagParts: false })")
        self.pump(0.05)
        self.assertNotIn("parts", [row["issue"]["kind"] for row in self.evaluate("root.problems")])

    def remote(self):
        if "remoteControl" not in self.dialog.state:
            self.skipTest("this MediaFlo has no Remote control")
        self.wait_for_scan()
        self.pump(0.1)
        return self.dialog.remote_panel

    def test_mediaflo_remote_lists_what_needs_a_look_and_filters_it(self):
        panel = self.remote()
        self.assertIn("3 movies · 2 shows", panel["summary"])
        self.assertEqual(len(panel["items"]), len(self.evaluate("root.problems")))
        self.assertTrue(all(item["level"] == "warning" for item in panel["items"]))
        self.assertEqual(self.dialog.remote_request({"setting": "view", "value": "movies"})[0], True)
        self.pump(0.05)
        # As posters (MediaFlo 1.19.7) the year is on the tile's second line; as rows it follows the title.
        name = lambda item: item["title"].split(" (")[0]
        titles = [name(item) for item in self.dialog.remote_panel["items"]]
        self.assertEqual(titles, ["Arrival", "Dune", "Lantern Bay"])
        self.dialog.remote_request({"setting": "search", "value": "dune"})
        self.pump(0.05)
        self.assertEqual([name(item) for item in self.dialog.remote_panel["items"]], ["Dune"])
        # The window on this computer is left as it was.
        self.assertEqual((self.evaluate("root.page"), self.evaluate("root.search")), (0, ""))
        self.assertFalse(self.dialog.remote_request({"setting": "view", "value": "nonsense"})[0])

    def test_mediaflo_remote_sends_files_to_the_queue_and_scans(self):
        self.remote()
        self.dialog.remote_request({"setting": "view", "value": "movies"})
        self.dialog.remote_request({"setting": "search", "value": "dune"})
        self.pump(0.05)
        dune = self.dialog.remote_panel["items"][0]["id"]
        ok, message = self.dialog.remote_request({"action": "send", "items": [dune]})
        self.assertTrue(ok, message)
        self.assertIn(str(self.root / "Movies/Kids/Dune (2021)/Dune (2021).mp4"), self.added)
        self.assertTrue(message.startswith("Sent "))
        ok, message = self.dialog.remote_request({"action": "scan"})
        self.assertTrue(ok, message)
        self.wait_for_scan()
        # A setting changed from there is saved as it is here.
        self.assertTrue(self.dialog.remote_request({"setting": "flagParts", "value": False})[0])
        self.pump(0.05)
        self.assertFalse(self.evaluate("root.flagParts"))

    def test_mediaflo_remote_shows_posters_and_a_page_for_each_title(self):
        panel = self.remote()
        if not self.dialog.state.get("remoteRich"):
            self.skipTest("this MediaFlo can't show posters remotely")
        poster(self.root / "Movies/Arrival (2016)/poster.jpg")
        self.evaluate("root.scan(true)")
        self.wait_for_scan()
        self.assertEqual(panel["layout"], "list")
        self.dialog.remote_request({"setting": "view", "value": "movies"})
        self.pump(0.05)
        panel = self.dialog.remote_panel
        self.assertEqual(panel["layout"], "posters")
        arrival = next(item for item in panel["items"] if item["title"] == "Arrival")
        self.assertTrue(arrival["opens"])
        self.assertTrue(arrival["image"])
        self.assertNotIn("/", arrival["image"])
        ok, message = self.dialog.remote_request({"details": arrival["id"]})
        self.assertTrue(ok, message)
        self.pump(0.05)
        details = self.dialog.remote_panel["details"]
        self.assertEqual((details["id"], details["title"]), (arrival["id"], "Arrival (2016)"))
        self.assertIn("Files", [section["heading"] for section in details["sections"]])
        self.assertIn("Needs a look", [section["heading"] for section in details["sections"]])
        self.assertEqual([action["key"] for action in details["actions"]], ["sendTitle", "sendProblems", "openFolder"])
        ok, message = self.dialog.remote_request({"action": "sendTitle", "items": [details["id"]]})
        self.assertTrue(ok, message)
        self.assertIn(str(self.root / "Movies/Arrival (2016)/Arrival (2016).mkv"), self.added)
        # A show's page lists its seasons.
        self.dialog.remote_request({"setting": "view", "value": "shows"})
        self.pump(0.05)
        harbor = next(item for item in self.dialog.remote_panel["items"] if item["title"] == "Harbor Lights")
        self.assertTrue(self.dialog.remote_request({"details": harbor["id"]})[0])
        self.pump(0.05)
        seasons = next(section for section in self.dialog.remote_panel["details"]["sections"] if section["heading"] == "Seasons")
        self.assertEqual([row["title"] for row in seasons["rows"]], ["Season 1", "Season 2"])
        # Needs a look stays a list.
        self.dialog.remote_request({"setting": "view", "value": "problems"})
        self.pump(0.05)
        self.assertEqual(self.dialog.remote_panel["layout"], "list")

    def test_artwork_on_windows_is_found_by_address(self):
        self.assertEqual(self.evaluate("root.fileUrl('V:\\\\movies\\\\General\\\\Heat (1995)\\\\poster.jpg')"),
                         "file:///V:/movies/General/Heat%20(1995)/poster.jpg")
        self.assertEqual(self.evaluate("root.fileUrl('/mnt/video/a b.jpg')"), "file:///mnt/video/a%20b.jpg")

    def test_the_cache_shows_its_size_and_clears(self):
        self.wait_for_scan()
        self.evaluate("root.showSettings = true; root.loadCache()")
        QTest.qWait(30)
        self.assertNotEqual(self.item("cacheSize").property("text"), "Empty")
        self.item("clearCache").clicked.emit()
        self.item("clearCacheNow").clicked.emit()
        QTest.qWait(30)
        self.assertEqual(self.item("cacheSize").property("text"), "Empty")
        self.assertFalse(self.evaluate("root.hasLibrary"))


if __name__ == "__main__":
    unittest.main()
