# notchscribe desktop preview

This branch builds one Avalonia panel for macOS and Windows. The preview has its own icon and
bundle ID. It runs alongside the stable Mac app and leaves its recordings and preferences alone.

## Try it

On macOS, click the two displays in the menu bar. On Windows, click the waveform in the notification
area, including the hidden icons if needed. Click outside to hide the panel. During a demo call you can
pin the captions with **Keep open**. The system can also keep the panel open while you choose a file,
pick a screen or respond to a permission request. Right-click the icon and choose **Quit preview** to exit.

- **Record → Open transcript…** opens a notchscribe Markdown transcript in memory. Try the
  [fictional meeting](../../../resources/example/transcript.md). Find a speaker or a phrase and use
  **A−** and **A+** to adjust the text. Closing the reader clears its results. Only the selected UTF-8
  file is read, up to 8 MiB. The reader accepts English and Italian section headings.
- **Media** shows a live preview. On a Mac with existing permission this can start when you open
  Record. Otherwise use the macOS picker for a display, window or app. On Windows choose a display
  and press **Show this display**. Keep confidential content off the selected screen.
- **Test** uses the selected microphone for up to 20 seconds to show its level. Hiding the panel,
  leaving Record or opening a transcript stops the preview and the microphone test.
- **Demo call**, live captions, speaker recognition, drafts, tasks, people and destinations use sample
  data. They do not record a meeting, save a note, contact an assistant or write to a vault or Notion.
  Use the stable Mac app for calls.

## Build from the repository root

Use .NET SDK 10 and Swift 6.2.4. The Apple Silicon build needs macOS 26 with its SDK.
The Windows build targets x64 with the Visual Studio C++ toolchain and Windows SDK required by Swift.
Build on the target OS so the native Swift reader runs there.

```sh
dotnet restore src/desktop/app --locked-mode
dotnet build src/desktop/app -c Release --no-restore
dotnet run --project src/desktop/app -c Release --no-build
```

On Mac, use `./scripts/build-desktop.sh` for the microphone permission description and a standalone
ad hoc signed bundle. The script prints a new path under `tmp`. It never installs or relaunches the
stable app. On Windows, keep the Swift runtime installed. A Windows installer is still to come.

## How it fits together

[PanelHost](PanelHost.cs) handles the window. [MenuBar.swift](platform/MenuBar.swift) and
[WindowsTray](platform/WindowsTray.cs) implement the native icon and position. Both Mac interfaces
use the same [outside click monitor](../../macos/app/panel/OutsideClickMonitor.swift).
[PreviewDevice](platform/PreviewDevice.cs) isolates ScreenCaptureKit and AVFoundation on the Mac
from the GDI and WinMM implementation on Windows.

[DesktopCore](DesktopCore.cs) launches the sibling Swift executable with the `transcript` command.
It sends the selected Markdown through standard input. The [Swift reader](../bridge/main.swift)
uses [EngineCore](../../core/engine/assistant/LiveCall.swift) and returns caption lines as JSON.
The reader receives no file path and starts no server. The remaining call workflow is not connected.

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
to check video frames from a synthetic window owned by the test. The tests never sample the microphone.
The [Windows workflow](../../../.github/workflows/desktop.yml) runs only on the port branch.
