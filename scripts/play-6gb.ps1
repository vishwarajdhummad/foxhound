# rtx3050-6gb-ultralow: starts a program on this fork with the settings for a 6 GB card in a PC with 16 GB of RAM
# (Series S profile, at most 4600 MB of the card's memory planned with, "Save PC memory"), with each of the fork's
# changes behind a switch of its own: a baseline run first, then the changes one at a time.
#
#   .\scripts\play-6gb.ps1 -Exe 'X:\MyCopy\game.exe'                  baseline: upstream behaviour with these settings
#   .\scripts\play-6gb.ps1 -Exe ... -TexMaxDim 1024                    + the fork's texture clamp (FOXH_TEX_MAX_DIM)
#   .\scripts\play-6gb.ps1 -Exe ... -TexMaxDim 512                     a harder clamp
#   .\scripts\play-6gb.ps1 -Exe ... -TexMaxDim 1024 -TexClampAll       every format, not only block-compressed ones
#   .\scripts\play-6gb.ps1 -Exe ... -SmallWhenFull                     new textures from their small levels when full
#   .\scripts\play-6gb.ps1 -Exe ... -Ambient constant                  the lighting estimate as one constant (cheaper)
#   .\scripts\play-6gb.ps1 -Exe ... -Ambient off                       no lighting estimate (darker indoors)
#   .\scripts\play-6gb.ps1 -Exe ... -LeaveOut 0123456789abcdef,...     pipelines left out by shader hash
#   .\scripts\play-6gb.ps1 -Exe ... -VramMb 0                          Windows' budget for the card, not 4600 MB
#   .\scripts\play-6gb.ps1 -Exe ... -AllocatorTrim 0                   lists' allocators kept as upstream (no trim)
#   .\scripts\play-6gb.ps1 -Exe ... -NoTexturesInPc -SmallWhenFull     textures past the card's budget stay on the
#                                                                      card, small, not in the PC's memory
#   .\scripts\play-6gb.ps1 -Exe ... -Stats                             the statistics box on screen (F3 hides it)
#   .\scripts\play-6gb.ps1 -Exe ... -More @{VICTORY_X='1'}             add or override any switch
#   .\scripts\play-6gb.ps1 -Exe ... -GpuProfile                        the card's time by pass in the log (VICTORY_PROFILE)
#   .\scripts\play-6gb.ps1 -Exe ... -Fast                              the measured levers together: -TexMaxDim 1024
#                                                                      -NoTexturesInPc -SmallWhenFull -GpuProfile (each
#                                                                      can still be given: -Fast -TexMaxDim 512)
#   .\scripts\play-6gb.ps1 -Exe ... -UltraFast                         -Fast, DLSS Performance in place of the title's
#                                                                      FSR4 (-Dlss off: not), and -PackBlocks
#   .\scripts\play-6gb.ps1 -Exe ... -PackBlocks                        texture blocks packed and of 32 MB, so that free
#                                                                      space inside them goes back to the card
#   .\scripts\play-6gb.ps1 -Exe ... -PrepareOnly | -NoPrepare
#
# All this script writes is under -Root (default: the folder that holds the repository): the layer's cache
# (translated shaders, compiled pipelines) in <Root>\cache, and a log per run in <Root>\logs. The title's saves stay
# where the layer keeps them (%LOCALAPPDATA%\victory\data). Every log line the fork adds starts with
# "rtx3050-6gb-ultralow" or "foxh:". scripts\log-summary-6gb.ps1 picks the lines to compare runs by out of a log.
param(
    [Parameter(Mandatory)][string]$Exe,
    # victory.exe; default: <CARGO_TARGET_DIR or Root\target>\release\victory.exe
    [string]$Victory = '',
    [string]$Root = '',
    # The Series X profile (2560x1440 class, slower) instead of Series S.
    [switch]$SeriesX,
    # The most of the card's memory the layer plans with, in MB (VICTORY_VRAM_BUDGET_MB); 0: Windows' budget.
    [ValidateRange(0, 65536)][int]$VramMb = 4600,
    # Without the launcher's "Save PC memory" set (it is on here).
    [switch]$NoSavePcMemory,
    # Host lists' command allocators taken anew once this many seconds old (VICTORY_ALLOCATOR_TRIM=1,
    # VICTORY_ALLOCATOR_TRIM_S; 5 to 3600); 0: off, as upstream. On by default here: without it some 1,600
    # allocators kept their largest recording and filled the PC memory the card shares (7.4 GB on 16 GB of RAM)
    # until a list did not close (0x8007000E).
    [ValidateRange(0, 3600)][int]$AllocatorTrim = 30,
    # DLSS Super Resolution; needs NVIDIA Streamline (VICTORY_STREAMLINE_DIR) and a title profile with the upscaler's
    # part, without which the layer refuses it and says so in the log.
    [ValidateSet('off', 'dlaa', 'quality', 'balanced', 'performance', 'ultraperformance')][string]$Dlss = 'off',
    # The fork's texture clamp: no host copy of a texture the title fills keeps a level larger than this many texels
    # a side (FOXH_TEX_MAX_DIM, 64 to 16384); 0: off.
    [ValidateRange(0, 16384)][int]$TexMaxDim = 0,
    # With -TexMaxDim: every format, not only block-compressed ones (FOXH_TEX_CLAMP_BC_ONLY=0; risky for data
    # textures read texel by texel).
    [switch]$TexClampAll,
    # VICTORY_SMALL_WHEN_FULL=1: with no room for a new texture anywhere, it is made from its small levels.
    [switch]$SmallWhenFull,
    # VICTORY_TEXTURES_IN_PC=0: no texture is made in the PC's memory when the card is past its budget (with
    # -SmallWhenFull it is made small on the card instead; without, it waits, black). The PC's memory such textures
    # take must stay in physical memory while the card uses them: with 16 GB that ran out (0x8007000E).
    [switch]$NoTexturesInPc,
    # The layer's estimate of indirect light and reflections: per frame (as upstream), one constant, or none.
    [ValidateSet('estimate', 'constant', 'off')][string]$Ambient = 'estimate',
    # Shader hashes (16 hex digits, comma-separated) whose pipelines are left out (VICTORY_LEAVE_OUT).
    [string]$LeaveOut = '',
    [switch]$Stats,
    # VICTORY_PROFILE=1: a timestamp before each draw, dispatch and copy of the title's lists; every 5 s the card's time
    # per frame by kind of command and the 16 passes (shader sets, by hash) that took it longest. Any build; some 16 MB
    # of the card's memory.
    [switch]$GpuProfile,
    # The levers the first runs measured, together: the texture clamp at 1024 (unless -TexMaxDim is given), textures
    # past the card's budget kept on the card small (-NoTexturesInPc -SmallWhenFull), and -GpuProfile.
    [switch]$Fast,
    # -Fast, and: DLSS Performance (unless -Dlss is given), which takes the title's FidelityFX upscaling (its FSR4,
    # eight compute passes of 196 to 229 ms a frame through translation on an RTX 3050, run 4) on the Series S
    # profile; and -PackBlocks (unless -PackBlocks:$false is given).
    [switch]$UltraFast,
    # VICTORY_POOL_PACK=1 and VICTORY_TEXTURE_BLOCK_MB=32 (upstream experiments): a texture goes into the fullest block
    # it fits, and blocks are smaller, so blocks empty and go back to the card (run 4: 700 MB free inside texture
    # blocks with the card at 5240 MB of the system's 5233 MB budget).
    [switch]$PackBlocks,
    # Without the commit-by-kind line once a minute (VICTORY_MEMORY_MAP=1, on here: one long frame a minute).
    [switch]$NoMemoryMap,
    [switch]$PrepareOnly,
    [switch]$NoPrepare,
    [hashtable]$More = @{}
)
$ErrorActionPreference = 'Stop'
if ($UltraFast) {
    $Fast = $true
    if (-not $PSBoundParameters.ContainsKey('Dlss')) { $Dlss = 'performance' }
    if (-not $PSBoundParameters.ContainsKey('PackBlocks')) { $PackBlocks = $true }
}
if ($Fast) {
    if ($TexMaxDim -eq 0) { $TexMaxDim = 1024 }
    $NoTexturesInPc = $true; $SmallWhenFull = $true; $GpuProfile = $true
}
$repo = Split-Path $PSScriptRoot -Parent
if (-not $Root) { $Root = Split-Path $repo -Parent }
if (-not $Victory) {
    $target = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { Join-Path $Root 'target' }
    $Victory = Join-Path $target 'release\victory.exe'
}
if (-not (Test-Path -LiteralPath $Victory)) { Write-Host "No $Victory. Build it first (docs\rtx3050-6gb-ultralow.md)."; return }
if (-not (Test-Path -LiteralPath $Exe)) { Write-Host "No $Exe."; return }

