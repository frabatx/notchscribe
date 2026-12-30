#requires -Version 7.0
param([Parameter(Mandatory)][string]$Package)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Build the Windows installer on Windows x64.' }

$app = (Resolve-Path -LiteralPath (Join-Path $Package 'app')).Path
$revision = git -C $PSScriptRoot rev-parse --short=12 HEAD
if ($LASTEXITCODE -or $revision -notmatch '^[0-9a-f]{12,40}$') { throw 'Cannot identify this build' }
$compiler = (Get-Command ISCC.exe -CommandType Application -ErrorAction SilentlyContinue).Source
if (-not $compiler) { $compiler = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Inno Setup 6\ISCC.exe' }
if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) { throw 'Install Inno Setup 6 to build the installer.' }
foreach ($file in 'Notchscribe.Desktop.exe', 'notchscribe-desktop-core.exe', 'coreclr.dll', 'swiftCore.dll') {
    if (-not (Test-Path -LiteralPath "$app/$file" -PathType Leaf)) { throw "Missing $file" }
}

# Use the version checked by DesktopUpdates. The installer also reports the exact commit.
$version = [System.Reflection.AssemblyName]::GetAssemblyName("$app/Notchscribe.Desktop.dll").Version.ToString(3)
$out = Join-Path (Split-Path $app -Parent | Split-Path -Parent) 'installer'
New-Item -ItemType Directory -Path $out | Out-Null
& $compiler /Qp "/O$out" "/DAppSource=$app" "/DRevision=$revision" "/DDesktopVersion=$version" "$PSScriptRoot/windows-preview.iss" | Out-Host
if ($LASTEXITCODE) { throw 'Installer compilation failed' }
$setup = Get-Item -LiteralPath "$out/Notchscribe-Desktop-$version-win-x64-Setup.exe"
$hash = (Get-FileHash -LiteralPath $setup.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  $($setup.Name)" | Set-Content -LiteralPath "$($setup.FullName).sha256" -Encoding ascii
$setup.FullName
