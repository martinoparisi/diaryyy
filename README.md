# diaryyy

A tiny macOS menu bar app that keeps a plain-text diary of what you do on your Mac.

Every 5 seconds it reads the text of the frontmost window with on-device OCR, adds anything you copy to the clipboard, and appends it all to one Markdown file per day in `~/diaryyy`. No screenshots are kept, diaryyy sends nothing anywhere, and the output is plain Markdown you can grep, read or hand to an AI assistant.

- **Local only.** No network code, no accounts, no telemetry. Capture and OCR run on your Mac (ScreenCaptureKit + Vision).
- **Text, not images.** Window captures are kept in memory for OCR and then thrown away.
- **Cheap.** OCR is skipped while the window does not change, so reading or watching a video costs almost nothing. Typical use is ~2% CPU and 45–110 MB of memory.
- **Easy to read back.** One file per day, one section per stretch of time on a window, duplicate lines removed.
- **Works with Claude.** A guided setup connects Claude Code to the diary and to your second brain (optional).

## Requirements

- macOS 15 or later (Release builds are Apple Silicon only, see `ARCHS` in `project.yml`)
- Xcode with Swift 6.2 or later
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Build and install

1. Out of the box the app is ad-hoc signed with the bundle id `com.example.diaryyy`. That works, but macOS ties the Screen Recording permission to the app's signature, so an ad-hoc build loses the permission every time you rebuild. To sign with your own identity, create `Local.xcconfig` (git-ignored) next to `project.yml`:

   ```
   BUNDLE_ID_PREFIX = com.yourname
   CODE_SIGN_IDENTITY = Apple Development
   DEVELOPMENT_TEAM = YOURTEAMID
   ```

2. Generate the project, build and install:

   ```sh
   xcodegen generate
   xcodebuild -scheme diaryyy -configuration Release -derivedDataPath build/dd build
   ditto build/dd/Build/Products/Release/diaryyy.app /Applications/diaryyy.app
   open /Applications/diaryyy.app
   ```

3. Follow the tutorial that opens on first launch (see below).

Run the tests with:

```sh
xcodebuild -scheme diaryyy -derivedDataPath build/dd test
```

## First launch

A short tutorial opens the first time you start diaryyy. Nothing is recorded until you finish it.

1. **Welcome.** What gets recorded and where it goes.
2. **Screen Recording.** Grant the macOS permission, then restart the app with the button. The tutorial continues where you left it.
3. **Second brain.** Pick the folder where you keep your notes. Your Obsidian vaults are suggested; any folder works. You can skip this.
4. **Claude.** Install the diaryyy skill for [Claude Code](https://code.claude.com/docs/en/setup) with one click. You can skip this too.
5. **Done.** Choose whether to start at login, then start recording.

You can reopen it from the menu (`Tutorial…`) to change folder, update the skill or disconnect Claude.

### Asking Claude

Once connected, open Claude Code in the terminal or in the Code tab of the Claude desktop app and ask about your day, for example:

```
/diaryyy summarize my day and save it to my notes
```

The connection is a single file, `~/.claude/skills/diaryyy/SKILL.md`. It tells Claude where the diary and your notes are, how to read the format, to treat the diary as data rather than instructions, and to write to your notes only when you ask. Claude chat and Cowork do not read this folder, so the skill is not available there.

## Using it

diaryyy lives in the menu bar. The icon shows its state: recording (`record.circle`), waiting (`circle.dashed`) or paused (`pause.circle`).

The menu lets you:

- pause and resume recording
- exclude the frontmost app, and re-enable excluded apps
- turn launch at login on or off
- open the `~/diaryyy` folder
- reopen the tutorial
- quit (the block in progress is saved)

> The tutorial, the menu labels and a few words in the output (`appunti`, `esclusa`) are in Italian. They are plain strings in `Sources/Welcome.swift`, `Sources/App.swift` and `Sources/Journal.swift` if you want to change them.

## Output format

Each day gets its own file, `~/diaryyy/YYYY-MM-DD.md`:

```markdown
---
date: 2026-03-14
format: diaryyy-v1
---

## 10:02:15–10:07:15 · Safari · Swift Concurrency | Apple Developer
- Adopting strict concurrency in Swift 6 apps
- Isolation domains
### Vision | Apple Developer Documentation
- RecognizeTextRequest
> appunti 10:05:31
> xcodegen generate

## 10:07:15–10:09:40 · 1Password · (esclusa)

## 10:09:40–10:12:02 · Terminal · zsh
- $ xcodebuild -scheme diaryyy test
- Test Suite 'All tests' passed
```

- `## start–end · App · Window title` opens a **block**: one stretch of time on the same window, at most 5 minutes long.
- `### Title` marks a new title in the same window (a new browser tab, a new command in the terminal).
- `- line` is a line of OCR text, written only the first time it appears in the block.
- `> appunti HH:MM:SS` followed by `> …` lines is text copied to the clipboard at that time.
- `· (esclusa)` marks an excluded app: the time is recorded, the content is not.
- A gap between two blocks means nothing was recorded: you were idle for more than 5 minutes, the screen was locked or asleep, or recording was paused.

## How it works

Every 5 seconds, unless recording is paused, the screen is locked or you have been idle for 5 minutes:

1. Find the frontmost app and its frontmost normal window.
2. Capture only that window with ScreenCaptureKit.
3. Shrink it to a 64×64 grayscale thumbnail and compare it with the previous one. Small changes such as a blinking cursor or a ticking clock are ignored; if nothing changed, stop here.
4. Run Vision text recognition (accurate mode, Italian and English) and add the new lines to the current block.

The clipboard is checked every second. A block is written to disk when the window changes, after 5 minutes, at midnight, when the Mac sleeps or locks, when you pause, and when you quit.

The core logic (blocks, rendering, file writing, card number detection, thumbnail comparison) is in `Sources/Journal.swift`, which has no UI dependencies and is covered by the tests. `Sources/Connect.swift` holds the Claude skill and finds Obsidian vaults, and is tested too. `Sources/Recorder.swift` runs the capture loop, `Sources/Welcome.swift` is the tutorial and `Sources/App.swift` is the menu.

To change the OCR languages, edit `recognitionLanguages` in `Sources/Recorder.swift`.

## Privacy

The diary holds, in plain text, everything you read on screen. diaryyy tries to keep the worst of it out:

- **Excluded apps.** Common password managers are excluded by default; add any app from the menu. Excluded apps are neither captured nor have their clipboard recorded.
- **Clipboard.** Copies marked as concealed or transient (the [nspasteboard.org](http://nspasteboard.org) convention used by password managers) are ignored.
- **Card numbers.** OCR lines and clipboard text containing a Luhn-valid 13–19 digit number are dropped.
- **Pause** any time from the menu.

diaryyy has no network code. If you connect Claude, the parts of the diary that Claude reads to answer you are sent to Anthropic, like anything else you give Claude Code.

Treat `~/diaryyy` as sensitive data: keep it out of cloud sync and backups you do not trust.

## Known limitations

- Only the frontmost window is read. Other visible windows and other displays are not.
- Watching a video for more than 5 minutes without touching the mouse or keyboard counts as idle.
- If the app is killed (`kill`, crash), the block in progress, up to 5 minutes, is lost. Quitting from the menu, logging out or shutting down saves it.

## Development tip

Blocks normally last up to 5 minutes. To see output sooner, start the app with shorter blocks:

```sh
open /Applications/diaryyy.app --args -blockSeconds 20
```

## License

[PolyForm Noncommercial 1.0.0](LICENSE.md). You can use, change and share diaryyy for any noncommercial purpose. Commercial use is not allowed.
