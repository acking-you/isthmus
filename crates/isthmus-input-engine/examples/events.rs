//! Measures the engines on the tap's path: nanoseconds and allocations per
//! event for three fixed mixes, typing that passes through, shortcuts that
//! are translated, and notched wheel events.
//!
//! The event tap calls the engines for every key and wheel event, so their
//! cost is the tap's budget. Run it in release before and after a change to
//! the tap or the engines, on the same machine, and compare:
//!
//! `cargo run --release -p isthmus-input-engine --example events`
//!
//! An optional argument sets how many times each mix is fed in one sample
//! (200000 unless given), for a short run under an instruction counter.
//!
//! Each figure is the median of several timed samples. The counting
//! allocator belongs to this example alone. "changed" is how many events
//! of the mix the engine did not pass, which must not move between two
//! builds that decide the same.

use std::alloc::{GlobalAlloc, Layout, System};
use std::hint::black_box;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Instant;

use isthmus_input_apps::{AppClass, AppProfile, AppTraits};
use isthmus_input_engine::keyboard::KeyboardEngine;
use isthmus_input_engine::mouse::MouseEngine;
use isthmus_input_engine::{
    Chord, KeyContext, KeyEvent, KeyPhase, MouseContext, ScrollEvent, ScrollOutcome, SystemHotkeys,
};
use isthmus_input_hidmap::profile_for;
use isthmus_input_keys::{Flags, KeyCode, Mods, kc};
use isthmus_input_settings::{MouseProfile, ShortcutGroups};

/// Allocations since the process started.
static ALLOCATIONS: AtomicU64 = AtomicU64::new(0);

/// The system allocator, counting every allocation and reallocation.
struct Counting;

// SAFETY: every call goes to the system allocator unchanged, so its
// guarantees are the ones callers get; the counter touches no memory the
// allocator hands out.
unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        ALLOCATIONS.fetch_add(1, Ordering::Relaxed);
        // SAFETY: the caller upholds `alloc`'s contract for `layout`.
        unsafe { System.alloc(layout) }
    }

    unsafe fn dealloc(&self, block: *mut u8, layout: Layout) {
        // SAFETY: the caller got `block` from this allocator with `layout`,
        // which means from the system allocator.
        unsafe { System.dealloc(block, layout) }
    }

    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        ALLOCATIONS.fetch_add(1, Ordering::Relaxed);
        // SAFETY: the caller upholds `alloc_zeroed`'s contract for `layout`.
        unsafe { System.alloc_zeroed(layout) }
    }

    unsafe fn realloc(&self, block: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        ALLOCATIONS.fetch_add(1, Ordering::Relaxed);
        // SAFETY: the caller got `block` from the system allocator with
        // `layout` and upholds `realloc`'s contract for `new_size`.
        unsafe { System.realloc(block, layout, new_size) }
    }
}

#[global_allocator]
static GLOBAL: Counting = Counting;

/// Timed samples per mix; the median is reported.
const SAMPLES: usize = 11;
/// Times each mix is fed in one sample, unless the first argument says.
const ROUNDS: u64 = 200_000;
/// One millisecond, the gap between two key events.
const KEY_GAP_NS: u64 = 1_000_000;

/// Windows Ctrl as it arrives under the Windows HID profile.
const CTRL: Flags = Flags::COMMAND.union(Flags::DEV_RCMD);

/// A hardware key event: the key's own bits plus `mods`.
fn key(phase: KeyPhase, keycode: KeyCode, mods: Flags) -> KeyEvent {
    KeyEvent {
        phase,
        keycode,
        flags: Chord::new(keycode, Mods::NONE).flags().union(mods),
        autorepeat: false,
        timestamp_ns: 0,
    }
}

/// A press and a release of each key in `keys`, in order.
fn strokes(keys: &[(KeyCode, Flags)]) -> Vec<KeyEvent> {
    keys.iter()
        .flat_map(|&(keycode, mods)| {
            [
                key(KeyPhase::Down, keycode, mods),
                key(KeyPhase::Up, keycode, mods),
            ]
        })
        .collect()
}

/// One notch of a wheel, with natural scrolling on, from service 7.
fn notch(lines: i64) -> ScrollEvent {
    ScrollEvent {
        continuous: false,
        scroll_phase: 0,
        momentum_phase: 0,
        line: [lines, 0],
        fixed: [lines as f64, 0.0],
        point: [lines * 10, 0],
        inverted: true,
        sender: 7,
        flags: Flags::NON_COALESCED,
    }
}

