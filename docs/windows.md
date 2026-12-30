# Windows Desktop preview

[Home](../README.md) · [Both installers](https://github.com/frabatx/notchscribe/releases/tag/v1.1.3) · [Find past calls](meeting-archive.md)

## Install or update

Use Windows 10 build 19041 or newer, or Windows 11, on x64. The installer includes .NET and
Swift. It installs **Notchscribe Desktop Preview** for your Windows account.

1. Download the [1.0.1 installer](https://github.com/frabatx/notchscribe/releases/download/v1.1.3/Notchscribe-Desktop-1.0.1-win-x64-Setup.exe)
   and its [SHA-256 file](https://github.com/frabatx/notchscribe/releases/download/v1.1.3/Notchscribe-Desktop-1.0.1-win-x64-Setup.exe.sha256)
   to the same folder. The preview is **unsigned**. Only use a source you trust.
2. Open PowerShell in that folder and run the check below. Stop if the values differ.
3. Finish recordings and processing, save pending drafts and choose **Quit preview** from
   the tray menu. Run the installer and open the app from Start.
4. Open the waveform near the clock, including the hidden icons if needed. Click outside
   the panel to hide it. Hiding the panel leaves a recording running.

```powershell
$file = 'Notchscribe-Desktop-1.0.1-win-x64-Setup.exe'
$expected = ((Get-Content -LiteralPath "$file.sha256" -Raw).Trim() -split '\s+')[0]
if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $expected) {
    throw 'Checksum mismatch'
}
'Checksum matches'
```

Install this update manually if you have an earlier preview. Starting with 1.0.1,
**Settings → General → Updates** checks the Windows installer version on the shared
release and can download and verify a newer installer. Run the verified file to finish.
The Mac version number and Sparkle feed are independent.

## First call

- **Share** starts on the main display with a live preview. Click the preview or use the
  same menu to choose a display, application, window or audio only. The entire screen can
  include notifications and other apps. App and window audio isolation requires build
  20348 or later. Check your source and microphone before recording.
- **Download local speech models** once for captions in English or Italian (about 130 MB).
  Optional **Improve final transcripts** installs Parakeet v3 (about 726 MB) for another
  pass after the call. You can record without models and transcribe later.
- Ask everyone for consent before recording. Voice recognition needs separate permission
  on every call. Right-click the tray icon to mute the recorded microphone. Hover for
  elapsed time. Stop from the panel, then review the transcript and speaker names.
- In **Settings → General → Panel**, set text size from 11 to 14 pt. **Voices** has a
  separate setting for captions and transcripts. **Recording** manages presets and storage.
- To try the reader without recording, save the [fictional transcript](../resources/example/transcript.md)
  as a Markdown file and choose **Record → Open transcript…**.

## What leaves the PC

Recording and speech processing run locally. Models download separately. Update checks
contact GitHub. You can leave the assistant **Off** and still use local transcription.

To draft notes, select a trusted, signed-in Claude Code or Codex executable in
**Settings → Assistant**. **Generate note** sends transcript text, marked moments and typed points to
that assistant. Its provider may process the text remotely. A preset with **Auto draft**
does this after transcription. **Suggest…** can also share an excerpt and project choices.

Review the title, project, note and tasks before saving. Publishing to Notion sends the
approved note and transcript to the selected workspace. Cloud backup or sync can copy
files from a local folder independently. [See the storage and search guide](meeting-archive.md).

## Source and troubleshooting

The [Desktop source for this installer](https://github.com/frabatx/notchscribe/tree/f6c1af118b07c3ad4064ee3fb9fb69beddf4b5e2)
has its own [build and verification instructions](https://github.com/frabatx/notchscribe/blob/f6c1af118b07c3ad4064ee3fb9fb69beddf4b5e2/src/desktop/app/README.md#build-from-the-repository-root).
The tag for the shared release points to the stable Mac source.
For capture limits and model options, see [Record on Windows](https://github.com/frabatx/notchscribe/blob/f6c1af118b07c3ad4064ee3fb9fb69beddf4b5e2/src/desktop/app/README.md#record-on-windows).

Remove the preview from **Settings → Apps → Installed apps** in Windows.
Uninstalling leaves your recordings, notes, models and preferences in place.
