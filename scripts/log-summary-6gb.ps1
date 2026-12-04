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

# Where a frame's time goes, from the frame-rate lines (one each 5 s): the CPU preparing it, the card, copying back.
# Loading screens (under 100 draws a frame) apart, as they run at 30 frames a second with nothing drawn.
$stages = @($lines | ForEach-Object {
    if ($_ -match '([\d.]+) fps, ([\d.]+) ms/frame \(([\d.]+) preparing.*?; ([\d.]+) on the GPU; ([\d.]+) copying back.*?\), (\d+) draws/frame, dropped (\d+) without a host pipeline \((\d+) being made\)') {
        [pscustomobject]@{ Fps = [double]$Matches[1]; Ms = [double]$Matches[2]; Prep = [double]$Matches[3]; Gpu = [double]$Matches[4]
            Back = [double]$Matches[5]; Draws = [int]$Matches[6]; NoPipe = [int]$Matches[7]; Making = [int]$Matches[8] }
    }
})
function Get-Median([double[]]$v) { if ($v.Count -eq 0) { return 0 }; $s = @($v | Sort-Object); $s[[int](($s.Count - 1) / 2)] }
$game = @($stages | Where-Object Draws -ge 100)
Write-Host ''
if ($game.Count -gt 0) {
    $ms = Get-Median $game.Ms; $gpu = Get-Median $game.Gpu
    Write-Host ('== where a frame goes, in game ({0} lines of 5 s; {1} loading-screen lines apart): median {2:N1} fps, {3:N0} ms a frame: the CPU preparing {4:N0} ms, the card {5:N0} ms ({6:N0} % of the frame; worst {7:N0}), copying back {8:N0} ms; {9:N0} draws a frame, {10:N0} of them waiting for a pipeline' -f `
        $game.Count, ($stages.Count - $game.Count), (Get-Median $game.Fps), $ms, (Get-Median $game.Prep), $gpu, ($gpu * 100 / [math]::Max($ms, 1)),
        ($game | Measure-Object Gpu -Maximum).Maximum, (Get-Median $game.Back), (Get-Median ($game | ForEach-Object { [double]$_.Draws })), (Get-Median ($game | ForEach-Object { [double]$_.NoPipe })))
} else {
    Write-Host '== where a frame goes: no in-game frame-rate line (100 draws a frame or more) yet'
}
# With -GpuProfile (VICTORY_PROFILE=1): the card's time by kind, and the passes that took it longest over the run.
Show "the card's time by kind of command (VICTORY_PROFILE)" @($lines | Where-Object { $_ -match 'card profile \(VICTORY_PROFILE\) per frame over' } | ForEach-Object { $_ -replace '^.*?card profile \(VICTORY_PROFILE\) per frame over ', '' })
$passes = @{}; $profileLines = 0
foreach ($l in $lines) {
    if ($l -match 'the passes that took the card longest per frame \(\d+ shader sets\): (.*)$') {
        $profileLines++
        foreach ($p in ($Matches[1] -split ' \| ')) {
            if ($p -match '^([\d.]+) ms x([\d.]+) (.+)$') {
                if (-not $passes.ContainsKey($Matches[3])) { $passes[$Matches[3]] = [double]0 }
                $passes[$Matches[3]] += [double]$Matches[1]
            }
        }
    }
}
# The title's FSR4 upscaler: its eight compute passes, made together with its FFX_FSR4_* pipelines (run 4). DLSS takes
# its dispatch (-Dlss), and then they do not run.
$fsr4 = '8cbd7f5b9ce7530c', 'f7fc6c984427fef3', 'f46117391dd81461', '47d8c225abfcb246', '8b437ab61d8008fe', '528278df1274cb33',
    '17af85f170e66f30', '477b52e73ddeb6f2'
if ($profileLines -gt 0) {
    Write-Host ''
    Write-Host "== the passes that took the card longest, ms a frame over $profileLines profile lines (shader hashes for -LeaveOut)"
    $ranked = @($passes.GetEnumerator() | Sort-Object Value -Descending)
    $ranked | Select-Object -First 12 | ForEach-Object {
        $tag = if ($_.Key -match 'compute ([0-9a-f]{16})' -and $fsr4 -contains $Matches[1]) { '   <- the title''s FSR4 (DLSS takes it: -Dlss)' } else { '' }
        Write-Host ('  {0,8:N2} ms  {1}{2}' -f ($_.Value / $profileLines), $_.Key, $tag)
    }
    $fsrMs = ($ranked | Where-Object { $_.Key -match 'compute ([0-9a-f]{16})' -and $fsr4 -contains $Matches[1] } | Measure-Object Value -Sum).Sum / $profileLines
    if ($fsrMs -gt 0) { Write-Host ('  the title''s FSR4 in all: {0:N1} ms a frame' -f $fsrMs) }
    # Candidates for -LeaveOut: the costliest compute passes that are not the FSR4's. Untested: a pass left out may be
    # one the scene needs (lighting, culling); try one at a time and look.
    $cand = @($ranked | ForEach-Object { if ($_.Key -match '^dispatches \[compute ([0-9a-f]{16})\]$' -and $fsr4 -notcontains $Matches[1]) { $Matches[1] } } | Select-Object -First 3)
    if ($cand.Count -gt 0) {
        Write-Host "  to try, one at a time and look (untested): -LeaveOut $($cand[0])   then   -LeaveOut $($cand -join ',')"
    }
}
Show "the card's memory" @($lines | Where-Object { $_ -match "the card's memory by what holds it|video memory as the system counts it" })
Show "the PC's memory and commit" @($lines | Where-Object { $_ -match "the PC's memory: this process has" })
Show 'memory every few seconds: card, shared with the card, physical (FOXH_MEM_LOG)' @($lines | Where-Object { $_ -match 'FOXH_MEM_LOG\)' } | ForEach-Object { $_ -replace '^.*?rtx3050-6gb-ultralow: memory: ', '' })
Show 'commit by kind (VICTORY_MEMORY_MAP; "write-combined" is the PC memory the card shares)' @($lines | Where-Object { $_ -match 'memory map \(' })
Show "textures in the PC's memory (the card past its budget)" @($lines | Where-Object { $_ -match "textures in the PC's memory now|textures made in the PC's memory, the card having no room" })
Show 'textures from smaller levels (clamp, held levels, made small)' @($lines | Where-Object { $_ -notlike '#*' -and $_ -match 'FOXH_TEX_MAX_DIM|textures from the first level viewed|made small for want of room' })
Show 'upscaler and profile' @($lines | Where-Object { $_ -match '^PROFILE |DLSS|Streamline|upscaler' })
Show 'out of memory, removed device, crashes' @($lines | Where-Object { $_ -match 'out of memory|OUTOFMEMORY|DEVICE_REMOVED|device removed|DXGI_ERROR|panicked|crash|exception' })
Show 'warnings and errors' @($lines | Where-Object { $_ -match '\s(WARN|ERROR)\s' })
