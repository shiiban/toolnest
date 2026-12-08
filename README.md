# Toolnest

A native macOS toolbox: 90 tools for video, audio, images, PDFs, on-device AI, text, files, your Mac and developers, in one app.

Press **⌃⌥Space** anywhere to open the tool picker. Press **⌃⌥V** for clipboard history.

## New in 1.1

18 more tools, and a new **Developer** category (⌘9):

| Category | Tools |
| --- | --- |
| PDF & Docs | Scan Document (iPhone/iPad via Continuity Camera), Fill & Flatten Forms, Convert Documents (DOCX, RTF, RTFD, ODT, HTML, TXT, PDF) |
| On-device AI | Ask a Document (answers with quoted sources; needs Apple Intelligence) |
| Files | Organize Downloads (preview, then move into folders; undo), Storage Explorer |
| Mac | Login & Background Items (read-only), Dead Pixel Test, Clean Keyboard (needs Accessibility), Display Control |
| Developer | JSON Formatter, Base64, Hash Generator, UUID Generator, JWT Decoder, Timestamp Converter, Diff Checker, Regex Tester |

## Requirements

- macOS 26 (Tahoe) or later
- Xcode 26 or later to build
- Optional helpers, installable from inside the app with one click (needs [Homebrew](https://brew.sh)):
  - **FFmpeg** for most video and audio tools
  - **yt-dlp** for Download Video
- Apple Intelligence turned on for Summarize and dictation cleanup

## Build and run

1. Open `Toolnest.xcodeproj` in Xcode.
2. Select the **Toolnest** scheme and **My Mac**, then press **⌘R**.

The project signs with "Sign to Run Locally", so no Apple developer account is needed. To keep privacy permissions (Screen Recording, Microphone, Accessibility) from being asked again after every rebuild, pick your own team under *Signing & Capabilities*.

The project uses Xcode's folder-synced groups: any `.swift` file you add under `Toolnest/` is compiled automatically.

## Updating

The source lives in the private GitHub repository `shiiban/toolnest`, checked out at `~/Developer/Toolnest`.
To get the latest version, use any of these. Each one pulls from GitHub, builds a Release copy, installs it to
`/Applications/Toolnest.app` (or `~/Applications` if that isn't writable) and reopens it:

- **Update Toolnest…** in Toolnest's menu-bar menu
- Double-click `scripts/Update Toolnest.command` in Finder
- Run `scripts/update-toolnest.sh` in Terminal

Open Toolnest from Applications (or Spotlight) so you always run the installed copy.

## Permissions the app asks for

| Permission | Used by |
| --- | --- |
| Screen Recording | Record Screen, Screenshot, Capture Text, Color Picker |
| Microphone | Record Audio, Dictation, screen recordings with narration |
| Speech Recognition | Transcribe, Record Audio, Dictation, automatic subtitles |
| Accessibility | Dictation, clipboard paste into other apps, Clean Keyboard |
| Automation (System Events) | Hiding the Dock in Presentation Mode |

## Project layout

```
Toolnest/
  App/        App entry, delegate, global state, settings
  Core/       Tool catalog, background jobs, output folders, FFmpeg, hotkeys, Finder services
  Engines/    Image, PDF, speech, document and Apple Intelligence helpers
  Tools/      One SwiftUI view per tool, grouped by category
  UI/         Main window, picker panel, shared components, settings
```

## How results are saved

Every run writes into a private staging folder first. Only when the whole batch succeeds is it moved to
`~/Downloads/Toolnest/<date> <tool name>/` (or the folder you choose in Settings). Original files are never changed,
except by Batch Rename, which renames in place and offers Undo.

## Known limits in this first version

- Screenshot captures an area, a window or the full screen; scrolling capture is not built yet.
- Record Screen records a display, window or app picked in the system picker; recording a dragged region is not built yet.
- Web Page to PDF saves one continuous page rather than paginated sheets.
- Search Files uses Apple's English sentence model; other languages match best on exact words.
- Licensing, checkout and the marketing website are not part of this build.
