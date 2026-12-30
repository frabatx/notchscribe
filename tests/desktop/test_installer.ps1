#requires -Version 7.0
param([Parameter(Mandatory)][string]$Setup)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or $env:GITHUB_ACTIONS -ne 'true' -or $env:SETUP_RUNNER -ne 'github-hosted') {
    throw 'Only run this test in a fresh GitHub-hosted Windows job.'
}
$product = 'Notchscribe Desktop Preview'
$app = "$env:LOCALAPPDATA\Programs\$product\app"
$exe = "$app\Notchscribe.Desktop.exe"
$link = Join-Path ([Environment]::GetFolderPath('Programs')) "$product.lnk"
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Notchscribe.Desktop.Preview_is1'
$data = "$env:LOCALAPPDATA\Notchscribe Desktop"
$markers = @("$data\models\setup-test.bin", "$data\setup-test.json")
foreach ($path in @($app, $link, $key) + $markers) {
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
    Write-Host "$operation the preview"
    Invoke-Setup $Setup
    foreach ($path in $exe, $link, $key, "$app\unins000.exe") {
        if (-not (Test-Path -LiteralPath $path)) { throw "Missing $path" }
    }
    $version = [System.Reflection.AssemblyName]::GetAssemblyName("$app/Notchscribe.Desktop.dll").Version.ToString(3)
    if ((Split-Path -Leaf $Setup) -cne "Notchscribe-Desktop-$version-win-x64-Setup.exe" -or
        (Get-ItemPropertyValue -Path $key -Name DisplayVersion) -notlike "$version-preview (*)") {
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