/// What one mix cost.
struct Cost {
    nanos_per_event: f64,
    allocations_per_event: f64,
    /// Events of one round the engine did not pass.
    changed: u64,
    events: usize,
}

/// Feeds `mix` through `step` `rounds` times per sample and reports the
/// median sample. `step` returns whether the engine changed the event.
fn measure<E>(mix: &[E], rounds: u64, mut step: impl FnMut(&E, u64) -> bool) -> Cost {
    let per_sample = rounds * mix.len() as u64;
    let mut clock = 0_u64;
    let mut changed = 0_u64;
    // Warm the caches and let any first-use allocation happen.
    for event in mix {
        clock += 1;
        changed += u64::from(step(black_box(event), clock));
    }
    let mut nanos = [0.0_f64; SAMPLES];
    let mut allocations = [0_u64; SAMPLES];
    for sample in 0..SAMPLES {
        let allocated = ALLOCATIONS.load(Ordering::Relaxed);
        let started = Instant::now();
        let mut seen = 0_u64;
        for _ in 0..rounds {
            for event in mix {
                clock += 1;
                seen += u64::from(step(black_box(event), clock));
            }
        }
        let elapsed = started.elapsed();
        black_box(seen);
        nanos[sample] = elapsed.as_nanos() as f64 / per_sample as f64;
        allocations[sample] = ALLOCATIONS.load(Ordering::Relaxed) - allocated;
    }
    nanos.sort_by(f64::total_cmp);
    allocations.sort_unstable();
    Cost {
        nanos_per_event: nanos[SAMPLES / 2],
        allocations_per_event: allocations[SAMPLES / 2] as f64 / per_sample as f64,
        changed,
        events: mix.len(),
    }
}

fn report(label: &str, cost: &Cost) {
    println!(
        "{label:<22} {:>7.1} ns/event  {:>6.3} allocations/event  changed {} of {}",
        cost.nanos_per_event, cost.allocations_per_event, cost.changed, cost.events
    );
}

fn main() {
    let rounds = std::env::args()
        .nth(1)
        .and_then(|text| text.parse().ok())
        .filter(|rounds| *rounds > 0)
        .unwrap_or(ROUNDS);
    let app = AppProfile {
        class: AppClass::Standard,
        traits: AppTraits::default(),
    };
    let hid_profile = profile_for(AppClass::Standard, true);
    let groups = ShortcutGroups::all(true);
    let hotkeys = SystemHotkeys::default();
    let cx = KeyContext {
        app,
        hid_profile,
        groups: &groups,
        hotkeys: &hotkeys,
        shift_switches_input: true,
    };
    let profile = MouseProfile::WINDOWS;
    let mouse_cx = MouseContext {
        profile: &profile,
        app,
        hid_profile,
        drag_scroll: true,
    };

    let plain = Flags::NONE;
    let typing = strokes(&[
        (kc::A, plain),
        (kc::S, plain),
        (kc::D, plain),
        (kc::F, plain),
        (kc::J, plain),
        (kc::K, plain),
        (kc::L, plain),
        (kc::SPACE, plain),
    ]);
    let shortcuts = strokes(&[
        (kc::HOME, plain),
        (kc::END, plain),
        (kc::LEFT, CTRL),
        (kc::RIGHT, CTRL),
    ]);
    let wheel = [notch(1), notch(-1), notch(1), notch(-1)];

    let mut keyboard = KeyboardEngine::new();
    let pass = measure(&typing, rounds, |event, clock| {
        let event = KeyEvent {
            timestamp_ns: clock * KEY_GAP_NS,
            ..*event
        };
        !black_box(keyboard.handle(&event, &cx)).is_pass()
    });
    let mut keyboard = KeyboardEngine::new();
    let translated = measure(&shortcuts, rounds, |event, clock| {
        let event = KeyEvent {
            timestamp_ns: clock * KEY_GAP_NS,
            ..*event
        };
        !black_box(keyboard.handle(&event, &cx)).is_pass()
    });
    let mut mouse = MouseEngine::new();
    let scrolled = measure(&wheel, rounds, |event, _clock| {
        black_box(mouse.scroll(event, &mouse_cx)) != ScrollOutcome::Pass
    });

    report("pass-through keys", &pass);
    report("translated shortcuts", &translated);
    report("wheel events", &scrolled);
}
