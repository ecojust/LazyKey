#include <Arduino.h>
#include <WiFi.h>
#include <HTTPClient.h>
#include <Preferences.h>
#include <esp_system.h>
#include <atomic>
#include <cstring>
#include <cstdlib>
#include <ctype.h>
#include "button_state.h"

namespace {
constexpr uint8_t PINS[] = {25, 26, 27, 32, 33, 23};
constexpr uint8_t KEY_COUNT = sizeof(PINS) / sizeof(PINS[0]);
constexpr uint32_t CONFIG_MAGIC = 0x4c4b0001;
constexpr uint32_t EVENT_TTL_MS = 1000;
constexpr uint32_t RECONNECT_MS = 5000;

struct Config {
  uint32_t magic = CONFIG_MAGIC;
  char ssid[33] = {};
  char password[65] = {};
  char host[16] = {};
  uint16_t port = 8768;
  char token[129] = {};
};
Config active;
Config draft;
bool configured = false;
QueueHandle_t events = nullptr;
std::atomic<uint32_t> epoch{0};
lazykey::ButtonState buttons[KEY_COUNT];
char device[32];
char bootNonce[17];
uint32_t counter = 0;
bool wasOnline = false;
uint32_t lastReconnect = 0;
char serialLine[256];
size_t serialLength = 0;
bool serialOverflow = false;

template<size_t N>
bool setField(char (&out)[N], const char* s) {
  const size_t len = strlen(s);
  if (len >= N) return false;
  memset(out, 0, N);
  memcpy(out, s, len);
  return true;
}

bool privateHost(const char* host) {
  // Restrict cleartext token traffic to a numeric private IPv4 address.
  unsigned octets[4] = {};
  const char* p = host;
  for (int i = 0; i < 4; ++i) {
    unsigned n = 0, digits = 0;
    while (*p >= '0' && *p <= '9') {
      n = n * 10 + unsigned(*p++ - '0');
      if (++digits > 3 || n > 255) return false;
    }
    if (digits == 0) return false;
    octets[i] = n;
    if (i < 3) { if (*p++ != '.') return false; }
    else if (*p != '\0') return false;
  }
  return octets[0] == 10 ||
         (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
         (octets[0] == 192 && octets[1] == 168);
}

bool validToken(const char* s) {
  const size_t n = strlen(s);
  if (n < 32 || n > 128) return false;
  for (size_t i = 0; i < n; ++i) {
    const char c = s[i];
    if (!(c >= '0' && c <= '9') && !(c >= 'A' && c <= 'Z') &&
        !(c >= 'a' && c <= 'z') && c != '_' && c != '-') return false;
  }
  return true;
}

bool validConfig(const Config& c) {
  if (c.magic != CONFIG_MAGIC || c.ssid[32] != 0 || c.password[64] != 0 ||
      c.host[15] != 0 || c.token[128] != 0) return false;
  const size_t pwLen = strlen(c.password);
  // WPA2 passphrase length or 64-digit hexadecimal PSK. Empty is allowed
  // for a personally controlled open test network, not recommended.
  if (pwLen != 0 && pwLen < 8) return false;
  if (pwLen == 64) {
    for (size_t i = 0; i < pwLen; ++i)
      if (!isxdigit(static_cast<unsigned char>(c.password[i]))) return false;
  }
  return c.ssid[0] && privateHost(c.host) && validToken(c.token) && c.port != 0;
}

bool loadConfig() {
  Preferences prefs;
  if (!prefs.begin("lazykey", true)) return false;
  bool ok = prefs.getBytesLength("config") == sizeof(active) &&
            prefs.getBytes("config", &active, sizeof(active)) == sizeof(active);
  prefs.end();
  ok = ok && validConfig(active);
  if (!ok) active = Config{};
  draft = active;
  return ok;
}

bool saveConfig() {
  Preferences prefs;
  if (!prefs.begin("lazykey", false)) return false;
  bool ok = prefs.putBytes("config", &draft, sizeof(draft)) == sizeof(draft);
  prefs.end();
  return ok;
}

void printHelp() {
  Serial.println("LazyKey provisioning (115200, newline; passwords/tokens not echoed):");
  Serial.println("  ssid <Wi-Fi SSID>");
  Serial.println("  pass <Wi-Fi password> (pass without value clears staged password)");
  Serial.println("  host <private IPv4 of computer>");
  Serial.println("  port <1..65535> (default 8768)");
  Serial.println("  token <32..128 URL-safe chars from receiver>");
  Serial.println("  show | save | discard | clear CONFIRM | help");
  Serial.println("save validates, stores configuration in NVS, and restarts.");
}

void showStatus() {
  Serial.printf("configured=%s wifi=%s device=%s\n", configured ? "yes" : "no",
                WiFi.status() == WL_CONNECTED ? "connected" : "offline", device);
  if (WiFi.status() == WL_CONNECTED) {
    Serial.printf("device_ip=%s rssi=%d\n", WiFi.localIP().toString().c_str(), WiFi.RSSI());
  }
  Serial.printf("staged ssid=%s host=%s port=%u password=%s token=%s\n",
                draft.ssid, draft.host, unsigned(draft.port),
                draft.password[0] ? "<set>" : "<empty>",
                draft.token[0] ? "<set>" : "<empty>");
}

void reboot() {
  Serial.flush();
  delay(100);
  ESP.restart();
}

void handleSerial(char* line) {
  char* value = strchr(line, ' ');
  if (value) *value++ = '\0';
  else value = line + strlen(line);
  bool ok = false;
  if (!strcmp(line, "help")) { printHelp(); return; }
  if (!strcmp(line, "show")) { showStatus(); return; }
  if (!strcmp(line, "discard")) { draft = active; Serial.println("OK staged values discarded"); return; }
  if (!strcmp(line, "ssid")) ok = value[0] && setField(draft.ssid, value);
  else if (!strcmp(line, "pass")) ok = setField(draft.password, value);
  else if (!strcmp(line, "host")) ok = privateHost(value) && setField(draft.host, value);
  else if (!strcmp(line, "token")) ok = validToken(value) && setField(draft.token, value);
  else if (!strcmp(line, "port")) {
    char* end = nullptr;
    bool digits = value[0];
    for (const char* p = value; *p; ++p) digits = digits && *p >= '0' && *p <= '9';
    unsigned long n = strtoul(value, &end, 10);
    ok = digits && end && !*end && n >= 1 && n <= 65535;
    if (ok) draft.port = static_cast<uint16_t>(n);
  } else if (!strcmp(line, "save")) {
    if (!validConfig(draft)) { Serial.println("ERR incomplete/invalid config"); return; }
    if (!saveConfig()) { Serial.println("ERR NVS write failed"); return; }
    Serial.println("OK saved, restarting");
    reboot();
    return;
  } else if (!strcmp(line, "clear")) {
    if (strcmp(value, "CONFIRM")) { Serial.println("ERR use clear CONFIRM to erase settings"); return; }
    Preferences prefs;
    if (!prefs.begin("lazykey", false)) { Serial.println("ERR NVS unavailable"); return; }
    const bool removed = prefs.clear();
    prefs.end();
    if (!removed) { Serial.println("ERR NVS clear failed"); return; }
    Serial.println("OK cleared, restarting");
    reboot();
    return;
  } else {
    Serial.println("ERR unknown command; help lists commands");
    return;
  }
  Serial.println(ok ? "OK staged (save to apply)" : "ERR invalid value");
}

void pollSerial() {
  // Bounded work per iteration so serial input cannot starve button polling.
  for (int i = 0; i < 128 && Serial.available(); ++i) {
    const int c = Serial.read();
    if (c == '\r') continue;
    if (c == '\n') {
      if (serialOverflow) Serial.println("ERR command too long");
      else if (serialLength) {
        serialLine[serialLength] = '\0';
        handleSerial(serialLine);
      }
      memset(serialLine, 0, sizeof(serialLine));
      serialLength = 0;
      serialOverflow = false;
    } else if (c < 32 || c == 127) {
      serialOverflow = true;
    } else if (!serialOverflow) {
      if (serialLength + 1 < sizeof(serialLine)) serialLine[serialLength++] = static_cast<char>(c);
      else serialOverflow = true;
    }
  }
}

struct ButtonEvent {
  uint32_t generation;
  uint32_t createdAt;
  uint32_t sequence;
  uint8_t button;
  lazykey::Gesture gesture;
};

void sendWorker(void*) {
  ButtonEvent e{};
  char url[80];
  snprintf(url, sizeof(url), "http://%s:%u/v1/button", active.host, unsigned(active.port));
  for (;;) {
    if (xQueueReceive(events, &e, portMAX_DELAY) != pdTRUE) continue;
    if (WiFi.status() != WL_CONNECTED || e.generation != epoch.load() ||
        uint32_t(millis() - e.createdAt) > EVENT_TTL_MS) continue;
    char body[200];
    snprintf(body, sizeof(body),
      "{\"device\":\"%s\",\"button\":%u,\"event\":\"%s\",\"id\":\"%s-%08lx\"}",
      device, unsigned(e.button), e.gesture == lazykey::Gesture::Long ? "long" : "tap",
      bootNonce, static_cast<unsigned long>(e.sequence));
    WiFiClient transport;
    HTTPClient http;
    http.setConnectTimeout(400);
    http.setTimeout(700);
    http.setReuse(false);
    http.setFollowRedirects(HTTPC_DISABLE_FOLLOW_REDIRECTS);
    // Never retry a POST: a timeout can occur after the host already acted.
    int status = -1;
    if (http.begin(transport, url)) {
      http.addHeader("Content-Type", "application/json");
      http.addHeader("X-LazyKey-Token", active.token);
      if (WiFi.status() == WL_CONNECTED && e.generation == epoch.load() &&
          uint32_t(millis() - e.createdAt) <= EVENT_TTL_MS) {
        status = http.POST(reinterpret_cast<uint8_t*>(body), strlen(body));
      }
      http.end();
    }
    Serial.printf("K%u %s: %s (%d)\n", unsigned(e.button),
                  e.gesture == lazykey::Gesture::Long ? "long" : "tap",
                  status >= 200 && status < 300 ? "sent" : "dropped", status);
    // Host unavailable: flush outstanding stale gestures; future physical
    // presses may be sent when the host becomes reachable.
    if (status < 200 || status >= 300) {
      ++epoch;
      xQueueReset(events);
    }
  }
}
}

void setup() {
  Serial.begin(115200);
  snprintf(device, sizeof(device), "esp32-%012llx",
           static_cast<unsigned long long>(ESP.getEfuseMac() & 0xffffffffffffULL));
  snprintf(bootNonce, sizeof(bootNonce), "%08lx%08lx",
           static_cast<unsigned long>(esp_random()), static_cast<unsigned long>(esp_random()));
  for (uint8_t i = 0; i < KEY_COUNT; ++i) {
    pinMode(PINS[i], INPUT_PULLUP);
    buttons[i].begin(digitalRead(PINS[i]) == LOW, millis());
  }
  configured = loadConfig();
  printHelp();
  showStatus();
  if (!configured) return;
  events = xQueueCreate(8, sizeof(ButtonEvent));
  if (!events || xTaskCreate(sendWorker, "lazykey-network", 6144, nullptr, 1, nullptr) != pdPASS) {
    configured = false;
    Serial.println("ERR cannot start network worker");
    return;
  }
  WiFi.persistent(false); // Credentials are managed by our explicit NVS command.
  WiFi.mode(WIFI_STA);
  WiFi.setAutoReconnect(true);
  WiFi.begin(active.ssid, active.password);
  lastReconnect = millis();
}

void loop() {
  pollSerial();
  const uint32_t now = millis();
  const bool online = configured && WiFi.status() == WL_CONNECTED;
  if (online != wasOnline) {
    ++epoch;
    if (events) xQueueReset(events);
    wasOnline = online;
    Serial.println(online ? "Wi-Fi connected; new presses enabled" : "Wi-Fi offline; gestures discarded");
  }
  if (configured && !online && uint32_t(now - lastReconnect) >= RECONNECT_MS) {
    lastReconnect = now;
    WiFi.reconnect();
  }
  for (uint8_t i = 0; i < KEY_COUNT; ++i) {
    const auto gesture = buttons[i].update(digitalRead(PINS[i]) == LOW, online, now);
    if (gesture != lazykey::Gesture::None && online && events) {
      ButtonEvent e{epoch.load(), now, ++counter, static_cast<uint8_t>(i + 1), gesture};
      if (xQueueSend(events, &e, 0) != pdTRUE) Serial.println("gesture queue full; dropped");
    }
  }
  delay(5);
}
