/*
 * Office automation - ESP32 test node
 *
 * MQTT topics (NODE_ID = "test"):
 *   office/test/relay/<1|2>/set    <- "ON" / "OFF" / "TOGGLE"   (commands in)
 *   office/test/relay/<1|2>/state  -> "ON" / "OFF"  (retained)
 *   office/test/sensor             -> {"temp":27.4,"hum":61.2}
 *   office/test/motion             -> "ON" / "OFF"  (retained)
 *   office/test/status             -> "online" / "offline" (retained, LWT)
 */
#include <Arduino.h>
#include <WiFi.h>
#include <ESPmDNS.h>
#include <ArduinoOTA.h>
#include <PubSubClient.h>
#include <ArduinoJson.h>
#include <Preferences.h>
#include <DHT.h>

#include "config.h"
#if __has_include("secrets.h")
#include "secrets.h"
#else
#error "Copy include/secrets.example.h to include/secrets.h and fill in your Wi-Fi and broker details"
#endif

static const String BASE = String("office/") + NODE_ID;
static const uint8_t RELAY_PINS[] = {RELAY1_PIN, RELAY2_PIN};
static const uint8_t RELAY_COUNT = sizeof(RELAY_PINS);

WiFiClient wifiClient;
PubSubClient mqtt(wifiClient);
Preferences prefs;
DHT dht(DHT_PIN, DHT_TYPE);

bool relayState[RELAY_COUNT] = {false};
bool motion = false;
unsigned long lastSensorMs = 0;
unsigned long lastMqttTryMs = 0;
unsigned long lastWifiTryMs = 0;

// ---------- Status LED ----------
void statusLed(bool on) {
#if !LED_SHOWS_RELAY1
  digitalWrite(STATUS_LED, on ? HIGH : LOW);
#endif
}

// ---------- Relays ----------
void writeRelay(uint8_t i, bool on) {
  bool level = RELAY_ACTIVE_LOW ? !on : on;
  digitalWrite(RELAY_PINS[i], level ? HIGH : LOW);
#if LED_SHOWS_RELAY1
  if (i == 0) digitalWrite(STATUS_LED, on ? HIGH : LOW);
#endif
}

void publishRelay(uint8_t i) {
  String t = BASE + "/relay/" + String(i + 1) + "/state";
  mqtt.publish(t.c_str(), relayState[i] ? "ON" : "OFF", true);
}

void setRelay(uint8_t i, bool on) {
  relayState[i] = on;
  writeRelay(i, on);
  prefs.putBool(("r" + String(i)).c_str(), on);   // survive power cuts
  if (mqtt.connected()) publishRelay(i);
  Serial.printf("Relay %u -> %s\n", i + 1, on ? "ON" : "OFF");
}

// ---------- MQTT ----------
void onMessage(char* topic, byte* payload, unsigned int len) {
  String t(topic);
  String msg;
  for (unsigned int i = 0; i < len; i++) msg += (char)payload[i];
  msg.trim();
  msg.toUpperCase();

  // After a reset, the broker can publish our OLD connection's last-will
  // ("offline", retained) after we have already reconnected. We are clearly
  // online if we're reading this, so put the record straight.
  if (t == BASE + "/status") {
    if (msg == "OFFLINE") {
      Serial.println("Stale 'offline' status seen, re-publishing 'online'");
      mqtt.publish(t.c_str(), "online", true);
    }
    return;
  }

  // expect office/<node>/relay/<n>/set
  String prefix = BASE + "/relay/";
  if (!t.startsWith(prefix) || !t.endsWith("/set")) return;
  int n = t.substring(prefix.length(), t.length() - 4).toInt();
  if (n < 1 || n > RELAY_COUNT) return;
  uint8_t i = n - 1;

  if (msg == "ON") setRelay(i, true);
  else if (msg == "OFF") setRelay(i, false);
  else if (msg == "TOGGLE") setRelay(i, !relayState[i]);
}

void publishAll() {
  for (uint8_t i = 0; i < RELAY_COUNT; i++) publishRelay(i);
  mqtt.publish((BASE + "/motion").c_str(), motion ? "ON" : "OFF", true);
}

