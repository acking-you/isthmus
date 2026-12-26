//! The tap's states and limits as plain values: which events a tap gets,
//! what an install attempt means for the two parts, the restart budget and
//! the lock-free cell other threads read the states from.

use std::sync::atomic::{AtomicU16, Ordering};

use isthmus_input_status::TapState;
use objc2_core_graphics::{CGEventMask, CGEventType};

use crate::TapStates;

/// What [`TapThread::states`] says before the first attempt has finished:
/// wanted, but not running.
pub(crate) const NOT_STARTED: TapStates = TapStates {
    keyboard: TapState::Failed,
    mouse: TapState::Failed,
};

/// Re-enables and re-creations allowed in [`RESTART_WINDOW_NS`].
const MAX_RESTARTS: usize = 3;

/// The window of the restart budget: one minute.
const RESTART_WINDOW_NS: u64 = 60_000_000_000;

/// `CGEventMaskBit`, which is a C macro with no binding.
const fn bit(ty: CGEventType) -> CGEventMask {
    1 << ty.0
}

/// The wheel and the side buttons: what an active tap may still get without
/// Accessibility's keyboard access.
const MOUSE_MASK: CGEventMask = bit(CGEventType::ScrollWheel)
    | bit(CGEventType::OtherMouseDown)
    | bit(CGEventType::OtherMouseUp);

/// Everything the tap handles. Left and right button downs are here only to
/// tell the keyboard engine that a Win press was not a tap; they always pass.
const FULL_MASK: CGEventMask = MOUSE_MASK
    | bit(CGEventType::KeyDown)
    | bit(CGEventType::KeyUp)
    | bit(CGEventType::FlagsChanged)
    | bit(CGEventType::LeftMouseDown)
    | bit(CGEventType::RightMouseDown);

/// Which events an installed tap receives.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum TapMask {
    /// Keys and mouse: Accessibility is granted.
    Full,
    /// Wheel and side buttons only.
    MouseOnly,
}

impl TapMask {
    /// The event mask for `CGEventTapCreate`.
    pub(crate) const fn bits(self) -> CGEventMask {
        match self {
            TapMask::Full => FULL_MASK,
            TapMask::MouseOnly => MOUSE_MASK,
        }
    }
}

/// The states after an install attempt. A part macOS refused needs
/// Accessibility, unless Accessibility already reads as granted: then the
/// grant has not reached this process (macOS applies it at the next launch)
/// or something else failed, and the UI should say so rather than ask again.
pub(crate) fn installed_states(installed: Option<TapMask>, ax_trusted: bool) -> TapStates {
    let refused = if ax_trusted {
        TapState::Failed
    } else {
        TapState::NeedsPermission
    };
    match installed {
        Some(TapMask::Full) => TapStates {
            keyboard: TapState::Running,
            mouse: TapState::Running,
        },
        Some(TapMask::MouseOnly) => TapStates {
            keyboard: refused,
            mouse: TapState::Running,
        },
        None => TapStates {
            keyboard: refused,
            mouse: refused,
        },
    }
}

/// `current`, with the parts an installed tap of `mask` covers set to
/// `state`. A mouse-only tap going down leaves the keyboard's state alone.
pub(crate) fn with_parts(mask: TapMask, current: TapStates, state: TapState) -> TapStates {
    match mask {
        TapMask::Full => TapStates {
            keyboard: state,
            mouse: state,
        },
        TapMask::MouseOnly => TapStates {
            keyboard: current.keyboard,
            mouse: state,
        },
    }
}

/// The budget shared by re-enables and re-creations: at most
/// [`MAX_RESTARTS`] in any [`RESTART_WINDOW_NS`]. A fixed array, because it
/// is touched from the callback.
#[derive(Debug, Default)]
pub(crate) struct RestartBudget {
    recent: [Option<u64>; MAX_RESTARTS],
}

impl RestartBudget {
    /// Takes one restart at `now_ns` if the window has room.
    pub(crate) fn try_take(&mut self, now_ns: u64) -> bool {
        let expired = |taken: Option<u64>| {
            taken.is_none_or(|taken| now_ns.saturating_sub(taken) >= RESTART_WINDOW_NS)
        };
        match self.recent.iter_mut().find(|slot| expired(**slot)) {
            Some(slot) => {
                *slot = Some(now_ns);
                true
            }
            None => false,
        }
    }
}

/// [`TapStates`] packed into one atomic, so [`TapThread::states`] reads both
/// parts consistently without a lock the callback could wait on.
#[derive(Debug)]
pub(crate) struct StateCell(AtomicU16);

impl StateCell {
    /// A cell holding `states`.
    pub(crate) fn new(states: TapStates) -> StateCell {
        StateCell(AtomicU16::new(pack(states)))
    }

    /// The last stored states.
    pub(crate) fn load(&self) -> TapStates {
        unpack(self.0.load(Ordering::Acquire))
    }

