#pragma once
#include <stdint.h>

namespace lazykey {
constexpr uint32_t DEBOUNCE_MS = 30;
constexpr uint32_t LONG_PRESS_MS = 650;
enum class Gesture : uint8_t { None, Tap, Long };

// Debounce and edge-based gestures. A button held at boot or during a
// disconnect is disarmed until a debounced release.
struct ButtonState {
  bool raw = false;
  bool stable = false;
  bool eligible = false;
  bool longSent = false;
  bool wasOnline = false;
  bool releaseRequired = false;
  uint32_t rawSince = 0;
  uint32_t pressedSince = 0;

  void begin(bool pressed, uint32_t now) {
    raw = stable = pressed;
    rawSince = pressedSince = now;
    eligible = longSent = wasOnline = false;
    releaseRequired = pressed;
  }

  Gesture update(bool pressed, bool online, uint32_t now) {
    if (!online || !wasOnline) {
      eligible = false;
      if (pressed || raw || stable) releaseRequired = true;
    }
    wasOnline = online;
    if (raw != pressed) {
      raw = pressed;
      rawSince = now;
    }
    if (raw != stable && uint32_t(now - rawSince) >= DEBOUNCE_MS) {
      stable = raw;
      if (stable) {
        eligible = online && !releaseRequired;
        longSent = false;
        pressedSince = now;
      } else {
        const bool tap = online && eligible && !longSent;
        // If physical release began at/after the long threshold but debounce
        // expired first, classify it as long rather than incorrectly as tap.
        const bool longAtRelease = tap && uint32_t(rawSince - pressedSince) >= LONG_PRESS_MS;
        eligible = false;
        releaseRequired = false;
        return tap ? (longAtRelease ? Gesture::Long : Gesture::Tap) : Gesture::None;
      }
    }
    // Disarm a transient press that began while offline but never stabilized.
    if (releaseRequired && !raw && !stable && uint32_t(now - rawSince) >= DEBOUNCE_MS)
      releaseRequired = false;
    if (raw && stable && eligible && !longSent && online &&
        uint32_t(now - pressedSince) >= LONG_PRESS_MS) {
      longSent = true;
      return Gesture::Long;
    }
    return Gesture::None;
  }
};
}