bool connectMqtt() {
  String clientId = String("office-") + NODE_ID + "-" + String((uint32_t)ESP.getEfuseMac(), HEX);
  String willTopic = BASE + "/status";
  bool ok;
  if (strlen(MQTT_USER) > 0) {
    ok = mqtt.connect(clientId.c_str(), MQTT_USER, MQTT_PASS,
                      willTopic.c_str(), 1, true, "offline");
  } else {
    ok = mqtt.connect(clientId.c_str(), willTopic.c_str(), 1, true, "offline");
  }
  if (!ok) {
    Serial.printf("MQTT connect failed, rc=%d\n", mqtt.state());
    return false;
  }
  Serial.println("MQTT connected");
  mqtt.publish(willTopic.c_str(), "online", true);
  mqtt.subscribe((BASE + "/relay/+/set").c_str(), 1);
  mqtt.subscribe(willTopic.c_str(), 1);   // to correct a stale last-will, see onMessage
  publishAll();
  return true;
}

// ---------- Sensors ----------
void readDht() {
  float t = dht.readTemperature();
  float h = dht.readHumidity();
  if (isnan(t) || isnan(h)) {
    Serial.println("DHT read failed - check wiring / pull-up");
    return;
  }
  JsonDocument doc;
  doc["temp"] = round(t * 10) / 10.0;
  doc["hum"] = round(h * 10) / 10.0;
  char buf[64];
  serializeJson(doc, buf);
  mqtt.publish((BASE + "/sensor").c_str(), buf);
  Serial.printf("Sensor %s\n", buf);
}

void checkPir() {
  if (millis() < PIR_WARMUP_MS) return;
  bool now = digitalRead(PIR_PIN) == HIGH;
  if (now != motion) {
    motion = now;
    mqtt.publish((BASE + "/motion").c_str(), motion ? "ON" : "OFF", true);
    Serial.printf("Motion %s\n", motion ? "ON" : "OFF");
  }
}

// ---------- Setup / loop ----------
void setupOta() {
  ArduinoOTA.setHostname((String("office-") + NODE_ID).c_str());
  ArduinoOTA.setPassword(OTA_PASSWORD);
  ArduinoOTA.begin();
}

void setup() {
  Serial.begin(115200);
  delay(200);
  Serial.println("\nOffice node booting: " + BASE);

  pinMode(STATUS_LED, OUTPUT);
  // Pull-down: an unplugged/loose PIR reads "no motion" instead of floating
  // and flooding MQTT with random Motion ON/OFF. The HC-SR501 drives its
  // output actively, so this doesn't affect a connected sensor.
  pinMode(PIR_PIN, INPUT_PULLDOWN);

  // Restore relays BEFORE Wi-Fi so lights come back instantly after a power cut
  prefs.begin("relays", false);
  for (uint8_t i = 0; i < RELAY_COUNT; i++) {
    pinMode(RELAY_PINS[i], OUTPUT);
    relayState[i] = prefs.getBool(("r" + String(i)).c_str(), false);
    writeRelay(i, relayState[i]);
  }

  dht.begin();

  WiFi.mode(WIFI_STA);
  WiFi.setAutoReconnect(true);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);

  mqtt.setServer(MQTT_HOST, MQTT_PORT);
  mqtt.setCallback(onMessage);
  mqtt.setKeepAlive(15);

  setupOta();
}

void loop() {
  unsigned long now = millis();

  // Wi-Fi watchdog
  if (WiFi.status() != WL_CONNECTED) {
    statusLed(false);
    if (now - lastWifiTryMs > 10000) {
      lastWifiTryMs = now;
      Serial.println("Wi-Fi down, reconnecting...");
      WiFi.disconnect();
      WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
    }
    return;
  }

  ArduinoOTA.handle();

  // MQTT reconnect (non-blocking, every 5 s)
  if (!mqtt.connected()) {
    statusLed(false);
    if (now - lastMqttTryMs > 5000) {
      lastMqttTryMs = now;
      Serial.printf("Wi-Fi OK (%s), connecting MQTT %s:%d\n",
                    WiFi.localIP().toString().c_str(), MQTT_HOST, MQTT_PORT);
      connectMqtt();
    }
    return;
  }
  statusLed(true);
  mqtt.loop();

  checkPir();
  if (now - lastSensorMs > SENSOR_INTERVAL_MS) {
    lastSensorMs = now;
    readDht();
  }
}
