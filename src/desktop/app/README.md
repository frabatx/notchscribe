# Notchscribe Desktop 1.2.2 · Beta development

[Install Desktop](../../../README.md#install) to use the same Avalonia panel for macOS and Windows. The preview has its own icon and
bundle ID. It keeps recordings and preferences separate from the stable Mac app. The Markdown
board and Mac voice library are shared. Changes you confirm there are visible in both apps.

## Moving to Desktop 1.2.2

The links below point to the last public build, 1.2.1. These instructions cover builds from this branch.

- **From Desktop 1.2.0 or 1.2.1** finish active calls and processing and save any edits in the old
  version before quitting it. Replace the Mac app in its existing folder. Run the new installer on
  Windows with the same user account. It reuses the installed directory, even if its name ends in
  Preview, and replaces the Start shortcut. Both systems keep the same Desktop settings, provider
  profiles, task folder and recording locations.
- **From the original Mac app** finish pending drafts in that app. Desktop starts with the existing
  name, note location and task folder when available. Check the chosen provider in the guide.
  In **Settings → Recording → Original Mac app**, choose **Import recording settings** to bring over
  captions, call-end detection and custom preset names, source types and headphone choices.
  Existing presets win. Choose the exact window, display and microphone again. Imported presets
  leave automatic drafting and voice recognition off.
- Enable **Show earlier transcripts in Draft** to browse the original local transcripts with
  **Draft → Earlier Mac transcripts**. Desktop reads the selected transcript in place. It keeps
  new recordings separate and leaves the original audio, drafts and notes alone. Turn off the
  option to unlink this view. The setting is available when Desktop detects original Mac settings.
  Review your changes, then choose **Save** or **Finish** in the guide. Cancel discards them.
- To receive further test releases, choose **Settings → General → Updates → Channel → Beta**
  and save. **Stable** is the default even on upgrades. Beta includes stable releases.
  Switching back to Stable never downgrades an installation. The app waits for a newer stable version.

### Local recovery

After a short typing pause, Desktop saves changes to a generated draft under **Settings folder → Drafts**.
The recovery file includes the edited text, title, routing fields and task suggestions. It stays
local unless you sync that folder. Open the same draft to recover it. The generated note must still
match. Review the destination, confirm new projects again and reselect any tasks before saving.
Changing the destination or Notion database can require choosing **Save to** again. Approval removes
the recovery file. If you delete a recording manually, its recovery file can remain in this folder.
To remove all recovery files, quit Desktop first and remove only the Drafts folder. This discards
unapproved edits. The generated drafts in your recordings remain intact.

Saving settings retains a previous version next to the file. If Desktop cannot read its configuration
at launch, it offers to restore that version before starting the recording and assistant services.
The unreadable file stays in the settings folder for inspection. Check the selected account after recovery.

## Try it

On macOS, click the waveform in the menu bar. During recording, click the microphone to mute or
unmute and click the elapsed time to show or hide the panel. On Windows, use the waveform in the
notification area, including the hidden icons if needed. Hover for the timer or right-click for
the microphone control. Muting affects only the track recorded by notchscribe.

The panel keeps the timer, microphone and **Keep open** control above the scrolling transcript.
Click outside to hide the panel unless you have pinned it or a system picker is open.
The bell shows recent notifications for this session. Opening it clears the unread count.
The menu bar and tray also indicate processing, drafts awaiting review and unread notifications.
Right-click the icon and choose **Quit Notchscribe** to exit.

- **Record → Open transcript…** opens a notchscribe Markdown transcript in memory. Try the
  [fictional meeting](../../../resources/example/transcript.md). Find a speaker or a phrase and use
  **A−** and **A+** to adjust the text. Closing the reader clears its results. Only the selected UTF-8
  file is read, up to 8 MiB. The reader accepts English and Italian section headings.
- **Record** starts each new setup with **Share → Entire screen** on the main display.
  The preview starts automatically while the panel is open and screen access is available.
  The default follows the current main display after waking or reconnecting a monitor.
  If a monitor you chose by name disappears, select another one in **Share**.
  Use **Share** or click the picture to select a monitor, application, window, audio only
  or a saved preset. Reopening the panel keeps your choice for the current call. A missing
  app or window never switches to a display automatically. After a completed or discarded
  recording, screen capture stops. Returning to **Record** opens the main display preview again.
- **Test** uses the selected microphone for up to 20 seconds to show its level. Hiding the panel,
  leaving Record or opening a transcript stops the preview and the microphone test.
- **Today** uses the local Markdown board on both platforms.

## Low space and interrupted recordings

The preview checks available space before recording. Below 20 GB, free some space or choose
**Record anyway**. This is a precautionary warning. The operating system can interrupt capture
earlier or later. The preview checks again during the call and reserves 64 MiB for closing files.

If capture breaks, the panel reopens and reports the interruption. The preview waits two seconds
before a restart, with at most three attempts in two minutes. **Stop** and **Discard** cancel any
pending restart. Check the gaps shown in the final transcript before using the text.

- On Mac, a system interruption can resume with the last confirmed capture filter and microphone.
  Stopping from the macOS sharing menu, losing permission or interrupting a source change ends
  capture. Resumed parts stay in one meeting. The original audio pieces are kept in `pezzi/`.
- On Windows, an interrupted audio device can restart on the same endpoint. An unavailable source
  or a write error ends capture. The panel never switches to another display or microphone on its own.

When recording ends early, the preview queues local transcription of recoverable audio. The note
requires **Generate note** unless the selected preset explicitly requests a draft. On Windows, **Off** keeps transcription manual. If models are
missing, install them and retry. A failed discard never starts automatic transcription.

## Install the Windows preview

Find the Windows installer and its SHA-256 file in the
[shared GitHub release](https://github.com/frabatx/notchscribe/releases/tag/v1.2.1).
The x64 preview needs Windows 10 version 2004 (build 19041) or later. The installer is unsigned.
Use a build you trust and compare the result of
`Get-FileHash .\Notchscribe-Desktop-1.2.1-win-x64-Setup.exe -Algorithm SHA256` with the supplied SHA-256
before opening it. Finish any recordings, save drafts and quit the installed app before updating.
The installer offers English and Italian, includes .NET and Swift and runs for the current
user without administrator rights. Launch **Notchscribe Desktop** from Start (**Notchscribe Desktop Preview** on 1.2.1).
Speech models and the optional assistant CLI are separate.

In **Settings → General → Updates**, check for Desktop releases or download a verified installer.
The app checks the SHA-256 against the GitHub release digest. Run the new installer to update. To remove the app, use **Settings → Apps → Installed apps**.
Setup manages only its own program files and shortcut. It leaves recordings, notes, models,
assistant settings and any earlier portable build in place.

## Record on Windows

[Install the x64 preview](#install-the-windows-preview). Ask everyone before recording.
Use headphones to keep the microphone from picking up the call a second time.

1. Select the source from **Share** or click the preview. Visual modes save
   periodic JPEG snapshots when the picture changes. Check the preview before recording.
   - **Entire screen** includes other apps and notifications. It and **Audio only** record all
     sound on the default playback device selected at the start of capture.
   - **Window** follows one window, even behind another app. **Application** follows the
     frontmost visible window belonging to the selected process. Both use Windows Graphics
     Capture and [process loopback](https://learn.microsoft.com/en-us/samples/microsoft/windows-classic-samples/applicationloopbackaudio-sample/)
     on Windows build 20348 or later. Audio includes the process and its children, which can
     include other tabs. A separate helper process outside that tree may be silent.
   - Keep the source open and unminimized. If it disappears, select it again. A failed
     switch keeps the previous selection. Choose **Entire screen** to restore system audio.
2. Select your microphone and use **Test**. Keep an eye on both meters during the call.
3. For captions, click **Download local speech models** once (about 130 MB from Hugging Face and
   GitHub, verified with SHA-256). Choose English or Italian. **Off** saves the tracks without
   automatic transcription. You can transcribe later from the document icon. Speech processing
   runs on the CPU. Captions arrive after a pause and can lag on a busy machine.
   Optionally choose **Improve final transcripts** to install Parakeet v3 (about 726 MB,
   verified with SHA-256). It uses an [INT8 encoder](https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/tree/1b9656b62082e659d631466eedad15e7fa75b2e0)
   and an [FP32 decoder and joiner](https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3/tree/af7aa55bc3d5b541b3de3d9fe60d4da1b11c1313).
   If you already have the INT8 version, **Upgrade Parakeet v3** downloads just the two
   higher-precision files (about 73 MB). The previous model still works if you skip or
   interrupt the upgrade. Live captions still use Whisper Tiny. With Parakeet installed,
   new final transcripts use an extra pass over both tracks after you stop. This takes
   longer and can change the wording. On the microphone track, the final pass checks for
   speech before raising quiet sections. It also checks for short replies and filters
   matching phrases that trail playback. The original WAV files and live captions stay
   unchanged. A distant voice or background conversation can still be missed or misheard.
4. **Recognize voices** is off by default. Enable it only with everyone's explicit consent for
   this call. During capture the two channels appear as **You** and **Call**. The final transcript
   groups call-side speech and looks for known voices locally. With Parakeet, words without
   a clear speaker nearby stay under **Call**, including words during overlapping turns.
   Speaker changes within a turn can still be missed. With consent, new visual recordings also
   use [Tesseract](https://github.com/charlesw/tesseract) locally on up to 150 sampled snapshots
   after Stop. The shared Teams outline and Meet badge detectors look for repeated speaker
   labels. Check names before using the transcript. No full OCR text is saved or sent to an agent.
5. Press **Record**. You can hide the panel, switch display or microphone, mute the recorded
   microphone, mark a moment or add points. Click the red recording icon in the notification area to reopen the panel and stop.
   **Discard** asks for confirmation before moving the session to the Recycle Bin.
6. **Stop** opens the local transcript panel. Use **Read transcript** or open the recording folder.
   With no models installed, return to **Record** to download them, then retry transcription.
   Set up the assistant below to generate a draft or review a saved one.

## Review on Windows

1. Choose English or Italian in **Settings → General**. In **Providers**, select a trusted, signed-in
   Claude Code or Codex CLI executable (`.exe`). For a separate Claude profile, select its own
   executable launcher or set its config folder. Click **Use for drafts**. The preview remembers that exact file and never switches accounts or
   providers if the launcher fails. Batch and PowerShell scripts are unsupported. Choose **Turn off**
   to disconnect the assistant. The choice is stored in local app data outside the vault.
2. Open the document icon, select a completed recording and check the displayed assistant.
   **Generate note** sends spoken text, marked moments and typed points to the chosen CLI over
   standard input. Its provider may process the text remotely. Recording and transcription
   with the default presets stay local. Audio, images and voiceprints stay on the device.
3. Edit the draft and title. Choose the recording folder, a Markdown root, an Obsidian vault
   or a configured Notion database. Pick an existing project or register one. Check the
   destination before approving. New local projects use `Notes` and `00_Transcriptions` or
   reuse an existing layout. The project map is updated on save for future calls.
   **Suggest…** shares the draft excerpt and project choices only on request. **Review tasks**
   lets you approve individual actions. Only checked changes are applied with the note.
4. Connect an integration in **Settings → Notes**, select its database, review the properties
   and save. Existing environment-based configurations are recognized. Loading projects contacts
   Notion. Publishing a call shares its approved note and transcript.

By default, recordings are saved in `Videos/Notchscribe Desktop`, with mono 16 kHz `mic.wav` and `call.wav`,
meeting metadata and optional frames, markers, points and transcript. Allow about 230 MB per
hour for audio plus space for screenshots. A device failure or low disk space can stop recording
early. Check both tracks in the folder after an interruption.

**People & voices** lets you listen, name, merge, ignore or forget voices. A match needs at least
15 seconds of speech. Teaching a name for later calls needs at least one minute in a call.
Windows uses its own WeSpeaker library under `%LOCALAPPDATA%/Notchscribe Desktop/wespeaker-resnet34`.
Voiceprints stay separate from the meeting files. Forgetting a voice leaves existing transcripts
unchanged. Speech models live in the adjacent `models` directory.

### Verify the Windows preview

Run `dotnet run --project src/desktop/app -c Release --no-build -- --test-windows-recording`
after building. The test uses a temporary folder, generated PCM and invented speaker data.
Passing a second argument with a test directory containing a synthetic 16 kHz mono PCM16
`speech.wav` also downloads and checks the models there and tests the native speech runtime.
The optional `italian.wav` fixture exercises Italian. Include `speech.txt` or `italian.txt`
beside the corresponding WAV to check the final words against the script. The test ignores
case and punctuation and allows up to 10 word edits per 100 reference words. It reports
only counts. It repeats the same check with the speech attenuated on the microphone
track between a hum and a stretch of hiss, checks the timestamps and verifies that the
microphone file was preserved. These tests do not access a live device.

On Windows, `dotnet run --project src/desktop/app -c Release --no-build -- --test-process-audio`
starts a temporary test window and opens process loopback for that child only. With a playback
device, it plays two quiet tones and verifies isolation. Without one it checks activation only.
It never opens the microphone or saves audio.

On a Windows PC, play synthetic speech through the default output while speaking into a headset.
Check the two meters, mute only the microphone, hide and reopen the panel, then stop. Listen to
the separate tracks and compare their timestamps with a marker. Repeat with a clean test display
and verify the saved frames. Then choose one window, cover it with a different app and play
two distinct signals from unrelated processes. Verify only the chosen app is visible and
audible. Switch to **Application**, bring another window of that process forward, then
return to **Entire screen**. Check sound, snapshots and timestamps at each transition.

## Record on Mac

Use the app bundle built below. Ask everyone before recording. Check **Share** and
**Microphone** before pressing **Record**. Click the preview or **Share** to change the source.

- **Entire screen** includes the selected display and system audio. With multiple monitors,
  each display has its own entry. A display can include notifications and other apps.
- **Application…** asks macOS for one application. It can include multiple windows and app audio.
- **Window…** selects one window, with audio from its app. For a Teams call, pick the call window.
- **Audio only** keeps system audio and the microphone, with no pictures.

If macOS requires permission, select a source in the system picker. Use refresh to update
the list of devices. The app keeps the selection in memory for the current setup.

1. Choose Italian, English or **Off** for live captions. macOS may download a language model the
   first time. Grant the preview microphone and screen or system audio access when prompted.
2. During recording, click the elapsed time in the menu bar to reopen the panel. Click the
   microphone beside it to mute or unmute the recording. **Media** shows frames from the
   recorder itself. You can switch source or microphone without starting a new meeting.
   The panel keeps the old selection until the recorder confirms a change. **Mic** and **Call**
   show the two recorded tracks. Clicking outside hides the panel and keeps recording.
   **Mute microphone** silences only your recorded voice. It does not mute your conference app.
3. **Mark moment** adds a timestamp with an optional comment. The text below the markers is saved
   separately. **Stop** finishes the files and opens the transcript panel. The folder button
   reveals the recording. Confirming **Discard** moves just that meeting to the Trash.

By default each session gets its own folder under `~/Movies/Notchscribe Desktop/`. It includes `mic.m4a` and
`call.m4a`, meeting metadata, and, when available, screenshots of changes, speaker readings,
markers, note points and finalized live captions. Screenshots are sampled every two seconds.
If the audio is unreadable or parts could not be joined, check the warning and use **Open folder**
to inspect the files. A silent call track is normal when only the microphone picks up speech.

## First launch on Mac and Windows

Desktop opens **Setup guide** on first launch. Existing installations
keep their preferences. Reopen the guide from **Settings → Setup guide** at any time.

1. Choose your name, note language, recordings folder and captions. This starts no recording.
2. Choose **Obsidian**, **Markdown folder** or **Notion** for approved notes. For Obsidian,
   review the existing call list, select another Base or turn creation off. For Notion,
   connect your integration and select the database. You can check its properties and
   explicitly confirm creating missing views. See [Find past calls](../../../docs/meeting-archive.md).
3. Review the detected accounts. Open a row to inspect it. Use **Add provider** for another
   Claude Code or Codex account. Pick **Use for drafts** to change the account for notes and tasks.
   The current Mac profile stays selected until you change it. Windows starts with drafts off
   unless an account has already been selected.
4. Select the assistants that should receive the three skills. **Install selected** asks for
   confirmation, installs the bundled plugin and checks each installation. You can continue
   without installing anything. Start a new assistant session after installing.
5. Try a sample lookup, then choose **Finish**. The device test searches fictional notes
   and linked transcripts in a temporary directory. Each optional assistant test uses two
   CLI requests, first to generate a search and then to cite the random code and timestamp.
   Confirm only if you want to use that assistant's plan. The test checks the assistant
   and search engine together. It cannot certify plugin activation in another session or
   the agent's own Notion permissions.

**Set up later** discards field edits. Creating a folder, installing skills, saving credentials
and changing a Notion database are separate confirmed actions that take effect immediately.

## Desktop settings

Open **Settings…** in the footer or from the menu bar or tray icon's context menu. With the
panel focused, use **⌘,** on Mac or **Ctrl+,** on Windows. The separate window includes a setup
guide. **Save** applies the changes. **Cancel** discards field edits. Confirmed changes to
credentials, skills, a Notion schema or transferred notes take effect immediately.

- **General** sets the recorder name, notes language, theme, glass and panel position.
  **Panel → Text size** adjusts labels and fields from 11 to 14 pt (default 12 pt).
  Captions and transcript text have their own size in **Voices**. Check
  for updates manually or once daily. The preview checks GitHub for its own platform and installer
  version in shared `v` or dedicated `desktop-v` releases. It verifies the SHA-256 digest
  and leaves installation to you. The stable
  Mac Sparkle feed and temporary development builds are separate.
- **Recording** selects a recordings folder. Changing folders switches the list and keeps
  existing files in place. Saved presets appear in **Record → Share**. They combine a capture source, headphones, voice prompts
  and an optional draft after transcription. Selecting a preset marked **Auto draft** authorizes
  sharing the transcript text, marked moments and typed points with the configured assistant.
  You still review the note before saving. Optional call-end detection watches other apps using
  the microphone. After a sustained call and a gap, choose **Keep recording** within ten seconds
  to cancel the stop.
- **Providers** manages separate accounts and the Claude model. Enter a trusted executable in
  **Command** or select it with the file picker. Set **Config folder** by typing an existing
  directory or choosing it. Two profiles can use the same executable with different folders.
  Claude uses `CLAUDE_CONFIG_DIR` and Codex uses `CODEX_HOME`. A wrapper can set its own directory.
  Leave the folder blank to use the launcher's default. **Check sign-in** checks just the open
  account. Saving a profile change updates Desktop only. A missing selected command or folder
  stops the request. Removing a profile keeps its files and installed skills.
  The API option needs a Claude launcher and a verified Anthropic API key. Secrets use Keychain
  on Mac and the Windows credential vault on Windows. The Mac app shares its Keychain entries.
- **Skills** checks, installs, updates or removes the bundled `meetings`, `note` and `tasks` skills in an agent.
  On Windows first select the matching executable. The Windows skills use the installed Desktop
  bridge and local transcript files. On Mac, use the Desktop bridge for meeting search
  and the original Mac CLI for the existing note and task tools.
- **Voices** sets caption defaults and links to **People & voices**. Every recording requires
  a fresh confirmation before learning voices. The live controls still adjust the current call.
- **Notes** sets defaults for new drafts. Choose Obsidian, Markdown or a connected Notion database.
  Inbox and picture paths are relative to the notes folder. A Notion default loads projects on
  opening a draft. You can override the destination in **Draft**. To copy older calls, save the
  destination first, reopen Notes, select the source, count calls and confirm the copy. Source
  files stay in place. The preview tracks completed copies in its own transfer register.
  See [Find past calls](../../../docs/meeting-archive.md) to create the Obsidian Base or
  Notion views, then ask an agent to verify decisions against the original transcript.
- **Board** selects the Markdown task folder, opens Today and controls the optional task window
  and evening review. Both options start off.

Preferences are stored in `preferences.json` in the preview's own application data directory.
**General → Settings folder** opens it. On first use the preview reads Mac defaults or the
previous Windows launcher configuration. Saving preferences leaves the old files intact.

## Review on Mac

1. **Stop** queues local transcription of the saved audio even when live captions are off.
   The first run may download speech models. Hide the panel and keep working. Quitting waits for
   pending work to finish. Reopen the note icon to choose a recent recording or retry a failed job.
2. **Read transcript** opens the searchable final text. Close the reader to return to the same meeting.
   Transcripts and generated drafts stay in the recording folder across restarts.
3. Check the displayed assistant. **Generate note** or an auto-draft preset sends spoken paragraphs, markers and typed
   points to it. Audio, frame images and the transcript's screen-text section are excluded.
   A named Claude launcher takes priority and an unavailable launcher stops the request.
   On Macs without a pinned profile, **Automatic** can fall back to Codex. Claude Code needs
   support for safe mode.
4. Review the Markdown and edit **Title**. The title sets the first Markdown heading on save.
   **Save to** offers the configured vault, another Obsidian vault, a plain Markdown folder,
   the configured Notion database or the recording folder. Configure your integration in
   **Settings → Notes**. Loading Notion projects uses the integration stored in Keychain.
5. Check **Folder** or **Project**. The preview suggests a route locally from previous choices for
   this meeting and project keywords. Choose **Projects** to override it, browse an existing folder
   or type a relative path such as `Work/Atlas/Reviews`. A trailing slash or backslash is optional.
   A blank local path means the selected root.
   **Suggest…** offers a separate request to the displayed assistant. Confirming shares the title,
   the first 4,000 characters of the draft, project names, relative paths, the selected project's
   folder list and your preference. Review the proposed folder or project before saving.
6. To register a project for future calls, choose **+ New** or **Projects → Use this folder as a
   project…**. Enter a name, optional client and keywords, then choose **Use project**. Check
   the proposed location. **Undo** restores the previous choice. **Save + register** approves
   the note and registers the project. Local folders reuse an existing layout or create `Notes`
   and `00_Transcriptions`. The project is added to the destination's project map. In Notion,
   a Project relation or select field supports registration. Keywords stay on this device.
7. For an existing destination choose **Save note** or **Save to Notion**. A local note uses
   `YYYY-MM-DD - Title.md` and links to the transcript. Existing files are preserved. The
   recording-folder option keeps the simpler `note.md` next to `transcript.md`. Notion receives
   the note, meeting properties and transcript, with the transcript nested under the call.
   **Show note** reveals the actual saved file or opens the Notion page. If saving fails, check
   the message next to the button, correct the draft or destination and retry. Unsaved edits
   last until you quit.

## People & voices on Mac

- In a one-to-one call, the transcript can associate a recurring on-screen name with the
  main remote voice. When multiple screenshots show the English or Italian call controls,
  names seen only before or after that interval are excluded from this inference. Check
  the result before saving, particularly when sharing a screen or switching between windows.
- Recognition is off for each new recording. Ask everyone for explicit permission before enabling
  **Recognize voices on this Mac for this call**. Matching runs during final transcription. Voiceprints,
  including unnamed ones, stay in the local library. Skipping recognition preserves existing voiceprints.
- Choose a recording from the note icon and open **People & voices → This call**. Play a short clip
  to identify an unnamed speaker. **Name** updates their transcript and pending draft. You can also
  include other matching Desktop recordings. Approved notes and stable recordings stay unchanged.
  A call with recognition off can still be labelled manually. It does not teach the library.
- **Ignore** discards the unnamed prints in the selected group. **Rename** corrects a known name for
  future calls. Using another known name merges the voices. **Forget** deletes that person's prints.
  Review the confirmation before making a change.

## Today and the local board

**Today** uses the configured Backlog.md board, or the default tasks folder on a new installation.
Choose **+ Task**, enter a title, assign people, select project tags, priority, date and status, then
save. Search for a person or project and filter by status or due date. Click a title to edit details
and open linked notes. The checkbox completes a task. Choose **Done** to reopen one. Refresh reads
external changes. An outdated edit is rejected so you can reload the current task.

On macOS and Windows, choose **Today → Open board**, press
**Ctrl+Alt+B** with the panel active, or choose **Task board** from the menu bar or tray.
The separate window shows To Do, In Progress, Waiting and Done. Search across the board,
filter by person and project, or use **+** beside a column to add a task. Each column loads
24 cards at a time. Open a card for its ID, assignees and linked references.

Drag a card between columns to update its status in the Markdown task, or open it and use
**Status → Save task**. While dragging, move to the top or bottom edge of a column to scroll.
Press **Esc** to cancel. Drop a card within a column to change its position. Desktop remembers
card order locally for each task folder. Reordering leaves the Markdown files, Today and the
widget in their usual order.

Choose **Widget** in the board to open a small desktop window for this session. Turn on
**Settings → Board → Show the task widget** and save to open it at startup. Drag the name
to reposition it. The widget shows up to six open tasks. Overdue and due-today tasks appear
only in their deadline group, followed by In Progress, Waiting and To Do. Click a title to
edit it, or tick its circle to complete it. Reopen completed tasks from Done. Today, the board
and the widget use one local folder per device. They do not sync files between devices.

Three optional actions show what the displayed assistant will receive before it runs.

- **Suggest details** in a new task sends the title, selections, recorder name and project map names,
  people and keywords. Review the suggested fields and questions, then save or cancel.
- **Review tasks…** in a draft lets you add tasks manually. **Suggest tasks** sends the draft and
  open task summaries for the chosen project, including assignees. Check only the additions and
  closures you want. Saving the note applies those choices and links the tasks to the saved note.
- **Check open tasks… → Check now** sends the recorder name, up to 200 open task summaries and
  up to 100,000 characters from approved Desktop notes for the last seven calendar days.
  It excludes session histories, commits, audio and screenshots. Review the evidence before choosing
  **Close task** or **Keep open**. Enabling **Settings → Board → Review open tasks at 19:00**
  schedules that same request once per evening, catching up when next available. The Desktop
  widget is a small app window that refreshes while the preview is running.

## Build from the repository root

Use .NET SDK 10 and Swift 6.2.4. The Apple Silicon build needs macOS 26 with its SDK.
The Windows build targets x64 with the Visual Studio C++ toolchain and Windows SDK required by Swift.
Build on the target OS so the native Swift reader runs there.

```sh
dotnet restore src/desktop/app --locked-mode
dotnet build src/desktop/app -c Release --no-restore
dotnet run --project src/desktop/app -c Release --no-build
```

For recording on Mac, use `./scripts/build-desktop.sh` to build a standalone app with the permission
descriptions. It signs ad hoc by default. Set `NOTCHSCRIBE_SIGN_IDENTITY` to use a local signing
identity instead. The script prints a new path under `tmp` and leaves the stable app alone.

On Windows x64, run `./scripts/build-desktop.ps1` in PowerShell 7 with the build tools above.
The script prints the package path after testing it with only Windows directories on PATH.
Copy the entire `app` folder to a new location and launch `Notchscribe.Desktop.exe` there.
It includes .NET and Swift. Keep the DLLs beside the executable and leave the system PATH alone.
Speech models are a separate download. This is an unsigned preview for testing.
In the Desktop workflow, adding `[windows-preview]` to the head commit message requests a one-day
Actions artifact. Its separate `tests` folder contains a fake assistant for isolated checks.

To package the same build locally, install Inno Setup 6 and run
`./scripts/package-windows.ps1 -Package <package-path>`. Only the `app` directory goes into the
installer. Use `[windows-installer]` in the same workflow for a one-day Actions artifact containing
the installer and checksum after an install, reinstall and uninstall test.

The panel bundles [Poppins](https://github.com/google/fonts/tree/d50d12f162efc7bde4ce60f64b03949c56c9f317/ofl/poppins)
in regular, semibold and bold weights under the [SIL Open Font License](fonts/poppins/OFL.txt).

## How it fits together

[PanelHost](PanelHost.cs) handles the window. [MenuBar.swift](../macos/MenuBar.swift) and
[WindowsTray](platform/WindowsTray.cs) implement the native icon and position. Both Mac interfaces
use the same [outside click monitor](../../macos/engine/system/OutsideClickMonitor.swift).
[PreviewDevice](platform/PreviewDevice.cs) isolates ScreenCaptureKit and AVFoundation on the Mac
from the GDI, Windows Graphics Capture and WASAPI implementation on Windows.
[WindowsRecordingDevice](platform/WindowsRecordingDevice.cs) feeds two local tracks and the
preview. [WindowsSpeech](platform/WindowsSpeech.cs) reads the growing WAV files with
[sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx), Silero VAD, Whisper Tiny and optional
WeSpeaker embeddings. [WindowsFinal](platform/WindowsFinal.cs) optionally decodes overlapping
windows of audio with Parakeet. It looks for pauses, then matches words near each cut on
the same track to compensate for small timestamp shifts. If there is no reliable match,
it splits at the midpoint of the overlap. [WindowsMicrophone](platform/WindowsMicrophone.cs)
uses the verified Silero model on temporary audio buffers. It checks for level changes
and speech before applying gain. The shared grouping logic receives timed words. Windows
assigns call words to a single overlapping speaker or, in a gap, to a single speaker
within 240 ms. Other words keep the generic track label.
The [Swift bridge](../bridge/WindowsReview.swift) reuses the voice library,
speaker matching, review and Markdown writer. Manual and opted-in assistant actions use the [Windows launcher](../bridge/WindowsAgents.swift).

[DesktopCore](DesktopCore.cs) launches the sibling Swift executable with the `transcript` command.
It sends the selected Markdown through standard input. The [Swift reader](../bridge/main.swift)
uses [EngineCore](../../core/engine/assistant/LiveCall.swift) and returns caption lines as JSON.
The reader receives no file path and starts no server.

[RecordingControls](RecordingControls.cs) manages the shared panel through
[IRecordingDevice](RecordingDevice.cs). The [Mac adapter](platform/MacRecordingDevice.cs) sends
commands to [Swift](../macos/Recording.swift) and receives state, frames, levels and captions.
Both Mac interfaces use [RecordingSession](../../core/application/RecordingSession.swift)
and the [same recorder](../../macos/engine/capture/Recorder.swift).
[ReviewView](ReviewView.axaml.cs) uses a platform service. The [Mac implementation](../macos/Review.swift)
queues the [shared workflow](../../core/application/RecordingWorkflow.swift) in review mode.
The bundled engine creates the transcript. The [note request](../../core/application/ReviewNote.swift)
runs in a temporary directory with the meeting text on standard input.
[ReviewRouting](ReviewRouting.cs) keeps each recording's form separate. The shared
[review routes](../../core/application/ReviewRoutes.swift) validate destinations and handle
project suggestions, project registration, saving and receipts. The Swift command also accepts
`board` requests for the [local board](../../core/engine/tasks/DesktopBoard.swift). The
[voice service](../macos/People.swift) handles local playback and library updates. The Avalonia
panel receives speaker labels and clip metadata without voice vectors.

## Verify the preview

After building, run these checks from the repository root. Rendering and window tests require a
graphical session. Leave the test panel alone while it exercises the native controls.
On Windows replace `net10.0/` with `net10.0-windows10.0.19041.0/` in these paths.

```sh
dotnet .build/desktop/bin/Release/net10.0/Notchscribe.Desktop.dll --test-placement
dotnet .build/desktop/bin/Release/net10.0/Notchscribe.Desktop.dll --test-transcript
dotnet .build/desktop/bin/Release/net10.0/Notchscribe.Desktop.dll --render .build/desktop/previews
dotnet .build/desktop/bin/Release/net10.0/Notchscribe.Desktop.dll --test-shell .build/desktop/shell.log
```

On macOS, run `./scripts/test-panel.sh` to check event routing, and use
`dotnet .build/desktop/bin/Release/net10.0/Notchscribe.Desktop.dll --test-preview .build/desktop/media`
to check video frames from a synthetic window owned by the test.

To test a full local recording on Mac, run the following in a graphical session. The test only
captures its own test windows, injects two audio signals and checks the files. During a second
meeting it switches between two windows, rejects a missing one and tests moving the meeting to
the Trash after confirmation. It never uses the microphone or system
audio. Uncomment the `say` line to check live captions, final transcription and returning from
the reader. Add a `test-recovery` file to simulate a system interruption while the panel is hidden,
a stop from the macOS sharing menu and discard during recovery. The capture test disables assistant calls.
Run `dotnet .build/desktop/bin/Release/net10.0/Notchscribe.Desktop.dll --test-record-controls` for the
simulated low-space, device loss and recovery checks without taking focus.

```sh
trial=$(mktemp -d)
# touch "$trial/test-recovery"
# say -v Alice -o "$trial/speech.wav" --data-format=LEI16@48000 "Domani mattina presentiamo il nuovo progetto. Ci vediamo lunedì."
.build/desktop/bin/Release/net10.0/Notchscribe.Desktop --test-record "$trial"
cat "$trial/recording.log"
```

The [Desktop workflow](../../../.github/workflows/desktop.yml) tests Windows and macOS on main,
the port branch and Desktop 1.x development branches. Add `[windows-installer]` to the commit
message to also test the installer and an in-place upgrade from the published Windows 1.2.1.
