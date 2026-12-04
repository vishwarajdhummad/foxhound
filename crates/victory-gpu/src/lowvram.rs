//! The `rtx3050-6gb-ultralow` fork's switches inside the layer, for cards with
//! 6 GB of memory. Nothing here acts unless `FOXH_LOW_VRAM_6GB=1`: without it
//! the layer behaves as upstream foxhound.
//!
//! - `FOXH_TEX_MAX_DIM=<texels>` (1024 under the master switch, 64 to 16384;
//!   `0`: off): host copies of textures the title fills begin at the first
//!   level whose sides are both at most this many texels
//!   (`crate::resource`'s `clamp_floor`). The title's views of the larger
//!   levels show that level instead, as for a copy made small for want of
//!   room (`crate::resource::make_small`). Render targets, depth and
//!   unordered-access textures, arrays, cube maps, 3D textures and textures
//!   of one level are never clamped. Nor is a texture the title copies into
//!   or out of on the card (a copy, read back or resolve names its levels):
//!   it is kept whole from its first such copy on, a copy the clamp began
//!   later replaced then (`crate::resource::keep_whole`).
//! - `FOXH_TEX_CLAMP_BC_ONLY` (on unless `=0`): only block-compressed
//!   textures (colour, normal and material maps) are clamped. Textures of
//!   other formats keep their levels: shaders may read those texel by texel
//!   at the coordinates of level 0 (heights, look-up tables), which a copy
//!   without that level answers with zeros.
//!
//! - `FOXH_MEM_LOG=1` (not under the master switch; log only): every few
//!   seconds a line of the card's own memory, the PC's memory shared with
//!   the card (half the RAM, where command lists, upload buffers and
//!   textures past the card's budget live), the PC's physical memory free
//!   and the commit left, with the peaks since the start ([`log_memory`]).
//!
//! The preset of upstream switches (`VICTORY_VRAM_BUDGET_MB`,
//! `VICTORY_SMALL_WHEN_FULL`) is set by the `victory` program before the
//! layer starts (`apps/victory/src/lowvram.rs`).
#![cfg_attr(not(windows), allow(dead_code))]

use std::sync::OnceLock;
use std::sync::atomic::{AtomicU64, Ordering};

/// The fork's master switch.
const MASTER: &str = "FOXH_LOW_VRAM_6GB";

/// [`texture_max_dim`] when `FOXH_TEX_MAX_DIM` is not given.
const DEFAULT_MAX_DIM: u64 = 1024;

/// The range `FOXH_TEX_MAX_DIM` is held to.
const MAX_DIM_RANGE: (u64, u64) = (64, 16384);

/// Whether the fork's switches act (`FOXH_LOW_VRAM_6GB=1`).
pub(crate) fn on() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| std::env::var_os(MASTER).is_some_and(|v| v == "1"))
}

/// The most texels a side of a host copy of a texture the title fills may
/// have (`FOXH_TEX_MAX_DIM`); `None`: no clamp (the master switch off, or
/// `FOXH_TEX_MAX_DIM=0`).
pub(crate) fn texture_max_dim() -> Option<u64> {
    static MAX: OnceLock<Option<u64>> = OnceLock::new();
    *MAX.get_or_init(|| {
        if !on() {
            return None;
        }
        let asked = std::env::var("FOXH_TEX_MAX_DIM").ok();
        let max = match parse_max_dim(asked.as_deref()) {
            Ok(max) => max?,
            Err(given) => {
                tracing::warn!(
                    "FOXH_TEX_MAX_DIM={given}: not a number of texels; {DEFAULT_MAX_DIM} is used"
                );
                DEFAULT_MAX_DIM
            }
        };
        tracing::info!(
            max_dim = max,
            block_compressed_only = block_compressed_only(),
            "rtx3050-6gb-ultralow: host copies of textures the title fills keep no level \
             larger than this many texels a side (FOXH_TEX_MAX_DIM; 0: off; \
             FOXH_TEX_CLAMP_BC_ONLY=0: every format, not only block-compressed ones)"
        );
        Some(max)
    })
}

/// `FOXH_TEX_MAX_DIM`'s value: the clamp (`None`: off), or the text given if
/// it is not a number.
fn parse_max_dim(asked: Option<&str>) -> Result<Option<u64>, String> {
    match asked.map(str::trim) {
        None | Some("") => Ok(Some(DEFAULT_MAX_DIM)),
        Some(text) => match text.parse::<u64>() {
            Ok(0) => Ok(None),
            Ok(texels) => Ok(Some(texels.clamp(MAX_DIM_RANGE.0, MAX_DIM_RANGE.1))),
            Err(_) => Err(text.to_owned()),
        },
    }
}

/// Whether only block-compressed textures are clamped
/// (`FOXH_TEX_CLAMP_BC_ONLY`, on unless `=0`).
pub(crate) fn block_compressed_only() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| std::env::var_os("FOXH_TEX_CLAMP_BC_ONLY").is_none_or(|v| v != "0"))
}

/// The first level of a `width` x `height` texture of `levels` levels whose
/// sides are both at most `max_dim` texels: 0 when level 0's already are,
/// never past its last level (a texture whose smallest level is still larger
/// keeps that one).
pub(crate) fn first_level_within(width: u64, height: u64, levels: u32, max_dim: u64) -> u32 {
    if levels <= 1 || max_dim == 0 {
        return 0;
    }
    let mut level = 0;
    while level + 1 < levels && (width >> level).max(height >> level) > max_dim {
        level += 1;
    }
    level
}

/// Host copies made from a later level by the clamp, since the start.
static CLAMPED: AtomicU64 = AtomicU64::new(0);

