[CmdletBinding()]
param(
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$sourceExe = Join-Path $root 'build\yap.exe'
$sourceVoices = Join-Path $root 'voices'

if (-not $env:LOCALAPPDATA) {
    throw 'LOCALAPPDATA is not set, there is nowhere to install'
}

$installDir = Join-Path $env:LOCALAPPDATA 'yap'
$targetExe = Join-Path $installDir 'yap.exe'
$targetVoices = Join-Path $installDir 'voices'
$runKey = 'Registry::HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run'
$runName = 'yap'
$runValue = '"' + $targetExe + '" play'

function Stop-Yap {
    $stopped = 0
    foreach ($process in @(Get-Process -Name yap -ErrorAction SilentlyContinue)) {
        $path = $null
        try { $path = $process.Path } catch { $path = $null }
        if ($path -and -not $path.StartsWith($installDir, [StringComparison]::OrdinalIgnoreCase)) {
            continue
        }
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
        $stopped++
    }
    return $stopped
}

if ($Uninstall) {
    $hadValue = $false
    if (Test-Path -LiteralPath $runKey) {
        $current = $null
        try {
            $current = Get-ItemPropertyValue -Path $runKey -Name $runName
        } catch {
            $current = $null
        }
        if ($null -ne $current) {
            Remove-ItemProperty -Path $runKey -Name $runName -Force
            $hadValue = $true
        }
    }
    $stopped = Stop-Yap
    if ($hadValue) {
        Write-Host "removed the HKCU Run value '$runName'"
    } else {
        Write-Host "there was no HKCU Run value '$runName'"
    }
    Write-Host "stopped $stopped running yap process(es)"
    Write-Host "left $installDir in place, the exe, the packs and the state are still there"
    Write-Host "delete that folder yourself if you want it gone"
    return
}

if (-not (Test-Path -LiteralPath $sourceExe)) {
    throw "no $sourceExe, build it first with bash win/build.sh"
}
if (-not (Test-Path -LiteralPath $sourceVoices)) {
    throw "no $sourceVoices, the packs are missing"
}

$packs = @(Get-ChildItem -LiteralPath $sourceVoices -Directory)
if ($packs.Count -eq 0) {
    throw "no packs in $sourceVoices"
}

New-Item -ItemType Directory -Path $installDir -Force | Out-Null
New-Item -ItemType Directory -Path $targetVoices -Force | Out-Null

$stopped = Stop-Yap
if ($stopped -gt 0) {
    Start-Sleep -Milliseconds 300
}

Copy-Item -LiteralPath $sourceExe -Destination $targetExe -Force
Copy-Item -Path (Join-Path $sourceVoices '*') -Destination $targetVoices -Recurse -Force

New-Item -Path $runKey -Force | Out-Null
New-ItemProperty -Path $runKey -Name $runName -Value $runValue -PropertyType String -Force | Out-Null

$started = Start-Process -FilePath $targetExe -ArgumentList 'play' -WorkingDirectory $installDir -WindowStyle Hidden -PassThru

Write-Host "copied $sourceExe to $targetExe"
Write-Host "copied $($packs.Count) packs into $targetVoices"
if ($stopped -gt 0) {
    Write-Host "stopped $stopped yap process(es) before copying"
}
Write-Host "set HKCU Run '$runName' to $runValue"
if ($started) {
    Write-Host "started yap play, pid $($started.Id)"
}
Write-Host "state lives in $installDir"
