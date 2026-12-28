# Changelog

Stacks releases, newest first.

## 0.2.6

- **Posters and title pages in MediaFlo Remote.** With MediaFlo 1.19.7 or later on both ends, Movies and Shows show as poster tiles in MediaFlo Remote, with each title's quality and how much metadata it has, and tapping one opens its page: the backdrop, what needs a look, its metadata, its video and audio, and its files or seasons, with buttons to send it to MediaFlo's queue. Long lists come in pages of 500.
- **RC and REMOTE in the header.** The badge beside the name now says RC, for release candidate, where it said BETA, and a REMOTE badge shows that it works with MediaFlo Remote, on your other computers and in the phone app.

## 0.2.5

- **MediaFlo Remote.** Stacks can be seen and controlled from MediaFlo Remote, on another computer or in the phone
  app, when **Let them control plugins too** is on in MediaFlo's Settings → Remote access. It lists what needs a
  look, or your movies or shows, with their quality and how much metadata they have, filtered by library,
  collection, or a search. From there you can scan again, read metadata and details, back up the library, change
  the main settings, and send the selected files, or all those shown, to MediaFlo's queue. The window on the
  computer itself is left as it was. The list shows up to 500 rows, so filter or search to reach the rest.

## 0.2.4

- The plugin's name in its window is bold and the same size as in TME, as MediaFlo shows its own title.

## 0.2.3

- **Filters fit the window.** In a standard or small window the filters no longer run off the right edge: the
  lists shrink, Advanced and Clear become icons, and in a narrow window the filters wrap onto a second line.
- **Episode stills scroll properly.** The mouse wheel moves them a useful distance, a scroll bar runs under them, and
  arrows at each end page through them. At either end, the wheel scrolls the page again.
- **Titles split into parts.** Files such as Movie - pt1.mkv and Movie - pt2.mkv, or cd1, disc1, and part1, are one
  title in parts, not copies or an episode there twice. They're flagged as Split into parts unless **Flag movies and
  episodes split into parts** is turned off in settings, and each file shows its part.
- A show without any of MediaFlo's fields says so in one line instead of listing every field.

## 0.2.2

- **Files as MediaFlo shows them.** A movie's page gives each copy a File card of tiles, as MediaFlo's File card
  and TME's output preview do: Video, with Fast start or Not fast start for MP4s, Audio, Language, Subtitles, Length,
  and Bitrate. A show's video and audio across its episodes are tiles too.
- **Episodes open in place.** Click an episode's chip for its card: its title, air date, and plot, its tiles, the
  fields it's missing, and buttons to send it to MediaFlo or open its folder.
- **Filters on one line.** Resolution, video, HDR, audio, language, and subtitles wait behind **Advanced**, which says
  how many are set while it's closed.
- **Export to CSV.** Under Advanced, **Export to CSV…** saves what the tab shows, with every filter: a row for each
  title in Movies and Shows, or each problem in Needs a look. It opens in Excel with accents as they are.
- **Needs a look by kind.** Chips above the list show one kind of problem at a time, with how many of each.
- Posters lift under the pointer, with a soft shadow.

## 0.2.1

> **Update MediaFlo to 1.19.5 or later, then Stacks to 0.2.1.** From 0.2.0, Stacks keeps its library in an SQLite
> database instead of JSON files. MediaFlo's Windows and macOS builds before 1.19.5 don't include SQLite, so Stacks
> 0.2.0 couldn't start on them. MediaFlo refuses to install Stacks 0.2.1 on anything older, so update MediaFlo first.

- **Needs MediaFlo 1.19.5.** Stacks 0.2.0 keeps its library in SQLite, which MediaFlo's Windows and macOS builds
  before 1.19.5 don't include, so on them Stacks couldn't start: the cache read 0 KB · NaN files, the libraries
  were gone, and scans did nothing. MediaFlo 1.19.5 brings it. Your library from 0.1.2 was left untouched, and moves
  into the database the first time 0.2.1 opens on MediaFlo 1.19.5.
- When Stacks' worker can't answer, the window says why and what to do, instead of showing nothing.

## 0.2.0

- **The library moves to SQLite.** Stacks keeps its library in an SQLite database instead of JSON files, a row
  for each title. It needs MediaFlo 1.19.5 or later, so use Stacks 0.2.1 with it.