/// A host copy of a `width` x `height` texture is made from level `base` by
/// the clamp: counted, and said for the first ones and then at every power
/// of two.
pub(crate) fn note_clamped(width: u64, height: u32, base: u32) {
    let n = CLAMPED.fetch_add(1, Ordering::Relaxed) + 1;
    if n <= 3 || n.is_power_of_two() {
        tracing::info!(
            so_far = n,
            "rtx3050-6gb-ultralow: a host copy of a {width}x{height} texture begins at \
             level {base} ({}x{}) (FOXH_TEX_MAX_DIM)",
            (width >> base).max(1),
            (height >> base).max(1)
        );
    }
}

/// Since the start: textures the clamp would begin later kept whole as the
/// title copies them on the card, and of those the ones whose host copy the
/// clamp had begun later (replaced).
static KEPT_WHOLE: [AtomicU64; 2] = [const { AtomicU64::new(0) }; 2];

/// A `width` x `height` texture the clamp would begin later is kept whole,
/// as the title copies into or out of it on the card (`replaced`: its host
/// copy, which the clamp had begun later, is replaced): counted, and said
/// for the first ones and then at every power of two.
pub(crate) fn note_kept_whole(width: u64, height: u32, replaced: bool) {
    let n = KEPT_WHOLE[0].fetch_add(1, Ordering::Relaxed) + 1;
    let replaced_so_far =
        KEPT_WHOLE[1].fetch_add(u64::from(replaced), Ordering::Relaxed) + u64::from(replaced);
    if n <= 3 || n.is_power_of_two() {
        tracing::info!(
            so_far = n,
            replaced,
            replaced_so_far,
            "rtx3050-6gb-ultralow: a {width}x{height} texture the title copies on the card is \
             kept whole (FOXH_TEX_MAX_DIM)"
        );
    }
}

/// Whether [`log_memory`] logs (`FOXH_MEM_LOG=1`).
fn mem_log() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| std::env::var_os("FOXH_MEM_LOG").is_some_and(|v| v == "1"))
}

/// Peaks since the start: the card's own memory in use, the shared memory in
/// use; the least physical memory free (`u64::MAX`: no look yet).
static PEAKS: [AtomicU64; 3] = [
    AtomicU64::new(0),
    AtomicU64::new(0),
    AtomicU64::new(u64::MAX),
];

/// With `FOXH_MEM_LOG=1`: one line of the card's own memory and the PC's
/// memory shared with the card (`groups`: budget, use, available for
/// reservation, reserved, as `crate::host::Host::video_memory_groups` gives
/// them) and of the PC's physical memory and commit (`system`: physical,
/// free, commit limit, commit left, as `crate::residency::system_memory`
/// gives them), with the peaks since the start. Called every few seconds.
pub(crate) fn log_memory(groups: Option<[[u64; 4]; 2]>, system: Option<[u64; 4]>) {
    if !mem_log() {
        return;
    }
    let mb = |b: u64| b >> 20;
    let [own, shared] = groups.unwrap_or_default();
    let [physical, free, limit, left] = system.unwrap_or_default();
    let peak_own = PEAKS[0].fetch_max(own[1], Ordering::Relaxed).max(own[1]);
    let peak_shared = PEAKS[1]
        .fetch_max(shared[1], Ordering::Relaxed)
        .max(shared[1]);
    let least_free = PEAKS[2].fetch_min(free, Ordering::Relaxed).min(free);
    tracing::info!(
        "rtx3050-6gb-ultralow: memory: the card's own {} of {} MB (peak {}); the PC's shared with \
         the card {} of {} MB (peak {}); physical free {} of {} MB (least {}); commit left {} of {} MB \
         (FOXH_MEM_LOG)",
        mb(own[1]),
        mb(own[0]),
        mb(peak_own),
        mb(shared[1]),
        mb(shared[0]),
        mb(peak_shared),
        mb(free),
        mb(physical),
        mb(least_free),
        mb(left),
        mb(limit)
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_first_level_within_the_clamp() {
        // 4096x4096 with its full chain: level 2 is 1024x1024.
        assert_eq!(first_level_within(4096, 4096, 13, 1024), 2);
        // Already within it.
        assert_eq!(first_level_within(1024, 1024, 11, 1024), 0);
        assert_eq!(first_level_within(512, 256, 10, 1024), 0);
        // The longer side decides.
        assert_eq!(first_level_within(2048, 512, 12, 1024), 1);
        assert_eq!(first_level_within(512, 4096, 13, 1024), 2);
        // 512 texels.
        assert_eq!(first_level_within(4096, 4096, 13, 512), 3);
        // Never past the last level: two levels of 8192 stop at the second.
        assert_eq!(first_level_within(8192, 8192, 2, 512), 1);
        // One level, or no clamp: nothing to begin later at.
        assert_eq!(first_level_within(4096, 4096, 1, 1024), 0);
        assert_eq!(first_level_within(4096, 4096, 13, 0), 0);
    }

    #[test]
    fn the_clamp_switch_reads_numbers_and_zero() {
        assert_eq!(parse_max_dim(None), Ok(Some(DEFAULT_MAX_DIM)));
        assert_eq!(parse_max_dim(Some(" ")), Ok(Some(DEFAULT_MAX_DIM)));
        assert_eq!(parse_max_dim(Some("512")), Ok(Some(512)));
        assert_eq!(parse_max_dim(Some("0")), Ok(None));
        // Held to its range.
        assert_eq!(parse_max_dim(Some("8")), Ok(Some(64)));
        assert_eq!(parse_max_dim(Some("100000")), Ok(Some(16384)));
        assert_eq!(parse_max_dim(Some("big")), Err("big".to_owned()));
    }
}
