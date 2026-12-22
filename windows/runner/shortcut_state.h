#ifndef RUNNER_SHORTCUT_STATE_H_
#define RUNNER_SHORTCUT_STATE_H_

// Global shortcut state machine. It has no Windows dependencies so that key
// sequences can be tested directly (see test/shortcut_state_test.cpp).
// flutter_window.cpp translates low-level hook events into Events and carries
// out the returned Result. A State is owned by a single thread.

namespace shortcut {

// Chord bits.
constexpr unsigned kCtrl = 1, kWin = 2, kAlt = 4, kShift = 8, kSpace = 16;

// How long a chord must be held, with no other key, before recording starts.
constexpr unsigned kActivationDelayMs = 200;

constexpr bool MatchesChord(unsigned pressed, unsigned chord) { return pressed == chord; }
constexpr bool ConsumesKey(unsigned chord, unsigned key) { return (chord & key) != 0; }
static_assert(MatchesChord(kCtrl | kWin, kCtrl | kWin));
static_assert(!MatchesChord(kCtrl, kCtrl | kWin));
static_assert(!MatchesChord(kSpace, kCtrl | kWin | kSpace));
static_assert(!MatchesChord(kCtrl | kWin | kAlt, kCtrl | kWin));
static_assert(ConsumesKey(kCtrl | kWin, kCtrl));
static_assert(!ConsumesKey(kCtrl | kWin, kAlt));

// The first eight values are physical modifier keys; value n has side mask 1<<n.
enum class Key {
  kLCtrl, kRCtrl, kLWin, kRWin, kLAlt, kRAlt, kLShift, kRShift,
  kHandsFree,  // The configured hands-free key.
  kEscape,
  kOther,
};

constexpr unsigned SideMask(Key key) {
  return key <= Key::kRShift ? 1u << static_cast<unsigned>(key) : 0u;
}

// Folds a mask of physical modifier keys into chord bits.
constexpr unsigned ChordBits(unsigned sides) {
  return ((sides & 0x03u) ? kCtrl : 0u) | ((sides & 0x0Cu) ? kWin : 0u) |
         ((sides & 0x30u) ? kAlt : 0u) | ((sides & 0xC0u) ? kShift : 0u);
}

enum class Signal {
  kNone, kHoldStart, kTranslationStart, kSwitchTranslation, kHoldStop,
  kHandsFree, kCancel,
};

enum class Timer { kKeep, kStart, kStop };

struct Event {
  Key key = Key::kOther;
  bool down = false;
};

struct Context {
  // Audio is being prepared or captured, so Escape cancels it.
  bool capturing = false;
  // Modifier side mask as the OS sees it, not yet including the current event.
  unsigned os_modifiers = 0;
};

struct Result {
  bool swallow = false;
  Signal signal = Signal::kNone;
  Timer timer = Timer::kKeep;
  // Chord whose keys must be released for the focused application.
  unsigned release_chord = 0;
  // Press an unassigned key before releasing, so that a Win or Alt release does
  // not open the Start menu or a menu bar.
  bool mask_release = false;
};

struct State {
  unsigned hold_chord = kCtrl | kWin;
  unsigned translation_chord = kCtrl | kWin | kAlt;
  unsigned held = 0;  // Modifier side mask.
  // Chord released for the target; its physical events are swallowed. While set,
  // the OS modifier state is unreliable and `held` is the only source of truth.
  unsigned consumed_chord = 0;
  bool hold_started = false;
  bool translating = false;
  bool chord_used = false;  // Blocks activation until the chord is released.
  bool swallowed_key = false;
  bool pending = false;  // The activation timer is running.
  bool pending_translation = false;
};

namespace detail {

inline void CancelPending(State& state, Result& result) {
  if (!state.pending) return;
  state.pending = false;
  result.timer = Timer::kStop;
}

inline void Consume(State& state, unsigned chord, Result& result) {
  state.consumed_chord = chord;
  result.release_chord = chord;
  result.mask_release = (chord & (kWin | kAlt)) != 0;
}

}  // namespace detail

inline Result Step(State& state, const Event& event, const Context& context) {
  Result result;
  const unsigned side = SideMask(event.key);
  // Recover from key events the hook never received.
  if (!state.consumed_chord) {
    state.held = (context.os_modifiers & ~side) | (state.held & side);
  }
  const unsigned before = ChordBits(state.held);
  if (!(before & state.hold_chord)) state.chord_used = false;

  if (side) {
    state.held = event.down ? state.held | side : state.held & ~side;
    const unsigned bits = ChordBits(state.held);
    const unsigned bit = ChordBits(side);
    const unsigned consumed_before = state.consumed_chord;
    const unsigned active =
        state.translating ? state.translation_chord : state.hold_chord;
    if (state.hold_started && (bits & active) != active) {
      state.hold_started = false;
      state.translating = false;
      state.chord_used = true;
      result.signal = Signal::kHoldStop;
    }
    const unsigned awaited =
        state.pending_translation ? state.translation_chord : state.hold_chord;
    if (state.pending && !MatchesChord(bits, awaited)) {
      detail::CancelPending(state, result);
    }
    if (event.down && bits != before && !state.chord_used) {
      if (MatchesChord(bits, state.translation_chord)) {
        if (!state.hold_started) {
          state.pending = true;
          state.pending_translation = true;
          result.timer = Timer::kStart;
        } else if (!state.translating) {
          // The added key is swallowed, so there is nothing to release.
          state.consumed_chord = state.translation_chord;
          state.translating = true;
          result.signal = Signal::kSwitchTranslation;
        }
      } else if (MatchesChord(bits, state.hold_chord) && !state.hold_started) {
        state.pending = true;
        state.pending_translation = false;
        result.timer = Timer::kStart;
      }
    }
    result.swallow = ConsumesKey(consumed_before | state.consumed_chord, bit);
    if (!(bits & state.consumed_chord)) state.consumed_chord = 0;
    if (!(bits & state.hold_chord)) state.chord_used = false;
    return result;
  }

  if (event.key == Key::kHandsFree) {
    if (state.swallowed_key) {
      if (!event.down) state.swallowed_key = false;
      result.swallow = true;
      return result;
    }
    // An explicit combination, so it does not wait for the timer.
    if (event.down && !state.chord_used && MatchesChord(before, state.hold_chord)) {
      detail::CancelPending(state, result);
      detail::Consume(state, state.hold_chord, result);
      state.hold_started = false;
      state.translating = false;
      state.chord_used = true;
      state.swallowed_key = true;
      result.signal = Signal::kHandsFree;
      result.swallow = true;
      return result;
    }
  }

  if (event.key == Key::kEscape && event.down && context.capturing) {
    detail::CancelPending(state, result);
    state.hold_started = false;
    state.translating = false;
    state.chord_used = (before & state.hold_chord) != 0;
    result.signal = Signal::kCancel;
    result.swallow = true;
    return result;
  }

  // Any other key means the modifiers belong to someone else's shortcut.
  if (event.down && (before & state.hold_chord)) {
    state.chord_used = true;
    detail::CancelPending(state, result);
  }
  return result;
}

inline Result OnTimer(State& state, const Context& context) {
  Result result;
  if (!state.pending) return result;
  state.pending = false;
  result.timer = Timer::kStop;
  if (!state.consumed_chord) state.held = context.os_modifiers;
  const unsigned chord =
      state.pending_translation ? state.translation_chord : state.hold_chord;
  if (!MatchesChord(ChordBits(state.held), chord) || state.chord_used ||
      state.hold_started) {
    return result;
  }
  detail::Consume(state, chord, result);
  state.hold_started = true;
  state.translating = state.pending_translation;
  result.signal =
      state.translating ? Signal::kTranslationStart : Signal::kHoldStart;
  return result;
}

// Re-reads the OS state. `interrupted` means key events were certainly lost
// (lock, secure desktop, resume). Otherwise (a focus change) an active hold is
// left alone, because the OS reports its released keys as up while they are
// still physically held.
inline Result Resync(State& state, unsigned os_modifiers, bool interrupted) {
  Result result;
  if (!interrupted && state.hold_started) return result;
  if (state.hold_started) result.signal = Signal::kHoldStop;
  state.held = os_modifiers;
  state.consumed_chord = 0;
  state.hold_started = false;
  state.translating = false;
  const unsigned bits = ChordBits(state.held);
  const unsigned awaited =
      state.pending_translation ? state.translation_chord : state.hold_chord;
  if (interrupted) {
    state.swallowed_key = false;
    state.chord_used = (bits & state.hold_chord) != 0;
    detail::CancelPending(state, result);
  } else {
    if (!(bits & state.hold_chord)) state.chord_used = false;
    if (!MatchesChord(bits, awaited)) detail::CancelPending(state, result);
  }
  return result;
}

// Applies new chords. Keys already held cannot activate them.
inline Result Configure(State& state, unsigned hold, unsigned translation,
                        unsigned os_modifiers) {
  Result result;
  detail::CancelPending(state, result);
  state.hold_chord = hold;
  state.translation_chord = translation;
  state.held = os_modifiers;
  state.hold_started = false;
  state.translating = false;
  state.chord_used = state.held != 0;
  return result;
}

}  // namespace shortcut

#endif  // RUNNER_SHORTCUT_STATE_H_
