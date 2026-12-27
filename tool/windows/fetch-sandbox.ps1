# Fetches the Windows sandbox helper — wxc-exec.exe, Microsoft's MXC executor
# rebuilt with its telemetry removed — from the latest ByteRepair/windows-sandbox
# release and puts it beside entoli.exe, e.g.
#   tool/windows/fetch-sandbox.ps1 build/windows/x64/runner/Release
#
# The helper ships inside the bundle, so the MSI's harvest picks it up like the
# media DLLs. A tag pins a release; the default is the latest, so a build
# always carries the newest rebuild. See "The sandbox helper" in
# windows/AGENTS.md.
param(
    [string] $Bundle = "build/windows/x64/runner/Release",
    [string] $Tag = "",
    [string] $Repo = "ByteRepair/windows-sandbox"
)
$ErrorActionPreference = "Stop"

$asset = "wxc-exec-x64.exe"
$stage = Join-Path ([System.IO.Path]::GetTempPath()) ("entoli-wxc-" + [Guid]::NewGuid())
New-Item -ItemType Directory -Force $stage | Out-Null
try {
    $ghArgs = @("release", "download")
    if ($Tag) { $ghArgs += $Tag }
    $ghArgs += @("--repo", $Repo, "--dir", $stage, "--pattern", $asset, "--pattern", "SHA256SUMS", "--clobber")
    gh @ghArgs
    if ($LASTEXITCODE -ne 0) {
        throw "fetch-sandbox.ps1: gh release download from $Repo failed"
    }

    $exe = Join-Path $stage $asset
    $sums = Join-Path $stage "SHA256SUMS"
    if (-not (Test-Path $exe) -or -not (Test-Path $sums)) {
        throw "fetch-sandbox.ps1: the release has no $asset or SHA256SUMS"
    }

    $line = Get-Content -LiteralPath $sums |
        Where-Object { ($_ -split "\s+")[1] -eq $asset } |
        Select-Object -First 1
    if (-not $line) {
        throw "fetch-sandbox.ps1: SHA256SUMS names no $asset"
    }
    $expected = ($line -split "\s+")[0].ToLowerInvariant()
    $actual = (Get-FileHash -Algorithm SHA256 -Path $exe).Hash.ToLowerInvariant()
    if ($actual -ne $expected) {
        throw "fetch-sandbox.ps1: $asset is $actual, not the published $expected"
    }

    if (-not (Test-Path -LiteralPath $Bundle -PathType Container)) {
        throw "fetch-sandbox.ps1: $Bundle is not a directory; is this a flutter build windows bundle?"
    }
    Copy-Item -LiteralPath $exe -Destination (Join-Path $Bundle "wxc-exec.exe") -Force

    $viewArgs = @("release", "view")
    if ($Tag) { $viewArgs += $Tag }
    $viewArgs += @("--repo", $Repo, "--json", "tagName", "--jq", ".tagName")
    $version = gh @viewArgs
    if ($LASTEXITCODE -ne 0) {
        throw "fetch-sandbox.ps1: could not read the release tag"
    }

    if ($env:GITHUB_STEP_SUMMARY) {
        @(
            "### Windows sandbox helper ($version)",
            "",
            '```',
            "$actual  wxc-exec.exe",
            '```'
        ) | Add-Content -Path $env:GITHUB_STEP_SUMMARY
    }
    Write-Host "fetch-sandbox.ps1: wxc-exec.exe $version -> $Bundle"
}
finally {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
}
