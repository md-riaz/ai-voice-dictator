// Key sequence tests for shortcut_state.h. Build and run from the repository
// root:
//   g++ -std=c++17 -Wall -Wextra -Werror -I windows/runner
//       windows/runner/test/shortcut_state_test.cpp -o shortcut_state_test
#include <cstdio>
#include <vector>

#include "shortcut_state.h"

using namespace shortcut;

namespace {

int failures = 0;

#define CHECK(condition)                                                   \
  do {                                                                     \
    if (!(condition)) {                                                    \
      std::printf("%s:%d: CHECK(%s) failed\n", __FILE__, __LINE__, #condition); \
      ++failures;                                                          \
    }                                                                      \
  } while (false)

using Signals = std::vector<Signal>;

// Mimics the hook adapter and the modifier state Windows would see.
struct Keyboard {
  State state;
  unsigned os = 0;
  bool capturing = false;
  bool timer = false;
  int masks = 0;
  Signals signals;

  Result Apply(const Result& result) {
    if (result.timer != Timer::kKeep) timer = result.timer == Timer::kStart;
    if (result.release_chord) {
      for (unsigned i = 0; i < 8; ++i) {
        if (ChordBits(1u << i) & result.release_chord) os &= ~(1u << i);
      }
      if (result.mask_release) ++masks;
    }
    if (result.signal != Signal::kNone) signals.push_back(result.signal);
    return result;
  }
  Result Send(Key key, bool down) {
    const Result result = Apply(Step(state, {key, down}, {capturing, os}));
    if (!result.swallow) os = down ? os | SideMask(key) : os & ~SideMask(key);
    return result;
  }
  Result Down(Key key) { return Send(key, true); }
  Result Up(Key key) { return Send(key, false); }
  void Fire() {
    if (!timer) return;
    timer = false;
    Apply(OnTimer(state, {capturing, os}));
  }
};

void HoldStartsOnlyAfterTimer() {
  const Key orders[][2] = {{Key::kLCtrl, Key::kLWin}, {Key::kLWin, Key::kLCtrl}};
  for (const auto& order : orders) {
    Keyboard k;
    CHECK(!k.Down(order[0]).swallow);
    CHECK(!k.timer);
    CHECK(!k.Down(order[1]).swallow);
    CHECK(k.timer);
    CHECK(k.signals.empty());
    // Auto-repeat neither restarts nor cancels the timer.
    CHECK(k.Down(order[1]).timer == Timer::kKeep);
    k.Fire();
    CHECK(k.signals == Signals{Signal::kHoldStart});
    CHECK(k.masks == 1);
    CHECK(k.os == 0);
    CHECK(k.Down(order[1]).swallow);
    CHECK(k.Up(order[1]).swallow);
    CHECK(k.Up(order[0]).swallow);
    CHECK((k.signals == Signals{Signal::kHoldStart, Signal::kHoldStop}));
    CHECK(k.state.consumed_chord == 0);
  }
}

void ReleaseBeforeTimerDoesNothing() {
  Keyboard k;
  CHECK(!k.Down(Key::kLWin).swallow);
  CHECK(!k.Down(Key::kLCtrl).swallow);
  CHECK(!k.Up(Key::kLWin).swallow);
  CHECK(!k.timer);
  CHECK(!k.Up(Key::kLCtrl).swallow);
  k.Fire();
  CHECK(k.signals.empty());
  CHECK(k.masks == 0);
}

void OtherKeyKeepsWindowsShortcut() {
  Keyboard k;
  k.Down(Key::kLCtrl);
  k.Down(Key::kLWin);
  CHECK(!k.Down(Key::kOther).swallow);  // Right arrow.
  CHECK(!k.timer);
  CHECK(!k.Up(Key::kOther).swallow);
  CHECK(!k.Down(Key::kOther).swallow);  // Switch desktops again.
  CHECK(!k.Up(Key::kOther).swallow);
  CHECK(!k.Up(Key::kLWin).swallow);
  CHECK(!k.Down(Key::kLWin).swallow);  // Still the same Ctrl press.
  CHECK(!k.timer);
  CHECK(!k.Up(Key::kLWin).swallow);
  CHECK(!k.Up(Key::kLCtrl).swallow);
  CHECK(k.signals.empty());
  k.Down(Key::kLCtrl);
  k.Down(Key::kLWin);
  CHECK(k.timer);
}

void ShortcutStartedWithOneModifierIsIgnored() {
  Keyboard k;
  k.Down(Key::kLCtrl);
  k.Down(Key::kOther);
  k.Up(Key::kOther);
  k.Down(Key::kLWin);
  CHECK(!k.timer);
  CHECK(k.signals.empty());
}

void ExtraModifierCancelsActivation() {
  Keyboard k;
  k.Down(Key::kLCtrl);
  k.Down(Key::kLWin);
  CHECK(!k.Down(Key::kLShift).swallow);
  CHECK(!k.timer);
  k.Fire();
  CHECK(k.signals.empty());
}

void LostKeyUpDoesNotStartRecording() {
  // Win+L: the Win release happens on the secure desktop.
  Keyboard k;
  k.Down(Key::kLWin);
  k.Down(Key::kOther);
  k.os = 0;
  k.Apply(Resync(k.state, k.os, true));
  CHECK(k.state.held == 0);
  CHECK(!k.Down(Key::kLCtrl).swallow);
  CHECK(!k.timer);
  CHECK(k.signals.empty());

  // Even without a notification the next event corrects the state.
  Keyboard missed;
  missed.Down(Key::kLWin);
  missed.os = 0;
  CHECK(!missed.Down(Key::kLCtrl).swallow);
  CHECK(!missed.timer);
}

void InterruptionEndsActiveHold() {
  Keyboard k;
  k.Down(Key::kLCtrl);
  k.Down(Key::kLWin);
  k.Fire();
  // A focus change must not end a hold: the OS already sees the keys as up.
  k.Apply(Resync(k.state, k.os, false));
  CHECK(k.signals == Signals{Signal::kHoldStart});
  k.Apply(Resync(k.state, 0, true));
  CHECK((k.signals == Signals{Signal::kHoldStart, Signal::kHoldStop}));
  CHECK(k.state.consumed_chord == 0);
  CHECK(!k.Down(Key::kLCtrl).swallow);
  CHECK(!k.timer);
}

void FocusChangeClearsEndedChord() {
  Keyboard k;
  k.Down(Key::kLCtrl);
  k.Down(Key::kLWin);
  k.Fire();
  k.Up(Key::kLCtrl);  // The Win release is lost.
  CHECK(k.state.consumed_chord != 0);
  k.Apply(Resync(k.state, 0, false));
  CHECK(k.state.consumed_chord == 0);
  CHECK(!k.Down(Key::kLCtrl).swallow);
}

void FocusChangeKeepsPendingActivation() {
  Keyboard k;
  k.Down(Key::kLCtrl);
  k.Down(Key::kLWin);
  k.Apply(Resync(k.state, k.os, false));
  CHECK(k.timer);
  k.Apply(Resync(k.state, 0, false));
  CHECK(!k.timer);
}

void MaskOnlyForWinOrAlt() {
  Keyboard k;
  k.Apply(Configure(k.state, kCtrl | kShift, kCtrl | kShift | kAlt, 0));
  k.Down(Key::kLCtrl);
  k.Down(Key::kLShift);
  k.Fire();
  CHECK(k.signals == Signals{Signal::kHoldStart});
  CHECK(k.masks == 0);
}

void RightHandModifiers() {
  Keyboard k;
  k.Down(Key::kRCtrl);
  k.Down(Key::kRWin);
  k.Fire();
  CHECK(k.signals == Signals{Signal::kHoldStart});
  CHECK(k.Up(Key::kRWin).swallow);
  CHECK(k.Up(Key::kRCtrl).swallow);
  CHECK((k.signals == Signals{Signal::kHoldStart, Signal::kHoldStop}));
}

void TranslationChord() {
  Keyboard k;
  k.Down(Key::kLCtrl);
  k.Down(Key::kLWin);
  CHECK(!k.Down(Key::kLAlt).swallow);
  k.Fire();
  CHECK(k.signals == Signals{Signal::kTranslationStart});
  CHECK(k.masks == 1);
  CHECK(k.Up(Key::kLAlt).swallow);
  CHECK((k.signals == Signals{Signal::kTranslationStart, Signal::kHoldStop}));

  Keyboard other;
  other.Down(Key::kLCtrl);
  other.Down(Key::kLAlt);
  other.Down(Key::kLWin);
  CHECK(!other.Down(Key::kOther).swallow);
  other.Fire();
  CHECK(other.signals.empty());
}

void SwitchToTranslationDuringHold() {
  Keyboard k;
  k.Down(Key::kLCtrl);
  k.Down(Key::kLWin);
  k.Fire();
  CHECK(k.Down(Key::kLAlt).swallow);
  CHECK((k.signals == Signals{Signal::kHoldStart, Signal::kSwitchTranslation}));
  CHECK(k.Up(Key::kLAlt).swallow);
  CHECK(k.Up(Key::kLWin).swallow);
  CHECK(k.Up(Key::kLCtrl).swallow);
  CHECK(k.signals.back() == Signal::kHoldStop);
  CHECK(k.signals.size() == 3);
}

void HandsFreeFiresImmediately() {
  Keyboard k;
  k.Down(Key::kLCtrl);
  k.Down(Key::kLWin);
  CHECK(k.Down(Key::kHandsFree).swallow);
  CHECK(!k.timer);
  CHECK(k.signals == Signals{Signal::kHandsFree});
  CHECK(k.masks == 1);
  CHECK(k.Down(Key::kHandsFree).swallow);
  CHECK(k.Up(Key::kHandsFree).swallow);
  CHECK(k.Up(Key::kLWin).swallow);
  CHECK(k.Up(Key::kLCtrl).swallow);
  CHECK(k.signals == Signals{Signal::kHandsFree});
  CHECK(!k.Down(Key::kHandsFree).swallow);
  CHECK(!k.Up(Key::kHandsFree).swallow);
}

void HandsFreeDuringHold() {
  Keyboard k;
  k.Down(Key::kLCtrl);
  k.Down(Key::kLWin);
  k.Fire();
  CHECK(k.Down(Key::kHandsFree).swallow);
  CHECK(k.Up(Key::kHandsFree).swallow);
  k.Up(Key::kLWin);
  k.Up(Key::kLCtrl);
  CHECK((k.signals == Signals{Signal::kHoldStart, Signal::kHandsFree}));
}

void HandsFreeKeyAfterAnotherKeyPassesThrough() {
  Keyboard k;
  k.Down(Key::kLCtrl);
  k.Down(Key::kLWin);
  k.Down(Key::kOther);
  CHECK(!k.Down(Key::kHandsFree).swallow);
  CHECK(k.signals.empty());
}

void EscapeCancelsOnlyWhileCapturing() {
  Keyboard k;
  CHECK(!k.Down(Key::kEscape).swallow);
  CHECK(!k.Up(Key::kEscape).swallow);
  CHECK(k.signals.empty());
  k.capturing = true;
  CHECK(k.Down(Key::kEscape).swallow);
  CHECK(k.signals == Signals{Signal::kCancel});
  // A later chord works on the first attempt.
  k.capturing = false;
  k.Down(Key::kLCtrl);
  k.Down(Key::kLWin);
  CHECK(k.timer);
}

void HeldKeysCannotActivateNewChords() {
  Keyboard k;
  k.os = SideMask(Key::kLCtrl);
  k.Apply(Configure(k.state, kCtrl | kWin, kCtrl | kWin | kAlt, k.os));
  k.Down(Key::kLWin);
  CHECK(!k.timer);
}

}  // namespace

int main() {
  HoldStartsOnlyAfterTimer();
  ReleaseBeforeTimerDoesNothing();
  OtherKeyKeepsWindowsShortcut();
  ShortcutStartedWithOneModifierIsIgnored();
  ExtraModifierCancelsActivation();
  LostKeyUpDoesNotStartRecording();
  InterruptionEndsActiveHold();
  FocusChangeClearsEndedChord();
  FocusChangeKeepsPendingActivation();
  MaskOnlyForWinOrAlt();
  RightHandModifiers();
  TranslationChord();
  SwitchToTranslationDuringHold();
  HandsFreeFiresImmediately();
  HandsFreeDuringHold();
  HandsFreeKeyAfterAnotherKeyPassesThrough();
  EscapeCancelsOnlyWhileCapturing();
  HeldKeysCannotActivateNewChords();
  if (failures) {
    std::printf("%d check(s) failed\n", failures);
    return 1;
  }
  std::printf("All shortcut state tests passed\n");
  return 0;
}
