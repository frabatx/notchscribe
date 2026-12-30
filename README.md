<p align="center">
  <img src="docs/readme/cover.png" alt="notchscribe: the panel during a call and the note's draft" width="100%">
</p>

<p align="center">
  <b>Turn a call into a project note and a list of tasks.</b><br>
  Record from the Mac menu bar or the Windows notification area. Transcribe locally and review a draft from Claude Code or Codex.
</p>

<p align="center">
  <img alt="macOS 26 or later" src="https://img.shields.io/badge/macOS-26%2B-black?logo=apple">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-M1%20or%20later-555">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="Mac stable 1.1.3" src="https://img.shields.io/badge/Mac_stable-1.1.3-6f42c1">
  <img alt="Windows x64 preview 1.0.1" src="https://img.shields.io/badge/Windows_x64-preview_1.0.1-476582">
</p>

<p align="center">
  <a href="#install"><b>Download for Mac</b></a> ·
  <a href="src/desktop/app/README.md#install-the-windows-preview"><b>Windows preview</b></a> ·
  <a href="docs/demo.md">See the demo</a> ·
  <a href="#what-it-does">What it does</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#your-data">Your data</a> ·
  <a href="docs/guide.md">Guide</a> ·
  <a href="docs/faq.md">FAQ</a>
</p>

