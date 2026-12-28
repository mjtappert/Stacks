# Stacks

**Your whole library, on the shelf.**

Version **0.2.6** · **Release candidate**.

> Stacks 0.2.0 and later keep the library in SQLite and need **MediaFlo 1.19.5 or later**. Update MediaFlo first, then
> Stacks.

![Stacks showing a library's movies as posters](docs/screenshots/movies-light.png)

Stacks is a [MediaFlo](https://github.com/mjtappert/MediaFlo) plugin that shows every movie and show in your library
as a shelf of posters, using the artwork already saved beside your files. It also lists what doesn't add up: episodes
there twice, gaps in a season, files outside a folder of their own, and stray copies. Send any of them to MediaFlo's
file queue to fix.

Stacks only reads your library. It never moves, renames, or deletes a file.

It needs **MediaFlo 1.19.5 or later**, which gives plugins the media server's libraries, file sizes in MediaFlo's
units, and the SQLite that keeps Stacks' library.

## Install

In MediaFlo, open **Settings → Plugins → Install a plugin** and enter `mjtappert/Stacks`, or install
`Stacks-0.2.6.zip` from the latest [release](https://github.com/mjtappert/Stacks/releases).

## Libraries

Stacks reads the libraries your media server reports, Plex or Jellyfin, chosen in MediaFlo's **Settings → Saving
files → Media server**. Their folders are mapped to the names this computer uses for them. With no media server
chosen, Stacks reads MediaFlo's save location and the folders below it. **Add folder…** in Stacks' settings reads more folders as well.

If this computer reaches the media server's folders in another place than the server does, such as a NAS share
that Plex sees as `/volume1/video` mounted here at `/mnt/nas/video`, choose that folder under **The media server's
folders on this computer** in Stacks' settings. Stacks finds each library's folders under it by their names, so
`/volume1/video/movies/General` is read from `/mnt/nas/video/movies/General`. A library this computer can't open
says so in settings, and isn't offered in the Library filter.

Above the posters, **Library** shows one of the server's libraries, and **Collection** shows one of MediaFlo's
collections, such as Kids. Search finds titles or years, and **Sort** orders by title, recently added, newest first, or largest
first. **Clear** shows every library and collection again.

![Stacks filtered to the Kids collection](docs/screenshots/filters-light.png)

## Movies and shows

**Movies** comes first, then **Shows**. Click a poster to see its artwork, its files with their sizes, and, for a
show, its seasons and episodes. **Send to MediaFlo** puts its videos in the file queue, to match, rename, or tag them
again.

![A show in Stacks, with its seasons and episodes](docs/screenshots/show-light.png)

![A movie in Stacks, with its files](docs/screenshots/movie-light.png)

## Needs a look

**Needs a look** lists every problem Stacks found, in the libraries and collections shown:

- **Episode there twice**: two files for the same episode.
- **Missing episodes**: a gap in a season's numbering.
- **In another season's folder**: an episode whose name gives a different season than its folder.
- **No season and episode**: an episode file without S01E02 or the like in its name.
- **More than one copy**: a movie folder with more than one video that isn't an extra.
- **In more than one quality**: the same movie or episode kept in, say, 1080p and 4K. The file with the plainest
  name is taken as the main one. Turn this off in settings if you keep more than one quality on purpose.
- **Split into parts**: a movie or episode in files named for their part, such as `Movie - pt1.mkv` and
  `Movie - pt2.mkv`, or `cd1`, `disc1`, and `part1`. They're one title, not copies; turn this off in settings if you
  keep titles in parts on purpose.
- **Year differs from its folder**: a movie whose name and folder give different years.
- **Not in a folder of its own**: a movie directly in the library folder.

Chips above the list show one kind of problem at a time. Each row can be sent to MediaFlo's queue or opened in its folder. **Send all to MediaFlo** adds every file listed.

![Stacks' Needs a look tab](docs/screenshots/needs-a-look-light.png)

## Scanning

The first scan reads every folder; a progress bar shows how far it has got, and **Stop** keeps the last scan as it
was. The file scan reads only names, folders, and artwork files, so it is quick, and it keeps what it found, so it opens at
once next time. **Scan again** (F5) reads only the folders that changed. In settings, Stacks can scan again on its own
when it opens and the last scan is a day old.

![Stacks scanning a library](docs/screenshots/scanning-light.png)

## Metadata

After the file scan, Stacks can read each video's metadata: the tags inside MP4 and MKV files, its .nfo files
(`<video>.nfo`, `movie.nfo`, and a show's `tvshow.nfo`), or both. The first time Stacks opens, it asks which, and
**After the file scan, read metadata from** in its settings changes it later. The posters show as soon as the file
scan is done; the metadata follows, with its own progress.

**Libraries to read metadata for**, under that setting, lists each library with a switch, its number of titles, and
how much of MediaFlo's fields it has. Turn a library off to leave its metadata unread and its titles unflagged; turn it
back on and it's read straight away. **Read now** beside a library reads just that one, and **Read the chosen
libraries now** reads them all. Libraries added later are read unless you turn them off. The first read takes a while over a network; after that,
only videos and .nfo files that changed are read again.

![Stacks asking whether to read metadata the first time it opens](docs/screenshots/first-open-light.png)

A title's page shows what the metadata says, such as its description, genres, rating, directors, cast, and studios,
and how much of MediaFlo's fields is missing. Stacks checks the fields MediaFlo fills in from TMDB, its default
source:

- **Movies:** title, release date, description, genres, content rating, viewer score, directors, producers, cast, and
  production studios.
- **Episodes:** the same, plus series, season, episode, episode ID, and network.

A title missing any of them is listed in **Needs a look** as **Missing metadata**, with the fields and the share
missing. For a show, one row covers its episodes, says how many lack fields, and sends just those to MediaFlo. Episodes
missing fields have an orange dot on their chip, and their tooltip names the fields. The status bar shows how much of
MediaFlo's fields is filled across the library.

![A show's page in Stacks with its metadata and the fields its episodes lack](docs/screenshots/metadata-light.png)

## Video, audio, and subtitles

With **Read video, audio, and subtitle details** on in settings, as it is unless you turn it off, the pass after the
file scan also reads each video's tracks, with the same FFprobe run as its tags: the video codec (H265), resolution
(4K, 1080p), HDR (HDR10, HLG, Dolby Vision) and bit depth, each audio track's format (Dolby TrueHD + Atmos,
DTS-HD Master Audio), channels, and language, its subtitle tracks, and subtitle files beside it or in a Subs folder,
with the language and forced or SDH flags in their names, such as `Movie.en.forced.srt`.

Posters show their resolution and HDR in a corner. A movie's page gives each copy a File card of tiles, as MediaFlo's
File card does: Video, with **Fast start** or **Not fast start** for MP4s, Audio, Language, Subtitles, Length, and
Bitrate. A show's page sums up its episodes in the same tiles, and clicking an episode's chip opens its own card, with
its title, plot, tiles, and the fields it lacks. Episode stills beside the videos scroll sideways with the mouse wheel, the arrows at
each end, or the scroll bar under them.

**Advanced**, beside the filters, opens a second row that picks titles by **Resolution**, **Video**, **HDR**,
**Audio**, **Audio language**, and **Subtitles** (by language, none, or files beside the video), in every tab; while
it's closed it says how many of them are set. **Sort** has **Highest resolution first**.

**Export to CSV…**, under Advanced, saves what the tab shows, with every filter, in a folder you choose: a row for each
title in Movies and Shows, with its library, size, video, audio, subtitles, and how much metadata it has, or a row
for each problem in Needs a look.

![Stacks' movies filtered to 4K](docs/screenshots/filters-light.png)

## Posters

A poster's warning badge counts what it has to look at; **Show the warning badge on posters with something to look
at** in settings turns it off, and Needs a look still lists them. With metadata read, a ring in the other corner shows
how much of MediaFlo's fields the title has, and turns from red to orange, yellow, and green as it fills.

## Library and backups

Stacks keeps the library it found in an SQLite database in MediaFlo's app data, a row for each title, so metadata and
details show on the posters as they're read rather than at the end, and a stopped read keeps what it read. Stacks
0.1.2's JSON files move into it the first time 0.2.0 opens.

**Back up the library before each scan**, on unless turned off, copies the database before a scan saves, at most once
an hour, so a scan that finds a library empty, as when a NAS isn't mounted, can be undone. **Keep** chooses how many to
keep (the newest 3 to 50) or for how long (a week to a year). The settings list each backup with when it was made, its
shows, movies, and size; **Restore…** puts one back after backing up the library as it is, so a restore can be undone
too. **Back up now** makes one at any time. Clearing the cache keeps the backups.

## Cache

Stacks keeps the library it found and small copies of its artwork in MediaFlo's app data, beside its backups. Settings show how much
space they take; **Clear cache…** removes them, and the next scan reads everything again. Your own files are never
touched.

![Stacks' settings](docs/screenshots/settings-light.png)

## Open as an app

Stacks opens Large the first time and remembers the size you leave it at. Turn on **Stacks in the app launcher** in
its settings to open it on its own, without the MediaFlo window; MediaFlo waits in the system tray meanwhile.

## MediaFlo Remote

With **Let them control plugins too** on in MediaFlo's **Settings → Remote access**, Stacks shows in
[MediaFlo Remote](https://github.com/mjtappert/MediaFlo#mediaflo-remote), on another computer or in the phone app. It
lists what needs a look, or your movies or shows, with their quality and how much of MediaFlo's fields they have,
and **Show**, **Library**, **Collection**, and **Search** choose what's listed; up to 500 rows show at once. From there
you can **Scan again**, **Read everything again**, **Read metadata and details now**, **Back up now**, change the main
settings, and send the selected files, or all those shown, to MediaFlo's queue. Picking a view there leaves the window
on the computer as it was. Posters and title pages show only in Stacks' own window.

## AutomationFlo

In MediaFlo's AutomationFlo, Stacks takes **your libraries** in and gives **files to fix** to MediaFlo's queue.

## Languages

Stacks shows in French when MediaFlo is set to French.

## Screenshots

Each screenshot is in [docs/screenshots](docs/screenshots) in light and dark.

| Light | Dark |
| --- | --- |
| ![Shows](docs/screenshots/shows-light.png) | ![Shows](docs/screenshots/shows-dark.png) |
| ![Movies](docs/screenshots/movies-light.png) | ![Movies](docs/screenshots/movies-dark.png) |
| ![Needs a look](docs/screenshots/needs-a-look-light.png) | ![Needs a look](docs/screenshots/needs-a-look-dark.png) |
| ![Metadata](docs/screenshots/metadata-light.png) | ![Metadata](docs/screenshots/metadata-dark.png) |
| ![Empty](docs/screenshots/empty-light.png) | ![Empty](docs/screenshots/empty-dark.png) |

## Development

```sh
MEDIAFLO=/path/to/MediaFlo QT_QPA_PLATFORM=offscreen python -m unittest discover -s tests
```

## License

[MIT](LICENSE)