# Upstream's switches, as scripts\play-foxhound.ps1 and the launcher's Base set them (v0.8.3.5).
$settings = @{
    VICTORY_THIN = '1'; VICTORY_JOIN_PARTS = '8'; VICTORY_RELAY = '2'; VICTORY_RELAY_COPY = '1'; VICTORY_WIDE_BACK = '1'
    VICTORY_CARD_REHASH_RUNS = '1'; VICTORY_JOIN_COPIES = '1'; VICTORY_CARD_STEPS = '2'; VICTORY_CARD_AWAKE = '1'
    VICTORY_CARD_BUFFERS_MIN_KB = '64'; VICTORY_INDIRECT_WINDOW = '1'; VICTORY_INDIRECT_BATCH = '2'
    VICTORY_UPLOAD_AHEAD = '1'; VICTORY_SHOW_AFTER = '1'; VICTORY_MAP_THREADS = '1'
    VICTORY_WC_NO_BACK = '1'; VICTORY_WC_NO_BACK_MIN_KB = '1024'
    VICTORY_SOFT_VIEWS = 'copies'
    VICTORY_TEXTURE_POOL = '1'; VICTORY_RIPE_BLOCKS = '0'; VICTORY_TEXTURE_NO_WAIT = '1'; VICTORY_TEXTURE_CATCHUP = '0'
    VICTORY_LEVELS_ON_DEMAND = '0'
    VICTORY_PRELUDE_UPLOADS = '1'; VICTORY_SHOW_NEW_LATER = '1'; VICTORY_POOL_SMALL = '0'; VICTORY_TABLED_REREAD = '1'
    VICTORY_QUEUE_HOST_TEXTURES = '0'
    VICTORY_TEXSPK_PASS_MS = '8'; VICTORY_PASSES_HOT = '1'
    VICTORY_SUBMIT_SPLIT = '1'; VICTORY_ASK_FIRST = '1'; VICTORY_OFF_LINE = '1'
    VICTORY_FAULT_UNLOCKED = '1'
    VICTORY_STORE_BESIDE = '1'; VICTORY_GUARD_HOT = '50'
    VICTORY_HEAP_SYNC_FIRST = '1'; VICTORY_SYNC_IN_PLACE = '1'; VICTORY_SPANS_QUICK = '1'; VICTORY_SYNC_FINE = '1'
    VICTORY_HEAP_SYNC_AT_SUBMIT = '1'
    VICTORY_HELPER_PRIORITY = '1'
    VICTORY_AMBIENT = '0.8'; VICTORY_AMBIENT_AIR = '1.5'; VICTORY_AMBIENT_SPECULAR = '1'
    VICTORY_EARLY_DEPTH = '1'
    VICTORY_PIPELINE_BOOK = '1'
}
# The launcher's choices for this PC.
if ($VramMb -gt 0) { $settings.VICTORY_VRAM_BUDGET_MB = [string][math]::Max($VramMb, 2048) }
if (-not $NoSavePcMemory) {
    $settings.VICTORY_WINDOW_KB = '1024'; $settings.VICTORY_WINDOW_TAILS = '1'
    $settings.VICTORY_LOOSE_READ = '1'; $settings.VICTORY_STREAM_BOUND = '1'
}
if ($Dlss -ne 'off') {
    $sl = $env:VICTORY_STREAMLINE_DIR
    if (-not $sl) { $sl = [Environment]::GetEnvironmentVariable('VICTORY_STREAMLINE_DIR', 'User') }
    if ($sl -and (Test-Path (Join-Path $sl 'sl.interposer.dll'))) {
        $settings.VICTORY_DLSS = '1'; $settings.VICTORY_DLSS_MODE = $Dlss; $settings.VICTORY_STREAMLINE_DIR = $sl
    } else {
        Write-Host 'No NVIDIA Streamline found (VICTORY_STREAMLINE_DIR): running without DLSS.'
    }
}
switch ($Ambient) {
    'constant' { $settings.VICTORY_AMBIENT = 'constant:0.8' }
    'off' { $settings.VICTORY_AMBIENT = '0'; $settings.VICTORY_AMBIENT_SPECULAR = '0' }
}
if ($LeaveOut) { $settings.VICTORY_LEAVE_OUT = $LeaveOut }
if ($SmallWhenFull) { $settings.VICTORY_SMALL_WHEN_FULL = '1' }
if ($NoTexturesInPc) { $settings.VICTORY_TEXTURES_IN_PC = '0' }
if ($AllocatorTrim -gt 0) {
    $settings.VICTORY_ALLOCATOR_TRIM = '1'; $settings.VICTORY_ALLOCATOR_TRIM_S = [string][math]::Max($AllocatorTrim, 5)
}
# The fork's own changes, only when asked for. The preset's parts are switched off here: this script sets the
# upstream switches itself, so a run has exactly the changes its command line names.
if ($TexMaxDim -gt 0) {
    $settings.FOXH_LOW_VRAM_6GB = '1'; $settings.FOXH_LV_BUDGET_MB = '0'; $settings.FOXH_LV_SMALL_WHEN_FULL = '0'
    $settings.FOXH_LV_ALLOCATOR_TRIM = '0'
    $settings.FOXH_TEX_MAX_DIM = [string]$TexMaxDim
    $settings.FOXH_TEX_CLAMP_BC_ONLY = if ($TexClampAll) { '0' } else { '1' }
}
# Telemetry: frame times, the card's memory and the PC's are logged in every run; this adds the commit by kind.
if (-not $NoMemoryMap) { $settings.VICTORY_MEMORY_MAP = '1' }
# The fork's memory line every few seconds: the card's, the shared and the physical memory (log only).
$settings.FOXH_MEM_LOG = '1'
if ($Stats) { $settings.VICTORY_PANEL = '1' }
if ($GpuProfile) { $settings.VICTORY_PROFILE = '1' }
if ($PackBlocks) { $settings.VICTORY_POOL_PACK = '1'; $settings.VICTORY_TEXTURE_BLOCK_MB = '32' }
$settings.VICTORY_CACHE_DIR = Join-Path $Root 'cache'
foreach ($k in $More.Keys) { $settings[$k] = [string]$More[$k] }
$console = if ($SeriesX) { 'series-x' } else { 'series-s' }