- **Video, audio, and subtitles.** On unless turned off, the pass after the file scan reads each video's codec,
  resolution, HDR, and bit depth, its audio tracks' formats, channels, and languages, its subtitle tracks, and
  subtitle files beside it or in a Subs folder. Posters show their resolution and HDR, a movie's files and a show's
  episodes have their details, and a title's page sums them up.
- **Filters for them, in every tab.** Resolution, video codec, HDR, audio format, audio language, and subtitles (by
  language, none, or files beside the video), and Highest resolution first to sort by.
- **Metadata ring.** Posters show how much of MediaFlo's fields a title has in a ring that turns from red to green, in
  the corner opposite the warning badge, which settings can now turn off.
- **Shows metadata as it's read.** The library is kept in an SQLite database, a row for each title, so posters,
  pages, and Needs a look fill in while the metadata and details are read, and a stopped read keeps what it read.
  The JSON files of 0.1.2 move into it on the first open.
- **Backups.** Before each scan, at most once an hour, Stacks backs up the library, so a scan that found a NAS
  missing can be undone. Keep the newest 3 to 50, or a week to a year of them. Settings list the backups with what
  each holds; Restore… backs up the library as it is first. Back up now makes one at any time. On unless turned off.
- **Collections from library folders.** A library whose folders are named for MediaFlo collections, such as
  movies/General and movies/Additional, gives each title its folder's collection, so the Collection filter finds them.
- **Windows.** Posters and artwork show for libraries on drive letters such as V:, and backups open there too.

## 0.1.2

- **Metadata.** After the file scan, Stacks can read the tags inside each video, its .nfo files, or both, and show
  what they say on the title's page: description, genres, rating, directors, cast, studios, and network. The first
  time Stacks opens, it asks which; settings change it later. The posters show once the file scan is done, and the
  metadata follows. Later reads take only videos and .nfo files that changed.
- **What's missing.** Titles missing any of the fields MediaFlo fills in from TMDB are flagged in Needs a look as
  Missing metadata, with the fields and the share missing: one row for a movie, and one for a show's episodes, which
  sends just the episodes lacking fields to MediaFlo. Episode chips get an orange dot, and the status bar shows how
  much of MediaFlo's fields is filled across the library.
- **Choose the libraries.** A table in settings lists each library with a switch, its titles, and how much of
  MediaFlo's fields it has, with **Read now** for one library and **Read the chosen libraries now** for all of them.

## 0.1.1

- **No more freezing with large libraries.** Filtering by library or collection, searching, switching tabs, and
  toggling settings no longer make MediaFlo stop responding. The poster wall and Needs a look get only what they
  show, and a title's seasons and files are read when it opens: with 4,800 titles a filter takes 0.03–0.08 s
  instead of up to 0.6 s, and the library loads in about 0.1–0.2 s instead of 0.7–1.4 s.
- **Scans no longer hold up the window.** Artwork thumbnails are read straight at their size, so MediaFlo stays
  responsive while Stacks scans, even with full-size posters and 4K backdrops on a NAS.
- **Libraries on a NAS mounted elsewhere.** When this computer reaches the media server's folders in another place,
  such as a Synology share mounted at /mnt/nas/video while Plex sees /volume1/video, choose that folder under
  **The media server's folders on this computer** in Stacks' settings. Stacks finds each library's folders under it
  by their names, so its titles show in their own library.
- A library this computer can't open says so plainly, and is left out of the Library filter instead of showing
  empty.

## 0.1.0

- **First release.** Every movie and show in your library as a shelf of posters, from the artwork saved beside your
  files, in **Movies** and **Shows** tabs.
- **Your server's libraries.** Stacks reads the libraries Plex or Jellyfin reports, or MediaFlo's save location, with
  filters by library and by MediaFlo collection, search, and sort.
- **Needs a look.** Episodes there twice, missing episodes, episodes in another season's folder or without a season
  and episode, more than one copy, the same title in more than one quality (which can be turned off), years that
  differ from the folder, and movies outside a folder of their own. Send any of them, or all, to MediaFlo's queue.
- **Read-only.** Stacks never moves, renames, or deletes a file.
- **Quick scans.** Progress while scanning; later scans read only what changed. The cache's size shows in settings,
  with **Clear cache…**.
- Opens Large the first time, can open as an app, follows MediaFlo's size units, and shows in French when MediaFlo
  is in French. Needs MediaFlo 1.19.4.
