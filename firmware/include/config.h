#pragma once

// ---- Node identity ----
#define NODE_ID "test"            // topics become office/test/...

// ---- Pins (ESP32 DevKit V1) ----
#define RELAY1_PIN   26
#define RELAY2_PIN   27
#define DHT_PIN      4
#define DHT_TYPE     DHT22        // change to DHT11 if that is what you have
#define PIR_PIN      13
#define STATUS_LED   2            // on-board blue LED: solid = MQTT connected

// Bare-board testing (nothing wired): 1 = the on-board LED mirrors relay 1
// instead of showing MQTT status. Set by `pio run -e esp32dev-bench`.
#ifndef LED_SHOWS_RELAY1
#define LED_SHOWS_RELAY1 0
#endif

// Most cheap relay modules switch ON when the input is pulled LOW.
// If your relay works the wrong way round, set this to false.
#define RELAY_ACTIVE_LOW true

// ---- Timing ----
#define SENSOR_INTERVAL_MS 10000  // temp/humidity publish rate
#define PIR_WARMUP_MS      30000  // HC-SR501 needs ~30 s after power-up
