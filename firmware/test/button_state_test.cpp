#include "button_state.h"
#include <cassert>
#include <iostream>
using lazykey::ButtonState;
using lazykey::Gesture;
constexpr auto NONE = Gesture::None;
constexpr auto TAP = Gesture::Tap;
constexpr auto LONG = Gesture::Long;

int main() {
  // Tap: early bounces and release bounces do not trigger, one stable release.
  {
    ButtonState b; b.begin(false, 0);
    assert(b.update(false, true, 1) == NONE);
    assert(b.update(true, true, 100) == NONE);
    assert(b.update(false, true, 106) == NONE);
    assert(b.update(true, true, 110) == NONE);
    assert(b.update(true, true, 139) == NONE);
    assert(b.update(true, true, 140) == NONE);
    assert(b.update(false, true, 170) == NONE);
    assert(b.update(true, true, 175) == NONE);
    assert(b.update(false, true, 180) == NONE);
    assert(b.update(false, true, 210) == TAP);
    assert(b.update(false, true, 250) == NONE);
  }
  // Long once, no tap after releasing.
  {
    ButtonState b; b.begin(false, 0);
    b.update(false, true, 1); b.update(true, true, 100); b.update(true, true, 130);
    assert(b.update(true, true, 779) == NONE);
    assert(b.update(true, true, 780) == LONG);
    assert(b.update(true, true, 5000) == NONE);
    b.update(false, true, 5001);
    assert(b.update(false, true, 5031) == NONE);
  }
  // Release exactly at threshold even if sampling jumps; classify as long.
  {
    ButtonState b; b.begin(false, 0);
    b.update(false, true, 1); b.update(true, true, 100); b.update(true, true, 130);
    assert(b.update(false, true, 780) == NONE);
    assert(b.update(false, true, 810) == LONG);
  }
  // Held at boot must be released before triggering.
  {
    ButtonState b; b.begin(true, 0);
    assert(b.update(true, true, 1000) == NONE);
    b.update(false, true, 1001);
    assert(b.update(false, true, 1031) == NONE);
    b.update(true, true, 1100); b.update(true, true, 1130);
    b.update(false, true, 1200);
    assert(b.update(false, true, 1230) == TAP);
  }
  // A press started online, interrupted by Wi-Fi loss, and released
  // after reconnect may not trigger.
  {
    ButtonState b; b.begin(false, 0);
    b.update(false, true, 1); b.update(true, true, 100); b.update(true, true, 130);
    assert(b.update(true, false, 200) == NONE);
    assert(b.update(true, true, 1000) == NONE);
    b.update(false, true, 1001);
    assert(b.update(false, true, 1031) == NONE);
    b.update(true, true, 1200); b.update(true, true, 1230);
    b.update(false, true, 1300);
    assert(b.update(false, true, 1330) == TAP);
  }
  // Press begun offline and held through reconnect.
  {
    ButtonState b; b.begin(false, 0);
    b.update(false, false, 1); b.update(true, false, 100); b.update(true, false, 130);
    assert(b.update(true, true, 1000) == NONE);
    b.update(false, true, 1001);
    assert(b.update(false, true, 1031) == NONE);
  }
  // A transient offline bounce that never stabilized does not disarm
  // the next clean online tap.
  {
    ButtonState b; b.begin(false, 0);
    b.update(false, false, 1); b.update(true, false, 100); b.update(false, false, 110);
    b.update(false, true, 120); b.update(false, true, 140);
    b.update(true, true, 200); b.update(true, true, 230);
    b.update(false, true, 300);
    assert(b.update(false, true, 330) == TAP);
  }
  // Independent simultaneous buttons.
  {
    ButtonState a, b; a.begin(false, 0); b.begin(false, 0);
    a.update(false, true, 1); b.update(false, true, 1);
    a.update(true, true, 100); b.update(true, true, 100);
    a.update(true, true, 130); b.update(true, true, 130);
    a.update(false, true, 200); b.update(true, true, 200);
    assert(a.update(false, true, 230) == TAP);
    assert(b.update(true, true, 780) == LONG);
  }
  // millis() wraps; unsigned subtraction preserves elapsed times.
  {
    ButtonState b; b.begin(false, 0xffffff00u);
    b.update(false, true, 0xffffff01u);
    b.update(true, true, 0xfffffff0u);
    b.update(true, true, 0x0000000eu);
    assert(b.update(true, true, 0x00000298u) == LONG);
  }
  std::cout << "9 gesture cases passed\n";
}
