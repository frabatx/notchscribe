#requires -Version 7.0
# Build the Windows x64 preview from a clean output directory. Never install it
# or put the bundled Swift runtime on the user's PATH.
param([switch]$WithTestAgent)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Build the Windows preview on Windows x64.' }
Push-Location (Join-Path $PSScriptRoot '..')
try {
    $project = 'src/desktop/app'
    $work = Join-Path $PWD ".build/preview-$([guid]::NewGuid().ToString('N'))"
    $app = Join-Path $work 'package/app'
    $lock = Join-Path $work 'publish.lock.json'
    New-Item -ItemType Directory -Path $app | Out-Null
    Copy-Item "$project/windows.packages.lock.json" $lock
    $options = @('-r', 'win-x64', '-p:SelfContained=true', "-p:NuGetLockFilePath=$lock",
        "-p:BaseIntermediateOutputPath=$work/obj/", "-p:BaseOutputPath=$work/bin/",
        '-p:DebugType=None', '-p:DebugSymbols=false')

    # Publishing adds a runtime section to the lock file. Check its packages
    # against the same pinned versions and hashes used for the desktop build.
    dotnet restore $project @options | Out-Host
    if ($LASTEXITCODE) { throw 'Windows restore failed' }
    $locked = (Get-Content "$project/windows.packages.lock.json" -Raw | ConvertFrom-Json -AsHashtable).dependencies
    $resolved = (Get-Content $lock -Raw | ConvertFrom-Json -AsHashtable).dependencies
    foreach ($target in $resolved.Keys) {
        $baseline = $locked[$target.Split('/')[0]]
        foreach ($id in $resolved[$target].Keys) {
            $package = $resolved[$target][$id]
            if (-not $baseline[$id].contentHash -or $baseline[$id].contentHash -cne $package.contentHash -or
                $baseline[$id].resolved -ne $package.resolved) { throw "Unexpected package $id for $target" }
        }
    }
    dotnet publish $project -c Release --no-restore @options -o $app | Out-Host
    if ($LASTEXITCODE) { throw 'Windows publish failed' }

    $runtime = $env:PATH.Split(';') | Where-Object {
        $_ -match '[\\/]Runtimes[\\/]6\.2\.4[\\/]usr[\\/]bin[\\/]?$' -and
        (Test-Path -LiteralPath (Join-Path $_ 'swiftCore.dll'))
    } | Select-Object -First 1
    if (-not $runtime) { throw 'Swift 6.2.4 x64 runtime missing from PATH' }
    Get-ChildItem -LiteralPath $runtime -Filter '*.dll' -File | Copy-Item -Destination $app
    Copy-Item LICENSE.md $app
    # Windows has the Desktop bridge, not the Mac CLI or its Python hook.
    $plugin = "$app/plugin/notchscribe"
    New-Item -ItemType Directory -Path $plugin | Out-Null
    Copy-Item plugin/.claude-plugin "$app/plugin/.claude-plugin" -Recurse -Force
    Copy-Item src/desktop/skills "$plugin/skills" -Recurse -Force
    Copy-Item plugin/notchscribe/skills/meetings "$plugin/skills/meetings" -Recurse -Force
    foreach ($kind in '.claude-plugin', '.codex-plugin') {
        New-Item -ItemType Directory -Path "$plugin/$kind" | Out-Null
        $manifest = Get-Content "plugin/notchscribe/$kind/plugin.json" -Raw | ConvertFrom-Json
        $manifest.PSObject.Properties.Remove('hooks')
        $manifest.description = 'Meeting search, notes and tasks for Notchscribe Desktop on Windows.'
        $manifest | ConvertTo-Json -Depth 8 | Set-Content "$plugin/$kind/plugin.json" -Encoding utf8
    }
    $license = Join-Path $app 'Swift-LICENSE.txt'
    Invoke-WebRequest 'https://raw.githubusercontent.com/swiftlang/swift/ee343b46aef81c3ac7c5d7960cb35a41a88c5a9b/LICENSE.txt' -OutFile $license
    if ((Get-FileHash $license).Hash -ne '770af8291f708538d8ff885a0bbc4e045cd700531741c4f99528d435c14d7f55') {
        throw 'Unexpected Swift license file'
    }
    foreach ($file in 'Notchscribe.Desktop.exe', 'notchscribe-desktop-core.exe', 'swiftCore.dll',
        'plugin/notchscribe/skills/meetings/SKILL.md', 'plugin/notchscribe/skills/tasks/SKILL.md', 'plugin/notchscribe/skills/note/SKILL.md',
        'plugin/.claude-plugin/marketplace.json', 'coreclr.dll', 'sherpa-onnx-c-api.dll', 'onnxruntime.dll', 'tessdata/eng.traineddata') {
        if (-not (Test-Path -LiteralPath "$app/$file" -PathType Leaf)) { throw "Missing $file" }
    }

    if ($WithTestAgent) {
        # Keep the fake CLI separate from the installable app.
        dotnet publish tests/desktop/agent -c Release -r win-x64 --self-contained true `
            -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=None `
            --artifacts-path "$work/agent" -o "$work/package/tests" | Out-Host
        if ($LASTEXITCODE) { throw 'Test agent publish failed' }
    }
    $oldPath = $env:PATH
    try {
        $env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
        foreach ($test in '--test-placement', '--test-transcript', '--test-windows-recording') {
            & "$app/Notchscribe.Desktop.exe" $test | Out-Host
            if ($LASTEXITCODE) { throw "Packaged preview failed $test" }
        }
    } finally { $env:PATH = $oldPath }
    Join-Path $work 'package'
} finally { Pop-Location }
