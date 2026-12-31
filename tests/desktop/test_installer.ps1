#requires -Version 7.0
param([Parameter(Mandatory)][string]$Setup)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or $env:GITHUB_ACTIONS -ne 'true' -or $env:SETUP_RUNNER -ne 'github-hosted') {
    throw 'Only run this test in a fresh GitHub-hosted Windows job.'
}
$product = 'Notchscribe Desktop'
$previous = "$env:LOCALAPPDATA\Programs\Notchscribe Desktop Preview\app"
$oldLink = Join-Path ([Environment]::GetFolderPath('Programs')) 'Notchscribe Desktop Preview.lnk'
$app = "$env:LOCALAPPDATA\Programs\$product\app"
$exe = "$app\Notchscribe.Desktop.exe"
$link = Join-Path ([Environment]::GetFolderPath('Programs')) "$product.lnk"
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Notchscribe.Desktop.Preview_is1'
$data = "$env:LOCALAPPDATA\Notchscribe Desktop"
$markers = @("$data\models\setup-test.bin", "$data\setup-test.json")
foreach ($path in @($app, $link, $key, $previous, $oldLink) + $markers) {
    if (Test-Path -LiteralPath $path) { throw "Expected a clean runner, found $path" }
}
$hash = (Get-FileHash -LiteralPath $Setup -Algorithm SHA256).Hash
if ((Get-Content -LiteralPath "$Setup.sha256" -Raw).Trim() -ne "$hash  $(Split-Path -Leaf $Setup)") {
    throw 'Installer checksum mismatch'
}

function Invoke-Setup([string]$File) {
    $result = Start-Process -FilePath $File -Wait -PassThru -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART'
    if ($result.ExitCode -ne 0) { throw "Setup failed with exit code $($result.ExitCode)" }
}
foreach ($path in $markers) { New-Item -Path $path -ItemType File -Value 'preserve' -Force | Out-Null }
foreach ($operation in 'Install', 'Reinstall') {
    Write-Host "$operation Desktop"
    Invoke-Setup $Setup
    foreach ($path in $exe, $link, $key, "$app\unins000.exe") {
        if (-not (Test-Path -LiteralPath $path)) { throw "Missing $path" }
    }
    $version = [System.Reflection.AssemblyName]::GetAssemblyName("$app/Notchscribe.Desktop.dll").Version.ToString(3)
    if ((Split-Path -Leaf $Setup) -cne "Notchscribe-Desktop-$version-win-x64-Setup.exe" -or
        (Get-ItemPropertyValue -Path $key -Name DisplayVersion) -notlike "$version-beta (*)") {
        throw 'Installer name or installed version differs from the Desktop update channel'
    }
    $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
    if ($shortcut.TargetPath -ne $exe) { throw 'Incorrect Start menu shortcut' }
    if (Get-ChildItem -LiteralPath $app -File -Recurse | Where-Object { $_.Name -in 'Fixture.exe','Fixture.dll' -or $_.Extension -eq '.pdb' }) {
        throw 'Test or debug files included in the installer'
    }
    & $exe --test-updates | Out-Host
    if ($LASTEXITCODE) { throw 'Installed update selection failed' }
    & $exe --test-transcript | Out-Host
    if ($LASTEXITCODE) { throw 'Installed transcript reader failed' }
}
Invoke-Setup "$app\unins000.exe"
foreach ($path in $exe, $link, $key) {
    if (Test-Path -LiteralPath $path) { throw "Uninstall left $path behind" }
}
foreach ($path in $markers) {
    if ((Get-Content -LiteralPath $path -Raw) -ne 'preserve') { throw 'Setup changed user files' }
    Remove-Item -LiteralPath $path
}
Write-Host 'PASS install, reinstall, transcript, uninstall and user files'

# Exercise the published 1.2.1 installer, including its legacy directory and Start shortcut.
$oldSetup = Join-Path $env:RUNNER_TEMP 'Notchscribe-Desktop-1.2.1-win-x64-Setup.exe'
Invoke-WebRequest -Uri 'https://github.com/frabatx/notchscribe/releases/download/v1.2.1/Notchscribe-Desktop-1.2.1-win-x64-Setup.exe' -OutFile $oldSetup
if ((Get-FileHash -LiteralPath $oldSetup -Algorithm SHA256).Hash -ne '687a2ae8e491c3ae407e5ddcac9eb6a2a4719c2ac87bc4975c9b6c51efb16e87') {
    throw 'Unexpected previous installer digest'
}
Invoke-Setup $oldSetup
if (!(Test-Path -LiteralPath $oldLink) -or !(Test-Path -LiteralPath "$previous\Notchscribe.Desktop.exe")) {
    throw 'Missing 1.2.1 installation'
}
$settings = "$data\preferences.json"
'{"recorderName":"Test","panelTextSize":11}' | Set-Content -LiteralPath $settings -Encoding utf8
$before = (Get-FileHash -LiteralPath $settings).Hash
Invoke-Setup $Setup
if ((Test-Path -LiteralPath $oldLink) -or (Test-Path -LiteralPath $exe) -or
    !(Test-Path -LiteralPath $link) -or (Get-FileHash -LiteralPath $settings).Hash -ne $before -or
    (New-Object -ComObject WScript.Shell).CreateShortcut($link).TargetPath -ne "$previous\Notchscribe.Desktop.exe" -or
    [System.Reflection.AssemblyName]::GetAssemblyName("$previous\Notchscribe.Desktop.dll").Version.ToString(3) -ne $version) {
    throw 'Upgrade did not preserve the existing install or settings'
}
Invoke-Setup "$previous\unins000.exe"
if ((Test-Path -LiteralPath $link) -or (Test-Path -LiteralPath $key) -or
    (Test-Path -LiteralPath "$previous\Notchscribe.Desktop.exe") -or (Get-FileHash -LiteralPath $settings).Hash -ne $before) {
    throw 'Unexpected leftovers or data loss after upgrade and uninstall'
}
Write-Host 'PASS 1.2.1 upgrade in place, Start shortcut, preferences and uninstall'
