# notchscribe guide

Everything the [README](../README.md) leaves out: installing step by step, a call from start to finish, what you use
every day and where your files are. Questions and problems are in the [FAQ](faq.md).

This guide covers the stable Mac app. The separate [desktop preview](../src/desktop/app/README.md)
saves Mac recordings in `~/Movies/Notchscribe Desktop/` and transcribes them locally after **Stop**.
Open the note icon to read the transcript. **Generate note** shares spoken text, markers and typed
points with the displayed assistant. Edit **Title**, then choose **Save to** and **Projects** to
route the note to a vault, Markdown folder, configured Notion database or recording folder.
For past calls, see [meeting search and archive views](meeting-archive.md).
Use **+ New** to register a project when you save. [See the review steps](../src/desktop/app/README.md#review-on-mac).
On Mac, open **People & voices** to play clips and name speakers from Desktop recordings.
Voice recognition starts off for each call. **Today** edits the local task board on Mac and Windows.
Use **Review tasks…** to choose additions and closures before saving.
On Windows, [install the preview](../src/desktop/app/README.md#install-the-windows-preview),
[download the speech models](../src/desktop/app/README.md#record-on-windows) and
[set up the optional assistant](../src/desktop/app/README.md#review-on-windows).

- [Installation, step by step](#installation-step-by-step)
- [Your first call](#your-first-call)
- [Every day](#every-day)
- [Where your files are](#where-your-files-are)

---

## Installation, step by step

| | |
|---|---|
| **Mac** | Apple Silicon (M1 or later) with **macOS 26** or later |
| **Developer tools** | The DMG needs no compiler. Building from source needs Apple's Command Line Tools with Swift 6.2 and the macOS 26 SDK. |
| **Space** | Allow about 500 MB for models and extra space for your recordings. A source build needs several more GB. |
| **An assistant for the notes** | **Claude Code** (with a Claude subscription or an Anthropic API key) or **Codex** with a ChatGPT account (notchscribe uses the newest Codex on your Mac: the command for Terminal or the one inside the ChatGPT app). Without an assistant the app still records and transcribes, but it doesn't write the note |
| **Where to keep the notes** (optional) | Obsidian, any folder, or Notion |

For a quick look, [follow the sample meeting](demo.md). Choose **one** installation method below.
The first transcription needs an internet connection to download the models.

### Install the Mac app

1. Download [notchscribe-1.1.3-arm64.dmg](https://github.com/frabatx/notchscribe/releases/download/v1.1.3/notchscribe-1.1.3-arm64.dmg).
   If you already have notchscribe, [check where it is installed](#updating-and-uninstalling) first.
2. Open the DMG in Finder. Drag **Notchscribe** to **Applications** and wait for the copy to finish.
3. Eject the notchscribe volume. Open **Notchscribe** from Applications and [follow the setup guide](#open-notchscribe-and-follow-the-setup-guide).

The app is signed ad hoc. Apple has not verified the developer or notarized this build.
If macOS blocks it for that reason, first check the download and decide whether you trust the source.
After trying to open the copied app, you can choose **System Settings → Privacy & Security → Open Anyway**
and confirm the prompt for Notchscribe. Managed Macs may restrict this option.
Keep Gatekeeper enabled. Stop if macOS reports malware, damage or tampering.
[Apple explains the different warnings](https://support.apple.com/en-us/102445).

The optional task scripts need Python 3. On a Mac without Apple's Command Line Tools, macOS may offer to
install them when a script runs.

### Verify a download

Save [SHA256SUMS](https://github.com/frabatx/notchscribe/releases/download/v1.1.3/SHA256SUMS)
in the folder containing the file you downloaded. In Terminal, go to that folder and run the matching command.

```bash
# Disk image
grep '  notchscribe-1\.1\.3-arm64\.dmg$' SHA256SUMS | shasum -a 256 -c -

# Source ZIP
grep '  notchscribe-source\.zip$' SHA256SUMS | shasum -a 256 -c -
```

Check for the exact filename followed by `OK`. If verification fails, discard the download.
The checksum file covers the DMG, the source ZIP and Sparkle's signed update feed. GitHub generates separate archives labeled **Source code**.

### Build from source

Skip these four steps if you installed the DMG.

#### 1. Install the developer tools

Open **Terminal** (find it with Spotlight, ⌘ Space) and type:

```bash
xcode-select --install
```

A macOS window opens: choose **Install** and wait until it's done. If it says they're already installed, you're all
set.

#### 2. Download notchscribe

Download [notchscribe-source.zip](https://github.com/frabatx/notchscribe/releases/download/v1.1.3/notchscribe-source.zip)
for version 1.1.3. You can [verify the ZIP](#verify-a-download) before extracting it.

Extract the ZIP and find the folder containing `Package.swift` and `scripts/`. In Terminal, type `cd `
(with the space), drag that folder into the window and press Return. If you cloned the repository,
use the same steps from your checkout.

#### 3. Create a certificate (recommended)

macOS uses the app's signature to recognize it. Signing successive source builds with the same local
certificate helps preserve microphone and screen recording permissions.

1. Open **Keychain Access** (with Spotlight).
2. From the **Keychain Access** menu choose **Certificate Assistant** › **Create a Certificate…**
3. Name: **`Notchscribe Local Signing`** (exactly like that). Identity Type: **Self-Signed Root**. Certificate Type:
   **Code Signing**. Then **Create**.

The script in the next step finds it on its own. If you already have an Apple developer certificate, you can use that
instead: `export NOTCHSCRIBE_SIGN_IDENTITY="certificate name"` before step 4.

#### 4. Build and install

In Terminal, inside the notchscribe folder:

```bash
./scripts/build-app.sh
```

The first time it takes a few minutes (it downloads the libraries and builds everything). When it's done, the app is
in `~/Applications/Notchscribe.app`.

### Open notchscribe and follow the setup guide

If you installed from the DMG, open Notchscribe from Applications. For a source build, run this command.

```bash
open ~/Applications/Notchscribe.app
```

Look in the menu bar at the top right of your screen. Click the waveform icon or press **⌃⌥N** to open the
panel. The icon can change to a bell, a document or an hourglass. The app runs without a Dock icon.
Right-click the icon and choose **Setup guide…** to reopen the first-run guide.

| Step | What you do |
|---|---|
| **Welcome** | type your name: it's how notchscribe recognizes your voice and knows which tasks are yours |
| **Permissions** | allow the microphone, screen and audio recording, notifications. For the screen macOS wants the app to reopen: there's a button for that |
| **Assistant** | the guide checks whether Claude Code or Codex are installed and signed in; if not, it gives you the command to paste into Terminal. If you'd rather pay per use, paste an Anthropic API key: Claude Code is still needed, the key only changes who pays |
| **Skills & connections** | optional: installs notchscribe's skills (`notchscribe:note` and `notchscribe:tasks`) in Claude Code and Codex, the `notchscribe-engine` command (in `~/.local/bin`) and the connection to the call in progress. The skills come with a hook: when your assistant edits files or commits in a project of your project map, it adds that project's open tasks to that same session (only there), so it can offer to close them |
| **Where notes go** | choose Obsidian (the guide finds your vaults on its own), a folder or Notion |
| **Board** | Choose a task folder and learn how to add the widget. Automatic evening checks start off on new installations. |
| **Try it** | [Use the fictional call](demo.md#try-it-in-the-app) to request a draft from your assistant. Saving writes to the selected destination. Finish moves the example to the Trash. |

You can skip any step and do it again whenever you like (icon menu › **Setup guide…**). The first time, the engine
downloads the transcription models (about 500 MB), once.

With **Automatic** selected, the app may switch from Claude to Codex if Claude is unavailable.
Choose a specific assistant in **Settings → Assistant** if you want to limit requests to one provider.
Read [Your data](../README.md#your-data) before preparing your first note.

### Use a separate Claude Code profile

If you already start Claude Code through a personal launcher in `~/.local/bin`, you can select it on this Mac.
Create a plain text file named `claude-profile` in `~/Library/Application Support/notchscribe/`. Write only the
launcher's filename, for example `claude-work`, on one line. The launcher must pass through the command arguments
and handle its own sign-in. Choose the subscription option to use it. The API key option is disabled for this profile.

Open **Settings → Assistant** to check the launcher and its sign-in. This choice applies to Claude requests,
plugin and MCP checks, and `notchscribe-engine context --briefing`. It leaves your Codex selection unchanged.
If the launcher is missing, Claude stays unavailable. Move the preference file out of that folder to restore
automatic Claude discovery.

### Updating and uninstalling

**On 1.1.3 from the DMG**, see [automatic installation](#automatic-installation) for future updates.

**On 1.1.1 or earlier**, download 1.1.3 manually using the [installation steps](#install-the-mac-app).
Those versions don't check for updates.

**Version 1.1.2 and local source builds** check GitHub at launch and every 24 hours while running. After an error the app
tries again in an hour. It looks for a newer stable release with a matching Apple Silicon DMG and
checksums. Disable **Automatically check for updates** in **Settings → General** to stop background
requests. You can still right-click the menu bar icon and choose **Check for Updates…**.

1. When the panel is idle, choose **View Update…** or **Later** to hide that version's banner for a day.
2. In **Settings → General**, **What’s New** opens the release notes on GitHub. **Download DMG** fetches
   the checksums and disk image. The app checks file sizes and SHA-256 against GitHub's release metadata
   and the matching entry in `SHA256SUMS`. If verification fails, no DMG is saved. Check again later.
3. Choose **Show in Finder** to locate the verified file in Downloads. A new copy gets a unique name
   if that filename already exists. Verification checks integrity against the release. The app still
   uses an ad hoc signature and [macOS may ask you to confirm](#install-the-mac-app).

Finish any recording and transcription, review pending drafts and quit notchscribe from its menu bar icon before updating.
Keep one copy in the same folder so shortcuts and integrations can still find it.

- **DMG:** drag the new app over your installed copy, choose **Replace**, eject the image and reopen the app.
  If switching from a source build in `~/Applications`, drag onto that folder in Finder instead of the
  DMG's Applications shortcut. macOS may ask for permissions again.
- **Source build:** update the source, run `./scripts/build-app.sh` and reopen `~/Applications/Notchscribe.app`.
  Use `--stage-only` to verify a temporary bundle without replacing the installed app.
- In **Skills & connections**, update the plugin for each assistant you use. Restart open assistant sessions.
- To **uninstall**, quit the app and move your copy of `Notchscribe.app` to the Trash. Your
  [recordings, notes and settings](#where-your-files-are) stay in place.

### Automatic installation

The 1.1.3 DMG is the first release with Sparkle. Install it manually once using the steps above.
If you build from source with a local certificate, keep rebuilding from source to preserve your signature.

On a Sparkle-enabled build, open **Settings → General → Software updates**. Automatic checks are on by
default and respect your previous choice. **Download updates automatically and install on quit** is off
by default. Turn it on to let Sparkle verify the signed feed and disk image, then install the update when
you quit notchscribe from its menu. Closing the panel leaves the app running. Open notchscribe again to
use the new version. You can also use **Check for Updates…** to review and install updates yourself.

Finish calls and processing and review pending drafts before updating. If a staged update has to wait,
quit again after the work is done. If macOS needs authorization, it may ask you to confirm. A Sparkle
signature verifies the update against the key in your installed copy. macOS can still show security
warnings or ask again for permissions on an ad hoc build.

---

## Your first call

### Before: choose what to record

Click the icon in the menu bar or press ⌃⌥N. A bell means there is an unread alert. The same click opens
the panel on that display. Click the icon again or click outside to hide it, even when it opened automatically.
During a call, use the pin to keep captions visible while working in another app.
If the panel is out of sight, reopen the running app
from Finder. In the panel, **Media** shows a preview of what will go into the recording.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="readme/panel-dark.png">
    <img src="readme/panel-light.png" alt="The panel before the call, with the Teams preview" width="440">
  </picture>
</p>

- **Teams:** the call's window when notchscribe recognizes it (even when other windows cover it), plus Teams' audio, so
  chat and calendar stay out. When it can't tell which window is the call, it records all of Teams' windows on that
  screen.
- **Or:** an app (for example the browser, for Meet), a single window, a whole screen, or audio only.
- **Microphone:** the Mac's or your headphones'; the **Test** button shows you whether it hears you.

**Presets** (Teams call, Full screen, Audio only…) set what kind of thing to record, whether you use headphones,
whether to prepare the note and whether to recognize voices; you edit them in **Settings › Recording**. A source you
pick in the Media box stays until you pick another preset. The microphone is the same for every preset. You don't
have to think about it every time: when a call app turns the microphone on, notchscribe opens the panel by itself and
asks whether to record.

### During: follow, mark, jot down

Press **Record** (or ⌃⌥R from any app). In the menu bar the icon turns into a red microphone with the time.

- **Live captions:** to follow along, with the name of who's speaking when Teams or Meet show it. They're only a
  guide: the real transcript comes afterwards, and it's much more accurate.
- **Mark moment** (⌃⌥M): a star ⭐ at that point, with a few words if you like. In the note it becomes a point not to
  miss.
- **Points the note must include:** write what the note must not forget ("ask who sends the summary").
- **Mute microphone** (⌃⌥S): those stretches stay out of the recording.
- **Discard:** for the call you don't need. The recording goes to the Trash, with no transcript and no note.
- **Call sound check:** if no sound comes from the call for 2 minutes while a call app is using the microphone,
  the panel opens on **Notifications** to tell you: the note would only have your voice. It tells you again when the
  sound is back.

When the call ends (the call app lets go of the microphone), the recording usually stops by itself after a 10-second
countdown, unless you press **Keep recording**; you can turn this off in **Settings › Recording** ("Stop recording
when the call ends"). If it keeps going (for example because another app is still using the microphone), press
**Stop** (or ⌃⌥R).

### After: transcript, voices and note

You don't have to wait: the transcript and the note are prepared in the background, and meanwhile you can record
another call. A notification tells you when they're ready.

**Notifications** (the bell at the bottom of the panel, with a red dot and a number when there's something new) keep
in one place everything the app has to tell you: a note or a transcript that failed, with **Write the note again** or
**Transcribe again**, problems during a recording (a track not being saved, the disk almost full, the recording
restarting by itself), a note saved to Notion with problems, an evening check that didn't run. The same thing
happening again stays a single line ("×3"). They don't open the panel, except when the call's sound stops arriving.

<p align="center">
  <img src="readme/transcript-dark.png" alt="The transcript ready, with the names of who spoke" width="440">
</p>

If a voice is left without a name, you listen to it in the panel with ▶︎ and name it with **Who's this?**. The name
goes into this call's transcript and, unless you untick the box for it, into the other recordings where the same voice
was heard; notes you already saved don't change. If the voice library is on, next time it's recognized by itself.

Then the **note's draft** arrives:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="readme/draft-dark.png">
    <img src="readme/draft-light.png" alt="The note's draft, with the chosen folder and the tasks found in the call" width="440">
  </picture>
</p>

1. **Goes in:** the folder the assistant chose, with the reason ("like last week's note"). From the menu you pick
   another one or create a new one.
2. **The note:** summary, positions (who argued what), conclusions (decided, postponed, open), action items. **Open
   draft** opens it in your editor if you want to change something; **Redo the draft** rewrites it taking into account
   the points you add.
3. **Tasks from the call:** the ticked ones go on the board when you save.
4. **Tasks the call shows as done or no longer needed:** tasks already on the board that the call talked about as
   finished or unnecessary. Each starts unticked: it's closed only if you tick it.
5. **Save to Obsidian** (or **Save to folder**, or **Save to Notion**).

### Where you'll find the note

Every call becomes two files linked to each other:

- **the note**, in the folder shown in **Goes in** (the project's folder or one of its subfolders):
  `2026-11-24 - Weekly sync.md`, with the useful screenshots;
- **the transcript**, in `00_Transcriptions` at the top of the project's folder (for a note outside your projects, next
  to the note): the exact words, with who said them and when.

Both have the same properties at the top (date and time, project, client, participants, meeting): in Obsidian you
filter and group them, and an assistant uses them as the memory of your calls.

Which folder belongs to which project is written in the **project map**, the note `00 - Projects and people map.md`
in your notes folder; without it, notes go in the folder for notes without a project.

---

## Every day

### Today and the task board

<table>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="readme/today-dark.png">
        <img src="readme/today-light.png" alt="The Today section of the panel">
      </picture>
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="readme/widget-large-dark.png">
        <img src="readme/widget-large-light.png" alt="The Board widget on the desktop">
      </picture>
    </td>
  </tr>
</table>

- **Today**, in the panel: late tasks and today's, and the ones you're waiting for from others. With **New task…**
  you write it in your own words ("send Giulia the plan by Friday"): the assistant asks you a question if something's
  missing, then puts it on the board.
- **Board** (⌃⌥B): four columns, To Do, In Progress, Waiting, Done.
- **Widget** for the desktop or Notification Center, in three sizes: right-click the desktop › **Edit Widgets…** and
  search for "notchscribe".
- **Evening check** is off on new installations. Existing installations keep their previous setting.
  In **Settings → Board**, enable “Look for tasks already done every evening” to run it from 7 PM.
  **Check now** requests a single review. With automatic checks off, you confirm that request first.
  With open tasks, the assistant can receive up to a week of notes, dated documents, Claude Code and Codex
  session content across profiles, and Git commits. This may include activity before you enabled the check.
  Review each proposal on the board and choose **Close** or **No**. See [Your data](../README.md#your-data).

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="readme/board-dark.png">
    <img src="readme/board-light.png" alt="The task board with its columns" width="100%">
  </picture>
</p>

Tasks are plain Markdown files in `~/Tasks`, in the [Backlog.md](https://github.com/MrLesk/Backlog.md) format: you can
read and edit them without notchscribe too.

### People & voices

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="readme/people-dark.png">
    <img src="readme/people-light.png" alt="The people recognized by their voice" width="440">
  </picture>
</p>

The library starts off. Enabling **Recognize voices with the library** in the panel or in Settings asks for
confirmation for that preset. The choice carries over to future calls using it. Check everyone's agreement
before recording each time. Turning the option off leaves existing voiceprints in place.

> [!IMPORTANT]
> Voiceprints are biometric data: turn the library on only if the people it learns have agreed (see the
> [notice in the README](../README.md)). They stay on your Mac only. They never end up in the notes, in the vault or
> with an assistant. In **People & voices** you delete a person's voice with the trash button. The voices still
> without a name are kept only to suggest them to you there: each one goes away when you name it with **Who's this?**
> or ignore it with the crossed-out eye button ("Don't suggest it again").

### Claude during the call

notchscribe has a small local server (MCP, the standard way to give an assistant tools) that the setup guide connects
to Claude Code and Codex, in the **Skills & connections** step. While the call is going on you can ask:

- "What did Marco say about the reports?"
- "Did we already talk about this last week?"
- "Who's speaking right now?"
- "Redraw in draw.io the diagram they're showing."
- "Add to the note: call the client back on Monday."

During the call Claude reads the live captions and the screen; once the call is over, the full transcript. Through
this connection the call reaches Claude only when you ask it something.

The setup guide doesn't connect the Claude desktop app. To do it by hand, add this to
`~/Library/Application Support/Claude/claude_desktop_config.json` and restart the Claude app. The example uses the DMG installation.
For a source build, use the absolute path under your home folder instead. If the file already has
`mcpServers`, add only the `notchscribe` entry.

```json
{
  "mcpServers": {
    "notchscribe": {
      "command": "/Applications/Notchscribe.app/Contents/MacOS/notchscribe-engine",
      "args": ["mcp"]
    }
  }
}
```

---

## Where your files are

| What | Where |
|---|---|
| Recordings (one folder per call) | `~/Movies/`, or the folder you chose in **Settings › Recording** |
| Settings | `~/Library/Application Support/notchscribe/settings.json` |
| Voice library | `~/Library/Application Support/notchscribe/voci.json` |
| Voices still without a name | `~/Library/Application Support/notchscribe/voci-sconosciute.json` |
| Notifications (the last 60, up to 30 days) | `~/Library/Application Support/notchscribe/notifiche.json` |
| API key and Notion integration, if you use them | the Mac's Keychain |
| Notes and transcripts | where you chose (vault, folder or Notion) |
| Task board | `~/Tasks`, or the folder you chose in **Settings › Board** |
| The app's log | `~/Library/Logs/notchscribe.log` |
