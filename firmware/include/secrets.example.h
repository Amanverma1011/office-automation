// Copy this file to secrets.h and fill in your values.
// secrets.h is git-ignored so your Wi-Fi password never ends up on GitHub.
#pragma once

#define WIFI_SSID     "YourWiFiName"
#define WIFI_PASSWORD "YourWiFiPassword"

// IP of the laptop / Raspberry Pi running Mosquitto (same Wi-Fi network)
#define MQTT_HOST     "192.168.1.10"
#define MQTT_PORT     1883
#define MQTT_USER     ""   // leave empty while the broker allows anonymous
#define MQTT_PASS     ""

#define OTA_PASSWORD  "change-me"