> [!NOTE]
> **Desktop port in progress.** The [Avalonia preview](src/desktop/app) shares its panel across Mac
> and Windows. Both can record two audio tracks, take optional screenshots and transcribe locally.
> [Install the Windows preview](src/desktop/app/README.md#install-the-windows-preview) and
> [choose speech models](src/desktop/app/README.md#record-on-windows) for offline transcription.
> [Desktop settings](src/desktop/app/README.md#desktop-settings) include custom presets, note destinations
> and optional automatic drafts. On either platform, choose **Generate note**
> to send the spoken text, markers and typed points to the displayed assistant, then edit and save
> the title and note. Choose a project in Obsidian, a Markdown folder, a configured Notion database
> or the recording folder. [Windows assistant setup](src/desktop/app/README.md#review-on-windows) · [Review and register a project](src/desktop/app/README.md#review-on-mac).
> **Today** edits the local Markdown task board on both platforms. **People & voices** manages
> each device’s local voice library. Recognition is optional for each call.
> The Mac download below is the stable app.

**[Follow a meeting from call to task board](docs/demo.md)**. The team mentions two release dates,
but only one is firm. See how the transcript, draft note and tasks capture that distinction.
You can read the entire demo on GitHub without installing the app or signing in. All meeting data is fictional.

> [!WARNING]
> **Get permission before recording.** Explain what you capture, where you keep it and which assistant may
> receive it. Ask everyone before you record and check your workplace rules. Recording, taking screenshots,
> identifying speakers by voice and sharing material with an assistant are separate choices.
> Leave the voice library off unless everyone has explicitly agreed to voice recognition. Check again
> before each call. See [Your data](#your-data) before trying the app with real conversations.

---

## What it does

notchscribe lives in your Mac's menu bar. Click its icon to open the panel and click outside to hide it.
When it detects a call it can
offer to record. During a call you can follow captions and mark important moments. Afterwards you review
the note and choose which tasks to keep.

Recordings, screenshots, transcripts and drafts are stored locally **before** approval. Approval saves the
note to your chosen destination and adds the tasks you selected to the board.

<p align="center">
  <img src="docs/readme/recording.gif" alt="The panel during a call: live captions, a marked moment, a point for the note" width="460">
</p>

- **Record from your Mac.** Capture your microphone and call audio on separate tracks without a bot joining.
  Choose a window, an app, a display or audio only. A display can include unrelated windows and notifications.
- **Keep the slides.** With screen capture enabled, the app can save frames when the picture changes.
- **Transcribe locally.** After the models download, the speech engine can run offline. Processing time
  depends on your Mac and the recording.
- **Review speaker names.** Teams and Meet can provide clues from the screen. Optional voice recognition
  uses a library on the Mac. Check the names before relying on them.
- **Review a note in context.** Claude Code or Codex drafts decisions, open questions and action items.
  A project map can help suggest a destination in Obsidian or a Markdown folder. You can also save to Notion.
- **Track tasks in Markdown.** The board and desktop widget show your work. An optional evening check
  suggests tasks to close. You decide.
- **Ask about the call.** With the optional assistant connection, ask for a recap from live captions or
  refer back to a slide.

The app is in English. Notes can be written in English or Italian.

**The note uses an external assistant.** A transcript-only preset skips automatic note generation.
When you request a draft, the assistant can receive the transcript, screenshots and project context
before you approve the note. [Review the data flow](#your-data).

## How it works

```mermaid
flowchart LR
    A["Call<br/>Teams, Meet, Zoom…"] --> B["Recording<br/>your voice + others<br/>+ screenshots"]
    B --> C["Transcript<br/>and names<br/><i>on your Mac</i>"]
    C --> D["Draft of the note<br/>and the tasks<br/><i>Claude or Codex</i>"]
    D --> E{"You read it<br/>and approve"}
    E --> F["Obsidian<br/>Markdown folder<br/>Notion"]
    E --> G["Task<br/>board"]
```

1. **Record.** A meeting can include a microphone track (`mic.m4a`), call audio (`call.m4a`) and screenshots.
2. **Transcribe.** The Mac separates speakers and timestamps their words. Some speakers may remain unnamed.
3. **Draft.** When enabled, Claude Code or Codex reads the transcript and prepares a draft.
4. **Approve.** Review the draft, tick the tasks to keep and save to Obsidian, a folder or Notion.

## A look around

<table>
  <tr>
    <td width="50%" valign="top" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/readme/draft-dark.png">
        <img src="docs/readme/draft-light.png" alt="The note's draft, with the chosen folder and the tasks found in the call">
      </picture>
      <br><sub><b>The note's draft:</b> where it goes and why, the tasks found in the call</sub>
    </td>
    <td width="50%" valign="top" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/readme/people-dark.png">
        <img src="docs/readme/people-light.png" alt="The people recognized by their voice">
      </picture>
      <br><sub><b>People & voices:</b> who it recognizes, and the voices still to name</sub>
      <br><br>
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/readme/today-dark.png">
        <img src="docs/readme/today-light.png" alt="The Today section of the panel">
      </picture>
      <br><sub><b>Today:</b> late tasks, today's, and the ones you're waiting for</sub>
    </td>
  </tr>
</table>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/readme/board-dark.png">
    <img src="docs/readme/board-light.png" alt="The task board with its columns" width="100%">
  </picture>
  <br><sub><b>The task board</b>, also as a widget on the desktop</sub>
</p>

---

## Install

**[Download notchscribe 1.1.3 for Mac](https://github.com/frabatx/notchscribe/releases/download/v1.1.3/notchscribe-1.1.3-arm64.dmg)**
· [Release notes](https://github.com/frabatx/notchscribe/releases/tag/v1.1.3)
· [Verify the download](docs/guide.md#verify-a-download)
· [Build from source](docs/guide.md#build-from-source)

Requires **Apple Silicon (M1 or later) and macOS 26 or later**. The first transcription downloads
about 500 MB of models. You can record and transcribe without an assistant.

1. Open `notchscribe-1.1.3-arm64.dmg`. Drag **Notchscribe** onto the **Applications** folder.
2. Eject the disk image. Open **Notchscribe** from Applications.
3. Follow the setup guide. Allow microphone and screen recording access for calls.
4. Click the waveform in the **menu bar** or press **⌃⌥N** to open the panel. The icon can change to
   a bell during use. There is no Dock icon. Right-click the menu bar icon to reopen **Setup guide…**.

> [!IMPORTANT]
> This build has an ad hoc signature and **is not notarized by Apple**. macOS may block the first launch.
> If you trust this release and the warning is about an unidentified developer or missing notarization,
> go to **System Settings → Privacy & Security → Open Anyway** after trying to open the app.
> Stop if macOS reports malware or a damaged app. See [Apple's guidance](https://support.apple.com/en-us/102445).

Already using a source build in `~/Applications`? [Check the update instructions](docs/guide.md#updating-and-uninstalling)
first to avoid keeping two copies. The [source ZIP](https://github.com/frabatx/notchscribe/releases/download/v1.1.3/notchscribe-source.zip)
is available separately.

The setup guide includes an optional [example call](docs/demo.md#try-it-in-the-app) that uses an actual
assistant account. If you have more than one Claude account,
[select a launcher for this Mac](docs/guide.md#use-a-separate-claude-code-profile) before requesting a draft.

<p align="center">
  <img src="docs/readme/guide.gif" alt="The steps of the setup guide" width="720">
</p>

### Updates

**Using 1.1.2 or earlier?** [Install 1.1.3 manually](docs/guide.md#updating-and-uninstalling) once.
Version 1.1.2 can download and verify the DMG for you. Finish calls and processing, review pending
drafts and quit notchscribe before replacing it in the same folder.

The 1.1.3 DMG includes [Sparkle](https://sparkle-project.org/). It checks GitHub for new versions
at launch and daily. Right-click the menu bar icon and choose **Check for Updates…** to check now.

To opt in to [automatic installation](docs/guide.md#automatic-installation), open **Settings → General**
and turn on **Download updates automatically and install on quit**. Sparkle verifies the signed
update feed and disk image. The next time you quit notchscribe, it installs the update.
Closing the panel leaves the app running. You can turn off background checks in the same settings.

**Building from source?** Keep your local signing certificate by [rebuilding from source](docs/guide.md#build-from-source).
Local builds still offer verified downloads and leave installation to you.

The [step-by-step guide](docs/guide.md#installation-step-by-step) covers setup and removal.

## Learn more

- **[Guide](docs/guide.md):** installation step by step, a call from start to finish, the task board and the evening
  check, voices, Claude during the call, where your files are.
- **[FAQ](docs/faq.md):** cost, consent, permissions, names missing, transcribing a video you already have, bringing in
  the notes you already have.

---

## Your data

**Local files.** notchscribe stores audio, screenshots, transcripts and draft files in the recording
folder. Speech processing runs on the Mac. With voice recognition enabled, it also stores voiceprints
locally, including speakers still waiting for a name. The app does not upload the audio or voice library
to generate a note. Check which folders your own sync and backup tools copy elsewhere.

**Update checks.** The app requests the latest public release from GitHub without signing in.
GitHub receives ordinary connection information such as your IP address. Version comparison happens
locally. No meeting content, account details or device identifier are included in the request.

**Assistant requests.** Claude Code or Codex uses your account. In **Automatic** mode, the app tries
Claude first and can switch to Codex if Claude is unavailable. Select a specific assistant in
**Settings → Assistant** to use just that one. Review your assistant's file access and account settings.

| Action | What the assistant can receive |
|---|---|
| Prepare the setup example | Fictional transcript and slide. The app skips the real project map, prior notes and task list for this request. |
| Prepare a real note or answer a question | Transcript, screenshots, recorded window titles, points you added, project map, folders, earlier notes and open tasks. The optional live connection can also provide captions and frames. |
| Type a task in your own words | Task text, project map and names of people you know. |
| Run **Check now** or enable the evening check | Open tasks and up to a week of evidence, including notes, dated documents, Git commits, Claude Code sessions across local profiles and Codex sessions, including prompts and responses. No open tasks means no request. |

Automatic evening checks and voice recognition start **off on new installations**. Existing users can
check **Settings → Board** and **Settings → Recording**. Skipping note generation does not turn off
other features you enabled separately.

**Optional destinations.** If you approve a save to Notion, the note, transcript, pictures and local
recording path go to your connected workspace. The app has no server of its own.
[See where files are stored](docs/guide.md#where-your-files-are).

## Limits

- **Names from the screen** work with Teams and Google Meet, not with Zoom.
- In **one-to-one** Teams calls it doesn't show who's speaking: the names are worked out by the assistant from the
  content, or recognized by the voice library.
- **Your track is a guess too:** your microphone's track helps tell your voice from the others', but someone sitting
  next to you ends up on it as well. When the engine isn't sure, the transcript marks the name as one to check.
- **No pause:** you stop and start again.
- With **calls in the browser**, the question "… is using the microphone: record the call?" comes every time the
  browser uses the microphone.
- On Notion, older notes aren't read to give context to new ones.

## What's next

Roughly in this order. No dates: each piece ships when it works on real calls.

- **During the call:** the transcript with names while you talk (so Claude has the right words, not only the live
  captions); the link to a past note when something already discussed comes up; now and then a hint from the
  assistant, tried on past calls first so it doesn't become noise.
- **After the call:** one click to continue in Claude, in the project, with the call's note as context; older Notion
  notes read as context, as with a notes folder.
- **Beyond calls:** pages for people and projects, a morning summary, a weekly review, voice memos that end up on the
  board.
- **Installing.** A downloadable Mac build signed with Developer ID and submitted for Apple notarization.

---

## AI full disclosure

notchscribe is written with strong help from AI coding agents (Claude Code and Codex), with a person deciding what to
build, testing it on real calls every day and fixing what breaks. I say it openly because it shaped how the project
is made: if you don't want AI-written code, notchscribe isn't for you.

It also wouldn't exist without [FluidAudio](https://github.com/FluidInference/FluidAudio), which does the
transcription and recognizes the voices on the Mac.

## Under the hood

Put reusable rules and workflows in `src/core`. When a feature needs an operating system service,
define its interface in the core and supply the macOS implementation in `src/macos`.
[Package.swift](Package.swift) maps these folders to Swift targets. Use lowercase English folder
names with hyphens between words, and name Swift files after the type they define.

| Part | What it does |
|---|---|
| `src/core/engine` | `EngineCore` contains recording rules, transcript alignment, speaker detection, notes, tasks and the MCP server |
| `src/core/application` | `ApplicationCore` coordinates recording sessions, transcription, voice learning, draft review, settings and assistant requests |
| `src/macos/app` | the menu bar app, organized by feature |
| `src/macos/engine` | macOS capture, live captions, audio processing, OCR, permissions, Keychain, notifications, process execution and voice file locking |
| `src/macos/speech` | transcription and speaker separation with [FluidAudio](https://github.com/FluidInference/FluidAudio), loaded only by the engine process |
| [`src/desktop/app`](src/desktop/app) | shared Avalonia panel and native menu bar, tray and device adapters (preview) |
| [`src/desktop/macos`](src/desktop/macos) | Mac menu bar, source picker and recording adapter for the shared panel |
| `src/desktop/bridge` | local Swift transcript reader for the desktop preview |
| `tests/desktop` | panel, placement and Swift integration checks |
| `src/macos/cli` | command-line arguments, native service selection and progress output |
| `src/macos/widget` and `src/macos/widget-feed` | the desktop widget |
| `tests/core`, `tests/macos` and `tests/plugin` | shared Swift tests, Mac integration tests and Python plugin tests |
| `plugin` | notchscribe's skills for Claude Code and Codex (`note`, `tasks`) and the tasks hook |
| `resources/example` | the fictional transcript and slide used in the setup guide and demo |
| `scripts/build-app.sh` | builds and installs the app. Use `--stage-only` to verify a temporary bundle without installing it |
| `scripts/check-project-map.py` | checks how well the project map matches notes in a given folder |
| `scripts/render-showcase.sh` | redraws the pictures of this README, with made-up data |
| `scripts/package-release.py` | builds the source ZIP, optional disk image, signed update feed and checksums from a clean Git tree |

[AppModel.swift](src/macos/app/AppModel.swift) holds the state that the panel and menu bar observe.
Follow a recording through [capture and recovery](src/core/application/RecordingSession.swift),
[background jobs](src/core/application/RecordingWorkflow.swift) and [draft review](src/core/application/NoteDraft.swift).
A draft stays in the recording folder until the user approves or discards it. After approval,
[the saving logic](src/core/application/SaveDraft.swift) prepares the selected tasks for the board.

The [transcription pipeline](src/core/application/TranscriptionPipeline.swift) accepts a recording or a media file.
It uses [media and voice storage interfaces](src/core/application/MediaProcessing.swift) for decoding, OCR
and updates to the voice library. [Processing](src/core/application/Processing.swift) selects the assistant
and handles retries. [MacTools](src/macos/engine/system/MacTools.swift) finds and starts the executables.
[UserFolders](src/core/engine/system/UserFolders.swift) supplies the paths shared by the app and engine.

[AppServices](src/macos/app/AppServices.swift) supplies the Mac implementations to the app.
The [capture interfaces](src/core/engine/recording/Capture.swift) keep microphone and screen capture synchronized.
The same recorder handles a source change. A resumed recording gets a new recorder with the previous
offset and mute state. The command-line engine supplies [speech services](src/core/engine/transcription/Speech.swift)
separately so the app and widget can run without loading the models.

### Testing and packaging

Run `./scripts/test-core.sh` to build and test just the shared code in a temporary directory.
It checks the imports of both shared modules and omits the UIs and external packages.
The workflow tests use simulated recordings, speech models and tool responses in temporary folders.
Each new platform still needs its own build and integration tests.

Run the full Mac suite with `swift run -c release engine-tests` and the plugin tests with
`python3 -B -m unittest discover -s tests/plugin`. When changing the plugin, bump the version in the
Claude and Codex manifests and the local marketplace together. The build checks that all three match.

Run `python3 -B scripts/package-release.py` from a clean checkout for a source ZIP and `SHA256SUMS`.
To include the ad hoc signed DMG, use an Apple Silicon Mac with macOS 26, Swift 6.2 or later and Python 3.10 or later.
Install the packaging tools in a virtual environment and run the same script with `--dmg`.

```bash
python3 -m venv .build/dmg-tools
.build/dmg-tools/bin/python3 -m pip install -r scripts/dmg-requirements.txt
.build/dmg-tools/bin/python3 -B scripts/package-release.py --dmg
```

The script builds from the archived sources in a temporary directory, verifies the mounted app and
prints the output folder. Run `shasum -a 256 -c SHA256SUMS` there. Packaging does not install or upload anything.

For the macOS update channel, see [testing and signing Sparkle updates](docs/updates.md).
Maintainers use `--sparkle` for a release with a signed feed. The plain `--dmg` option keeps manual installation.

## License

The source is available under the [Functional Source License 1.1, ALv2 Future License](LICENSE.md).
The license defines permitted uses, the restriction on competing commercial offerings and the terms
for redistribution. Each version also becomes available under Apache 2.0 on the second anniversary
of its release. See the [FSL template](https://fsl.software/FSL-1.1-ALv2.template.md) for reference.

[FluidAudio](https://github.com/FluidInference/FluidAudio), used for transcription and voices, keeps its own license
(Apache 2.0).
The macOS bundle includes [Sparkle](https://github.com/sparkle-project/Sparkle) and its license
in `Contents/Resources/licenses/Sparkle.txt`.
