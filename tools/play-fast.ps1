param(
    [ValidateRange(1, 32)]
    [int]$Jobs = 3,
    [string]$Resources,
    [string]$GameDirectory,
    [switch]$BuildOnly
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$local = Join-Path $root '.local'
$target = Join-Path $root 'target'

if (!$BuildOnly) {
    if (!$Resources) {
        $version = (Get-Content (Join-Path $root 'research-lock.json') -Raw |
            ConvertFrom-Json).minecraft.version
        $relativeResources = ".local/horizon-client/$version"
        $Resources = Join-Path $root $relativeResources
        if (!(Test-Path -LiteralPath (Join-Path $Resources 'horizon-resources.json') -PathType Leaf) -and $env:APPDATA) {
            $installed = Join-Path $env:APPDATA 'horizon-launcher/versions'
            if (Test-Path -LiteralPath $installed -PathType Container) {
                $cached = Get-ChildItem -LiteralPath $installed -Directory |
                    Where-Object {
                        $manifest = Join-Path $_.FullName "$relativeResources/horizon-resources.json"
                        Test-Path -LiteralPath $manifest -PathType Leaf
                    } |
                    Sort-Object -Descending -Property {
                        $packed = Join-Path $_.FullName "$relativeResources/horizon-data.bin"
                        Test-Path -LiteralPath $packed -PathType Leaf
                    }, LastWriteTime |
                    Select-Object -First 1
                if ($cached) { $Resources = Join-Path $cached.FullName $relativeResources }
            }
        }
    }
    if (!(Test-Path -LiteralPath (Join-Path $Resources 'horizon-resources.json') -PathType Leaf)) {
        throw "Prepared Horizon resources are missing at '$Resources'. See docs/native-client.md or pass -Resources."
    }
    $Resources = (Resolve-Path -LiteralPath $Resources).Path
    if (!$GameDirectory) { $GameDirectory = Join-Path $local 'fast-play' }
    $GameDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($GameDirectory)
}

$shellProcess = Get-Process -Id $PID
$previousPriority = $shellProcess.PriorityClass
Push-Location -LiteralPath $root
try {
    $shellProcess.PriorityClass = 'BelowNormal'
    # Keep an incremental, optimized gameplay build and avoid the cost of opt-level 3.
    cargo --config profile.fast.opt-level=1 build --locked --profile fast --jobs $Jobs `
        --target-dir $target -p horizon-game --bin horizon-client
    if ($LASTEXITCODE -ne 0) { throw "Cargo build failed with exit code $LASTEXITCODE." }
} finally {
    $shellProcess.PriorityClass = $previousPriority
    Pop-Location
}

if (!$BuildOnly) {
    [void][IO.Directory]::CreateDirectory($GameDirectory)
    $options = Join-Path $GameDirectory 'options.txt'
    # Seed this instance once and leave subsequent in-game settings alone.
    if (!(Test-Path -LiteralPath $options)) {
        Set-Content -LiteralPath $options -Encoding ascii -Value @(
            'enableVsync:true'
            'maxFps:60'
            'renderDistance:8'
            'simulationDistance:5'
        )
    }
    Push-Location -LiteralPath $GameDirectory
    try {
        & (Join-Path $target 'fast/horizon-client.exe') --resources $Resources `
            --game-dir $GameDirectory --home (Join-Path $GameDirectory 'home')
        if ($LASTEXITCODE -ne 0) { throw "Horizon exited with code $LASTEXITCODE." }
    } finally {
        Pop-Location
    }
}