    /// Replaces the states.
    pub(crate) fn store(&self, states: TapStates) {
        self.0.store(pack(states), Ordering::Release);
    }
}

/// One state as a byte.
const fn encode(state: TapState) -> u16 {
    match state {
        TapState::Running => 0,
        TapState::Off => 1,
        TapState::NeedsPermission => 2,
        TapState::Failed => 3,
    }
}

/// The inverse of [`encode`]; anything else reads as `Failed`.
const fn decode(code: u16) -> TapState {
    match code {
        0 => TapState::Running,
        1 => TapState::Off,
        2 => TapState::NeedsPermission,
        _ => TapState::Failed,
    }
}

/// Both states in one word: keyboard high, mouse low.
const fn pack(states: TapStates) -> u16 {
    (encode(states.keyboard) << 8) | encode(states.mouse)
}

/// The inverse of [`pack`].
const fn unpack(word: u16) -> TapStates {
    TapStates {
        keyboard: decode(word >> 8),
        mouse: decode(word & 0xFF),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The active tap never gates pointer motion, and the mouse-only mask is
    /// exactly the wheel and the side buttons.
    #[test]
    fn masks_leave_out_pointer_motion_and_split_keyboard_from_mouse() {
        let moved = bit(CGEventType::MouseMoved);
        assert_eq!(FULL_MASK & moved, 0);
        assert_eq!(MOUSE_MASK & moved, 0);
        assert_eq!(MOUSE_MASK, (1 << 22) | (1 << 25) | (1 << 26));
        let keyboard = bit(CGEventType::KeyDown) | bit(CGEventType::KeyUp);
        assert_eq!(MOUSE_MASK & keyboard, 0);
        assert_eq!(FULL_MASK & keyboard, keyboard);
        assert_eq!(FULL_MASK & MOUSE_MASK, MOUSE_MASK);
        assert_eq!(
            FULL_MASK & bit(CGEventType::LeftMouseUp),
            0,
            "only button downs matter to the Win tap"
        );
    }

    /// A full tap runs both parts; a mouse-only tap leaves the keyboard
    /// needing Accessibility, or failed when Accessibility already reads as
    /// granted (the grant has not reached this process).
    #[test]
    fn install_results_map_to_states() {
        let running = TapState::Running;
        assert_eq!(
            installed_states(Some(TapMask::Full), false),
            TapStates {
                keyboard: running,
                mouse: running
            }
        );
        assert_eq!(
            installed_states(Some(TapMask::MouseOnly), false),
            TapStates {
                keyboard: TapState::NeedsPermission,
                mouse: running
            }
        );
        assert_eq!(
            installed_states(Some(TapMask::MouseOnly), true),
            TapStates {
                keyboard: TapState::Failed,
                mouse: running
            }
        );
        assert_eq!(
            installed_states(None, false),
            TapStates {
                keyboard: TapState::NeedsPermission,
                mouse: TapState::NeedsPermission
            }
        );
        assert_eq!(
            installed_states(None, true),
            TapStates {
                keyboard: TapState::Failed,
                mouse: TapState::Failed
            }
        );
    }

    /// Giving up on a mouse-only tap fails the mouse and leaves the
    /// keyboard's own state; giving up on a full tap fails both.
    #[test]
    fn giving_up_fails_only_the_parts_the_tap_covers() {
        let current = TapStates {
            keyboard: TapState::NeedsPermission,
            mouse: TapState::Running,
        };
        assert_eq!(
            with_parts(TapMask::MouseOnly, current, TapState::Failed),
            TapStates {
                keyboard: TapState::NeedsPermission,
                mouse: TapState::Failed
            }
        );
        assert_eq!(
            with_parts(TapMask::Full, current, TapState::Failed),
            TapStates {
                keyboard: TapState::Failed,
                mouse: TapState::Failed
            }
        );
    }

    /// Three restarts a minute, then none until the oldest is a minute old.
    #[test]
    fn restarts_are_limited_to_three_a_minute() {
        let second = 1_000_000_000;
        let mut budget = RestartBudget::default();
        assert!(budget.try_take(10 * second));
        assert!(budget.try_take(11 * second));
        assert!(budget.try_take(12 * second));
        assert!(!budget.try_take(13 * second));
        assert!(
            !budget.try_take(69 * second),
            "the oldest is not a minute old"
        );
        assert!(budget.try_take(70 * second), "the oldest has expired");
        assert!(!budget.try_take(70 * second));
    }

    /// Both states round-trip through the atomic word, every value.
    #[test]
    fn states_round_trip_through_the_cell() {
        let all = [
            TapState::Running,
            TapState::Off,
            TapState::NeedsPermission,
            TapState::Failed,
        ];
        let cell = StateCell::new(NOT_STARTED);
        for keyboard in all {
            for mouse in all {
                let states = TapStates { keyboard, mouse };
                cell.store(states);
                assert_eq!(cell.load(), states);
            }
        }
    }
}
