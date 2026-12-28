pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import MediaFlo.PluginControls 1.0

// Stacks' window: every show and movie in the user's libraries as a wall of posters, each with its seasons,
// episodes, files, and what doesn't add up. stacks.py reads the libraries and keeps them in the plugin's data folder,
// so the window opens on the last scan at once. Nothing is changed; files can be sent to MediaFlo's queue to fix.
Rectangle {
    id: root
    implicitWidth: 1040
    implicitHeight: 720
    color: theme.window
    property int messageInset: footerBar.height

    readonly property var host: typeof transcoder === "undefined" ? null : transcoder // qmllint disable unqualified
    readonly property var job: host ? host.state : ({})
    readonly property var saved: job.pluginSettings || ({})
    readonly property bool supported: !!host && typeof host.runAction === "function" && job.canRunActions === true
    readonly property var action: job.uploadAction || ({ name: "", running: false, ok: true, text: "", progress: -1 })
    // The file scan, then reading metadata, which follows it when that's on.
    readonly property bool scanning: ["scan", "metadata", "backup", "restore"].indexOf(action.name) >= 0 && action.running === true
    readonly property bool readingMetadata: action.name === "metadata" && action.running === true
    // What Stacks reads after a file scan: the tags inside the videos, their .nfo files, both, or nothing ("off").
    // "" until it's chosen, which Stacks asks the first time it opens.
    readonly property string metadataMode: ["tags", "nfo", "both", "off"].indexOf(saved.metadata) >= 0 ? saved.metadata : ""
    readonly property bool metadataOn: metadataMode !== "" && metadataMode !== "off"
    readonly property var metadataModes: [
        { label: qsTr("Tags inside the files and .nfo files"), value: "both" },
        { label: qsTr("Only .nfo files"), value: "nfo" },
        { label: qsTr("Only tags inside the files"), value: "tags" },
        { label: qsTr("Don't read metadata"), value: "off" }
    ]
    // MediaFlo's names for its fields.
    readonly property var fieldNames: ({
        title: qsTr("Title"), date: qsTr("Release date"), description: qsTr("Description"), genre: qsTr("Genres"),
        content_rating: qsTr("Content rating"), viewer_score: qsTr("Viewer score"), directors: qsTr("Directors"),
        producers: qsTr("Producers"), cast: qsTr("Cast"), studio: qsTr("Production studios"), series: qsTr("Series"),
        season: qsTr("Season"), episode: qsTr("Episode"), episode_id: qsTr("Episode ID"), network: qsTr("Network")
    })
    function fieldList(fields) {
        return (fields || []).map(field => fieldNames[field] ?? field).join(", ")
    }
    property bool fullMetadata: false
    // While metadata is read, the titles saved since this time, by the worker's clock, are asked for again.
    property real changesSince: 0
    // The backups of the library, newest first, as the settings list them.
    property var backups: ({ backups: [], bytes: 0 })
    property string confirmRestore: ""
    readonly property bool backupsOn: saved.backups !== false
    readonly property string backupKeep: saved.backupKeep || "count:10"
    readonly property var backupKeeps: [
        { label: qsTr("The newest 3"), value: "count:3" }, { label: qsTr("The newest 5"), value: "count:5" },
        { label: qsTr("The newest 10"), value: "count:10" }, { label: qsTr("The newest 20"), value: "count:20" },
        { label: qsTr("The newest 50"), value: "count:50" }, { label: qsTr("For a week"), value: "days:7" },
        { label: qsTr("For a month"), value: "days:30" }, { label: qsTr("For 3 months"), value: "days:90" },
        { label: qsTr("For a year"), value: "days:365" }
    ]
    // The libraries whose metadata isn't read, by id; every other library's is, including any added later.
    // A list saved in MediaFlo's settings comes back as a list-like, or a string when it held one.
    readonly property var metadataSkipped: !saved.metadataSkipped ? []
        : typeof saved.metadataSkipped === "string" ? [saved.metadataSkipped] : Array.from(saved.metadataSkipped)
    // The libraries whose metadata is read, or null for all of them.
    readonly property var metadataLibraries: metadataSkipped.length === 0 ? null
        : libraries.map(entry => entry.id).filter(id => metadataSkipped.indexOf(id) < 0)
    function readsMetadata(id) {
        return metadataSkipped.indexOf(id) < 0
    }
    function metadataFor(title) {
        return metadataOn && !!title && readsMetadata(title.library)
    }
    // For each library: its titles, how many have had their metadata read, and how much of MediaFlo's fields is there.
    readonly property var libraryMetadata: {
        const found = {}
        for (const title of titles) {
            const entry = found[title.library] ?? (found[title.library] = { titles: 0, read: 0, filled: 0, details: 0 })
            entry.titles += 1
            if (title.tech)
                entry.details += 1
            if (title.metadata) {
                entry.read += 1
                entry.filled += 100 - title.metadata.percent
            }
        }
        return found
    }
    // Choose whether a library's metadata is read; one just chosen is read straight away.
    function setLibraryMetadata(id, on) {
        const all = libraries.map(entry => entry.id)
        const skipped = metadataSkipped.filter(entry => entry !== id && all.indexOf(entry) >= 0)
        if (!on)
            skipped.push(id)
        save({ metadataSkipped: skipped })
        if (on)
            Qt.callLater(readMetadata, false, id)
    }
    // Across the titles whose metadata was read, how much of MediaFlo's fields is there, or -1 before it's read.
    readonly property int metadataFilled: {
        if (!metadataOn)
            return -1
        const read = titles.filter(title => !!title.metadata && metadataFor(title))
        return read.length ? Math.round(read.reduce((sum, title) => sum + 100 - title.metadata.percent, 0) / read.length) : -1
    }
    readonly property bool wide: width >= 760

    // The saved library, as stacks.py wrote it.
    property var library: ({ titles: [], libraries: [], collections: [] })
    readonly property bool hasLibrary: (library.titles || []).length > 0
    property bool showSettings: false
    // 0 movies, 1 shows, 2 needs a look.
    property int page: 0
    property string libraryFilter: saved.libraryFilter || ""
    property string collectionFilter: saved.collectionFilter ?? "*"
    property string search: ""
    property string sortBy: saved.sortBy || "title"
    // The title open in detail, by key, or "".
    property string openKey: ""
    // The episode whose card is open on its show's page, by path, or "".
    property string openEpisode: ""
    property var cache: ({ bytes: -1, files: 0 })
    property bool confirmClear: false
    property bool wasScanning: false
    // Why the worker can't answer, such as a MediaFlo without SQLite, or "" while it can.
    property string workerError: ""
    property string ranAction: ""

    readonly property var titles: library.titles || []
    readonly property var libraries: library.libraries || []
    readonly property var collections: {
        const named = (library.collections || []).slice()
        for (const title of titles)
            if (title.collection && named.indexOf(title.collection) < 0)
                named.push(title.collection)
        return named
    }
    // Reading each video's tracks and subtitle files, which the details filters look at. On unless turned off.
    readonly property bool detailsOn: saved.mediaDetails !== false
    // The warning badge on posters with problems; on unless turned off.
    readonly property bool issueBadges: saved.issueBadges !== false
    property string resolutionFilter: saved.resolutionFilter || ""
    property string videoCodecFilter: saved.videoCodecFilter || ""
    property string hdrFilter: saved.hdrFilter || ""
    property string audioFilter: saved.audioFilter || ""
    property string audioLanguageFilter: saved.audioLanguageFilter || ""
    // "", "none" for no subtitles, "sidecar" for subtitle files beside the video, or a language (ENG).
    property string subtitleFilter: saved.subtitleFilter || ""
    // The details filters' row, behind Advanced so the filters take one line unless it's open.
    property bool advancedFilters: saved.advancedFilters === true
    readonly property int detailsFilterCount: [resolutionFilter, videoCodecFilter, hdrFilter, audioFilter, audioLanguageFilter, subtitleFilter]
        .filter(value => value !== "").length
    readonly property bool detailsFiltered: detailsOn && (resolutionFilter + videoCodecFilter + hdrFilter + audioFilter
                                                          + audioLanguageFilter + subtitleFilter) !== ""
    // What the titles' videos have between them, for the details filters' choices.
    readonly property var detailsChoices: {
        const found = { resolutions: {}, videoCodecs: {}, hdr: {}, audioCodecs: {}, audioLanguages: {}, subtitleLanguages: {} }
        let any = false
        for (const title of titles) {
            if (!title.tech)
                continue
            any = true
            for (const name in found)
                for (const value of title.tech[name] || [])
                    found[name][value] = true
        }
        const ranks = { "4320p": 8, "2160p": 7, "1440p": 6, "1080p": 5, "720p": 4, "576p": 3, "480p": 2 }
        const result = { any: any }
        for (const name in found)
            result[name] = Object.keys(found[name]).sort(name === "resolutions" ? (a, b) => (ranks[b] || 0) - (ranks[a] || 0) : undefined)
        return result
    }
    function qualityName(resolution) {
        return resolution === "2160p" ? qsTr("4K") : resolution === "4320p" ? qsTr("8K") : resolution
    }
    function matchesDetails(title) {
        if (!detailsFiltered)
            return true
        const tech = title.tech
        if (!tech)
            return false
        const has = (list, value) => (list || []).indexOf(value) >= 0
        return (!resolutionFilter || has(tech.resolutions, resolutionFilter))
            && (!videoCodecFilter || has(tech.videoCodecs, videoCodecFilter))
            && (!hdrFilter || (hdrFilter === "none" ? (tech.hdr || []).length === 0 : has(tech.hdr, hdrFilter)))
            && (!audioFilter || has(tech.audioCodecs, audioFilter))
            && (!audioLanguageFilter || has(tech.audioLanguages, audioLanguageFilter))
            && (!subtitleFilter || (subtitleFilter === "none" ? !tech.subtitles
                                    : subtitleFilter === "sidecar" ? tech.sidecars > 0 : has(tech.subtitleLanguages, subtitleFilter)))
    }
    // A video's details on one line: H265 · 2160p · HDR10 · 10-bit · Dolby TrueHD 7.1 ENG, AAC 2.0 FRA · Subtitles ENG, FRA.
    function mediaLine(video) {
        if (!detailsOn || !video)
            return ""
        const media = video.media || {}
        const picture = media.video || {}
        const parts = [picture.codec, picture.resolution, picture.hdr, picture.bitDepth > 8 ? qsTr("%1-bit").arg(picture.bitDepth) : ""]
        const audio = (media.audio || []).map(track => [track.codec, track.channels, track.language].filter(value => value).join(" "))
        if (audio.length)
            parts.push(audio.join(", "))
        const subtitles = (media.subtitles || []).concat(video.sidecars || [])
        if (subtitles.length) {
            const languages = subtitles.map(track => track.language || "?").filter((value, index, list) => list.indexOf(value) === index)
            parts.push((video.sidecars || []).length
                ? qsTr("Subtitles %1 (%2)").arg(languages.join(", ")).arg(count(video.sidecars.length, qsTr("%1 file"), qsTr("%1 files")))
                : qsTr("Subtitles %1").arg(languages.join(", ")))
        }
        return parts.filter(value => value).join("  ·  ")
    }
    function durationText(seconds) {
        if (!seconds)
            return ""
        const hours = Math.floor(seconds / 3600), minutes = Math.round((seconds % 3600) / 60)
        return hours ? qsTr("%1 h %2 min").arg(hours).arg(minutes) : qsTr("%1 min").arg(Math.max(1, minutes))
    }
    function bitrateText(bits) {
        return bits ? qsTr("%1 Mb/s").arg((bits / 1000000).toFixed(bits >= 10000000 ? 0 : 1)) : ""
    }
    // A video's facts as tiles: what MediaFlo's File card shows, and its subtitles, length, and bitrate.
    function fileFacts(video) {
        if (!video)
            return []
        const media = video.media || {}
        const picture = media.video || {}
        const audio = media.audio || []
        const main = audio.find(track => track.default) ?? audio[0]
        const others = audio.filter(track => track !== main)
        const languages = audio.map(track => track.language).filter((code, index, list) => code && list.indexOf(code) === index)
        const embedded = media.subtitles || []
        const beside = video.sidecars || []
        const subtitleLanguages = embedded.concat(beside).map(track => track.language || qsTr("Unknown"))
            .filter((code, index, list) => list.indexOf(code) === index)
        const facts = []
        if (video.media) {
            facts.push({ key: "video", label: qsTr("Video"),
                         value: [picture.resolution, picture.codec, picture.hdr, picture.bitDepth > 8 ? qsTr("%1-bit").arg(picture.bitDepth) : ""]
                             .filter(value => value).join(" · "),
                         tip: picture.width ? qsTr("%1 × %2").arg(picture.width).arg(picture.height) : "",
                         badge: media.fastStart === true ? qsTr("Fast start") : media.fastStart === false ? qsTr("Not fast start") : "",
                         badgeLevel: media.fastStart === true ? "ready" : "orange",
                         badgeTip: media.fastStart === true
                             ? qsTr("Fast start: its index comes before the video, so it plays while it downloads or streams.")
                             : qsTr("Not fast start: its index is at the end, so it has to download completely before it plays. MediaFlo can fix it when it applies the file.") })
            facts.push({ key: "audio", label: qsTr("Audio"),
                         value: main ? [main.codec, main.channels].filter(value => value).join(" ") + (others.length ? " +" + others.length : "") : qsTr("No audio"),
                         tip: audio.length > 1 ? audio.map(track => [track.codec, track.channels, track.language].filter(value => value).join(" ")).join("\n") : "" })
            facts.push({ key: "language", label: qsTr("Language"),
                         value: languages.length ? languages[0] + (languages.length > 1 ? " +" + (languages.length - 1) : "") : audio.length ? qsTr("Not tagged") : "",
                         tip: languages.length > 1 ? languages.join(", ") : "" })
        }
        if (video.media || beside.length)
            facts.push({ key: "subtitles", label: qsTr("Subtitles"),
                         value: subtitleLanguages.length ? subtitleLanguages.join(", ") : qsTr("None"),
                         badge: beside.length ? count(beside.length, qsTr("%1 file"), qsTr("%1 files")) : "",
                         badgeLevel: "info",
                         badgeTip: beside.map(entry => entry.name + (entry.forced ? " · " + qsTr("forced") : "") + (entry.sdh ? " · SDH" : "")).join("\n"),
                         tip: embedded.length ? qsTr("Inside the file: %1").arg(embedded.map(track => [track.language || "?", track.format].join(" ")).join(", ")) : "" })
        facts.push({ key: "size", label: qsTr("Size"), value: bytes(video.size) })
        if (media.duration)
            facts.push({ key: "length", label: qsTr("Length"), value: durationText(media.duration) })
        if (media.bitrate)
            facts.push({ key: "bitrate", label: qsTr("Bitrate"), value: bitrateText(media.bitrate) })
        return facts
    }
    // Save what the tab shows, with every filter, as a CSV file in a folder chosen for it.
    function exportCsv() {
        if (!supported || typeof host.chooseFolder !== "function")
            return
        const folder = host.chooseFolder(qsTr("Choose where to save the CSV file"), saved.exportFolder || "")
        if (!folder)
            return
        save({ exportFolder: folder })
        const options = { folder: folder, tab: page === 0 ? "movies" : page === 1 ? "shows" : "problems" }
        if (page === 2)
            options.problems = problemsShown.map(row => ({ key: row.title.key, kind: row.issue.kind, name: issueNames[row.issue.kind] ?? row.issue.kind,
                                                           details: row.issue.details || "", path: row.issue.path || "" }))
        else
            options.keys = shown.map(title => title.key)
        let answer = {}
        try {
            answer = JSON.parse(host.queryAction("export", options) || "{}")
        } catch (error) {
            answer = {}
        }
        if (typeof host.showMessage === "function")
            host.showMessage(answer.path ? count(answer.rows, qsTr("Saved %1 row in %2."), qsTr("Saved %1 rows in %2.")).replace("%2", answer.path)
                                         : answer.error || qsTr("The CSV file couldn't be saved."))
    }

    function saveFilter(name, value) {
        const changes = {}
        changes[name] = value
        save(changes)
    }
    readonly property var filtered: {
        const words = search.trim().toLowerCase()
        return titles.filter(title => (!libraryFilter || title.library === libraryFilter)
            && (collectionFilter === "*" || title.collection === collectionFilter)
            && (!words || title.title.toLowerCase().indexOf(words) >= 0 || (title.year || "").indexOf(words) >= 0)
            && matchesDetails(title))
    }
    readonly property var shows: sorted(filtered.filter(title => title.kind === "show"))
    readonly property var movies: sorted(filtered.filter(title => title.kind === "movie"))
    readonly property var problems: {
        const rows = []
        for (const title of filtered)
            for (const issue of issuesOf(title))
                rows.push({ title: title, issue: issue })
        return rows
    }
    // Needs a look, showing one kind of problem, or all of them while it's "".
    property string issueKind: ""
    readonly property var problemKinds: {
        const counts = {}
        for (const row of problems)
            counts[row.issue.kind] = (counts[row.issue.kind] || 0) + 1
        return Object.keys(counts).sort((a, b) => counts[b] - counts[a]).map(kind => ({ kind: kind, count: counts[kind] }))
    }
    readonly property var problemsShown: issueKind === "" ? problems : problems.filter(row => row.issue.kind === issueKind)
    onProblemKindsChanged: if (issueKind && !problemKinds.some(entry => entry.kind === issueKind)) issueKind = ""
    readonly property var shown: page === 0 ? movies : shows
    // The open title with its seasons and files, which the shelf leaves out to stay quick with large libraries.
    property var openTitle: null
    onOpenKeyChanged: {
        openEpisode = ""
        fetchOpenTitle()
    }
    function fetchOpenTitle() {
        if (!openKey || !supported) {
            openTitle = null
            return
        }
        let found = null
        try {
            const text = host.queryAction("title", { key: openKey })
            found = text ? JSON.parse(text) : null
        } catch (error) {
            found = null
        }
        // Stacks 0.1.0's tests and older saved libraries keep the whole title on the shelf.
        openTitle = found ?? titles.find(title => title.key === openKey) ?? null
    }
    readonly property string windowSize: job.windowSize ?? (job.fullScreen ? "fullScreen" : "standard")
    readonly property var windowSizes: [
        { label: qsTr("Small"), value: "small" },
        { label: qsTr("Standard"), value: "standard" },
        { label: qsTr("Large"), value: "large" },
        { label: qsTr("Maximize"), value: "maximized" },
        { label: qsTr("Full screen"), value: "fullScreen", shortcut: "F11" }
    ]
    readonly property var issueNames: ({
        duplicate: qsTr("Episode there twice"), quality: qsTr("In more than one quality"), gap: qsTr("Missing episodes"), season: qsTr("In another season's folder"),
        unnumbered: qsTr("No season and episode"), copies: qsTr("More than one copy"), year: qsTr("Year differs from its folder"),
        loose: qsTr("Not in a folder of its own"), metadata: qsTr("Missing metadata"), parts: qsTr("Split into parts")
    })

    // Copies of a title in another quality, such as a 4K beside a 1080p, count as a problem unless that's turned off.
    readonly property bool flagQualities: saved.flagQualities !== false
    // A title split into parts, such as Movie - pt1.mkv and Movie - pt2.mkv, is a problem unless that's turned off.
    readonly property bool flagParts: saved.flagParts !== false
    function issuesOf(title) {
        const issues = (title?.issues || []).filter(issue => issue.kind !== "metadata" || metadataFor(title))
        return issues.filter(issue => (flagQualities || issue.kind !== "quality") && (flagParts || issue.kind !== "parts"))
    }

    function sorted(list) {
        const copy = list.slice()
        if (sortBy === "added")
            copy.sort((a, b) => (b.added || 0) - (a.added || 0))
        else if (sortBy === "year")
            copy.sort((a, b) => (b.year || "").localeCompare(a.year || "") || a.sort.localeCompare(b.sort))
        else if (sortBy === "resolution")
            copy.sort((a, b) => (b.tech?.best || 0) - (a.tech?.best || 0) || a.sort.localeCompare(b.sort))
        else if (sortBy === "size")
            copy.sort((a, b) => (b.size || 0) - (a.size || 0))
        else
            copy.sort((a, b) => a.sort.localeCompare(b.sort) || (a.year || "").localeCompare(b.year || ""))
        return copy
    }

    function save(changes) {
        if (host && typeof host.savePluginSettings === "function")
            host.savePluginSettings(Object.assign({}, job.pluginSettings || {}, changes))
    }

    function fileUrl(path) {
        if (!path)
            return ""
        // Windows paths, such as V:\movies\General, use backslashes.
        path = String(path).replace(/\\/g, "/")
        const encoded = path.split("/").map(part => /^[A-Za-z]:$/.test(part) ? part : encodeURIComponent(part)).join("/")
        return "file://" + (path.startsWith("/") ? "" : "/") + encoded
    }

    // A size as MediaFlo shows sizes, in decimal (GB) or binary (GiB) units as its Settings say.
    readonly property string sizeUnits: theme.sizeUnits ?? "binary"
    function bytes(value) {
        if (sizeUnits !== "" && typeof theme.sizeText === "function")
            return theme.sizeText(value)
        const units = [qsTr("%1 B"), qsTr("%1 KiB"), qsTr("%1 MiB"), qsTr("%1 GiB"), qsTr("%1 TiB")]
        let number = Math.max(0, Number(value) || 0)
        let unit = 0
        while (number >= 1024 && unit < units.length - 1) {
            number /= 1024
            unit += 1
        }
        return units[unit].arg(unit < 2 ? Math.round(number) : number.toFixed(1))
    }

    // The singular for 1, and in French for 0 as well, as MediaFlo's language says.
    function count(number, one, many) {
        const singular = (theme.language ?? "en") === "fr" ? Math.abs(number) <= 1 : number === 1
        return (singular ? one : many).arg(Number(number).toLocaleString(Qt.locale(), "f", 0))
    }

    function whenText(seconds) {
        if (!seconds)
            return ""
        const ago = Date.now() / 1000 - seconds
        if (ago < 90)
            return qsTr("just now")
        if (ago < 3600)
            return qsTr("%1 minutes ago").arg(Math.round(ago / 60))
        if (ago < 86400)
            return ago < 5400 ? qsTr("an hour ago") : qsTr("%1 hours ago").arg(Math.round(ago / 3600))
        return Qt.formatDateTime(new Date(seconds * 1000), Qt.locale().dateFormat(Locale.ShortFormat))
    }

    function libraryName(id) {
        return libraries.find(entry => entry.id === id)?.name ?? ""
    }

    function subtitle(title) {
        if (title.kind === "show") {
            const seasons = title.seasonCount ?? (title.seasons || []).filter(season => season.number > 0).length
            return [title.year, count(seasons, qsTr("%1 season"), qsTr("%1 seasons")),
                    count(title.episodes || 0, qsTr("%1 episode"), qsTr("%1 episodes"))].filter(value => value).join(" · ")
        }
        return [title.year, bytes(title.size)].filter(value => value).join(" · ")
    }

    // Every video a title has, or just those with problems.
    function titleFiles(title, problemsOnly) {
        if (problemsOnly)
            return issuesFiles(issuesOf(title), title)
        if (title.kind === "movie")
            return (title.files || []).filter(file => !file.extra).map(file => file.path)
        const paths = []
        for (const season of title.seasons || [])
            for (const episode of season.episodes || [])
                paths.push(episode.path)
        return paths
    }

    // The files problems are about: a show's metadata problem names each episode missing fields.
    function issuesFiles(issues, title) {
        const paths = []
        for (const issue of issues) {
            if (issue.kind === "gap")
                continue
            for (const path of issue.paths || [issue.path])
                if (path && (path !== title?.folder || title?.kind === "movie"))
                    paths.push(path)
        }
        return paths
    }

    // MediaFlo Remote: Stacks as a panel on another computer or the phone app, with its own view and filters, so what
    // is picked there doesn't change this window. Rows are text only, at most 500, so filters and search reach the rest.
    readonly property bool remoteControl: !!host && job.remoteControl === true && typeof host.setRemote === "function"
    property string remoteView: "problems"
    property string remoteLibrary: ""
    property string remoteCollection: "*"
    property string remoteSearch: ""
    property int handledRemote: 0
    // MediaFlo 1.19.7: posters, and a page for the title opened there.
    readonly property bool remoteRich: remoteControl && job.remoteRich === true
    readonly property bool remotePosters: remoteRich && remoteView !== "problems"
    property int remotePage: 1
    property string remoteOpen: ""
    property var remoteTitle: null
    readonly property int remotePages: Math.max(1, Math.ceil(remoteRows.length / 500))
    onRemoteViewChanged: remotePage = 1
    onRemoteSearchChanged: remotePage = 1
    onRemoteLibraryChanged: remotePage = 1
    onRemoteCollectionChanged: remotePage = 1
    // The opened title in full, read again when its page is asked for, so it's current.
    function openRemoteTitle(key) {
        remoteOpen = key
        let found = null
        try {
            found = JSON.parse(host.queryAction("title", { key: key }) || "null")
        } catch (error) {
            found = null
        }
        remoteTitle = found
        return found !== null
    }
    function factsSection(heading, facts) {
        const shown = facts.filter(fact => fact.value)
        return shown.length ? { heading: heading, facts: shown.map(fact => ({ label: fact.label, value: String(fact.value),
                                                                            badge: fact.badge || "", level: fact.badgeLevel || "muted" })) } : null
    }
    readonly property var remoteDetails: {
        const title = remoteTitle
        if (!remoteRich || !title || title.key !== remoteOpen)
            return null
        const shelf = titles.find(entry => entry.key === title.key) ?? title
        const issues = issuesOf(title)
        const quality = detailsOn && shelf.tech ? [qualityName((shelf.tech.resolutions || [])[0] || ""),
            (shelf.tech.hdr || []).length ? (shelf.tech.hdr.indexOf("Dolby Vision") >= 0 ? qsTr("DV") : qsTr("HDR")) : ""].filter(value => value).join(" ") : ""
        const badges = []
        if (quality)
            badges.push({ label: quality, level: "info" })
        if (metadataFor(shelf) && shelf.metadata)
            badges.push({ label: qsTr("%1% of MediaFlo's fields filled").arg(100 - shelf.metadata.percent),
                          level: shelf.metadata.percent === 0 ? "good" : "warning" })
        if (issues.length)
            badges.push({ label: count(issues.length, qsTr("%1 to look at"), qsTr("%1 to look at")), level: "warning" })
        const sections = []
        if (issues.length)
            sections.push({ heading: qsTr("Needs a look"),
                            rows: issues.map((issue, index) => ({ id: "issue-" + index, title: issueNames[issue.kind] ?? issue.kind,
                                                                  detail: issue.details || "", status: "", level: "warning" })) })
        const details = metadataFor(title) ? (title.metadata?.details ?? {}) : {}
        const facts = factsSection(qsTr("Metadata"), ["genre", "date", "content_rating", "viewer_score", "network", "directors", "cast", "studio"]
            .filter(field => !(field === "date" && title.kind === "show")).map(field => ({ label: fieldNames[field], value: details[field] || "" })))
        if (facts)
            sections.push(facts)
        if (title.kind === "movie") {
            const files = (title.files || []).filter(file => !file.extra)
            if (detailsOn && files.length && files[0].media)
                sections.push(factsSection(qsTr("Video and audio"), fileFacts(files[0])))
            sections.push({ heading: qsTr("Files"), rows: (title.files || []).map((file, index) => ({
                id: "file-" + index, title: file.name, detail: [bytes(file.size), mediaLine(file)].filter(value => value).join(" · "),
                status: file.extra ? qsTr("Extra") : file.part ? qsTr("Part %1").arg(file.part) : index > 0 ? (file.otherQuality ? qsTr("Another quality") : qsTr("Another copy")) : "",
                level: index > 0 && !file.extra ? "warning" : "muted" })) })
        } else {
            const tech = detailsOn ? title.tech : null
            if (tech)
                sections.push(factsSection(qsTr("Video and audio, across its episodes"), [
                    { label: qsTr("Resolution"), value: (tech.resolutions || []).map(value => qualityName(value)).join(", ") },
                    { label: qsTr("Video"), value: (tech.videoCodecs || []).join(", ") },
                    { label: qsTr("HDR"), value: (tech.hdr || []).join(", ") },
                    { label: qsTr("Audio"), value: (tech.audioCodecs || []).join(", ") },
                    { label: qsTr("Audio languages"), value: (tech.audioLanguages || []).join(", ") },
                    { label: qsTr("Subtitles"), value: (tech.subtitleLanguages || []).join(", ") }]))
            sections.push({ heading: qsTr("Seasons"), rows: (title.seasons || []).map(season => ({
                id: "season-" + season.number, title: season.number === 0 ? qsTr("Specials") : qsTr("Season %1").arg(season.number),
                detail: [count((season.episodes || []).length, qsTr("%1 episode"), qsTr("%1 episodes")), bytes(season.size)].join(" · "),
                status: (season.missing || []).length ? count(season.missing.length, qsTr("%1 missing"), qsTr("%1 missing")) : "",
                level: (season.missing || []).length ? "warning" : "muted" })) })
        }
        return {
            id: title.key,
            title: title.title + (title.year ? " (" + title.year + ")" : ""),
            subtitle: [title.kind === "show" ? qsTr("Show") : qsTr("Movie"), libraryName(title.library), title.collection,
                       title.kind === "show" ? subtitle(shelf).replace(/^\d{4} · /, "") : "", bytes(title.size)].filter(value => value).join(" · "),
            image: title.poster || "", backdrop: title.backdrop || "",
            text: metadataFor(title) ? (details.description || "") : "",
            badges: badges,
            sections: sections.filter(section => section !== null),
            actions: [
                { key: "sendTitle", label: qsTr("Send to MediaFlo"), primary: issues.length === 0 },
                { key: "sendProblems", label: qsTr("Send the files with problems"), primary: issues.length > 0,
                  enabled: issuesFiles(issues, title).length > 0 },
                { key: "openFolder", label: qsTr("Open folder"), note: qsTr("Opens on the computer Stacks runs on.") }
            ]
        }
    }
    function remoteMatches(title) {
        const words = remoteSearch.trim().toLowerCase()
        return (!remoteLibrary || title.library === remoteLibrary)
            && (remoteCollection === "*" || title.collection === remoteCollection)
            && (!words || title.title.toLowerCase().indexOf(words) >= 0 || (title.year || "").indexOf(words) >= 0)
    }
    // What the remote panel lists: [{id, title (a title), issue (or null)}], before the 500-row cap.
    readonly property var remoteRows: {
        if (!remoteControl)
            return []
        const chosen = titles.filter(title => remoteMatches(title))
        if (remoteView === "problems") {
            const rows = []
            for (const title of chosen)
                for (const issue of issuesOf(title))
                    rows.push({ id: title.key + "|" + issue.kind + "|" + (issue.path || "") + "|" + rows.length, title: title, issue: issue })
            return rows
        }
        return sorted(chosen.filter(title => title.kind === (remoteView === "shows" ? "show" : "movie")))
            .map(title => ({ id: title.key, title: title, issue: null }))
    }
    function remoteRow(row) {
        const title = row.title
        const name = title.title + (title.year ? " (" + title.year + ")" : "")
        if (row.issue)
            return { id: row.id, title: name, detail: row.issue.details || row.issue.path || "",
                     status: issueNames[row.issue.kind] ?? row.issue.kind, level: "warning" }
        const tech = detailsOn && title.tech ? [qualityName((title.tech.resolutions || [])[0] || ""), (title.tech.hdr || []).length ? qsTr("HDR") : ""]
            .filter(value => value).join(" ") : ""
        const problems = issuesOf(title).length
        const quality = detailsOn && title.tech ? [qualityName((title.tech.resolutions || [])[0] || ""),
            (title.tech.hdr || []).length ? (title.tech.hdr.indexOf("Dolby Vision") >= 0 ? qsTr("DV") : qsTr("HDR")) : ""].filter(value => value).join(" ") : ""
        if (remotePosters)
            return { id: row.id, title: title.title, detail: [title.year, title.kind === "show" ? count(title.seasonCount ?? 0, qsTr("%1 season"), qsTr("%1 seasons")) : bytes(title.size)]
                         .filter(value => value).join(" · "),
                     status: problems ? count(problems, qsTr("%1 to look at"), qsTr("%1 to look at")) : "",
                     level: problems ? "warning" : "muted", image: title.poster || "", badge: quality,
                     percent: metadataFor(title) && title.metadata ? 100 - title.metadata.percent : undefined, opens: true }
        return { id: row.id, title: name,
                 detail: [subtitle(title), tech, metadataFor(title) && title.metadata ? qsTr("%1% of MediaFlo's fields filled").arg(100 - title.metadata.percent) : ""]
                     .filter(value => value).join(" · "),
                 status: problems ? count(problems, qsTr("%1 to look at"), qsTr("%1 to look at")) : qsTr("All good"),
                 level: problems ? "warning" : "good" }
    }
    readonly property var remoteDescription: {
        if (!remoteControl)
            return ({})
        const shown = remoteRows
        const busy = scanning
        const all = [{ value: "", label: qsTr("All libraries") }].concat(libraries.filter(entry => (entry.paths || []).length > 0)
            .map(entry => ({ value: entry.id, label: entry.source && entry.source !== "Stacks" ? qsTr("%1 · %2").arg(entry.name).arg(entry.source) : entry.name })))
        return {
            summary: !hasLibrary ? qsTr("Nothing on the shelf yet")
                : [count(titles.filter(title => title.kind === "movie").length, qsTr("%1 movie"), qsTr("%1 movies")),
                   count(titles.filter(title => title.kind === "show").length, qsTr("%1 show"), qsTr("%1 shows")),
                   problems.length ? count(problems.length, qsTr("%1 to look at"), qsTr("%1 to look at")) : qsTr("All good"),
                   metadataFilled >= 0 ? qsTr("%1% of MediaFlo's fields filled").arg(metadataFilled) : "",
                   shown.length > 500 ? qsTr("page %1 of %2, %3 in all").arg(remotePage).arg(remotePages).arg(shown.length) : ""].filter(value => value).join(" · "),
            layout: remotePosters ? "posters" : "list",
            details: remoteDetails,
            items: shown.slice((remotePage - 1) * 500, remotePage * 500).map(row => remoteRow(row)),
            settings: [
                { key: "view", type: "choice", label: qsTr("Show"), value: remoteView,
                  options: [{ value: "problems", label: qsTr("Needs a look") }, { value: "movies", label: qsTr("Movies") }, { value: "shows", label: qsTr("Shows") }] },
                { key: "library", type: "choice", label: qsTr("Library"), value: remoteLibrary, options: all },
                { key: "collection", type: "choice", label: qsTr("Collection"), value: remoteCollection,
                  options: [{ value: "*", label: qsTr("All collections") }, { value: "", label: qsTr("Not in a collection") }]
                      .concat(collections.map(name => ({ value: name, label: name }))) },
                { key: "search", type: "text", label: qsTr("Search"), value: remoteSearch, placeholder: qsTr("Titles or years…") },
                { key: "page", type: "number", label: qsTr("Page"), value: remotePage, minimum: 1, maximum: remotePages,
                  suffix: qsTr("of %1").arg(remotePages), enabled: remotePages > 1 },
                { key: "metadata", type: "choice", label: qsTr("After the file scan, read metadata from"), value: metadataMode || "off",
                  options: metadataModes.map(entry => ({ value: entry.value, label: entry.label })) },
                { key: "mediaDetails", type: "switch", label: qsTr("Read video, audio, and subtitle details"), value: detailsOn },
                { key: "flagQualities", type: "switch", label: qsTr("Flag movies and episodes kept in more than one quality"), value: flagQualities },
                { key: "flagParts", type: "switch", label: qsTr("Flag movies and episodes split into parts"), value: flagParts },
                { key: "backups", type: "switch", label: qsTr("Back up the library before each scan"), value: backupsOn }
            ],
            actions: [
                { key: "scan", label: hasLibrary ? qsTr("Scan again") : qsTr("Scan library"), primary: true, enabled: supported && !busy },
                { key: "scanAll", label: qsTr("Read everything again"), enabled: supported && !busy && hasLibrary,
                  confirm: qsTr("Read every folder and artwork file again, not just those that changed?") },
                { key: "readNow", label: qsTr("Read metadata and details now"), enabled: supported && !busy && hasLibrary && (metadataOn || detailsOn) },
                { key: "send", label: qsTr("Send selected to MediaFlo's queue"), items: true, enabled: shown.length > 0 },
                { key: "sendShown", label: qsTr("Send all shown to MediaFlo's queue"), enabled: shown.length > 0,
                  confirm: qsTr("Send the files of everything shown to MediaFlo's queue?") },
                { key: "backUp", label: qsTr("Back up now"), enabled: supported && !busy && hasLibrary }
            ]
        }
    }
    onRemoteDescriptionChanged: if (remoteControl) host.setRemote(remoteDescription)

    // Requests are read when MediaFlo's state changes, not from the `job` binding: what a request changes in MediaFlo
    // while that binding updates would be lost.
    Connections {
        target: root.remoteControl ? root.host : null
        function onChanged() { root.handleRemote(root.host.state) }
    }

    // The files a remote row stands for: a problem's files, or every video of a title.
    function remoteFiles(row) {
        if (row.issue)
            return issuesFiles([row.issue], row.title)
        let full = null
        try {
            full = JSON.parse(host.queryAction("title", { key: row.title.key }) || "null")
        } catch (error) {
            full = null
        }
        return full ? titleFiles(full, false) : []
    }

    function handleRemote(state) {
        const request = state.remoteRequest || ({ serial: 0 })
        if (request.serial <= handledRemote)
            return
        handledRemote = request.serial
        const key = request.key
        let ok = true
        let message = ""
        if (request.kind === "details") {
            ok = openRemoteTitle(String(request.value))
            if (!ok)
                message = qsTr("That title isn't on the shelf any more.")
        } else if (key === "sendTitle" || key === "sendProblems" || key === "openFolder") {
            const opened = openRemoteTitle(String((request.items || [])[0] || remoteOpen)) ? remoteTitle : null
            if (!opened)
                ok = false
            else if (key === "openFolder") {
                openFolder(opened.kind === "movie" && /\.[a-z0-9]{2,4}$/i.test(opened.folder || "")
                           ? opened.folder.replace(/[\\/][^\\/]*$/, "") : opened.folder)
                message = qsTr("Opened its folder on this computer.")
            } else {
                const paths = key === "sendTitle" ? titleFiles(opened, false) : issuesFiles(issuesOf(opened), opened)
                const unique = paths.filter((path, index) => path && paths.indexOf(path) === index)
                ok = unique.length > 0 && typeof host.addFiles === "function" && host.addFiles(unique)
                message = ok ? count(unique.length, qsTr("Sent %1 file to MediaFlo's queue."), qsTr("Sent %1 files to MediaFlo's queue."))
                             : qsTr("MediaFlo couldn't take the files now. Try again once it's done with what it's doing.")
            }
        } else if (request.kind === "setting") {
            if (key === "page")
                remotePage = Math.max(1, Math.min(remotePages, parseInt(request.value) || 1))
            else if (key === "view")
                remoteView = String(request.value)
            else if (key === "library")
                remoteLibrary = String(request.value)
            else if (key === "collection")
                remoteCollection = String(request.value)
            else if (key === "search")
                remoteSearch = String(request.value || "")
            else if (key === "metadata")
                chooseMetadata(String(request.value))
            else if (["mediaDetails", "flagQualities", "flagParts", "backups"].indexOf(key) >= 0) {
                const changes = {}
                changes[key] = request.value === true
                save(changes)
            } else
                ok = false
        } else if (key === "scan" || key === "scanAll") {
            scan(key === "scanAll")
            ok = scanning || wasScanning
        } else if (key === "readNow") {
            readMetadata(false)
            ok = wasScanning
        } else if (key === "backUp") {
            backUpNow()
            ok = wasScanning
        } else if (key === "send" || key === "sendShown") {
            const rows = key === "send" ? remoteRows.filter(row => request.items.indexOf(row.id) >= 0)
                : remoteRows.slice((remotePage - 1) * 500, remotePage * 500)
            const paths = [].concat(...rows.map(row => remoteFiles(row)))
            const unique = paths.filter((path, index) => path && paths.indexOf(path) === index)
            ok = unique.length > 0 && typeof host.addFiles === "function" && host.addFiles(unique)
            message = ok ? count(unique.length, qsTr("Sent %1 file to MediaFlo's queue."), qsTr("Sent %1 files to MediaFlo's queue."))
                         : unique.length ? qsTr("MediaFlo couldn't take the files now. Try again once it's done with what it's doing.")
                                         : qsTr("Those have no files to send.")
        } else
            ok = false
        if (!ok && !message)
            message = scanning ? qsTr("Stacks is busy. Try again when it's done.") : qsTr("Stacks couldn't do that now.")
        host.remoteDone(request.serial, ok, message)
    }

    function sendToMediaFlo(paths) {
        const unique = paths.filter((path, index) => path && paths.indexOf(path) === index)
        if (!unique.length || !host || typeof host.addFiles !== "function")
            return
        const added = host.addFiles(unique)
        if (typeof host.showMessage === "function")
            host.showMessage(added ? count(unique.length, qsTr("Sent %1 file to MediaFlo's queue."), qsTr("Sent %1 files to MediaFlo's queue."))
                                   : qsTr("MediaFlo couldn't take the files now. Try again once it's done with what it's doing."))
    }

    function openFolder(path) {
        Qt.openUrlExternally(fileUrl(path))
    }

    function load() {
        if (!supported)
            return
        const text = host.queryAction("library", {})
        // Nothing at all, not even "{}", when the worker failed to answer.
        workerError = text ? "" : qsTr("Stacks' worker didn't answer. MediaFlo's status bar may say why; updating MediaFlo and Stacks usually fixes it.")
        try {
            const data = text ? JSON.parse(text) : {}
            if (data.error)
                workerError = data.error
            library = data.titles ? data : ({ titles: [], libraries: [], collections: [] })
            changesSince = data.now || 0
        } catch (error) {
            library = ({ titles: [], libraries: [], collections: [] })
        }
        if (libraryFilter && !libraries.some(entry => entry.id === libraryFilter))
            libraryFilter = ""
        if (collectionFilter !== "*" && collectionFilter !== "" && collections.indexOf(collectionFilter) < 0)
            collectionFilter = "*"
        if (openKey)
            fetchOpenTitle()
    }

    // The titles saved since the window last asked, put in place of those it shows: metadata shows as it's read.
    function fetchChanges() {
        if (!supported || !hasLibrary)
            return
        let data = null
        try {
            // Asked with two seconds to spare, for a save that began before the last answer and ended after it.
            data = JSON.parse(host.queryAction("changes", { since: Math.max(0, changesSince - 2) }) || "{}")
        } catch (error) {
            return
        }
        if (!data || !data.titles)
            return
        changesSince = data.now || changesSince
        if (!data.titles.length)
            return
        const index = {}
        library.titles.forEach((title, position) => index[title.key] = position)
        const merged = library.titles.slice()
        let changed = false
        for (const title of data.titles)
            if (index[title.key] !== undefined) {
                merged[index[title.key]] = title
                changed = true
            }
        if (!changed)
            return
        library = Object.assign({}, library, { titles: merged })
        if (openKey && data.titles.some(title => title.key === openKey))
            fetchOpenTitle()
    }

    function loadBackups() {
        if (!supported)
            return
        try {
            backups = JSON.parse(host.queryAction("backups", {}) || "{}")
        } catch (error) {
            backups = ({ backups: [], bytes: 0 })
        }
    }

    function backUpNow() {
        if (!supported || scanning)
            return
        wasScanning = true
        ranAction = "backup"
        host.runAction("backup", { keep: backupKeep })
    }

    function restoreBackup(name) {
        confirmRestore = ""
        if (!supported || scanning)
            return
        wasScanning = true
        ranAction = "restore"
        host.runAction("restore", { name: name, keep: backupKeep })
    }

    function loadCache() {
        if (!supported)
            return
        try {
            const found = JSON.parse(host.queryAction("cache", {}) || "{}")
            cache = typeof found.files === "number" ? found : ({ bytes: -1, files: 0, unknown: true })
        } catch (error) {
            cache = ({ bytes: -1, files: 0 })
        }
    }

    function scan(full) {
        if (!supported || scanning)
            return
        wasScanning = true
        ranAction = "scan"
        fullMetadata = !!full
        host.runAction("scan", { folders: saved.folders || [], useSaveLocation: saved.useSaveLocation !== false,
                                 embedded: saved.embedded !== false, full: !!full, mediaFolder: saved.mediaFolder || "",
                                 backups: backupsOn, keep: backupKeep })
    }

    // Read the tags and .nfo files after a file scan, when that's on.
    // Read the tags and .nfo files of the libraries chosen for it, or of just `only`.
    function readMetadata(full, only) {
        if (!supported || scanning || !(metadataOn || detailsOn))
            return
        const chosen = only ? [only] : metadataLibraries
        if (chosen !== null && chosen.length === 0)
            return
        wasScanning = true
        ranAction = "metadata"
        const options = { mode: metadataOn ? metadataMode : "off", details: detailsOn, full: !!full }
        if (chosen !== null)
            options.libraries = chosen
        host.runAction("metadata", options)
    }

    // The first time Stacks opens, or later in its settings.
    function chooseMetadata(mode) {
        save({ metadata: mode })
        if (mode !== "off" || detailsOn)
            Qt.callLater(readMetadata, false)
    }

    function clearCache() {
        host.queryAction("clearCache", {})
        confirmClear = false
        openKey = ""
        load()
        loadCache()
    }

    onScanningChanged: if (!scanning && wasScanning) {
        wasScanning = false
        load()
        loadCache()
        let stopped = false
        try {
            stopped = JSON.parse(action.text || "{}").stopped === true
        } catch (error) {
            stopped = false
        }
        if (showSettings)
            loadBackups()
        if (!action.ok && typeof host.showMessage === "function")
            host.showMessage(action.text || qsTr("The scan stopped."))
        else if (ranAction === "restore" && typeof host.showMessage === "function")
            host.showMessage(qsTr("Restored the backup. The library as it was is kept as a backup too."))
        // The posters are up; the metadata follows.
        // Not until metadata is chosen the first time Stacks opens, so the videos are read once, for both.
        else if (ranAction === "scan" && !stopped && metadataMode !== "" && (metadataOn || detailsOn))
            Qt.callLater(readMetadata, fullMetadata)
    }

    Component.onCompleted: {
        load()
        loadCache()
        if (remoteControl) {
            handledRemote = (job.remoteRequest || { serial: 0 }).serial
            host.setRemote(remoteDescription)
        }
        // A scan more than a day old is read again, unless that's turned off.
        // A library read in another language is read again, so its problems are in this one.
        if (supported && (!hasLibrary || library.marker && library.marker !== qsTr("Missing episodes")
                          || saved.autoScan !== false && Date.now() / 1000 - (library.scanned || 0) > 86400))
            Qt.callLater(scan, false)
    }

    // Metadata shows as it's read.
    Timer {
        interval: 1500
        repeat: true
        running: root.readingMetadata
        onTriggered: root.fetchChanges()
    }

    Shortcut {
        sequence: "F11"
        enabled: !!root.host
        onActivated: root.host.toggleFullScreen()
    }
    Shortcut {
        sequences: [StandardKey.Find]
        onActivated: searchField.forceActiveFocus()
    }
    Shortcut {
        sequence: "Escape"
        enabled: root.openKey !== "" || root.showSettings
        onActivated: root.openKey !== "" ? root.openKey = "" : root.showSettings = false
    }
    Shortcut {
        sequence: "F5"
        enabled: root.supported && !root.scanning
        onActivated: root.scan(false)
    }

    // A poster: the artwork, or the title's first letter on a tint made from its name while there is none.
    component Poster: Rectangle {
        id: poster
        property string source: ""
        property string title: ""
        property real fontSize: 34
        radius: 8 * theme.corner
        clip: true
        readonly property real hue: {
            let sum = 0
            for (let index = 0; index < title.length; index += 1)
                sum = (sum * 31 + title.charCodeAt(index)) % 360
            return sum / 360
        }
        color: Qt.hsla(hue, theme.dark ? 0.25 : 0.3, theme.dark ? 0.24 : 0.82, 1)
        Text {
            anchors.centerIn: parent
            visible: posterImage.status !== Image.Ready
            text: poster.title.replace(/^(the|a|an)\s+/i, "").charAt(0).toUpperCase()
            color: Qt.hsla(poster.hue, 0.35, theme.dark ? 0.7 : 0.38, 1)
            font.pixelSize: poster.fontSize
            font.weight: Font.DemiBold
        }
        Image {
            id: posterImage
            anchors.fill: parent
            source: root.fileUrl(poster.source)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            smooth: true
            mipmap: true
            visible: status === Image.Ready
        }
    }

    // A small count on a status wash, such as the problems on a poster.
    component CountBadge: Rectangle {
        id: badge
        property string text: ""
        property string level: "warning"
        readonly property color tone: level === "warning" ? theme.orange : level === "bad" ? theme.red : theme.accent
        implicitWidth: badgeRow.implicitWidth + 12
        implicitHeight: 20
        radius: height / 2
        color: Qt.rgba(tone.r * 0.85, tone.g * 0.85, tone.b * 0.85, 0.94)
        RowLayout {
            id: badgeRow
            anchors.centerIn: parent
            spacing: 4
            Glyph {
                Layout.preferredWidth: 11
                Layout.preferredHeight: 11
                iconName: "warning"
                ink: "white"
            }
            Text {
                text: badge.text
                color: "white"
                font.pixelSize: 11
                font.weight: Font.Bold
            }
        }
    }

    // How much of MediaFlo's fields a title's metadata has, as a ring that fills and turns from red to green.
    component PercentRing: Item {
        id: ring
        property int percent: 0
        readonly property color tone: percent >= 100 ? theme.good : percent >= 75 ? theme.yellow : percent >= 40 ? theme.orange : theme.bad
        implicitWidth: 30
        implicitHeight: 30
        onPercentChanged: arc.requestPaint()
        onToneChanged: arc.requestPaint()
        Accessible.role: Accessible.Indicator
        Accessible.name: qsTr("%1% of MediaFlo's fields filled").arg(percent)
        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: Qt.rgba(0, 0, 0, 0.58)
        }
        Canvas {
            id: arc
            anchors.fill: parent
            anchors.margins: 3
            onPaint: {
                const context = getContext("2d")
                context.reset()
                const middle = width / 2, size = width / 2 - 2
                context.lineWidth = 3
                // The track in the ring's colour, faint, so an empty ring still reads as red.
                context.strokeStyle = Qt.rgba(ring.tone.r, ring.tone.g, ring.tone.b, 0.35)
                context.beginPath()
                context.arc(middle, middle, size, 0, 2 * Math.PI)
                context.stroke()
                if (ring.percent <= 0)
                    return
                context.strokeStyle = String(ring.tone)
                context.lineCap = "round"
                context.beginPath()
                context.arc(middle, middle, size, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * Math.min(1, ring.percent / 100))
                context.stroke()
            }
        }
        Text {
            anchors.centerIn: parent
            text: String(ring.percent)
            color: "white"
            font.pixelSize: ring.percent >= 100 ? 8 : 9
            font.weight: Font.Bold
            font.features: { "tnum": 1 }
        }
    }

    // One fact about a file, as MediaFlo's File card and TME's output preview show them: a muted label, the value in
    // bold, and a badge such as Fast start beside the label.
    component FactTile: Rectangle {
        id: factTile
        property string label: ""
        property string value: ""
        property string tip: ""
        property string badge: ""
        property string badgeLevel: "ready"
        property string badgeTip: ""
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredWidth: 1
        Layout.minimumWidth: 0
        implicitHeight: factColumn.implicitHeight + 16
        radius: 8 * theme.corner
        color: theme.sunken
        Accessible.role: Accessible.StaticText
        Accessible.name: label + ": " + value + (badge ? ", " + badge : "")
        Accessible.description: tip
        HoverHandler { id: factHover }
        ToolTip.visible: factHover.hovered && factTile.tip !== "" && !badgeHover.hovered
        ToolTip.delay: 400
        ToolTip.text: factTile.tip
        ColumnLayout {
            id: factColumn
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8 }
            spacing: 4
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text {
                    Layout.fillWidth: true
                    text: factTile.label
                    color: theme.muted
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }
                StatusPill {
                    visible: factTile.badge !== ""
                    Layout.preferredHeight: 18
                    label: factTile.badge
                    level: factTile.badgeLevel
                    HoverHandler { id: badgeHover }
                    ToolTip.visible: badgeHover.hovered && factTile.badgeTip !== ""
                    ToolTip.text: factTile.badgeTip
                }
            }
            Text {
                Layout.fillWidth: true
                text: factTile.value || "\u2014"
                color: theme.text
                font.pixelSize: 13
                font.weight: Font.DemiBold
                wrapMode: Text.Wrap
            }
        }
    }

    // A row of FactTiles, four across when there's room.
    component FactGrid: GridLayout {
        property var facts: []
        Layout.fillWidth: true
        columns: width >= 640 ? 4 : width >= 300 ? 2 : 1
        columnSpacing: 8
        rowSpacing: 8
        uniformCellWidths: true
        Repeater {
            model: parent.facts
            delegate: FactTile {
                required property var modelData
                objectName: "fact_" + (modelData.key || "")
                label: modelData.label
                value: modelData.value
                tip: modelData.tip || ""
                badge: modelData.badge || ""
                badgeLevel: modelData.badgeLevel || "ready"
                badgeTip: modelData.badgeTip || ""
            }
        }
    }

    // A card on a title's page: a heading, with anything beside it, over what it holds.
    component Section: Rectangle {
        id: section
        property string heading: ""
        default property alias content: sectionBody.data
        property alias trailing: sectionTrailing.data
        Layout.fillWidth: true
        implicitHeight: sectionColumn.implicitHeight + 28
        radius: 12 * theme.corner
        color: theme.panel
        border.color: theme.border
        ColumnLayout {
            id: sectionColumn
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
            spacing: 10
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                visible: section.heading !== ""
                GroupHeading { text: section.heading }
                RowLayout {
                    id: sectionTrailing
                    Layout.fillWidth: true
                    spacing: 8
                }
            }
            ColumnLayout {
                id: sectionBody
                Layout.fillWidth: true
                spacing: 10
            }
        }
    }

    // A grey capitals heading, like MediaFlo's table headings.
    component GroupHeading: Text {
        color: theme.muted
        font.pixelSize: 11
        font.weight: Font.DemiBold
        font.letterSpacing: 1.1
        font.capitalization: Font.AllUppercase
        Accessible.role: Accessible.Heading
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Header: logo, name, tagline, then scanning, settings, about, and the window size.
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: 16
            Layout.bottomMargin: 10
            spacing: 10
            Image {
                source: Qt.resolvedUrl("logo.svg")
                sourceSize: Qt.size(36, 36)
                Layout.preferredWidth: 36
                Layout.preferredHeight: 36
            }
            ColumnLayout {
                spacing: 1
                RowLayout {
                    spacing: 8
                    Text {
                        text: "Stacks"
                        color: theme.text
                        // The plugin's name as TME and MediaFlo show theirs: bold, a size below MediaFlo's own title.
                        font.pixelSize: 22
                        font.weight: Font.Bold
                    }
                    Rectangle {
                        implicitWidth: betaText.implicitWidth + 12
                        implicitHeight: 16
                        radius: 4 * theme.corner
                        color: Qt.rgba(theme.orange.r, theme.orange.g, theme.orange.b, 0.16)
                        Text {
                            id: betaText
                            anchors.centerIn: parent
                            text: qsTr("RC")
                            color: theme.orange
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            font.letterSpacing: 0.6
                        }
                        ToolTip.visible: betaMouse.containsMouse
                        ToolTip.text: qsTr("Stacks is a release candidate. It only reads your library and never changes it.")
                        MouseArea { id: betaMouse; anchors.fill: parent; hoverEnabled: true }
                    }
                    // Works with MediaFlo Remote, on the user's other computers and in the phone app.
                    Rectangle {
                        id: remoteBadge
                        objectName: "remoteBadge"
                        visible: typeof root.host?.setRemote === "function"
                        implicitWidth: remoteText.implicitWidth + 12
                        implicitHeight: 16
                        width: implicitWidth
                        height: implicitHeight
                        radius: 4 * theme.corner
                        color: Qt.rgba(theme.remote.r, theme.remote.g, theme.remote.b, 0.16)
                        Accessible.role: Accessible.StaticText
                        Accessible.name: qsTr("Works with MediaFlo Remote")
                        Text {
                            id: remoteText
                            anchors.centerIn: parent
                            text: qsTr("REMOTE")
                            color: theme.remote
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            font.letterSpacing: 0.6
                        }
                        ToolTip.visible: remoteMouse.containsMouse
                        ToolTip.delay: 300
                        ToolTip.text: qsTr("Works with MediaFlo Remote: see and control %1 from your other computers and the MediaFlo Remote phone app. Turn it on in MediaFlo's Settings → Remote access.").arg("Stacks")
                        MouseArea { id: remoteMouse; anchors.fill: parent; hoverEnabled: true }
                    }
                }
                Text {
                    text: qsTr("Your whole library, on the shelf.")
                    color: theme.muted
                    font.pixelSize: 12
                }
            }
            Item { Layout.fillWidth: true }
            ActionButton {
                objectName: "stacksScan"
                visible: root.supported && !root.showSettings
                text: root.scanning ? qsTr("Stop") : root.hasLibrary ? qsTr("Scan again") : qsTr("Scan library")
                iconName: root.scanning ? "stop" : "refresh"
                tip: root.scanning ? qsTr("Stop scanning; the last scan stays as it was")
                    : qsTr("Look through your libraries again for what changed (F5)")
                onClicked: root.scanning ? root.host.cancelAction() : root.scan(false)
            }
            ActionButton {
                objectName: "stacksSettings"
                iconName: "settings"
                primary: root.showSettings
                tip: root.showSettings ? qsTr("Back to the library") : qsTr("Settings")
                Accessible.name: tip
                onClicked: {
                    root.showSettings = !root.showSettings
                    if (root.showSettings) {
                        root.loadCache()
                        root.loadBackups()
                    }
                }
            }
            AboutButton {
                objectName: "stacksAbout"
                license: "MIT"
                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    color: theme.muted
                    font.pixelSize: 12
                    text: qsTr("Shows every show and movie in your libraries with the artwork beside them, and what doesn't add up: episodes there twice, gaps in a season, and stray copies. It only reads your files and never changes them.")
                }
            }
            ActionButton {
                id: sizeButton
                objectName: "windowSizeButton"
                implicitWidth: 30
                implicitHeight: 30
                padding: 0
                leftPadding: 0
                rightPadding: 0
                iconName: root.job.fullScreen || root.job.maximized ? "collapse" : "expand"
                Accessible.name: qsTr("Window size")
                Accessible.role: Accessible.ButtonMenu
                ToolTip.text: Accessible.name
                ToolTip.visible: hovered && !windowMenu.visible
                ToolTip.delay: 500
                onClicked: windowMenu.visible ? windowMenu.close() : windowMenu.open()

                Popup {
                    id: windowMenu
                    objectName: "windowSizeMenu"
                    y: sizeButton.height + 4
                    x: sizeButton.width - width
                    width: 200
                    padding: 6
                    focus: true
                    background: Rectangle {
                        radius: 10 * theme.corner
                        color: theme.panel
                        border.color: theme.border
                    }
                    contentItem: Column {
                        spacing: 2
                        Repeater {
                            model: root.windowSizes
                            delegate: ItemDelegate {
                                id: sizeChoice
                                required property var modelData
                                objectName: "windowSize_" + modelData.value
                                readonly property bool current: root.windowSize === modelData.value
                                width: windowMenu.availableWidth
                                implicitHeight: 32
                                leftPadding: 8
                                rightPadding: 10
                                Accessible.role: Accessible.MenuItem
                                Accessible.name: modelData.label
                                Accessible.checkable: true
                                Accessible.checked: current
                                onClicked: {
                                    windowMenu.close()
                                    root.host.setWindowSize(modelData.value)
                                }
                                contentItem: RowLayout {
                                    spacing: 8
                                    Item {
                                        implicitWidth: 14
                                        implicitHeight: 14
                                        Glyph {
                                            anchors.fill: parent
                                            visible: sizeChoice.current
                                            iconName: "check"
                                        }
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: sizeChoice.modelData.label
                                        color: theme.text
                                        font.pixelSize: 13
                                        font.weight: sizeChoice.current ? Font.DemiBold : Font.Normal
                                    }
                                    Hint {
                                        Layout.fillWidth: false
                                        visible: text !== ""
                                        text: sizeChoice.modelData.shortcut ?? ""
                                    }
                                }
                                background: Rectangle {
                                    radius: 6 * theme.corner
                                    color: sizeChoice.hovered || sizeChoice.visualFocus ? theme.raised : "transparent"
                                }
                            }
                        }
                    }
                }
                contentItem: Item {
                    Glyph {
                        anchors.centerIn: parent
                        width: 14
                        height: 14
                        iconName: sizeButton.iconName
                        ink: sizeButton.ink
                    }
                }
            }
        }

        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: theme.border }

        // While scanning: what it's reading, and how far along.
        Rectangle {
            objectName: "stacksProgress"
            Layout.fillWidth: true
            visible: root.scanning && !root.showSettings
            implicitHeight: progressColumn.implicitHeight + 20
            color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.07)
            ColumnLayout {
                id: progressColumn
                anchors { fill: parent; leftMargin: 16; rightMargin: 16; topMargin: 10; bottomMargin: 10 }
                spacing: 6
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    StatusPill {
                        level: "info"
                        label: root.readingMetadata ? (root.metadataOn ? qsTr("Reading metadata") : qsTr("Reading details")) : root.action.name === "backup" ? qsTr("Backing up")
                            : root.action.name === "restore" ? qsTr("Restoring") : qsTr("Scanning")
                    }
                    Text {
                        objectName: "stacksProgressText"
                        Layout.fillWidth: true
                        text: root.action.text || qsTr("Starting…")
                        color: theme.text
                        font.pixelSize: 12
                        elide: Text.ElideMiddle
                    }
                    Text {
                        visible: root.action.progress >= 0
                        text: qsTr("%1%").arg(Math.round(Math.max(0, root.action.progress) * 100))
                        color: theme.muted
                        font.pixelSize: 12
                        font.features: { "tnum": 1 }
                    }
                }
                MediaProgressBar {
                    Layout.fillWidth: true
                    from: 0
                    to: 1
                    value: Math.max(0, root.action.progress)
                    indeterminate: root.action.progress <= 0
                    Accessible.name: qsTr("Scan progress")
                }
            }
        }

        // When the worker can't answer: what to do about it.
        Rectangle {
            objectName: "workerError"
            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            Layout.topMargin: 12
            visible: root.workerError !== ""
            implicitHeight: workerErrorRow.implicitHeight + 24
            radius: 12 * theme.corner
            color: Qt.rgba(theme.bad.r, theme.bad.g, theme.bad.b, 0.08)
            border.color: Qt.rgba(theme.bad.r, theme.bad.g, theme.bad.b, 0.4)
            RowLayout {
                id: workerErrorRow
                anchors { fill: parent; margins: 12 }
                spacing: 10
                Glyph {
                    Layout.preferredWidth: 16
                    Layout.preferredHeight: 16
                    Layout.alignment: Qt.AlignTop
                    iconName: "warning"
                    ink: theme.bad
                }
                Text {
                    Layout.fillWidth: true
                    text: root.workerError
                    color: theme.text
                    font.pixelSize: 13
                    wrapMode: Text.WordWrap
                }
            }
        }

        // The first time Stacks opens: whether to read metadata after the file scan.
        Rectangle {
            objectName: "metadataChoice"
            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            Layout.topMargin: 12
            visible: root.supported && root.metadataMode === "" && !root.showSettings && root.openKey === ""
            implicitHeight: choiceColumn.implicitHeight + 28
            radius: 12 * theme.corner
            color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.07)
            border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.35)
            ColumnLayout {
                id: choiceColumn
                anchors { fill: parent; margins: 14 }
                spacing: 8
                Text {
                    text: qsTr("Read each video's metadata too?")
                    color: theme.text
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                }
                Text {
                    Layout.fillWidth: true
                    text: qsTr("After the file scan, Stacks can read the tags inside each video and its .nfo files, show what they say, and flag titles missing fields MediaFlo fills in, with how much is missing. The first time takes a while over a network; after that, only changed files are read. You can change this, and choose which libraries, in settings.")
                    color: theme.muted
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 8
                    Repeater {
                        model: root.metadataModes
                        delegate: ActionButton {
                            required property var modelData
                            required property int index
                            objectName: "metadataChoice_" + modelData.value
                            text: modelData.value === "off" ? qsTr("Not now") : modelData.label
                            primary: index === 0
                            onClicked: root.chooseMetadata(modelData.value)
                        }
                    }
                }
            }
        }

        // Settings, in place of the library while open.
        Flickable {
            id: settingsView
            objectName: "stacksSettingsView"
            visible: root.showSettings
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            contentWidth: width
            contentHeight: settingsColumn.implicitHeight + 32
            ScrollBar.vertical: MediaScrollBar {}
            FastWheel { flickable: settingsView }

            ColumnLayout {
                id: settingsColumn
                x: 16
                y: 16
                width: Math.min(settingsView.width - 32, 820)
                spacing: 12

                ActionButton {
                    text: qsTr("Back to the library")
                    iconName: "undo"
                    onClicked: root.showSettings = false
                }

                Card {
                    objectName: "librariesCard"
                    Layout.fillWidth: true
                    title: qsTr("Libraries")
                    description: root.library.server
                        ? qsTr("Stacks reads the libraries %1 reports, with their folders as this computer sees them. Choose the media server in MediaFlo's Settings → Saving files.").arg(root.library.server)
                        : qsTr("Stacks reads the libraries of the media server chosen in MediaFlo's Settings → Saving files. With none chosen, it reads MediaFlo's save location and the folders below.")
                    Repeater {
                        model: root.libraries
                        delegate: RowLayout {
                            id: libraryRow
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 10
                            Glyph {
                                Layout.preferredWidth: 16
                                Layout.preferredHeight: 16
                                iconName: libraryRow.modelData.kind === "shows" ? "tv" : libraryRow.modelData.kind === "movies" ? "video" : "folder"
                                ink: theme.muted
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1
                                Text {
                                    text: libraryRow.modelData.name + "  ·  " + libraryRow.modelData.source
                                    color: theme.text
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                }
                                Hint {
                                    Layout.fillWidth: true
                                    visible: libraryRow.modelData.paths.length > 0
                                    text: libraryRow.modelData.paths.join(", ")
                                    elide: Text.ElideMiddle
                                    wrapMode: Text.NoWrap
                                }
                                Hint {
                                    objectName: "libraryMissing"
                                    Layout.fillWidth: true
                                    visible: (libraryRow.modelData.missing || []).length > 0
                                    color: theme.orange
                                    text: qsTr("%1 keeps this library in %2, which this computer can't open. Mount it here, or choose where the media server's folders are below.")
                                        .arg(libraryRow.modelData.source || qsTr("The media server")).arg((libraryRow.modelData.missing || []).join(", "))
                                }
                            }
                        }
                    }
                    Hint {
                        Layout.fillWidth: true
                        visible: !!root.library.serverError
                        color: theme.orange
                        text: qsTr("The media server's libraries couldn't be read: %1").arg(root.library.serverError || "")
                    }
                    GroupHeading {
                        Layout.topMargin: 6
                        visible: !!root.library.server || !!root.saved.mediaFolder
                        text: qsTr("The media server's folders on this computer")
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        visible: !!root.library.server || !!root.saved.mediaFolder
                        spacing: 8
                        Text {
                            objectName: "mediaFolder"
                            Layout.fillWidth: true
                            text: root.saved.mediaFolder || qsTr("Where the media server keeps them")
                            color: root.saved.mediaFolder ? theme.text : theme.muted
                            font.pixelSize: 13
                            elide: Text.ElideMiddle
                        }
                        ActionButton {
                            objectName: "chooseMediaFolder"
                            text: qsTr("Choose…")
                            iconName: "folder"
                            enabled: typeof root.host?.chooseFolder === "function"
                            onClicked: {
                                const folder = root.host.chooseFolder(qsTr("Choose where the media server's folders are on this computer"), root.saved.mediaFolder || "")
                                if (folder && folder !== root.saved.mediaFolder) {
                                    root.save({ mediaFolder: folder })
                                    Qt.callLater(root.scan, false)
                                }
                            }
                        }
                        ActionButton {
                            iconName: "remove"
                            visible: !!root.saved.mediaFolder
                            tip: qsTr("Read the libraries where the media server says they are")
                            onClicked: {
                                root.save({ mediaFolder: "" })
                                Qt.callLater(root.scan, false)
                            }
                        }
                    }
                    Hint {
                        Layout.fillWidth: true
                        visible: !!root.library.server || !!root.saved.mediaFolder
                        text: qsTr("When this computer reaches the libraries in another place, such as a NAS share mounted at /mnt/nas/video, choose that folder. Stacks finds each library's folders under it by their names.")
                    }
                    FormSwitch {
                        objectName: "useSaveLocation"
                        Layout.fillWidth: true
                        text: qsTr("Read MediaFlo's save location too")
                        checked: root.saved.useSaveLocation !== false
                        onToggled: root.save({ useSaveLocation: checked })
                    }
                    Hint {
                        Layout.fillWidth: true
                        text: qsTr("Only when the media server's libraries don't already hold it.")
                    }
                    GroupHeading {
                        Layout.topMargin: 6
                        text: qsTr("Other folders")
                    }
                    Repeater {
                        model: root.saved.folders || []
                        delegate: RowLayout {
                            id: folderRow
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            Text {
                                Layout.fillWidth: true
                                text: folderRow.modelData
                                color: theme.text
                                font.pixelSize: 13
                                elide: Text.ElideMiddle
                            }
                            ActionButton {
                                iconName: "remove"
                                tip: qsTr("Stop reading %1").arg(folderRow.modelData)
                                onClicked: {
                                    const kept = (root.saved.folders || []).slice()
                                    kept.splice(folderRow.index, 1)
                                    root.save({ folders: kept })
                                }
                            }
                        }
                    }
                    ActionButton {
                        objectName: "addFolder"
                        text: qsTr("Add folder…")
                        iconName: "add"
                        enabled: typeof root.host?.chooseFolder === "function"
                        onClicked: {
                            const folder = root.host.chooseFolder(qsTr("Choose a library folder"), "")
                            if (folder && (root.saved.folders || []).indexOf(folder) < 0)
                                root.save({ folders: (root.saved.folders || []).concat([folder]) })
                        }
                    }
                }

                Card {
                    Layout.fillWidth: true
                    title: qsTr("Scanning")
                    description: qsTr("Stacks reads only names, folders, and artwork files, and keeps what it found, so it opens at once. A scan again reads only the folders that changed.")
                    FormSwitch {
                        objectName: "autoScan"
                        Layout.fillWidth: true
                        text: qsTr("Scan again when Stacks opens, once the last scan is a day old")
                        checked: root.saved.autoScan !== false
                        onToggled: root.save({ autoScan: checked })
                    }
                    FormSwitch {
                        objectName: "flagQualities"
                        Layout.fillWidth: true
                        text: qsTr("Flag movies and episodes kept in more than one quality")
                        checked: root.flagQualities
                        onToggled: root.save({ flagQualities: checked })
                    }
                    Hint {
                        Layout.fillWidth: true
                        text: qsTr("Such as a 4K and a 1080p copy, told apart by labels like 2160p, 4K, 1080p, 720p, or SD in their names. Turn this off if you keep versions on purpose; true duplicates are still flagged.")
                    }
                    FormSwitch {
                        objectName: "mediaDetails"
                        Layout.fillWidth: true
                        text: qsTr("Read video, audio, and subtitle details")
                        checked: root.detailsOn
                        onToggled: {
                            root.save({ mediaDetails: checked })
                            if (checked && root.metadataMode !== "")
                                Qt.callLater(root.readMetadata, false)
                        }
                    }
                    Hint {
                        Layout.fillWidth: true
                        text: qsTr("After the file scan: each video's codec, resolution, HDR, audio formats and languages, and its subtitles, inside it or in files beside it, for the filters above the posters.")
                    }
                    Labeled {
                        Layout.fillWidth: true
                        Layout.topMargin: 4
                        label: qsTr("After the file scan, read metadata from")
                        FormSelect {
                            objectName: "metadataMode"
                            Layout.fillWidth: true
                            textRole: "label"
                            valueRole: "value"
                            model: root.metadataModes
                            currentIndex: Math.max(0, model.findIndex(option => option.value === (root.metadataMode || "off")))
                            Accessible.name: qsTr("After the file scan, read metadata from")
                            onActivated: root.chooseMetadata(currentValue)
                        }
                    }
                    GroupHeading {
                        Layout.topMargin: 6
                        visible: (root.metadataOn || root.detailsOn) && root.libraries.length > 0
                        text: qsTr("Libraries to read metadata and details for")
                    }
                    // One row for each library: whether its metadata is read, how much is there, and reading it now.
                    Repeater {
                        model: root.metadataOn || root.detailsOn ? root.libraries : []
                        delegate: RowLayout {
                            id: metadataRow
                            required property var modelData
                            required property int index
                            readonly property var stats: root.libraryMetadata[modelData.id] ?? ({ titles: 0, read: 0, filled: 0, details: 0 })
                            readonly property bool chosen: root.readsMetadata(modelData.id)
                            objectName: "metadataLibrary_" + index
                            Layout.fillWidth: true
                            spacing: 12
                            FormSwitch {
                                objectName: "metadataLibrarySwitch_" + metadataRow.index
                                Layout.fillWidth: true
                                text: metadataRow.modelData.source && metadataRow.modelData.source !== "Stacks"
                                    ? qsTr("%1 · %2").arg(metadataRow.modelData.name).arg(metadataRow.modelData.source) : metadataRow.modelData.name
                                checked: metadataRow.chosen
                                enabled: (metadataRow.modelData.paths || []).length > 0
                                onToggled: root.setLibraryMetadata(metadataRow.modelData.id, checked)
                            }
                            Text {
                                Layout.preferredWidth: 90
                                text: root.count(metadataRow.stats.titles, qsTr("%1 title"), qsTr("%1 titles"))
                                color: theme.muted
                                font.pixelSize: 12
                                horizontalAlignment: Text.AlignRight
                            }
                            Text {
                                objectName: "metadataLibraryStatus_" + metadataRow.index
                                Layout.preferredWidth: 190
                                text: !metadataRow.chosen ? qsTr("Not read")
                                    : root.metadataOn && metadataRow.stats.read > 0
                                        ? qsTr("%1% of MediaFlo's fields filled").arg(Math.round(metadataRow.stats.filled / metadataRow.stats.read))
                                    : !root.metadataOn && metadataRow.stats.details > 0
                                        ? root.count(metadataRow.stats.details, qsTr("Details of %1 title"), qsTr("Details of %1 titles"))
                                    : qsTr("Not read yet")
                                color: metadataRow.chosen && (metadataRow.stats.read > 0 || metadataRow.stats.details > 0) ? theme.text : theme.muted
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                            ActionButton {
                                objectName: "readLibraryMetadata_" + metadataRow.index
                                text: qsTr("Read now")
                                iconName: "refresh"
                                enabled: metadataRow.chosen && !root.scanning && metadataRow.stats.titles > 0
                                tip: qsTr("Read the metadata of %1 now").arg(metadataRow.modelData.name)
                                onClicked: root.readMetadata(false, metadataRow.modelData.id)
                            }
                        }
                    }
                    ActionButton {
                        objectName: "readAllMetadata"
                        visible: (root.metadataOn || root.detailsOn) && root.libraries.length > 1
                        text: qsTr("Read the chosen libraries now")
                        iconName: "refresh"
                        enabled: !root.scanning && (root.metadataLibraries === null || root.metadataLibraries.length > 0)
                        onClicked: root.readMetadata(false)
                    }
                    Hint {
                        Layout.fillWidth: true
                        text: qsTr("Titles missing any of the fields MediaFlo fills in from TMDB are flagged, with how much is missing: for movies, title, release date, description, genres, content rating, viewer score, directors, producers, cast, and studios; episodes also have their series, season, episode, and network.")
                    }
                    FormSwitch {
                        objectName: "flagParts"
                        Layout.fillWidth: true
                        text: qsTr("Flag movies and episodes split into parts")
                        checked: root.flagParts
                        onToggled: root.save({ flagParts: checked })
                    }
                    Hint {
                        Layout.fillWidth: true
                        text: qsTr("Files named for their part, such as Movie - pt1.mkv and Movie - pt2.mkv, or cd1, disc1, and part1. Either way they're one title, not copies.")
                    }
                    FormSwitch {
                        objectName: "embeddedArt"
                        Layout.fillWidth: true
                        text: qsTr("Use covers inside MP4 and MKV files when a movie has no poster beside it")
                        checked: root.saved.embedded !== false
                        onToggled: root.save({ embedded: checked })
                    }
                    ActionButton {
                        objectName: "fullScan"
                        text: qsTr("Read everything again")
                        iconName: "refresh"
                        enabled: root.supported && !root.scanning
                        tip: qsTr("Read every folder and artwork file again, not just those that changed")
                        onClicked: {
                            root.showSettings = false
                            root.scan(true)
                        }
                    }
                }

                Card {
                    objectName: "cacheCard"
                    Layout.fillWidth: true
                    title: qsTr("Cache")
                    description: qsTr("The library Stacks found and small copies of its artwork, kept in MediaFlo's app data. Your own files are never touched.")
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        Glyph {
                            Layout.preferredWidth: 16
                            Layout.preferredHeight: 16
                            iconName: "image"
                            ink: theme.muted
                        }
                        Text {
                            objectName: "cacheSize"
                            Layout.fillWidth: true
                            text: root.cache.unknown ? qsTr("Can't tell how much space it takes")
                                : root.cache.bytes < 0 ? qsTr("Working out how much space it takes…")
                                : root.cache.files === 0 ? qsTr("Empty")
                                : qsTr("%1 · %2").arg(root.bytes(root.cache.bytes))
                                    .arg(root.count(root.cache.files, qsTr("%1 file"), qsTr("%1 files")))
                            color: theme.text
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }
                        ActionButton {
                            objectName: "clearCache"
                            visible: !root.confirmClear
                            text: qsTr("Clear cache…")
                            iconName: "trash"
                            enabled: root.cache.files > 0 && !root.scanning
                            onClicked: root.confirmClear = true
                        }
                    }
                    Hint {
                        Layout.fillWidth: true
                        visible: root.hasLibrary
                        text: qsTr("Last scanned %1.").arg(root.whenText(root.library.scanned))
                    }
                    RowLayout {
                        objectName: "clearCacheConfirm"
                        Layout.fillWidth: true
                        visible: root.confirmClear
                        spacing: 8
                        Hint {
                            Layout.fillWidth: true
                            text: qsTr("Clear the cache? Stacks forgets the library and its artwork copies, and the next scan reads everything again.")
                        }
                        ActionButton {
                            text: qsTr("Cancel")
                            onClicked: root.confirmClear = false
                        }
                        ActionButton {
                            objectName: "clearCacheNow"
                            text: qsTr("Clear cache")
                            danger: true
                            onClicked: root.clearCache()
                        }
                    }
                }

                Card {
                    objectName: "postersCard"
                    Layout.fillWidth: true
                    title: qsTr("Posters")
                    description: qsTr("What each poster shows in its corners.")
                    FormSwitch {
                        objectName: "issueBadges"
                        Layout.fillWidth: true
                        text: qsTr("Show the warning badge on posters with something to look at")
                        checked: root.issueBadges
                        onToggled: root.save({ issueBadges: checked })
                    }
                    Hint {
                        Layout.fillWidth: true
                        text: qsTr("Turned off, Needs a look still lists them. With metadata read, the ring in the other corner shows how much of MediaFlo's fields each title has: green when all of them, then yellow, orange, and red.")
                    }
                }

                Card {
                    objectName: "backupsCard"
                    Layout.fillWidth: true
                    title: qsTr("Backups")
                    description: qsTr("Copies of the library Stacks found, with its metadata, kept beside it in MediaFlo's app data. Clearing the cache keeps them.")
                    FormSwitch {
                        objectName: "backupsOn"
                        Layout.fillWidth: true
                        text: qsTr("Back up the library before each scan")
                        checked: root.backupsOn
                        onToggled: root.save({ backups: checked })
                    }
                    Hint {
                        Layout.fillWidth: true
                        text: qsTr("At most once an hour. A scan that finds a library empty, as when a NAS isn't there, can be undone by restoring the backup made before it.")
                    }
                    Labeled {
                        Layout.fillWidth: true
                        label: qsTr("Keep")
                        FormSelect {
                            objectName: "backupKeep"
                            Layout.fillWidth: true
                            textRole: "label"
                            valueRole: "value"
                            model: root.backupKeeps
                            currentIndex: Math.max(0, model.findIndex(option => option.value === root.backupKeep))
                            Accessible.name: qsTr("Keep backups")
                            onActivated: root.save({ backupKeep: currentValue })
                        }
                    }
                    GroupHeading {
                        Layout.topMargin: 6
                        text: (root.backups.backups || []).length
                            ? qsTr("%1 · %2").arg(root.count(root.backups.backups.length, qsTr("%1 backup"), qsTr("%1 backups"))).arg(root.bytes(root.backups.bytes || 0))
                            : qsTr("No backups yet")
                    }
                    // Each backup, newest first, with what it holds, and putting it back.
                    Repeater {
                        model: root.backups.backups || []
                        delegate: ColumnLayout {
                            id: backupRow
                            required property var modelData
                            required property int index
                            objectName: "backup_" + index
                            Layout.fillWidth: true
                            spacing: 6
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 10
                                Glyph {
                                    Layout.preferredWidth: 16
                                    Layout.preferredHeight: 16
                                    iconName: "file"
                                    ink: theme.muted
                                }
                                Text {
                                    Layout.preferredWidth: 190
                                    text: Qt.formatDateTime(new Date(backupRow.modelData.time * 1000), Locale.ShortFormat)
                                    color: theme.text
                                    font.pixelSize: 13
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: backupRow.modelData.shows < 0 ? qsTr("Can't be read")
                                        : [root.count(backupRow.modelData.shows, qsTr("%1 show"), qsTr("%1 shows")),
                                           root.count(backupRow.modelData.movies, qsTr("%1 movie"), qsTr("%1 movies")),
                                           root.bytes(backupRow.modelData.bytes)].join("  ·  ")
                                    color: theme.muted
                                    font.pixelSize: 12
                                    elide: Text.ElideRight
                                }
                                ActionButton {
                                    objectName: "restoreBackup_" + backupRow.index
                                    text: qsTr("Restore…")
                                    iconName: "undo"
                                    enabled: !root.scanning && backupRow.modelData.shows >= 0
                                    onClicked: root.confirmRestore = backupRow.modelData.name
                                }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                Layout.leftMargin: 26
                                visible: root.confirmRestore === backupRow.modelData.name
                                spacing: 8
                                Text {
                                    Layout.fillWidth: true
                                    text: qsTr("Put this backup in place of the library? The library as it is now is backed up first, so this can be undone.")
                                    color: theme.text
                                    font.pixelSize: 12
                                    wrapMode: Text.WordWrap
                                }
                                ActionButton {
                                    text: qsTr("Cancel")
                                    onClicked: root.confirmRestore = ""
                                }
                                ActionButton {
                                    objectName: "restoreBackupNow_" + backupRow.index
                                    text: qsTr("Restore")
                                    primary: true
                                    onClicked: root.restoreBackup(backupRow.modelData.name)
                                }
                            }
                        }
                    }
                    ActionButton {
                        objectName: "backUpNow"
                        text: qsTr("Back up now")
                        iconName: "history"
                        enabled: !root.scanning && root.hasLibrary
                        onClicked: root.backUpNow()
                    }
                }

                Card {
                    visible: !!root.job.app && root.job.app.supported === true
                    Layout.fillWidth: true
                    title: qsTr("Open as an app")
                    description: qsTr("Add Stacks to your app launcher to open it on its own, without the MediaFlo window. MediaFlo waits in the system tray meanwhile.")
                    FormSwitch {
                        objectName: "stacksApp"
                        Layout.fillWidth: true
                        text: qsTr("Stacks in the app launcher")
                        checked: !!root.job.app && root.job.app.added === true
                        onToggled: {
                            appProblem.text = root.host.setAppLauncher(checked)
                            checked = Qt.binding(() => !!root.job.app && root.job.app.added === true)
                        }
                    }
                    Hint {
                        id: appProblem
                        visible: text !== ""
                        color: theme.orange
                    }
                }
            }
        }

        // Older MediaFlo: no worker.
        EmptyState {
            visible: !root.showSettings && !root.supported
            Layout.fillWidth: true
            Layout.fillHeight: true
            iconName: "warning"
            title: qsTr("Stacks needs a newer MediaFlo")
            hint: qsTr("Update MediaFlo to 1.19.4 or later to read your library.")
        }

        // Nothing scanned yet.
        EmptyState {
            objectName: "stacksEmpty"
            visible: !root.showSettings && root.supported && !root.hasLibrary
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.margins: 16
            iconName: "video"
            busy: root.scanning
            title: root.scanning ? qsTr("Reading your library…") : qsTr("Nothing on the shelf yet")
            hint: root.scanning ? qsTr("Posters appear once the first scan is done. Later scans read only what changed.")
                : qsTr("Stacks reads your media server's libraries, or MediaFlo's save location. Choose either in MediaFlo's Settings, or add a folder in Stacks' settings.")
            ActionButton {
                visible: !root.scanning
                text: qsTr("Scan library")
                iconName: "refresh"
                primary: true
                onClicked: root.scan(false)
            }
            ActionButton {
                visible: !root.scanning
                text: qsTr("Settings")
                iconName: "settings"
                onClicked: root.showSettings = true
            }
        }

        // The library: tabs, filters, and the posters or the list of problems.
        ColumnLayout {
            visible: !root.showSettings && root.supported && root.hasLibrary && root.openKey === ""
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            TabStrip {
                objectName: "stacksTabs"
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                Layout.topMargin: 8
                model: [{ text: qsTr("Movies"), count: root.movies.length },
                        { text: qsTr("Shows"), count: root.shows.length },
                        { text: qsTr("Needs a look"), count: root.problems.length, level: root.problems.length ? "warning" : "good" }]
                currentIndex: root.page
                onActivated: index => root.page = index
            }

            // Filters: the library, the collection, a search, and the order, on a panel so the fields stand out.
            Rectangle {
                objectName: "stacksFilters"
                Layout.fillWidth: true
                Layout.margins: 16
                Layout.topMargin: 12
                Layout.bottomMargin: 12
                implicitHeight: filterColumn.implicitHeight + 24
                radius: 12 * theme.corner
                color: theme.panel
                border.color: theme.border
                ColumnLayout {
                    id: filterColumn
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
                    spacing: 10
                // The filters in one line, or, in a narrow window, wrapped onto two; the lists shrink before they wrap.
                GridLayout {
                    id: filterRow
                    Layout.fillWidth: true
                    readonly property bool narrow: width < 780
                    // Advanced and Clear drop their labels when the line is short of room.
                    readonly property bool compact: width < 1100
                    columns: narrow ? 3 : 4
                    columnSpacing: 12
                    rowSpacing: 10
                    Labeled {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 240
                        Layout.minimumWidth: 120
                        Layout.maximumWidth: 260
                        label: qsTr("Library")
                        FormSelect {
                            objectName: "libraryFilter"
                            Layout.fillWidth: true
                            textRole: "label"
                            valueRole: "value"
                            // Libraries this computer can't open have nothing to show, so they aren't offered.
                            model: [{ label: qsTr("All libraries"), value: "" }].concat(root.libraries.filter(entry => (entry.paths || []).length > 0).map(entry => ({
                                label: entry.source && entry.source !== "Stacks" ? qsTr("%1 · %2").arg(entry.name).arg(entry.source) : entry.name,
                                value: entry.id })))
                            currentIndex: Math.max(0, model.findIndex(option => option.value === root.libraryFilter))
                            Accessible.name: qsTr("Library")
                            onActivated: {
                                root.libraryFilter = currentValue
                                root.save({ libraryFilter: currentValue })
                            }
                        }
                    }
                    Labeled {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 210
                        Layout.minimumWidth: 120
                        Layout.maximumWidth: 230
                        visible: root.collections.length > 0
                        label: qsTr("Collection")
                        FormSelect {
                            objectName: "collectionFilter"
                            Layout.fillWidth: true
                            textRole: "label"
                            valueRole: "value"
                            model: [{ label: qsTr("All collections"), value: "*" }, { label: qsTr("Not in a collection"), value: "" }]
                                .concat(root.collections.map(name => ({ label: name, value: name })))
                            currentIndex: Math.max(0, model.findIndex(option => option.value === root.collectionFilter))
                            Accessible.name: qsTr("Collection")
                            onActivated: {
                                root.collectionFilter = currentValue
                                root.save({ collectionFilter: currentValue })
                            }
                        }
                    }
                    Labeled {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 260
                        Layout.minimumWidth: 120
                        label: qsTr("Search")
                        FormTextField {
                            id: searchField
                            objectName: "stacksSearch"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 100
                            placeholderText: qsTr("Titles or years…")
                            text: root.search
                            onTextChanged: root.search = text
                            Accessible.name: qsTr("Search titles")
                        }
                    }
                    // The order and the buttons stay together, on the second line in a narrow window.
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.columnSpan: filterRow.narrow ? 3 : 1
                        Layout.alignment: Qt.AlignBottom
                        spacing: 12
                        Labeled {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 180
                            Layout.minimumWidth: 120
                            Layout.maximumWidth: 200
                            visible: root.page !== 2
                            label: qsTr("Sort")
                            FormSelect {
                                objectName: "sortBy"
                                Layout.fillWidth: true
                                textRole: "label"
                                valueRole: "value"
                                model: [{ label: qsTr("Title A–Z"), value: "title" }, { label: qsTr("Recently added"), value: "added" },
                                        { label: qsTr("Newest first"), value: "year" }, { label: qsTr("Largest first"), value: "size" },
                                        { label: qsTr("Highest resolution first"), value: "resolution" }]
                                currentIndex: Math.max(0, model.findIndex(option => option.value === root.sortBy))
                                Accessible.name: qsTr("Sort")
                                onActivated: {
                                    root.sortBy = currentValue
                                    root.save({ sortBy: currentValue })
                                }
                            }
                        }
                        ActionButton {
                            objectName: "advancedFilters"
                            Layout.alignment: Qt.AlignBottom
                            visible: root.hasLibrary
                            text: filterRow.compact ? (root.detailsFilterCount && !root.advancedFilters ? String(root.detailsFilterCount) : "")
                                : root.detailsFilterCount && !root.advancedFilters ? qsTr("Advanced (%1)").arg(root.detailsFilterCount) : qsTr("Advanced")
                            Accessible.name: qsTr("Advanced")
                            iconName: root.advancedFilters ? "up" : "down"
                            primary: root.detailsFilterCount > 0 && !root.advancedFilters
                            tip: root.advancedFilters ? qsTr("Hide the advanced filters and the export")
                                : root.detailsOn && root.detailsChoices.any ? qsTr("Filter by resolution, video, HDR, audio, audio language, and subtitles, or export what's shown as a CSV file")
                                : qsTr("Export what this tab shows as a CSV file")
                            onClicked: {
                                root.advancedFilters = !root.advancedFilters
                                root.save({ advancedFilters: root.advancedFilters })
                            }
                        }
                        ActionButton {
                            objectName: "clearFilters"
                            Layout.alignment: Qt.AlignBottom
                            visible: root.libraryFilter !== "" || root.collectionFilter !== "*" || root.search !== "" || root.detailsFiltered
                            text: filterRow.compact ? "" : qsTr("Clear")
                            Accessible.name: qsTr("Clear")
                            iconName: "clear"
                            tip: qsTr("Show every library and collection again")
                            onClicked: {
                                root.libraryFilter = ""
                                root.collectionFilter = "*"
                                root.search = ""
                                root.resolutionFilter = root.videoCodecFilter = root.hdrFilter = ""
                                root.audioFilter = root.audioLanguageFilter = root.subtitleFilter = ""
                                root.save({ libraryFilter: "", collectionFilter: "*", resolutionFilter: "", videoCodecFilter: "", hdrFilter: "",
                                            audioFilter: "", audioLanguageFilter: "", subtitleFilter: "" })
                            }
                        }
                        Item {
                            visible: filterRow.narrow
                            Layout.fillWidth: true
                        }
                    }
                }
                // The details filters: what the videos are, once their details are read.
                GridLayout {
                    id: detailsRow
                    objectName: "detailsFilters"
                    Layout.fillWidth: true
                    visible: root.detailsOn && root.detailsChoices.any && root.advancedFilters
                    columns: width >= 900 ? 6 : width >= 480 ? 3 : 2
                    columnSpacing: 12
                    rowSpacing: 10
                    Repeater {
                        model: [
                            { name: "resolutionFilter", label: qsTr("Resolution"), choices: root.detailsChoices.resolutions.map(value => ({ label: root.qualityName(value), value: value })) },
                            { name: "videoCodecFilter", label: qsTr("Video"), choices: root.detailsChoices.videoCodecs.map(value => ({ label: value, value: value })) },
                            { name: "hdrFilter", label: qsTr("HDR"), choices: [{ label: qsTr("No HDR"), value: "none" }].concat(root.detailsChoices.hdr.map(value => ({ label: value, value: value }))) },
                            { name: "audioFilter", label: qsTr("Audio"), choices: root.detailsChoices.audioCodecs.map(value => ({ label: value, value: value })) },
                            { name: "audioLanguageFilter", label: qsTr("Audio language"), choices: root.detailsChoices.audioLanguages.map(value => ({ label: value, value: value })) },
                            { name: "subtitleFilter", label: qsTr("Subtitles"), choices: [{ label: qsTr("No subtitles"), value: "none" }, { label: qsTr("Subtitle files beside the video"), value: "sidecar" }]
                                .concat(root.detailsChoices.subtitleLanguages.map(value => ({ label: value, value: value }))) }
                        ]
                        delegate: Labeled {
                            id: detailFilter
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            label: modelData.label
                            FormSelect {
                                objectName: detailFilter.modelData.name
                                Layout.fillWidth: true
                                textRole: "label"
                                valueRole: "value"
                                model: [{ label: qsTr("Any"), value: "" }].concat(detailFilter.modelData.choices)
                                currentIndex: Math.max(0, model.findIndex(option => option.value === root[detailFilter.modelData.name]))
                                Accessible.name: detailFilter.modelData.label
                                onActivated: {
                                    root[detailFilter.modelData.name] = currentValue
                                    root.saveFilter(detailFilter.modelData.name, currentValue)
                                }
                            }
                        }
                    }
                }
                // Under Advanced: saving what's shown.
                RowLayout {
                    Layout.fillWidth: true
                    visible: root.advancedFilters
                    spacing: 8
                    Hint {
                        Layout.fillWidth: true
                        text: qsTr("The export holds what this tab shows, with every filter above.")
                    }
                    ActionButton {
                        objectName: "exportCsv"
                        text: qsTr("Export to CSV…")
                        iconName: "export"
                        enabled: root.hasLibrary && (root.page === 2 ? root.problemsShown.length : root.shown.length) > 0
                        tip: qsTr("Save the titles or problems this tab shows as a spreadsheet file")
                        onClicked: root.exportCsv()
                    }
                }
                }
            }

            // The poster wall.
            GridView {
                id: wall
                objectName: "posterWall"
                visible: root.page !== 2
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: 16
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                readonly property int columns: Math.max(2, Math.floor((width - 4) / 172))
                cellWidth: Math.floor((width - 4) / columns)
                cellHeight: cellWidth * 1.5 + 58
                // By count, with each tile reading its title from the list: a list of titles as the model is copied
                // whole each time a filter changes, which takes seconds with a large library.
                model: root.shown.length
                ScrollBar.vertical: MediaScrollBar {}
                FastWheel { flickable: wall }
                delegate: Item {
                    id: tile
                    required property int index
                    readonly property var modelData: root.shown[index] ?? ({ title: "", key: "" })
                    width: wall.cellWidth
                    height: wall.cellHeight
                    Accessible.role: Accessible.Button
                    Accessible.name: tile.modelData.title + (tile.modelData.year ? " (" + tile.modelData.year + ")" : "")
                    Accessible.onPressAction: root.openKey = tile.modelData.key

                    // A soft shadow that deepens as the poster lifts under the pointer.
                    Rectangle {
                        x: tilePoster.x + 2
                        y: tilePoster.y + (tileMouse.containsMouse ? 8 : 4)
                        width: tilePoster.width - 4
                        height: tilePoster.height - 2
                        radius: tilePoster.radius
                        color: "black"
                        opacity: tileMouse.containsMouse ? (theme.dark ? 0.55 : 0.28) : (theme.dark ? 0.35 : 0.14)
                        Behavior on opacity { NumberAnimation { duration: 140 } }
                        Behavior on y { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    }
                    Poster {
                        id: tilePoster
                        x: 0
                        y: tileMouse.containsMouse ? -4 : 0
                        width: tile.width - 14
                        height: width * 1.5
                        source: tile.modelData.poster
                        title: tile.modelData.title
                        border.width: tileMouse.containsMouse ? 2 : 0
                        border.color: theme.accent
                        Behavior on y { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                        CountBadge {
                            objectName: "issueBadge"
                            anchors { top: parent.top; right: parent.right; margins: 6 }
                            visible: root.issueBadges && root.issuesOf(tile.modelData).length > 0
                            text: String(root.issuesOf(tile.modelData).length)
                        }
                        // Made only for posters that show it: each ring is a canvas of its own.
                        Loader {
                            anchors { top: parent.top; left: parent.left; margins: 5 }
                            active: root.metadataFor(tile.modelData) && !!tile.modelData.metadata
                            sourceComponent: PercentRing {
                                objectName: "metadataRing"
                                percent: 100 - (tile.modelData.metadata?.percent ?? 100)
                                HoverHandler { id: ringHover }
                                ToolTip.visible: ringHover.hovered
                                ToolTip.delay: 300
                                ToolTip.text: qsTr("%1% of MediaFlo's fields filled").arg(percent)
                            }
                        }
                        Rectangle {
                            objectName: "qualityBadge"
                            readonly property var tech: tile.modelData.tech ?? null
                            anchors { right: parent.right; bottom: parent.bottom; margins: 6 }
                            visible: root.detailsOn && !!tech && (tech.resolutions || []).length > 0
                            implicitWidth: qualityLabel.implicitWidth + 10
                            implicitHeight: 18
                            radius: 5
                            color: Qt.rgba(0, 0, 0, 0.62)
                            Text {
                                id: qualityLabel
                                anchors.centerIn: parent
                                text: !parent.tech ? "" : [root.qualityName((parent.tech.resolutions || [])[0] || ""),
                                       (parent.tech.hdr || []).length ? (parent.tech.hdr.indexOf("Dolby Vision") >= 0 ? qsTr("DV") : qsTr("HDR")) : ""]
                                       .filter(value => value).join(" ")
                                color: "white"
                                font.pixelSize: 10
                                font.weight: Font.Bold
                            }
                        }
                        Rectangle {
                            anchors { left: parent.left; bottom: parent.bottom; margins: 6 }
                            visible: !!tile.modelData.collection
                            implicitWidth: collectionText.implicitWidth + 10
                            implicitHeight: 18
                            radius: 9
                            color: Qt.rgba(0, 0, 0, 0.55)
                            Text {
                                id: collectionText
                                anchors.centerIn: parent
                                text: tile.modelData.collection
                                color: "white"
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                    Text {
                        anchors { top: tilePoster.bottom; topMargin: 7; left: parent.left; right: parent.right; rightMargin: 14 }
                        text: tile.modelData.title
                        color: theme.text
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Text {
                        anchors { top: tilePoster.bottom; topMargin: 25; left: parent.left; right: parent.right; rightMargin: 14 }
                        text: root.subtitle(tile.modelData)
                        color: theme.muted
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }
                    MouseArea {
                        id: tileMouse
                        anchors.fill: parent
                        anchors.rightMargin: 14
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openKey = tile.modelData.key
                    }
                }
                EmptyState {
                    anchors.fill: parent
                    visible: wall.count === 0
                    iconName: "search"
                    title: root.page === 0 ? qsTr("No movies here") : qsTr("No shows here")
                    hint: qsTr("Try another library or collection, or clear the search.")
                }
            }

            // Needs a look's kinds of problem, to show one at a time.
            Flow {
                objectName: "problemKinds"
                visible: root.page === 2 && root.problemKinds.length > 1
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                Layout.bottomMargin: 10
                spacing: 6
                Repeater {
                    model: [{ kind: "", count: root.problems.length }].concat(root.problemKinds)
                    delegate: Rectangle {
                        id: kindChip
                        required property var modelData
                        readonly property bool chosen: root.issueKind === modelData.kind
                        objectName: "problemKind_" + (modelData.kind || "all")
                        implicitWidth: kindRow.implicitWidth + 20
                        implicitHeight: 28
                        radius: 14
                        color: chosen ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.16) : kindHover.hovered ? theme.raised : theme.panel
                        border.color: chosen ? theme.accent : theme.border
                        Accessible.role: Accessible.RadioButton
                        Accessible.checked: chosen
                        Accessible.name: kindText.text
                        RowLayout {
                            id: kindRow
                            anchors.centerIn: parent
                            spacing: 6
                            Text {
                                id: kindText
                                text: kindChip.modelData.kind === "" ? qsTr("All") : (root.issueNames[kindChip.modelData.kind] ?? kindChip.modelData.kind)
                                color: kindChip.chosen ? theme.accent : theme.text
                                font.pixelSize: 12
                                font.weight: kindChip.chosen ? Font.DemiBold : Font.Normal
                            }
                            Text {
                                text: String(kindChip.modelData.count)
                                color: theme.muted
                                font.pixelSize: 11
                                font.features: { "tnum": 1 }
                            }
                        }
                        HoverHandler { id: kindHover; cursorShape: Qt.PointingHandCursor }
                        TapHandler { onTapped: root.issueKind = kindChip.modelData.kind }
                    }
                }
            }

            // Needs a look: each problem, with its title's poster.
            ListView {
                id: problemList
                objectName: "problemList"
                visible: root.page === 2
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                clip: true
                spacing: 6
                boundsBehavior: Flickable.StopAtBounds
                model: root.problemsShown.length
                ScrollBar.vertical: MediaScrollBar {}
                FastWheel { flickable: problemList }
                delegate: Rectangle {
                    id: problemRow
                    required property int index
                    readonly property var modelData: root.problemsShown[index] ?? ({ title: ({}), issue: ({}) })
                    width: problemList.width - 12
                    implicitHeight: 72
                    radius: 10 * theme.corner
                    color: problemMouse.containsMouse ? theme.raised : theme.panel
                    border.color: theme.border
                    MouseArea {
                        id: problemMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openKey = problemRow.modelData.title.key
                    }
                    RowLayout {
                        anchors { fill: parent; margins: 8; rightMargin: 12 }
                        spacing: 12
                        Poster {
                            Layout.preferredWidth: 37
                            Layout.preferredHeight: 56
                            radius: 5 * theme.corner
                            fontSize: 16
                            source: problemRow.modelData.title.poster
                            title: problemRow.modelData.title.title
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 3
                            RowLayout {
                                spacing: 8
                                Text {
                                    text: problemRow.modelData.title.title + (problemRow.modelData.title.year ? " (" + problemRow.modelData.title.year + ")" : "")
                                    color: theme.text
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                }
                                StatusPill {
                                    level: ["gap", "unnumbered"].indexOf(problemRow.modelData.issue.kind) >= 0 ? "info" : "warning"
                                    label: root.issueNames[problemRow.modelData.issue.kind] ?? problemRow.modelData.issue.kind
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: problemRow.modelData.issue.details
                                color: theme.muted
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                            Text {
                                Layout.fillWidth: true
                                text: problemRow.modelData.issue.path
                                color: theme.muted
                                font.pixelSize: 11
                                elide: Text.ElideMiddle
                                opacity: 0.8
                            }
                        }
                        ActionButton {
                            visible: problemRow.modelData.issue.kind !== "gap"
                            iconName: "export"
                            tip: qsTr("Send this file to MediaFlo's queue to fix")
                            onClicked: root.sendToMediaFlo(root.issuesFiles([problemRow.modelData.issue], problemRow.modelData.title))
                        }
                        ActionButton {
                            iconName: "folder"
                            tip: qsTr("Open its folder")
                            onClicked: root.openFolder(problemRow.modelData.issue.kind === "gap" || !!problemRow.modelData.issue.paths ? problemRow.modelData.issue.path
                                : problemRow.modelData.issue.path.replace(/[\\/][^\\/]*$/, ""))
                        }
                    }
                }
                EmptyState {
                    anchors.fill: parent
                    visible: problemList.count === 0
                    iconName: "check"
                    title: qsTr("Everything adds up")
                    hint: qsTr("No episode twice, no gaps, no episode in another season's folder, and one copy of each movie.")
                }
            }
        }

        // One show or movie: its artwork, what it is, and its seasons and episodes or files.
        Flickable {
            id: detail
            objectName: "titleDetail"
            visible: !root.showSettings && root.openTitle !== null
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            contentWidth: width
            contentHeight: detailColumn.implicitHeight + 24
            ScrollBar.vertical: MediaScrollBar {}
            FastWheel { flickable: detail }
            readonly property var title: root.openTitle ?? ({ seasons: [], files: [], issues: [] })
            onTitleChanged: contentY = 0

            // The backdrop behind the top, faded into the window.
            Item {
                id: banner
                width: detail.width
                height: Math.min(340, detail.width * 0.34)
                Image {
                    id: backdrop
                    anchors.fill: parent
                    source: root.fileUrl(detail.title.backdrop || "")
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    visible: status === Image.Ready
                    opacity: theme.dark ? 0.55 : 0.7
                }
                Rectangle {
                    anchors.fill: parent
                    visible: backdrop.status !== Image.Ready
                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.08)
                }
                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Qt.rgba(theme.window.r, theme.window.g, theme.window.b, 0.0) }
                        GradientStop { position: 0.55; color: Qt.rgba(theme.window.r, theme.window.g, theme.window.b, 0.35) }
                        GradientStop { position: 1.0; color: theme.window }
                    }
                }
            }

            ColumnLayout {
                id: detailColumn
                x: 24
                y: 14
                width: detail.width - 48
                spacing: 16

                ActionButton {
                    objectName: "backToWall"
                    text: root.page === 2 ? qsTr("Back to Needs a look") : root.page === 0 ? qsTr("All movies") : qsTr("All shows")
                    iconName: "undo"
                    onClicked: root.openKey = ""
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: Math.max(0, banner.height - 330)
                    spacing: 22
                    Poster {
                        Layout.preferredWidth: 200
                        Layout.preferredHeight: 300
                        Layout.alignment: Qt.AlignBottom
                        radius: 12 * theme.corner
                        fontSize: 72
                        source: detail.title.poster || ""
                        title: detail.title.title || ""
                        border.color: Qt.rgba(1, 1, 1, 0.18)
                        border.width: 1
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignBottom
                        spacing: 8
                        Image {
                            Layout.maximumWidth: 320
                            Layout.maximumHeight: 90
                            Layout.preferredWidth: Math.min(320, implicitWidth)
                            Layout.preferredHeight: Math.min(90, implicitHeight * Math.min(1, 320 / Math.max(1, implicitWidth)))
                            visible: status === Image.Ready
                            source: root.fileUrl(detail.title.logo || "")
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                        }
                        Text {
                            objectName: "detailTitle"
                            Layout.fillWidth: true
                            text: detail.title.title || ""
                            color: theme.text
                            font.pixelSize: 30
                            font.weight: Font.DemiBold
                            wrapMode: Text.WordWrap
                        }
                        Text {
                            Layout.fillWidth: true
                            text: [detail.title.year, detail.title.kind === "show" ? qsTr("Show") : qsTr("Movie"),
                                   root.libraryName(detail.title.library), detail.title.collection,
                                   detail.title.kind === "show" ? root.subtitle(detail.title).replace(/^\d{4} · /, "") : "",
                                   root.bytes(detail.title.size)].filter(value => value).join("  ·  ")
                            color: theme.muted
                            font.pixelSize: 13
                            wrapMode: Text.WordWrap
                        }
                        Text {
                            Layout.fillWidth: true
                            text: detail.title.folder || ""
                            color: theme.muted
                            font.pixelSize: 11
                            elide: Text.ElideMiddle
                            opacity: 0.85
                        }
                        RowLayout {
                            Layout.topMargin: 4
                            spacing: 8
                            ActionButton {
                                objectName: "sendTitle"
                                text: qsTr("Send to MediaFlo")
                                iconName: "export"
                                primary: root.issuesOf(detail.title).length === 0
                                tip: qsTr("Add its videos to MediaFlo's queue, to match, rename, or tag them again")
                                onClicked: root.sendToMediaFlo(root.titleFiles(detail.title, false))
                            }
                            ActionButton {
                                objectName: "sendProblems"
                                visible: root.titleFiles(detail.title, true).length > 0
                                text: qsTr("Send the files with problems")
                                iconName: "warning"
                                primary: true
                                onClicked: root.sendToMediaFlo(root.titleFiles(detail.title, true))
                            }
                            ActionButton {
                                text: qsTr("Open folder")
                                iconName: "folder"
                                onClicked: root.openFolder(detail.title.kind === "movie" && /\.[a-z0-9]{2,4}$/i.test(detail.title.folder || "")
                                    ? detail.title.folder.replace(/[\\/][^\\/]*$/, "") : detail.title.folder)
                            }
                        }
                    }
                }

                // What doesn't add up.
                Rectangle {
                    objectName: "detailProblems"
                    Layout.fillWidth: true
                    visible: root.issuesOf(detail.title).length > 0
                    implicitHeight: issuesColumn.implicitHeight + 24
                    radius: 12 * theme.corner
                    color: Qt.rgba(theme.orange.r, theme.orange.g, theme.orange.b, 0.08)
                    border.color: Qt.rgba(theme.orange.r, theme.orange.g, theme.orange.b, 0.35)
                    ColumnLayout {
                        id: issuesColumn
                        anchors { fill: parent; margins: 12 }
                        spacing: 6
                        GroupHeading {
                            text: root.count(root.issuesOf(detail.title).length, qsTr("%1 thing to look at"), qsTr("%1 things to look at"))
                        }
                        Repeater {
                            model: root.issuesOf(detail.title)
                            delegate: RowLayout {
                                id: issueRow
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 8
                                Glyph {
                                    Layout.preferredWidth: 14
                                    Layout.preferredHeight: 14
                                    iconName: "warning"
                                    ink: theme.orange
                                }
                                Text {
                                    text: root.issueNames[issueRow.modelData.kind] ?? issueRow.modelData.kind
                                    color: theme.text
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: issueRow.modelData.details
                                    color: theme.muted
                                    font.pixelSize: 12
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }
                }

                // What the tags and .nfo files say, and which of MediaFlo's fields they lack.
                Rectangle {
                    id: metaCard
                    objectName: "detailMetadata"
                    Layout.fillWidth: true
                    readonly property var metadata: detail.title.metadata ?? null
                    readonly property var details: metadata?.details ?? ({})
                    readonly property var shown: ["genre", "date", "content_rating", "viewer_score", "network", "directors", "cast", "studio"]
                        .filter(field => !!details[field] && !(field === "date" && detail.title.kind === "show"))
                    visible: root.metadataFor(detail.title) && metadata !== null
                    implicitHeight: metadataColumn.implicitHeight + 28
                    radius: 12 * theme.corner
                    color: theme.panel
                    border.color: theme.border
                    ColumnLayout {
                        id: metadataColumn
                        anchors { fill: parent; margins: 14 }
                        spacing: 8
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            GroupHeading { text: qsTr("Metadata") }
                            StatusPill {
                                objectName: "metadataPercent"
                                level: (metaCard.metadata?.percent ?? 0) === 0 ? "good" : "warning"
                                label: (metaCard.metadata?.percent ?? 0) === 0 ? qsTr("All of MediaFlo's fields")
                                    : qsTr("%1% of fields missing").arg(metaCard.metadata?.percent ?? 0)
                            }
                            Text {
                                Layout.fillWidth: true
                                text: {
                                    const sources = metaCard.metadata?.sources ?? []
                                    return sources.length === 0 ? qsTr("Nothing found in the tags or .nfo files")
                                        : sources.length === 2 ? qsTr("From the tags inside the files and the .nfo files")
                                        : sources[0] === "nfo" ? qsTr("From the .nfo files") : qsTr("From the tags inside the files")
                                }
                                color: theme.muted
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: detail.title.kind === "movie" && !!metaCard.details.description
                            text: metaCard.details.description || ""
                            color: theme.text
                            font.pixelSize: 13
                            wrapMode: Text.WordWrap
                            lineHeight: 1.15
                        }
                        GridLayout {
                            Layout.fillWidth: true
                            columns: 2
                            columnSpacing: 14
                            rowSpacing: 4
                            Repeater {
                                model: metaCard.shown
                                delegate: Text {
                                    required property var modelData
                                    required property int index
                                    Layout.row: index
                                    Layout.column: 0
                                    Layout.alignment: Qt.AlignTop
                                    text: root.fieldNames[modelData]
                                    color: theme.muted
                                    font.pixelSize: 12
                                }
                            }
                            Repeater {
                                model: metaCard.shown
                                delegate: Text {
                                    required property var modelData
                                    required property int index
                                    Layout.row: index
                                    Layout.column: 1
                                    Layout.fillWidth: true
                                    text: String(detail.title.metadata?.details?.[modelData] ?? "")
                                    color: theme.text
                                    font.pixelSize: 12
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: modelData === "cast" ? 3 : 2
                                    elide: Text.ElideRight
                                }
                            }
                        }
                        Text {
                            objectName: "metadataMissing"
                            Layout.fillWidth: true
                            visible: (metaCard.metadata?.missing ?? []).length > 0
                            text: detail.title.kind === "show" && (metaCard.metadata?.percent ?? 0) >= 100
                                ? qsTr("None of its %1 episodes has any of MediaFlo's fields.").arg(metaCard.metadata?.episodes ?? 0)
                                : detail.title.kind === "show"
                                ? qsTr("%1 of %2 episodes are missing fields: %3").arg(metaCard.metadata?.lacking ?? 0).arg(metaCard.metadata?.episodes ?? 0)
                                    .arg((metaCard.metadata?.missing ?? []).map(field => qsTr("%1 (%2)").arg(root.fieldNames[field] ?? field)
                                        .arg(metaCard.metadata.counts[field])).join(", "))
                                : qsTr("Missing: %1").arg(root.fieldList(metaCard.metadata?.missing))
                            color: theme.orange
                            font.pixelSize: 12
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                // A show's video, audio, and subtitles across its episodes, as tiles; a movie's are on each file.
                Section {
                    id: techCard
                    objectName: "detailTech"
                    readonly property var tech: detail.title.tech ?? null
                    heading: qsTr("Video and audio, across its episodes")
                    visible: root.detailsOn && tech !== null && detail.title.kind === "show"
                    FactGrid {
                        facts: !techCard.tech ? [] : [
                            { key: "resolution", label: qsTr("Resolution"), value: (techCard.tech.resolutions || []).map(value => root.qualityName(value)).join(", ") },
                            { key: "video", label: qsTr("Video"), value: (techCard.tech.videoCodecs || []).join(", ") },
                            { key: "hdr", label: qsTr("HDR"), value: (techCard.tech.hdr || []).join(", ") || qsTr("None") },
                            { key: "audio", label: qsTr("Audio"), value: (techCard.tech.audioCodecs || []).join(", ") },
                            { key: "language", label: qsTr("Audio languages"), value: (techCard.tech.audioLanguages || []).join(", ") || qsTr("Not tagged") },
                            { key: "subtitles", label: qsTr("Subtitles"), value: (techCard.tech.subtitleLanguages || []).join(", ") || qsTr("None"),
                              badge: techCard.tech.sidecars ? root.count(techCard.tech.sidecars, qsTr("%1 file"), qsTr("%1 files")) : "", badgeLevel: "info" }
                        ]
                    }
                }

                // A show's seasons, each with its poster and its episodes as numbered chips.
                Repeater {
                    model: detail.title.kind === "show" ? detail.title.seasons || [] : []
                    delegate: Rectangle {
                        id: seasonCard
                        required property var modelData
                        objectName: "season_" + modelData.number
                        Layout.fillWidth: true
                        implicitHeight: Math.max(seasonPoster.height, seasonInfo.implicitHeight) + 28
                        radius: 12 * theme.corner
                        color: theme.panel
                        border.color: theme.border
                        readonly property var episodeChips: {
                            const chips = []
                            const have = {}
                            for (const episode of seasonCard.modelData.episodes || [])
                                have[episode.number] = episode
                            const last = Math.max(0, ...(seasonCard.modelData.episodes || []).map(episode => episode.number))
                            for (let number = 1; number <= last; number += 1)
                                chips.push(have[number] ? Object.assign({ state: have[number].copies > 1 ? "twice" : "here" }, have[number])
                                                        : { number: number, state: "missing" })
                            return seasonCard.modelData.number === 0 ? (seasonCard.modelData.episodes || []).map(episode => Object.assign({ state: "here" }, episode)) : chips
                        }
                        RowLayout {
                            anchors { fill: parent; margins: 14 }
                            spacing: 16
                            Poster {
                                id: seasonPoster
                                Layout.preferredWidth: 96
                                Layout.preferredHeight: 144
                                Layout.alignment: Qt.AlignTop
                                fontSize: 30
                                source: seasonCard.modelData.poster || detail.title.poster || ""
                                title: detail.title.title || ""
                            }
                            ColumnLayout {
                                id: seasonInfo
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignTop
                                spacing: 8
                                RowLayout {
                                    spacing: 10
                                    Text {
                                        text: seasonCard.modelData.number === 0 ? qsTr("Specials") : qsTr("Season %1").arg(seasonCard.modelData.number)
                                        color: theme.text
                                        font.pixelSize: 16
                                        font.weight: Font.DemiBold
                                    }
                                    Text {
                                        text: [root.count((seasonCard.modelData.episodes || []).length, qsTr("%1 episode"), qsTr("%1 episodes")),
                                               (seasonCard.modelData.missing || []).length
                                                   ? root.count(seasonCard.modelData.missing.length, qsTr("%1 missing"), qsTr("%1 missing")) : "",
                                               root.bytes(seasonCard.modelData.size)].filter(value => value).join(" · ")
                                        color: theme.muted
                                        font.pixelSize: 12
                                    }
                                }
                                Flow {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Repeater {
                                        model: seasonCard.episodeChips
                                        delegate: Rectangle {
                                            id: chip
                                            required property var modelData
                                            readonly property color tone: modelData.state === "missing" ? theme.muted
                                                : modelData.state === "twice" ? theme.orange : theme.accent
                                            width: 46
                                            height: 30
                                            radius: 7 * theme.corner
                                            readonly property bool chosen: !!modelData.path && root.openEpisode === modelData.path
                                            color: modelData.state === "missing" ? "transparent" : Qt.rgba(tone.r, tone.g, tone.b, chosen ? 0.3 : chipHover.hovered ? 0.2 : 0.13)
                                            border.color: chosen ? theme.accent : Qt.rgba(tone.r, tone.g, tone.b, modelData.state === "missing" ? 0.45 : 0.4)
                                            border.width: chosen ? 2 : 1
                                            objectName: "chip_" + seasonCard.modelData.number + "_" + modelData.number
                                            Accessible.role: Accessible.Button
                                            Accessible.name: qsTr("Episode %1").arg(modelData.number)
                                            TapHandler {
                                                enabled: chip.modelData.state !== "missing"
                                                cursorShape: Qt.PointingHandCursor
                                                onTapped: root.openEpisode = chip.chosen ? "" : chip.modelData.path
                                            }
                                            Text {
                                                anchors.centerIn: parent
                                                text: "E" + String(chip.modelData.number).padStart(2, "0")
                                                color: chip.modelData.state === "missing" ? theme.muted : theme.text
                                                font.pixelSize: 11
                                                font.weight: Font.DemiBold
                                                font.strikeout: chip.modelData.state === "missing"
                                                font.features: { "tnum": 1 }
                                            }
                                            // Missing some of MediaFlo's fields.
                                            readonly property var lacks: root.metadataFor(detail.title) ? (modelData.metadata?.missing ?? []) : []
                                            Rectangle {
                                                objectName: "chipMetadata"
                                                visible: chip.lacks.length > 0
                                                anchors { top: parent.top; right: parent.right; margins: 3 }
                                                width: 6
                                                height: 6
                                                radius: 3
                                                color: theme.orange
                                            }
                                            HoverHandler { id: chipHover }
                                            ToolTip.visible: chipHover.hovered
                                            ToolTip.delay: 300
                                            ToolTip.text: chip.modelData.state === "missing" ? qsTr("Episode %1 isn't here").arg(chip.modelData.number)
                                                : (chip.modelData.metadata?.values?.title ? chip.modelData.metadata.values.title + "\n" : "")
                                                  + (chip.modelData.name || "") + "\n" + root.bytes(chip.modelData.size)
                                                  + (chip.lacks.length ? "\n" + qsTr("Missing: %1").arg(root.fieldList(chip.lacks)) : "")
                                                  + (root.mediaLine(chip.modelData) ? "\n" + root.mediaLine(chip.modelData) : "")
                                                  + ((chip.modelData.qualities || []).length > 1 ? "\n" + qsTr("Here in %1").arg(chip.modelData.qualities.join(", ")) : "")
                                                  + (chip.modelData.state === "twice" ? "\n" + qsTr("There's another copy of this episode.") : "")
                                                  + ((chip.modelData.parts || 0) > 1 ? "\n" + qsTr("In %1 parts").arg(chip.modelData.parts) : "")
                                        }
                                    }
                                }
                                // The episode chosen above: what it is, its facts, and what's missing.
                                Rectangle {
                                    id: episodeCard
                                    objectName: "episodeCard"
                                    readonly property var episode: (seasonCard.modelData.episodes || []).find(entry => entry.path === root.openEpisode) ?? null
                                    readonly property var values: episode?.metadata?.values ?? ({})
                                    readonly property var lacks: root.metadataFor(detail.title) ? (episode?.metadata?.missing ?? []) : []
                                    Layout.fillWidth: true
                                    visible: episode !== null
                                    implicitHeight: episodeColumn.implicitHeight + 24
                                    radius: 10 * theme.corner
                                    color: theme.raised
                                    border.color: theme.border
                                    ColumnLayout {
                                        id: episodeColumn
                                        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
                                        spacing: 8
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 10
                                            Text {
                                                objectName: "episodeTitle"
                                                Layout.fillWidth: true
                                                text: !episodeCard.episode ? "" : [qsTr("S%1E%2").arg(String(seasonCard.modelData.number).padStart(2, "0"))
                                                                                   .arg(String(episodeCard.episode.number).padStart(2, "0")),
                                                                               episodeCard.values.title].filter(value => value).join("  ·  ")
                                                color: theme.text
                                                font.pixelSize: 14
                                                font.weight: Font.DemiBold
                                                elide: Text.ElideRight
                                            }
                                            Text {
                                                visible: !!episodeCard.values.date
                                                text: episodeCard.values.date || ""
                                                color: theme.muted
                                                font.pixelSize: 12
                                            }
                                            ActionButton {
                                                iconName: "export"
                                                tip: qsTr("Send this episode to MediaFlo's queue")
                                                onClicked: root.sendToMediaFlo([episodeCard.episode.path])
                                            }
                                            ActionButton {
                                                iconName: "folder"
                                                tip: qsTr("Open its folder")
                                                onClicked: root.openFolder(episodeCard.episode.path.replace(/[\\/][^\\/]*$/, ""))
                                            }
                                            ActionButton {
                                                objectName: "closeEpisode"
                                                iconName: "up"
                                                tip: qsTr("Close")
                                                onClicked: root.openEpisode = ""
                                            }
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: episodeCard.episode?.name ?? ""
                                            color: theme.muted
                                            font.pixelSize: 11
                                            elide: Text.ElideMiddle
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            visible: !!episodeCard.values.description && root.metadataFor(detail.title)
                                            text: episodeCard.values.description || ""
                                            color: theme.text
                                            font.pixelSize: 12
                                            wrapMode: Text.WordWrap
                                            maximumLineCount: 4
                                            elide: Text.ElideRight
                                        }
                                        FactGrid {
                                            objectName: "episodeFacts"
                                            facts: episodeCard.episode ? (root.detailsOn ? root.fileFacts(episodeCard.episode)
                                                                          : root.fileFacts(episodeCard.episode).filter(fact => fact.key === "size")) : []
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            visible: episodeCard.lacks.length > 0
                                            text: qsTr("Missing: %1").arg(root.fieldList(episodeCard.lacks))
                                            color: theme.orange
                                            font.pixelSize: 12
                                            wrapMode: Text.WordWrap
                                        }
                                    }
                                }
                                // Episode stills, when there are any beside the videos.
                                Item {
                                    id: stillBox
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 122
                                    visible: (seasonCard.modelData.episodes || []).some(episode => !!episode.thumb)
                                    HoverHandler { id: stripHover }
                                Flickable {
                                    id: stillStrip
                                    objectName: "stillStrip"
                                    anchors.fill: parent
                                    clip: true
                                    contentWidth: stills.implicitWidth
                                    flickableDirection: Flickable.HorizontalFlick
                                    boundsBehavior: Flickable.StopAtBounds
                                    readonly property real farthest: Math.max(0, contentWidth - width)
                                    readonly property bool canBack: contentX > 1
                                    readonly property bool canOn: contentX < farthest - 1
                                    // Arrows and the wheel move it smoothly; dragging moves it at once.
                                    Behavior on contentX {
                                        enabled: !stillStrip.dragging && !stillStrip.flicking
                                        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                                    }
                                    function step(by) {
                                        contentX = Math.max(0, Math.min(farthest, contentX + by))
                                    }
                                    // The wheel scrolls it sideways, a useful distance per notch, and leaves the page to scroll at its ends.
                                    WheelHandler {
                                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                        onWheel: event => {
                                            let delta = event.pixelDelta.x || event.pixelDelta.y
                                            delta = delta !== 0 ? delta * 2 : (event.angleDelta.x || event.angleDelta.y) / 120 * 240
                                            if ((delta > 0 && !stillStrip.canBack) || (delta < 0 && !stillStrip.canOn)) {
                                                event.accepted = false
                                                return
                                            }
                                            stillStrip.step(-delta)
                                            event.accepted = true
                                        }
                                    }
                                    ScrollBar.horizontal: ScrollBar {
                                        objectName: "stillScrollBar"
                                        policy: stillStrip.contentWidth > stillStrip.width ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
                                        height: 6
                                    }
                                    Row {
                                        id: stills
                                        spacing: 8
                                        Repeater {
                                            model: (seasonCard.modelData.episodes || []).filter(episode => !!episode.thumb)
                                            delegate: Rectangle {
                                                id: still
                                                required property var modelData
                                                width: 176
                                                height: 99
                                                radius: 7 * theme.corner
                                                clip: true
                                                color: theme.raised
                                                Image {
                                                    anchors.fill: parent
                                                    source: root.fileUrl(still.modelData.thumb)
                                                    fillMode: Image.PreserveAspectCrop
                                                    asynchronous: true
                                                }
                                                Rectangle {
                                                    anchors { left: parent.left; bottom: parent.bottom; margins: 5 }
                                                    implicitWidth: stillText.implicitWidth + 10
                                                    implicitHeight: 18
                                                    radius: 9
                                                    color: Qt.rgba(0, 0, 0, 0.6)
                                                    Text {
                                                        id: stillText
                                                        anchors.centerIn: parent
                                                        text: "E" + String(still.modelData.number).padStart(2, "0")
                                                        color: "white"
                                                        font.pixelSize: 10
                                                        font.weight: Font.DemiBold
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                                    // Floating arrows at each end, over the stills; they stay put as the stills move under them.
                                    Repeater {
                                        model: [-1, 1]
                                        delegate: Rectangle {
                                            id: arrow
                                            required property int modelData
                                            objectName: modelData < 0 ? "stillsBack" : "stillsOn"
                                            z: 2
                                            width: 32
                                            height: 32
                                            radius: 16
                                            x: modelData < 0 ? 6 : stillStrip.width - width - 6
                                            y: (99 - height) / 2
                                            visible: stillStrip.contentWidth > stillStrip.width
                                            opacity: (modelData < 0 ? stillStrip.canBack : stillStrip.canOn) && (stripHover.hovered || arrowHover.hovered) ? 1 : 0
                                            enabled: opacity > 0
                                            Behavior on opacity { NumberAnimation { duration: 140 } }
                                            color: arrowHover.hovered ? Qt.rgba(0, 0, 0, 0.78) : Qt.rgba(0, 0, 0, 0.6)
                                            border.color: Qt.rgba(1, 1, 1, 0.25)
                                            Accessible.role: Accessible.Button
                                            Accessible.name: modelData < 0 ? qsTr("Earlier episodes") : qsTr("Later episodes")
                                            Text {
                                                anchors.centerIn: parent
                                                anchors.horizontalCenterOffset: arrow.modelData < 0 ? -1 : 1
                                                text: arrow.modelData < 0 ? "\u2039" : "\u203A"
                                                color: "white"
                                                font.pixelSize: 22
                                                font.weight: Font.DemiBold
                                            }
                                            HoverHandler { id: arrowHover; cursorShape: Qt.PointingHandCursor }
                                            TapHandler { onTapped: stillStrip.step(arrow.modelData * stillStrip.width * 0.8) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // A movie's files: its copies and extras.
                Rectangle {
                    objectName: "movieFiles"
                    Layout.fillWidth: true
                    visible: detail.title.kind === "movie"
                    implicitHeight: filesColumn.implicitHeight + 28
                    radius: 12 * theme.corner
                    color: theme.panel
                    border.color: theme.border
                    ColumnLayout {
                        id: filesColumn
                        anchors { fill: parent; margins: 14 }
                        spacing: 8
                        GroupHeading { text: qsTr("Files") }
                        Repeater {
                            model: detail.title.kind === "movie" ? detail.title.files || [] : []
                            // Each copy as MediaFlo's File card shows it: its name and what it is, then its facts as tiles.
                            delegate: ColumnLayout {
                                id: fileRow
                                required property var modelData
                                required property int index
                                objectName: "movieFile_" + index
                                Layout.fillWidth: true
                                Layout.topMargin: index > 0 ? 6 : 0
                                spacing: 8
                                RowLayout {
                                Layout.fillWidth: true
                                spacing: 10
                                Glyph {
                                    Layout.preferredWidth: 16
                                    Layout.preferredHeight: 16
                                    iconName: "video"
                                    ink: fileRow.modelData.extra ? theme.muted : theme.text
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2
                                    Text {
                                        Layout.fillWidth: true
                                        text: fileRow.modelData.name
                                        color: theme.text
                                        font.pixelSize: 13
                                        elide: Text.ElideMiddle
                                    }
                                }
                                Rectangle {
                                    visible: !!fileRow.modelData.quality
                                    implicitWidth: qualityText.implicitWidth + 12
                                    implicitHeight: 20
                                    radius: 5 * theme.corner
                                    color: theme.raised
                                    border.color: theme.border
                                    Text {
                                        id: qualityText
                                        anchors.centerIn: parent
                                        text: fileRow.modelData.quality === "2160p" ? "4K" : (fileRow.modelData.quality || "")
                                        color: theme.text
                                        font.pixelSize: 10
                                        font.weight: Font.Bold
                                    }
                                }
                                StatusPill {
                                    objectName: "fileMetadata"
                                    readonly property var lacks: root.metadataFor(detail.title) && !fileRow.modelData.extra ? (fileRow.modelData.metadata?.missing ?? []) : []
                                    visible: lacks.length > 0
                                    level: "warning"
                                    label: qsTr("%1% of fields missing").arg(Math.round(100 * lacks.length / Math.max(1, fileRow.modelData.metadata?.fields ?? 1)))
                                    ToolTip.visible: fileMetadataHover.hovered
                                    ToolTip.text: qsTr("Missing: %1").arg(root.fieldList(lacks))
                                    HoverHandler { id: fileMetadataHover }
                                }
                                StatusPill {
                                    objectName: "filePart"
                                    visible: (fileRow.modelData.part || 0) > 0
                                    level: root.flagParts && fileRow.modelData.part > 1 ? "warning" : "muted"
                                    label: qsTr("Part %1").arg(fileRow.modelData.part || 0)
                                }
                                StatusPill {
                                    visible: !(fileRow.modelData.part > 0) && (fileRow.modelData.extra || fileRow.index > 0 && (!fileRow.modelData.otherQuality || root.flagQualities))
                                    level: fileRow.modelData.extra ? "muted" : "warning"
                                    label: fileRow.modelData.extra ? qsTr("Extra") : fileRow.modelData.otherQuality ? qsTr("Another quality") : qsTr("Another copy")
                                }
                                Text {
                                    text: root.bytes(fileRow.modelData.size)
                                    color: theme.muted
                                    font.pixelSize: 12
                                    font.features: { "tnum": 1 }
                                }
                                }
                                FactGrid {
                                    objectName: "fileFacts"
                                    visible: root.detailsOn && !fileRow.modelData.extra && (!!fileRow.modelData.media || (fileRow.modelData.sidecars || []).length > 0)
                                    facts: visible ? root.fileFacts(fileRow.modelData).filter(fact => fact.key !== "size") : []
                                }
                            }
                        }
                    }
                }
            }
        }

        // Footer: what the shelf holds and when it was read.
        Rectangle {
            id: footerBar
            Layout.fillWidth: true
            implicitHeight: footerRow.implicitHeight + 20
            color: theme.panel
            visible: !root.showSettings && root.supported && root.hasLibrary
            Rectangle { anchors.top: parent.top; width: parent.width; height: 1; color: theme.border }
            RowLayout {
                id: footerRow
                anchors { fill: parent; margins: 10; leftMargin: 16; rightMargin: 16 }
                spacing: 10
                StatusPill {
                    objectName: "stacksStatus"
                    level: root.scanning ? "info" : root.problems.length ? "warning" : "good"
                    label: root.scanning ? qsTr("Scanning") : root.problems.length
                        ? root.count(root.problems.length, qsTr("%1 to look at"), qsTr("%1 to look at")) : qsTr("All good")
                }
                Text {
                    objectName: "stacksSummary"
                    Layout.fillWidth: true
                    text: [root.count(root.titles.filter(title => title.kind === "show").length, qsTr("%1 show"), qsTr("%1 shows")),
                           root.count(root.titles.filter(title => title.kind === "movie").length, qsTr("%1 movie"), qsTr("%1 movies")),
                           root.count(root.libraries.length, qsTr("%1 library"), qsTr("%1 libraries")),
                           root.library.scanned ? qsTr("scanned %1").arg(root.whenText(root.library.scanned)) : "",
                           root.metadataFilled >= 0 ? qsTr("%1% of MediaFlo's fields filled").arg(root.metadataFilled) : ""]
                        .filter(value => value).join("  ·  ")
                    color: theme.muted
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }
                ActionButton {
                    objectName: "sendAllProblems"
                    visible: root.page === 2 && root.problemsShown.some(row => row.issue.kind !== "gap")
                    text: qsTr("Send all to MediaFlo")
                    iconName: "export"
                    tip: qsTr("Add every file with a problem, in the libraries and collections shown, to MediaFlo's queue")
                    onClicked: root.sendToMediaFlo([].concat(...root.problemsShown.map(row => root.issuesFiles([row.issue], row.title))))
                }
            }
        }
    }
}
