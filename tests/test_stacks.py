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
        self.assertEqual(cache["files"], 5)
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

    def test_a_library_saved_by_0_1_0_still_opens(self):
        stacks.action("scan", {}, self.host)
        stacks.shelf_file(self.host).unlink()
        self.assertNotIn("seasons", self.library()["titles"][0])
        self.assertTrue(stacks.shelf_file(self.host).exists())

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
        saved = json.loads(stacks.meta_file(self.host).read_text(encoding="utf-8"))
        self.assertIn(str(self.root / "Movies/Kids/Dune (2021)/Dune (2021).mp4"), saved)
        self.assertIn(str(self.root / "TV/Harbor Lights (2019)/Season 01/Harbor Lights - S01E01.mkv"), saved)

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
        self.dialog = TranscoderDialog(load_plugin(HERE), settings)
        self.dialog.owner = SimpleNamespace(add_paths=self.added.extend, busy=False)
        self.addCleanup(self.dialog.deleteLater)
        top = self.dialog.view.rootObject()
        self.root_item = next((item for item in walk(top) if item.property("library") is not None), top)

    def evaluate(self, expression):
        value = QQmlExpression(QQmlEngine.contextForObject(self.root_item), self.root_item, expression).evaluate()
        value = value[0] if isinstance(value, tuple) else value
        return value.toVariant() if hasattr(value, "toVariant") else value

    def item(self, name):
        return next(item for item in walk(self.root_item) if item.objectName() == name)

    def wait_for_scan(self):
        deadline = time.monotonic() + 20
        QTest.qWait(100)
        while self.evaluate("root.scanning") and time.monotonic() < deadline:
            QTest.qWait(50)
        QTest.qWait(100)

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
