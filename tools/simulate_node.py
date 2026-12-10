"""
Fake ESP32 node: behaves like the firmware over MQTT, so you can test
the backend and app without hardware.

    pip install paho-mqtt
    python tools/simulate_node.py --host localhost --node sim

Type 'm' + Enter to toggle motion, 'q' to quit.
"""
import argparse
import json
import random
import sys
import threading
import time

import paho.mqtt.client as mqtt

p = argparse.ArgumentParser()
p.add_argument("--host", default="localhost")
p.add_argument("--port", type=int, default=1883)
p.add_argument("--node", default="sim")
p.add_argument("--no-input", action="store_true", help="don't read keyboard (for scripts)")
args = p.parse_args()

base = f"office/{args.node}"
relays = {1: False, 2: False}
motion = False

c = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=f"sim-{args.node}")
c.will_set(f"{base}/status", "offline", qos=1, retain=True)


def pub_relay(i):
    c.publish(f"{base}/relay/{i}/state", "ON" if relays[i] else "OFF", qos=1, retain=True)


def on_connect(client, userdata, flags, rc, props=None):
    print("connected")
    client.publish(f"{base}/status", "online", qos=1, retain=True)
    client.subscribe(f"{base}/relay/+/set", qos=1)
    for i in relays:
        pub_relay(i)
    client.publish(f"{base}/motion", "OFF", qos=1, retain=True)


def on_message(client, userdata, msg):
    i = int(msg.topic.split("/")[3])
    cmd = msg.payload.decode().strip().upper()
    if i in relays:
        relays[i] = {"ON": True, "OFF": False, "TOGGLE": not relays[i]}.get(cmd, relays[i])
        print(f"relay {i} -> {'ON' if relays[i] else 'OFF'}")
        pub_relay(i)


c.on_connect = on_connect
c.on_message = on_message
c.connect(args.host, args.port, 15)
c.loop_start()


def sensors():
    while True:
        c.publish(f"{base}/sensor", json.dumps({
            "temp": round(26 + random.uniform(-1, 1), 1),
            "hum": round(60 + random.uniform(-3, 3), 1),
        }))
        time.sleep(10)


threading.Thread(target=sensors, daemon=True).start()

try:
    if args.no_input:
        while True:
            time.sleep(1)
    for line in sys.stdin:
        line = line.strip().lower()
        if line == "m":
            motion = not motion
            c.publish(f"{base}/motion", "ON" if motion else "OFF", qos=1, retain=True)
            print("motion", motion)
        elif line == "q":
            break
except KeyboardInterrupt:
    pass
c.publish(f"{base}/status", "offline", qos=1, retain=True)
c.loop_stop()
