# rtx3050-6gb-ultralow

An experimental branch of foxhound v0.8.3.5 for a 6 GB NVIDIA laptop card (RTX 3050 Laptop) in a PC with 16 GB of
RAM. Its goals: start reliably, keep the card's memory in use under about 5 GB, and avoid out-of-memory faults.
Without its switches it behaves exactly as upstream.

Why v0.8.3.5 and not "v0.8.2": the repository has no v0.8.2 tag. The commits of 2026-12-03 in v0.8.3.5 put 0.8.2's
texture, write-watch and commit-memory defaults back ("Textures: v0.8.2 defaults back ... 8 GB cards within budget",
"Memory: commit floors on real headroom", "Write watch and submission: 0.8.2 defaults"), and fix 8 GB cards going
far over their budget (#441) and a 16 GB PC refused a 2 GB request (#459).

## Switches

Every change is behind an environment variable. `FOXH_LOW_VRAM_6GB=1` is the master switch: without it none of the
fork's code acts.

| Switch | Default under the master switch | What it does |
|---|---|---|
| `FOXH_LOW_VRAM_6GB` | off | `1`: the fork's switches below act |
| `FOXH_LV_BUDGET_MB` | `4600` | sets `VICTORY_VRAM_BUDGET_MB` (the most of the card's memory the layer plans with), unless you set that yourself; `0`: not set |
| `FOXH_LV_SMALL_WHEN_FULL` | on | sets `VICTORY_SMALL_WHEN_FULL=1` (a new texture with no room anywhere is made from its small levels, then grows), unless you set it yourself; `0`: not set |
| `FOXH_LV_ALLOCATOR_TRIM` | on | sets `VICTORY_ALLOCATOR_TRIM=1` (a host list's command allocator is taken anew once 30 s old, `VICTORY_ALLOCATOR_TRIM_S`), unless you set it yourself; `0`: not set |
| `FOXH_TEX_MAX_DIM` | `1024` | host copies of textures the title fills keep no level larger than this many texels a side (64 to 16384); `0`: off |
| `FOXH_TEX_CLAMP_BC_ONLY` | on | only block-compressed textures are clamped; `0`: every format |
| `FOXH_MEM_LOG` | off (not under the master switch; the script sets it) | `1`: every few seconds a line of the card's own memory, the PC's memory shared with the card and the PC's physical memory and commit, with peaks (log only) |
| `FOXH_DXC_LOCAL` | off (not under the master switch) | `1`: `victory translate --validate` takes `dxc\dxil.dll` beside `victory.exe` first and prints the validator's version |

`FOXH_LOW_VRAM_6GB=1` alone therefore gives the 4600 MB budget, small textures when full, the allocator trim and
the 1024 clamp. That
is the one line to put in a launcher's launch options. `scripts\play-6gb.ps1` instead sets each part explicitly, so
a run has exactly the changes its command line names.

### The texture clamp

A host copy of a texture already begins at the first level its views show (`VICTORY_HELD_LEVELS`), and at a smaller
one when the card has no room (`VICTORY_SMALL_WHEN_FULL`, `crate::resource::make_small`). The clamp raises that
first level to the first one whose sides are at most `FOXH_TEX_MAX_DIM` texels (`clamp_floor` in
`crates\victory-gpu\src\resource.rs`). Views of the larger levels show from that level on, through the code that
already shifts views for such copies (`from_base` in `crates\victory-gpu\src\descriptor\host.rs`). Uploads read
from it on (`crates\victory-gpu\src\texture.rs`). The two places that would replace such a copy by a whole one
(`want_level` and `grow_small`) leave a clamped copy alone, so it is not made again and again.

A texture the title copies into or out of on the card (a copy, a read back or a resolve: these name its levels as
subresources, and a copy without the larger levels has other subresources) is kept whole from its first such copy
on. If the clamp had already begun its copy later, that copy is replaced there by a whole one (`keep_whole` in
`resource.rs`, called from `crates\victory-gpu\src\list.rs`), as upstream replaces a copy whose views ask for more
levels. One rare case is left, as with upstream's replacements: a list that already drew with the old copy does not
upload the new one, so a copy later in that same list may read or keep texels not filled yet (a wrong patch in one
texture, not a fault).

Never clamped: render targets, depth and unordered-access textures (`fills`), arrays, cube maps, 3D textures,
multisampled textures, textures of one level, XOR-swizzled layouts, textures the title copies on the card. With `FOXH_TEX_CLAMP_BC_ONLY` on, also every
format that is not block-compressed: shaders may read those (heights, look-up tables) texel by texel at level-0
coordinates, which a copy without level 0 answers with zeros. Block-compressed colour, normal and material maps are
sampled by normalized coordinates, and show blurrier.

The log says `rtx3050-6gb-ultralow: a host copy of a WxH texture begins at level N` for the first copies and then at
every power of two, and `rtx3050-6gb-ultralow: a WxH texture the title copies on the card is kept whole` (with
`replaced` and `replaced_so_far`) likewise.

### What is already a switch upstream (not duplicated)

| Want | Upstream switch |
|---|---|
| A lower budget for the card's memory, and earlier eviction | `VICTORY_VRAM_BUDGET_MB` (eviction starts 2 % under the texture line, about 90 % of the budget); `VICTORY_TEXTURE_ROOM_PERCENT` moves the line |
| Skip passes | `VICTORY_LEAVE_OUT=<16-hex shader hash>,...`; without a title profile shaders are known by hash only |
| A cheaper or no lighting estimate | `VICTORY_AMBIENT=constant:0.8` or `0`, `VICTORY_AMBIENT_SPECULAR=0` |
| Fewer copies back to title memory | `VICTORY_WC_NO_BACK=1` (on in the launcher and the scripts), `VICTORY_READBACK_LATEST`, `VICTORY_TEXTURES_BACK` |
| Less commit on 16 GB | the launcher's "Save PC memory": `VICTORY_WINDOW_KB=1024`, `VICTORY_WINDOW_TAILS=1`, `VICTORY_LOOSE_READ=1`, `VICTORY_STREAM_BOUND=1` |
| Commit by kind in the log | `VICTORY_MEMORY_MAP=1` (one long frame a minute) |
| Command allocators that keep their largest recording | `VICTORY_ALLOCATOR_TRIM=1`, `VICTORY_ALLOCATOR_TRIM_S` (off upstream; on in the preset and the script) |
| Textures past the card's budget in the PC's memory | `VICTORY_TEXTURES_IN_PC` (on; `0`: they wait, black meanwhile), up to 3/4 of the shared budget |

### DXC

The layer writes DXIL with its own emitter and signs it with the container hash it computes
(`crates\victory-shader\src\emit\container.rs`). No `dxcompiler.dll` or `dxil.dll` is loaded while a title runs, so
a newer DXC changes neither the shaders' size nor the driver's compile stalls. `dxil.dll` is used only by tests and by
`victory translate --validate`, which `FOXH_DXC_LOCAL=1` points at a local `dxc\` folder.

### The first runs (RTX 3050 6 GB, 16 GB, baseline)

Two baseline runs without the trim, Series S, budget 4600 MB: the card stayed under its budget (4.1 to 4.3 GB),
commit had 20 GB left, and the run ended after about three minutes with "a host command list did not close
(0x8007000E)". The memory that ran out is the PC's memory the card shares, which Windows sizes at half the RAM
(a budget of 7376 MB here): the memory map's "write-combined" part stood at 7330 MB, holding some 1,600 command
allocators (1,451 host lists and 148 preludes) and up to some 11,000 textures made in the PC's memory as the card
was past its budget. Hence the allocator trim in the preset and the script, and the clamp's second purpose here:
fewer textures past the card's budget, so fewer of them in the shared memory.

The third run (the trim and `FOXH_TEX_MAX_DIM=1024`) ran faster (2 to 3 frames a second instead of 0.2) and
failed sooner, after a minute, as a list did not reset (0x8007000E): 21,000 textures had been made in the PC's
memory within 30 seconds (1.8 GB; some 16,000 there at once) with the card at its texture line, and the PC had
259 MB of its 16 GB of physical memory free, with 22 GB of commit left. What the card uses of the PC's memory
must be in physical memory while it is used; with that full, the system could not place a command list's memory.
Next to test: `-NoTexturesInPc -SmallWhenFull` (`VICTORY_TEXTURES_IN_PC=0`, `VICTORY_SMALL_WHEN_FULL=1`), which
keep textures past the card's budget on the card, from their small levels, and `FOXH_MEM_LOG` to see the shared
and physical memory every few seconds.

## Build

Everything stays on D: (the target folder, cargo's downloads). The pinned toolchain (`rust-toolchain.toml`, 1.98.1)
is used as upstream intends.

```powershell
$env:CARGO_HOME = 'D:\foxhound-dev\cargo-home'
$env:CARGO_TARGET_DIR = 'D:\foxhound-dev\target'
cd D:\foxhound-dev\foxhound
cargo build --release --locked -p victory          # D:\foxhound-dev\target\release\victory.exe
cargo test --release --locked -p victory-gpu --lib -- lowvram resource::
cargo test --release --locked -p victory-shader --lib -- validator
```

A diagnostics build (per-command GPU timing, to find the costliest shader hashes for `VICTORY_LEAVE_OUT`):
`cargo build --locked --profile diag -p victory --features diagnostics` (its own `diag` folder, about as large again).

## Test order

Without a title profile the layer runs the title's own output and upscaling: no DLSS, no native output sizes, and
packed textures without the BCPack table are flat grey. The Series S profile draws at 720p and shows 1080p by the
title's own upscaler.

```powershell
.\scripts\play-6gb.ps1 -Exe <game.exe>                       # 1. baseline: upstream, Series S, 4600 MB, Save PC memory
.\scripts\play-6gb.ps1 -Exe <game.exe> -TexMaxDim 1024       # 2. + the clamp
.\scripts\play-6gb.ps1 -Exe <game.exe> -TexMaxDim 512        # 3. a harder clamp
.\scripts\play-6gb.ps1 -Exe <game.exe> -SmallWhenFull        # 4. upstream's small textures when full, alone
.\scripts\play-6gb.ps1 -Exe <game.exe> -Ambient constant     # 5. a cheaper lighting estimate
```

### Where a frame goes

The release build measures it already: every 5 s a frame-rate line gives the CPU's time preparing a frame, the
card's time and the time copying back, and `-GpuProfile` (`VICTORY_PROFILE=1`, any build) puts a timestamp before
each command of the title's lists and logs the card's time by kind of command and the 16 passes (shader sets, by
hash) that took it longest. The summary gives the medians in game (loading screens apart) and ranks the passes
over the whole run; their hashes are what `-LeaveOut` takes.

Run 3 in game: 1.9 frames a second, 519 ms a frame: the CPU 70 ms, the card 420 ms (81 %), copying back 16 ms,
while some 16,000 textures were read by the card from the PC's memory and the PC had 259 MB of physical memory
free. `-Fast` puts together what that measured: `-TexMaxDim 1024 -NoTexturesInPc -SmallWhenFull -GpuProfile`.

```powershell
.\scripts\play-6gb.ps1 -Exe <game.exe> -Fast                    # the measured levers and the card's profile
.\scripts\play-6gb.ps1 -Exe <game.exe> -Fast -TexMaxDim 512     # with a harder clamp
```

Run 4 (`-Fast`), seven minutes without a fault: 3.0 frames a second, 336 ms a frame: the CPU 25 ms (70 in run 3),
the card 294 ms (87 %), copying back 16 ms; no texture in the PC's memory. The card's time was 277 ms of compute
dispatches, and eight single dispatches a frame took 208 ms of it on average: the title's FSR4 upscaler, whose
eight passes (`FFX_FSR4_PASS_21` to `_26`, the auto-exposure and RCAS passes) were made and first bound together,
run through translation. On the Series S profile DLSS takes the title's FidelityFX upscaling without a title
profile (`apps/victory/src/run.rs`: only Series X needs the upscaler route), as the README's settings for 6 and
8 GB cards have it (DLSS Performance). The card stood at 5240 MB of the system's 5233 MB budget with 700 MB free
inside texture blocks.

`-UltraFast` is `-Fast` with DLSS Performance (`-Dlss off`: not) and `-PackBlocks` (`VICTORY_POOL_PACK=1`,
`VICTORY_TEXTURE_BLOCK_MB=32`, upstream's experiments for free space inside blocks; `-PackBlocks:$false`: not). The
summary marks the FSR4 passes and names the costliest other compute passes to try with `-LeaveOut`, one at a time.

Upstream switches for the CPU and the copy back, checked in this commit (all exist): `VICTORY_WC_NO_BACK=1` with
`VICTORY_WC_NO_BACK_MIN_KB=1024`, `VICTORY_FAULT_UNLOCKED=1`, `VICTORY_SOFT_VIEWS=copies`, `VICTORY_THIN=1`,
`VICTORY_EARLY_DEPTH=1` and `VICTORY_RELAY=2` are in every run of the script (upstream's Base);
`VICTORY_THIN_BAKE` is 2 when unset (the baked-colour fix); `VICTORY_LATE_WAIT` unset with the relay on is stage 3
(the card finishes a frame while the title records the next), so `VICTORY_LATE_WAIT=2` would overlap less.

Play the same stretch each time (a few minutes from the same save). After each run:
`.\scripts\log-summary-6gb.ps1` prints the switches, frame times over the run (median, p95, p99, frames over 50 and
100 ms), the card's memory, the PC's memory and commit, the fork's lines and faults.
