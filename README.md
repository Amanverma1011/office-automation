# Office Automation: test build

ESP32 node → MQTT (Mosquitto) → FastAPI backend → Flutter app.

```
firmware/   ESP32 code (PlatformIO): 2 relays, DHT22, PIR, MQTT, OTA, state restore
infra/      docker-compose: Mosquitto broker + backend
backend/    FastAPI: live state, REST, WebSocket, auto-off automation
app/        Flutter app: toggles, temp/humidity, motion, auto-off switch
tools/      simulate_node.py: fake ESP32 for testing without hardware
```

## 1. Wiring (bench, LEDs as loads first)

| Part | Pin | ESP32 |
|---|---|---|
| Relay module | VCC | VIN (5V) |
| | GND | GND |
| | IN1 | GPIO 26 |
| | IN2 | GPIO 27 |
| DHT22 | VCC | 3V3 |
| | DATA | GPIO 4 (add a 10k resistor to 3V3 if it's a bare sensor, not a module) |
| | GND | GND |
| HC-SR501 PIR | VCC | VIN (5V) |
| | OUT | GPIO 13 (its output is 3.3V, safe for the ESP32) |
| | GND | GND |

Test load: put an LED with a 220Ω resistor from 3V3 through each relay's COM→NO contacts to GND.
Keep 230V off the bench until everything below works. When you move to a real bulb, use a closed holder and a fuse.

PIR tip: set the time knob to the minimum (fully anti-clockwise) and the jumper to "H" (repeat trigger).

## 2. Start the broker and backend (laptop)

Docker Desktop is required.

```bash
cd infra
docker compose up -d --build
docker compose logs -f backend     # should say "Connected to MQTT"
```

Find your laptop's Wi-Fi IP address (`ipconfig` on Windows, `ipconfig getifaddr en0` on Mac). The ESP32 and your phone use this address.
If Windows Firewall asks, allow ports 1883 and 8000 on private networks.

Without Docker (pure Python, works on Windows):
```bash
python -m venv .venv
.venv\Scripts\activate            # Mac/Linux: source .venv/bin/activate
pip install -r backend/requirements.txt amqtt paho-mqtt platformio

# terminal 1: MQTT broker (stand-in for Mosquitto)
amqtt -c infra/amqtt.yaml
# terminal 2: backend
cd backend && python run.py
```
Use `python run.py`, not `uvicorn app.main:app` directly: on Windows uvicorn's default
event loop can't run the MQTT client, so the backend would never connect.

API docs: http://localhost:8000/docs
Browser test page (same controls as the app, no Flutter needed): http://localhost:8000/ui

## 3. Flash the ESP32

1. Install VS Code and the PlatformIO extension.
2. Open the `firmware/` folder.
3. Copy `include/secrets.example.h` to `include/secrets.h`, then set your Wi-Fi name, password, and `MQTT_HOST` = your laptop's IP.
4. Plug in the ESP32 and click Upload (→), then Serial Monitor (🔌) at 115200.
   - If the upload hangs at "Connecting...", hold the BOOT button until it starts.
5. Expected serial output: `Wi-Fi OK (...)`, then `MQTT connected`, then `Sensor {"temp":..}` every 10 s.
   The blue on-board LED stays lit while MQTT is connected.

Later updates over Wi-Fi: uncomment `upload_protocol`/`upload_port` in `platformio.ini`.

**Nothing wired yet?** Flash the bench build: `pio run -e esp32dev-bench -t upload`.
The on-board blue LED then mirrors relay 1 ("Lights" in the app), so you can test the whole
chain with a bare ESP32. `DHT read failed` in the serial log is expected without a sensor.
Flash the normal build (`pio run -t upload`) once the relay module is connected.

## 4. Check with MQTT Explorer

Connect to your laptop IP on port 1883. You'll see `office/test/...`.
Publish `ON` to `office/test/relay/1/set`. The relay should click and the LED light up.

## 5. Run the app

First time only (generates android/ios/web folders and allows plain HTTP on Android):
```powershell
cd app
powershell -ExecutionPolicy Bypass -File setup_platforms.ps1
```
Then:
```bash
flutter run -d chrome      # or -d edge, or a connected phone
```

The script does this for you in `android/app/src/main/AndroidManifest.xml`:
- adds `<uses-permission android:name="android.permission.INTERNET"/>` above `<application`
- adds `android:usesCleartextTraffic="true"` inside the `<application ...>` tag

In the app, tap ⚙ and enter `http://<laptop-ip>:8000`. Phone and laptop must be on the same Wi-Fi.

## 6. Test checklist

- [ ] Toggle from the app switches the relay within about 1 s
- [ ] Temp and humidity update every 10 s
- [ ] Walking past the PIR shows "Motion" in the app
- [ ] Leave for 2 min (after motion goes OFF): relays turn off automatically
- [ ] Unplug the ESP32: app shows "offline" within about 20 s
- [ ] Replug: relays come back in their last state, app shows "online"
- [ ] Turn the router off and on: ESP32 reconnects by itself

## No hardware handy? Use the simulator

```bash
pip install paho-mqtt
python tools/simulate_node.py --host localhost --node sim
# type m + Enter to toggle motion
```

## MQTT topics

| Topic | Direction | Payload |
|---|---|---|
| `office/<node>/relay/<n>/set` | → device | `ON` / `OFF` / `TOGGLE` |
| `office/<node>/relay/<n>/state` | ← device (retained) | `ON` / `OFF` |
| `office/<node>/sensor` | ← device | `{"temp":27.4,"hum":61.2}` |
| `office/<node>/motion` | ← device (retained) | `ON` / `OFF` |
| `office/<node>/status` | ← device (retained, LWT) | `online` / `offline` |

## Securing the broker (before office install)

```bash
docker exec -it mosquitto mosquitto_passwd -c /mosquitto/config/passwd office
```
In `mosquitto.conf`, set `allow_anonymous false` and uncomment `password_file`. Set `MQTT_USER`/`MQTT_PASS` in `secrets.h`
and in the backend's environment in `docker-compose.yml`. Then run `docker compose restart`.

## Settings

- Auto-off delay: `AUTO_OFF_MINUTES` in `infra/docker-compose.yml`
- Pins and node name: `firmware/include/config.h`
- Relay switching the wrong way round: set `RELAY_ACTIVE_LOW false`
- Relay names in the app: `relayNames` in `app/lib/main.dart`
