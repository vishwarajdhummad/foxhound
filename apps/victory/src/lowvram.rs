//! `FOXH_LOW_VRAM_6GB=1`: the `rtx3050-6gb-ultralow` fork's preset for cards
//! with 6 GB of memory and PCs with 16 GB, set before anything reads a
//! switch. Each part has a switch of its own, and a switch the player set
//! is never changed. Without the master switch nothing here acts.
//!
//! - `FOXH_LV_BUDGET_MB` (4600; `0`: not set here): `VICTORY_VRAM_BUDGET_MB`,
//!   the most of the card's memory the layer plans with (2048 at least).
//!   Windows and the driver keep some 0.8 to 1.2 GB of a 6 GB card; under
//!   this budget textures are let go from 2 % below its texture line (about
//!   90 % of it) on, instead of from the line of the whole card's budget.
//! - `FOXH_LV_SMALL_WHEN_FULL` (on; `0`: not set here):
//!   `VICTORY_SMALL_WHEN_FULL=1`, a new texture with room for it neither on
//!   the card nor in the PC's memory is made from its small levels instead
//!   of waiting (black or wrong surfaces meanwhile), and grows when there is
//!   room again.
//! - `FOXH_LV_ALLOCATOR_TRIM` (on; `0`: not set here):
//!   `VICTORY_ALLOCATOR_TRIM=1`, a host list's command allocator is taken
//!   anew once it is 30 seconds old (`VICTORY_ALLOCATOR_TRIM_S`). An
//!   allocator never gives back the memory of the most its list ever
//!   recorded; some 1,600 of them held the PC's memory the card shares
//!   (half the RAM: 7.4 GB on 16 GB) until a list did not close for want of
//!   memory (0x8007000E, the first runs on an RTX 3050 6 GB).
//!
//! The layer's own parts (`FOXH_TEX_MAX_DIM`, `FOXH_TEX_CLAMP_BC_ONLY`) are
//! read where they act (`victory_gpu`'s `lowvram` module).

/// The fork's master switch.
const MASTER: &str = "FOXH_LOW_VRAM_6GB";

/// Sets the preset's switches and returns what it did, for the log (which is
/// not set up yet). To be called first thing in `main`, before any other
/// thread runs or a switch is read.
pub(crate) fn apply() -> Vec<String> {
    let mut said = Vec::new();
    if std::env::var_os(MASTER).is_none_or(|v| v != "1") {
        return said;
    }
    said.push(format!("{MASTER}=1: the rtx3050-6gb-ultralow preset is on"));
    let budget = switch("FOXH_LV_BUDGET_MB", "4600");
    match budget.trim().parse::<u64>() {
        Ok(0) => said
            .push("VICTORY_VRAM_BUDGET_MB not set by the preset (FOXH_LV_BUDGET_MB=0)".to_owned()),
        Ok(mb) => set_unless_given(
            "VICTORY_VRAM_BUDGET_MB",
            &mb.max(2048).to_string(),
            &mut said,
        ),
        Err(_) => said.push(format!(
            "FOXH_LV_BUDGET_MB={budget}: not a number of MB, VICTORY_VRAM_BUDGET_MB not set"
        )),
    }
    if switch("FOXH_LV_SMALL_WHEN_FULL", "1").trim() == "0" {
        said.push(
            "VICTORY_SMALL_WHEN_FULL not set by the preset (FOXH_LV_SMALL_WHEN_FULL=0)".to_owned(),
        );
    } else {
        set_unless_given("VICTORY_SMALL_WHEN_FULL", "1", &mut said);
    }
    if switch("FOXH_LV_ALLOCATOR_TRIM", "1").trim() == "0" {
        said.push(
            "VICTORY_ALLOCATOR_TRIM not set by the preset (FOXH_LV_ALLOCATOR_TRIM=0)".to_owned(),
        );
    } else {
        set_unless_given("VICTORY_ALLOCATOR_TRIM", "1", &mut said);
    }
    said
}

/// The value of the preset's switch `name`, or `default` when it is not
/// given (or empty).
fn switch(name: &str, default: &str) -> String {
    std::env::var(name)
        .ok()
        .filter(|v| !v.trim().is_empty())
        .unwrap_or_else(|| default.to_owned())
}

/// Sets `name` to `value` unless the player gave it a value of their own.
fn set_unless_given(name: &str, value: &str, said: &mut Vec<String>) {
    match std::env::var(name) {
        Ok(given) => said.push(format!(
            "{name}={given} kept: set by the player (the preset's value is {value})"
        )),
        Err(_) => {
            // SAFETY: called first thing in `main` ([`apply`]), before any other thread of
            // this process runs or reads the environment.
            unsafe { std::env::set_var(name, value) };
            said.push(format!("{name}={value} set by the preset"));
        }
    }
}
