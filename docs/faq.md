# notchscribe FAQ

Back to the [README](../README.md) · the [guide](guide.md) · [Find past calls](meeting-archive.md)

- [Does the desktop preview record real calls?](#does-the-desktop-preview-record-real-calls)
- [Is there a Windows version?](#is-there-a-windows-version)
- [How do I find calls without a project?](#how-do-i-find-calls-without-a-project)
- [Can I try it without recording anyone?](#can-i-try-it-without-recording-anyone)
- [Where is the app after I open it?](#where-is-the-app-after-i-open-it)
- [How much does it cost?](#how-much-does-it-cost)
- [Do I have to tell the people in the call?](#do-i-have-to-tell-the-people-in-the-call)
- [Can I use a separate Claude account on one Mac?](#can-i-use-a-separate-claude-account-on-one-mac)
- [The assistant says a model isn't supported](#the-assistant-says-a-model-isnt-supported)
- [Notifications say there's no sound from the call](#notifications-say-theres-no-sound-from-the-call)
- [macOS asks for the permissions again after every update](#macos-asks-for-the-permissions-again-after-every-update)
- [Screen recording stays grey in the setup guide](#screen-recording-stays-grey-in-the-setup-guide)
- [The voices in the transcript have no names](#the-voices-in-the-transcript-have-no-names)
- [Can I transcribe a recording or a video I already have?](#can-i-transcribe-a-recording-or-a-video-i-already-have)
- [I already use Obsidian, Notion or another folder. Can I move my notes?](#i-already-use-obsidian-notion-or-another-folder-can-i-move-my-notes)

### Does the desktop preview record real calls?

Yes, on Mac and Windows. **Record** starts local capture in Notchscribe Desktop. Clicking outside hides
the panel while the recording continues. Click the red icon in the Mac menu bar or Windows notification area, then choose
**Stop**. The [desktop preview](../src/desktop/app/README.md) transcribes the audio locally and
opens the review panel. **Generate note** is optional. It shares the spoken transcript, markers and
typed points with the named assistant. The folder button reveals the recording. In a draft, **Save to**
chooses the destination. **Projects** lists existing routes. **+ New** prepares a project for approval.
**Suggest…** explains which details a separate assistant request would share. Saving to Notion sends
the approved note and transcript to the configured database. **Show note** reveals the saved file or
opens its Notion page.
On Windows, [download the speech models](../src/desktop/app/README.md#record-on-windows)
for local transcription and [configure an assistant](../src/desktop/app/README.md#review-on-windows)
if you want drafts. **Today** edits local Markdown tasks on both platforms. On Mac, **People & voices** shares the stable app’s voice library. Enabling recognition
stores voiceprints locally for that call. Ask everyone first. The [desktop guide](../src/desktop/app/README.md#today-and-the-local-board)
describes the optional assistant requests for tasks.

### Is there a Windows version?

Yes. The [1.2.1 public beta](https://github.com/frabatx/notchscribe/releases/tag/v1.2.1) includes an unsigned x64 installer.
The [Windows guide](windows.md) covers setup, local transcription and assistant access.

### How do I find calls without a project?

Use the inbox in Obsidian or Markdown, or filter for an empty project in the Notion meetings database.
Transcripts kept only in the recording folder stay on that device. See [Find past calls](meeting-archive.md)
for the difference between searching meeting notes and checking a transcript.

### Can I try it without recording anyone?

In Desktop, open **Settings → Setup guide** and try the local sample lookup.
You can also open a [fictional transcript](../resources/example/transcript.md) with **Record → Open transcript…**.
The [stable Mac walkthrough](demo.md) uses fictional data and needs no account.

### Where is the app after I open it?

In Desktop, open the waveform in the Mac menu bar or Windows notification area.

For the original Mac app, look in the Mac menu bar for a waveform, bell, document or hourglass. Click it or press **⌃⌥N** to show
the panel. Right-click for **Setup guide…**, **Settings…** and **Task board**. There is no Dock icon.

### Does clicking outside the panel stop a recording?

No. It hides the panel and the call keeps recording. To follow captions while working elsewhere, turn on
the pin during the call. Click the menu bar timer to reopen the panel and choose **Stop** to finish.

### How much does it cost?

Transcription runs locally. Assistant requests use your Claude Code or Codex account and count towards
its usage limits. With an Anthropic API key, requests can incur usage charges, including the setup trial
and board checks. The recording folder's `costi.json` contains usage data when the assistant reports it.

### Do I have to tell the people in the call?

Yes. Recording a conversation has different rules from country to country and from company to company: always tell
the participants and ask for their consent before recording. For the voice library, ask each person explicitly: a
voiceprint is biometric data (see the [notice in the README](../README.md)).

### Can I use a separate Claude account on one Mac?

Yes. Select your [Claude Code launcher](guide.md#use-a-separate-claude-code-profile) for that Mac.
If the launcher is unavailable, check its filename and executable permissions. If it is signed out, follow
the sign-in command in **Settings → Assistant**. The app will not switch to a different Claude account.
Select **Claude with the subscription** if you also want to prevent Automatic mode from trying Codex.

### The assistant says a model isn't supported

It happens when the model chosen for Claude Code or Codex can't be used: for Codex, typically, a copy of Codex older
than the model set in `~/.codex/config.toml`. notchscribe doesn't stop: it uses the newest Codex on your Mac, and if
the model still isn't available it writes the note with the best model that copy offers and tells you so with a
notification. For Claude it tries again with Claude Code's default model. To get your model back, update the
assistant (for Codex, in Terminal: `codex update`).

### Notifications say there's no sound from the call

No sound from the call has reached notchscribe for 2 minutes: the note will only have your voice. While the call is
on, choose **Main screen** as the source in Media: it takes all the Mac's sound. If the sound still doesn't come back,
restart the Mac after the call.

When a Teams recording has a readable microphone track but the call track is missing or unreadable, the transcript
warns that remote voices may be missing. Check the original recording before relying on the note. An in-person
recording can use the microphone alone.

### macOS asks for the permissions again after every update

The DMG uses an ad hoc signature, so macOS can ask for permissions again after an update.
For source builds, [use the same local certificate](guide.md#3-create-a-certificate-recommended)
each time to help macOS recognize the updated app.

### Screen recording stays grey in the setup guide

Open System Settings › Privacy & Security › Screen & System Audio Recording, turn notchscribe's switch off and on
again, then press "Reopen notchscribe" in the setup guide. macOS applies this permission only after the app restarts.

### The voices in the transcript have no names

Names come from the screen: with Teams and Meet the recording has to show the call (for Meet, with its tab in front
in the browser). In one-to-one calls Teams doesn't highlight who's speaking. Name the voices with **Who's this?** and
turn on the voice library: from the next call on it recognizes them by itself.

### Can I transcribe a recording or a video I already have?

Yes, from Terminal: `notchscribe-engine path/to/video.mp4` makes a new folder named after the video, next to it, with
`transcript.md` inside. It works with downloaded Teams recordings, OBS, and any audio or video. For MKV and other
formats macOS can't read you also need ffmpeg (`brew install ffmpeg`).

If Terminal says `command not found`: the command is there only if you installed it in the setup guide's
[**Skills & connections**](guide.md#open-notchscribe-and-follow-the-setup-guide) step (**Install**, next to
"notchscribe-engine command"). If you did, your Terminal doesn't look in `~/.local/bin`: type
`~/.local/bin/notchscribe-engine` instead, or add that folder to your PATH.

### I already use Obsidian, Notion or another folder. Can I move my notes?

Yes. In **Settings › Notes** there's **Bring in your existing calls**: choose where they are now, press **Count** to
see how many there are, then **Bring in**. It copies notes, transcripts and pictures from one place to another
(Obsidian, folder, Notion), without touching the originals. The setup guide's **Where notes go** step takes you there
too: **Already have calls elsewhere?** › **Open**.