# Room to run: the page file (RAM and page file together about 52 GB: a run commits some 48) and the disk.
$os = Get-CimInstance Win32_OperatingSystem
$commitGb = [math]::Round($os.TotalVirtualMemorySize / 1MB, 1)
if ($commitGb -lt 52) {
    Write-Host "Warning: RAM and page file come to $commitGb GB, under the 52 GB a run needs. If a larger page file was set, restart Windows first."
}
$drive = Get-PSDrive -Name (Split-Path -Qualifier $Root).TrimEnd(':')
if ($drive.Free -lt 8GB) { Write-Host ('Warning: {0:N1} GB free on {1}: the cache and logs need room.' -f ($drive.Free / 1GB), $drive.Root) }

# A folder in place of the executable: the one .exe in it (of several, the one whose name begins with 'game').
if (Test-Path -LiteralPath $Exe -PathType Container) {
    $found = @(Get-ChildItem -LiteralPath $Exe -Filter *.exe -File)
    if ($found.Count -gt 1) { $found = @($found | Where-Object Name -like 'game*') }
    if ($found.Count -ne 1) { Write-Host "$Exe is a folder without one clear executable: give the program's .exe."; return }
    $Exe = $found[0].FullName
}
# Switches left over in this window are cleared; path settings stay.
$paths = 'VICTORY_CONFIG', 'VICTORY_GAME_DIR', 'VICTORY_DATA_DIR', 'VICTORY_STREAMLINE_DIR'
Get-ChildItem Env:VICTORY_*, Env:FOXH_* -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin $paths } | ForEach-Object { Remove-Item "Env:$($_.Name)" }
foreach ($k in $settings.Keys) { Set-Item "Env:$k" $settings[$k] }

