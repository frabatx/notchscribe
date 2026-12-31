; Compiled by package-windows.ps1 from the tested self-contained app folder.
#define Product "Notchscribe Desktop"
#define Launcher "Notchscribe.Desktop.exe"

[Setup]
; Keep the 1.2.x install identity, directory on upgrade and running-app mutex.
AppId=Notchscribe.Desktop.Preview
UsePreviousAppDir=yes
AppName={#Product}
AppVersion={#DesktopVersion}-beta ({#Revision})
AppVerName={#Product} {#DesktopVersion} ({#Revision})
AppPublisher=frabatx
AppPublisherURL=https://github.com/frabatx/notchscribe
DefaultDirName={localappdata}\Programs\{#Product}\app
PrivilegesRequired=lowest
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0.19041
DisableDirPage=yes
DisableProgramGroupPage=yes
WizardStyle=modern
SetupIconFile=..\src\desktop\app\Studio.ico
UninstallDisplayIcon={app}\{#Launcher}
UninstallDisplayName={#Product}
OutputBaseFilename=Notchscribe-Desktop-{#DesktopVersion}-win-x64-Setup
Compression=lzma2/normal
SolidCompression=yes
AppMutex=Notchscribe.Desktop.Preview
SetupMutex=Notchscribe.Desktop.Preview.Setup
CloseApplications=no
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "italian"; MessagesFile: "compiler:Languages\Italian.isl"

[Files]
Source: "{#AppSource}\*"; DestDir: "{app}"; Excludes: "*.pdb"; Flags: ignoreversion recursesubdirs

[InstallDelete]
Type: files; Name: "{userprograms}\Notchscribe Desktop Preview.lnk"

[Icons]
Name: "{userprograms}\{#Product}"; Filename: "{app}\{#Launcher}"; WorkingDir: "{app}"

[Run]
Filename: "{app}\{#Launcher}"; Description: "{cm:LaunchProgram,{#Product}}"; WorkingDir: "{app}"; Flags: nowait postinstall skipifsilent
