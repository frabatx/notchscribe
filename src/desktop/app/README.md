# notchscribe desktop preview

This branch builds one Avalonia panel for macOS and Windows. The preview has its own icon and
bundle ID. It keeps recordings and preferences separate from the stable Mac app. The Markdown
board and Mac voice library are shared. Changes you confirm there are visible in both apps.

## Try it

On macOS, click the two displays in the menu bar. On Windows, click the waveform in the notification
area, including the hidden icons if needed. Click outside to hide the panel. During a call you can
pin the captions with **Keep open**. The system can also keep the panel open while you choose a file,
pick a screen or respond to a permission request. Right-click the icon and choose **Quit preview** to exit.

- **Record → Open transcript…** opens a notchscribe Markdown transcript in memory. Try the
  [fictional meeting](../../../resources/example/transcript.md). Find a speaker or a phrase and use
  **A−** and **A+** to adjust the text. Closing the reader clears its results. Only the selected UTF-8
  file is read, up to 8 MiB. The reader accepts English and Italian section headings.
- **Media** starts with the main display and remembers your last source. If that source
  disappears, choose another one. The panel never substitutes the whole desktop for a missing
  app or window. macOS can require a new picker grant after a restart. On Windows, select a
  display and press **Show this display**. Keep confidential content off the selected screen.
- **Test** uses the selected microphone for up to 20 seconds to show its level. Hiding the panel,
  leaving Record or opening a transcript stops the preview and the microphone test.
- On Windows, **Demo call**, captions, drafts and people still use samples. **Today** uses real
  local tasks on both platforms. Demo drafts never add sample tasks to your real board.

## Record on Mac

Use the app bundle built below. Ask everyone before recording. Check **Screen or app** and
**Microphone** before pressing **Record**. With screen recording access, opening Record can
start the preview. Click the preview or **Screen or app** to change the source. The preset,
source menu and buttons under the preview all update the same selection.

- **Share entire screen** returns to the last selected display in the session, or the main display.
  Choose a specific monitor from the menu. A display can include notifications and other apps.
- **Share app…** asks macOS for one application. It can include multiple windows and app audio.
- **Share window…** selects one window, with audio from its app. For a Teams call, pick the call window.
- **Audio only** keeps system audio and the microphone, with no pictures.

The desktop preference stores the source identifier locally. Window titles and system picker
grants are excluded. Use refresh to update the list of running apps, windows and devices.

1. Choose Italian, English or **Off** for live captions. macOS may download a language model the
   first time. Grant the preview microphone and screen or system audio access when prompted.
2. During recording, the red menu bar icon reopens the panel. **Media** shows frames from the
   recorder itself. You can switch source or microphone without starting a new meeting.
   The panel keeps the old selection until the recorder confirms a change. **Mic** and **Call**
   show the two recorded tracks. Clicking outside hides the panel and keeps recording.
   **Mute microphone** silences only your recorded voice. It does not mute your conference app.
3. **Mark moment** adds a timestamp with an optional comment. The text below the markers is saved
   separately. **Stop** finishes the files and opens the transcript panel. The folder button
   reveals the recording. Confirming **Discard** moves just that meeting to the Trash.

Each session gets its own folder under `~/Movies/Notchscribe Desktop/`. It includes `mic.m4a` and
`call.m4a`, meeting metadata, and, when available, screenshots of changes, speaker readings,
markers, note points and finalized live captions. Screenshots are sampled every two seconds.
If a capture is incomplete, check the warning on Record and the saved files before starting
transcription manually.

## Review on Mac

1. **Stop** queues local transcription of the saved audio even when live captions are off.
   The first run may download speech models. Hide the panel and keep working. Quitting waits for
   pending work to finish. Reopen the note icon to choose a recent recording or retry a failed job.
2. **Read transcript** opens the searchable final text. Close the reader to return to the same meeting.
   Transcripts and generated drafts stay in the recording folder across restarts.
3. Check the displayed assistant. Only **Generate note** sends spoken paragraphs, markers and typed
   points to it. Audio, frame images and the transcript's screen-text section are excluded.
   The preview reads the Mac note language and assistant preferences at launch. A named Claude
   launcher takes priority and an unavailable launcher stops the request. There is no automatic
   switch to a different assistant. Claude Code needs support for safe mode.
4. Review the Markdown and edit **Title**. The title sets the first Markdown heading on save.
   **Save to** offers the configured vault, another Obsidian vault, a plain Markdown folder,
   the configured Notion database or the recording folder. The preview remembers the last local
   destination separately. Choosing **Notion** reads the existing integration from Keychain and
   loads its projects. Configure the integration in the stable Mac app and reopen the preview first.
5. Check **Folder** or **Project**. The preview suggests a route locally from previous choices for
   this meeting and project keywords. Choose **Projects** to override it, browse an existing folder
   or type a relative path such as `Work/Atlas/Reviews`. A blank local path means the selected root.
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
   **Show note** reveals the actual saved file or opens the Notion page. Unsaved edits last
   until you quit.

## People & voices on Mac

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

Three optional Mac actions show what the displayed assistant will receive before it runs.

- **Suggest details** in a new task sends the title, selections, recorder name and project map names,
  people and keywords. Review the suggested fields and questions, then save or cancel.
- **Review tasks…** in a draft lets you add tasks manually. **Suggest tasks** sends the draft and
  open task summaries for the chosen project, including assignees. Check only the additions and
  closures you want. Saving the note applies those choices and links the tasks to the saved note.
- **Check open tasks… → Check now** sends the recorder name, up to 200 open task summaries and
  up to 100,000 characters from approved Desktop notes for the last seven calendar days.
  It excludes session histories, commits, audio and screenshots. Review the evidence before choosing
  **Close task** or **Keep open**. This check is manual. The scheduled evening check and widget
  remain in the stable Mac app.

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
identity instead. The script prints a new path under `tmp` and leaves the stable app alone. On Windows, keep the Swift runtime installed. A Windows installer is still to come.

## How it fits together

[PanelHost](PanelHost.cs) handles the window. [MenuBar.swift](../macos/MenuBar.swift) and
[WindowsTray](platform/WindowsTray.cs) implement the native icon and position. Both Mac interfaces
use the same [outside click monitor](../../macos/engine/system/OutsideClickMonitor.swift).
[PreviewDevice](platform/PreviewDevice.cs) isolates ScreenCaptureKit and AVFoundation on the Mac
from the GDI and WinMM implementation on Windows.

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
the reader. The capture test disables assistant calls.

```sh
trial=$(mktemp -d)
# say -v Alice -o "$trial/speech.wav" --data-format=LEI16@48000 "Domani mattina presentiamo il nuovo progetto. Ci vediamo lunedì."
.build/desktop/bin/Release/net10.0/Notchscribe.Desktop --test-record "$trial"
cat "$trial/recording.log"
```

The [Windows workflow](../../../.github/workflows/desktop.yml) runs only on the port branch.