$logs = Join-Path $Root 'logs'; New-Item -ItemType Directory -Force $logs, $settings.VICTORY_CACHE_DIR | Out-Null
$ErrorActionPreference = 'Continue'   # (the tools write their progress to the error stream)
if (-not $NoPrepare) {
    # NVIDIA cards run waves of 32 lanes; the tools cannot ask the card as a run does.
    $env:VICTORY_HOST_WAVE = '32'
    try {
        $exeInfo = Get-Item -LiteralPath $Victory
        $profileLine = @(& $Victory title-profile status $Exe 2>$null | Where-Object { "$_" -like 'PROFILE *' }) -join ' '
        $stamp = "$($exeInfo.Length) $($exeInfo.LastWriteTimeUtc.Ticks) $env:VICTORY_HOST_WAVE $profileLine " + (($settings.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' ')
        $stampFile = Join-Path $Root 'prepared-6gb.txt'
        if ((Get-Content $stampFile -Raw -ErrorAction SilentlyContinue) -ne $stamp) {
            Write-Host "Translating the program's shaders (once per build and set of switches: minutes; the processor, not the card)..."
            & $Victory shaders (Split-Path -Parent $Exe) 2>&1 | ForEach-Object { $l = "$_"; if ($l -match '^\d+ shaders in the cache') { Write-Host "  $l" } elseif ($l -notmatch '^\d{4}-\d\d-\d\dT') { $l } } | Select-Object -Last 3
            if ($LASTEXITCODE -eq 0) { [IO.File]::WriteAllText($stampFile, $stamp) }
        }
        Write-Host 'Compiling the pipelines earlier runs asked for (seconds, or minutes after a new build or driver)...'
        & $Victory warm 2>&1 | ForEach-Object { $l = "$_"; if ($l -match '^\d+ of \d+') { Write-Host "  $l" } elseif ($l -notmatch '^\d{4}-\d\d-\d\dT') { $l } } | Select-Object -Last 2
    } finally { Remove-Item Env:VICTORY_HOST_WAVE -ErrorAction SilentlyContinue }
}
if ($PrepareOnly) { return }
$log = Join-Path $logs ('play-6gb-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))
$writer = [IO.StreamWriter]::new($log, $false, [Text.UTF8Encoding]::new($false)); $writer.AutoFlush = $true
$writer.WriteLine("# console=$console commit_limit_gb=$commitGb switches: " + (($settings.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' '))
Write-Host "Log: $log"
try { & $Victory run $Exe --console $console --execute 2>&1 | ForEach-Object { $line = "$_"; $writer.WriteLine($line); $line } }
finally { $writer.Dispose() }
Write-Host "Run over. Its log: $log"
Write-Host "Summary to compare runs: .\scripts\log-summary-6gb.ps1 -Log '$log'"
