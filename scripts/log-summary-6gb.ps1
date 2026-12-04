# rtx3050-6gb-ultralow: the lines of a run's log (scripts\play-6gb.ps1) to compare runs by: the switches, the fork's
# own lines, frame times over the whole run, the card's memory, the PC's memory and commit, and faults.
#
#   .\scripts\log-summary-6gb.ps1 -Log D:\foxhound-dev\logs\play-6gb-20261205-201500.log
#   .\scripts\log-summary-6gb.ps1                     the newest log in <the folder above the repository>\logs
param([string]$Log = '', [int]$Last = 3)
$ErrorActionPreference = 'Stop'
if (-not $Log) {
    $logs = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'logs'
    $newest = Get-ChildItem -Path $logs -Filter 'play-6gb-*.log' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
    if (-not $newest) { Write-Host "No play-6gb-*.log in $logs."; return }
    $Log = $newest.FullName
}
# (The layer colours its log lines: the colour codes are taken out first.)
$lines = @(Get-Content -LiteralPath $Log | ForEach-Object { $_ -replace "\x1b\[[0-9;]*m", '' })
function Show([string]$title, [string[]]$found) {
    Write-Host ''
    Write-Host "== $title ($($found.Count))"
    $found | Select-Object -Last $Last | ForEach-Object { Write-Host "  $_" }
}
Write-Host "Log: $Log"
$lines | Where-Object { $_ -like '# console=*' } | Select-Object -First 1 | ForEach-Object { Write-Host $_ }

$fork = @($lines | Where-Object { $_ -match 'rtx3050-6gb-ultralow|^foxh:' -and $_ -notmatch 'FOXH_MEM_LOG' })
Write-Host ''
Write-Host "== the fork's lines ($($fork.Count))"
$fork | Select-Object -First 8 | ForEach-Object { Write-Host "  $_" }

# Frame times over the whole run, from the lines the layer logs every few seconds.
$frames = @($lines | Where-Object { $_ -match 'frame times: (\d+) frames, median ([\d.]+) ms, p95 ([\d.]+), p99 ([\d.]+), longest ([\d.]+); (\d+) over 50 ms, (\d+) over 100 ms' } | ForEach-Object {
    [pscustomobject]@{ Frames = [int]$Matches[1]; Median = [double]$Matches[2]; P95 = [double]$Matches[3]; P99 = [double]$Matches[4]; Longest = [double]$Matches[5]; Over50 = [int]$Matches[6]; Over100 = [int]$Matches[7] }
})
Write-Host ''
if ($frames.Count -gt 0) {
    $total = ($frames | Measure-Object Frames -Sum).Sum
    $weighted = ($frames | ForEach-Object { $_.Median * $_.Frames } | Measure-Object -Sum).Sum / [math]::Max($total, 1)
    $sorted = @($frames | Sort-Object Median)
    Write-Host ('== frame times: {0} lines, {1} frames; median of the lines {2:N1} ms (frame-weighted {3:N1}); worst p95 {4:N1}, worst p99 {5:N1}, longest {6:N1} ms; {7} frames over 50 ms, {8} over 100 ms' -f `
        $frames.Count, $total, $sorted[[int](($sorted.Count - 1) / 2)].Median, $weighted, ($frames | Measure-Object P95 -Maximum).Maximum,
        ($frames | Measure-Object P99 -Maximum).Maximum, ($frames | Measure-Object Longest -Maximum).Maximum,
        ($frames | Measure-Object Over50 -Sum).Sum, ($frames | Measure-Object Over100 -Sum).Sum)
} else {
    Write-Host '== frame times: none logged (the run ended before its first frames?)'
}
Show 'frame rate and the GPU' @($lines | Where-Object { $_ -match '\d fps, [\d.]+ ms/frame' } | ForEach-Object { ($_ -replace '^.*?(\d[\d.]* fps, [\d.]+ ms/frame \([^)]*\)).*$', '$1') })
Show "the card's memory" @($lines | Where-Object { $_ -match "the card's memory by what holds it|video memory as the system counts it" })
Show "the PC's memory and commit" @($lines | Where-Object { $_ -match "the PC's memory: this process has" })
Show 'memory every few seconds: card, shared with the card, physical (FOXH_MEM_LOG)' @($lines | Where-Object { $_ -match 'FOXH_MEM_LOG\)' } | ForEach-Object { $_ -replace '^.*?rtx3050-6gb-ultralow: memory: ', '' })
Show 'commit by kind (VICTORY_MEMORY_MAP; "write-combined" is the PC memory the card shares)' @($lines | Where-Object { $_ -match 'memory map \(' })
Show "textures in the PC's memory (the card past its budget)" @($lines | Where-Object { $_ -match "textures in the PC's memory now|textures made in the PC's memory, the card having no room" })
Show 'textures from smaller levels (clamp, held levels, made small)' @($lines | Where-Object { $_ -notlike '#*' -and $_ -match 'FOXH_TEX_MAX_DIM|textures from the first level viewed|made small for want of room' })
Show 'upscaler and profile' @($lines | Where-Object { $_ -match '^PROFILE |DLSS|Streamline|upscaler' })
Show 'out of memory, removed device, crashes' @($lines | Where-Object { $_ -match 'out of memory|OUTOFMEMORY|DEVICE_REMOVED|device removed|DXGI_ERROR|panicked|crash|exception' })
Show 'warnings and errors' @($lines | Where-Object { $_ -match '\s(WARN|ERROR)\s' })
