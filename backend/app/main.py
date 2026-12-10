"""
Office automation backend.

- Listens to every office/# MQTT message and keeps the live state of each node.
- REST API for the app:   GET /devices,  POST /devices/{node}/relay/{n}
- WebSocket /ws pushes the full state to the app whenever anything changes.
- Automation: if a node sees no motion for AUTO_OFF_MINUTES, its relays are switched off.
"""
import asyncio
import json
import logging
import os
import time
from contextlib import asynccontextmanager
from typing import Literal

import aiomqtt
from fastapi import FastAPI, HTTPException, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, RedirectResponse
from pydantic import BaseModel

MQTT_HOST = os.getenv("MQTT_HOST", "localhost")
MQTT_PORT = int(os.getenv("MQTT_PORT", "1883"))
MQTT_USER = os.getenv("MQTT_USER") or None
MQTT_PASS = os.getenv("MQTT_PASS") or None
AUTO_OFF_MINUTES = float(os.getenv("AUTO_OFF_MINUTES", "2"))

log = logging.getLogger("office")
logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")


# ---------------- State ----------------
class Hub:
    def __init__(self) -> None:
        self.nodes: dict[str, dict] = {}
        self.mqtt: aiomqtt.Client | None = None
        self.sockets: set[WebSocket] = set()
        self.automation_enabled = True

    def node(self, node_id: str) -> dict:
        if node_id not in self.nodes:
            self.nodes[node_id] = {
                "id": node_id,
                "status": "unknown",
                "relays": {},
                "temp": None,
                "hum": None,
                "motion": False,
                "last_motion": time.time(),
                "last_seen": None,
            }
        return self.nodes[node_id]

    def snapshot(self) -> dict:
        return {
            "nodes": list(self.nodes.values()),
            "mqtt_connected": self.mqtt is not None,
            "automation_enabled": self.automation_enabled,
            "auto_off_minutes": AUTO_OFF_MINUTES,
        }

    async def broadcast(self) -> None:
        data = json.dumps(self.snapshot())
        dead = []
        for ws in self.sockets:
            try:
                await ws.send_text(data)
            except Exception:
                dead.append(ws)
        for ws in dead:
            self.sockets.discard(ws)

    async def set_relay(self, node_id: str, relay: int, state: str) -> None:
        if self.mqtt is None:
            raise HTTPException(503, "MQTT broker not connected")
        await self.mqtt.publish(f"office/{node_id}/relay/{relay}/set", state, qos=1)


hub = Hub()


def handle_message(topic: str, payload: str) -> bool:
    """Update state from one MQTT message. Returns True if state changed."""
    parts = topic.split("/")
    if len(parts) < 3 or parts[0] != "office":
        return False
    n = hub.node(parts[1])
    n["last_seen"] = time.time()
    kind = parts[2]

    if kind == "status":
        n["status"] = payload
    elif kind == "relay" and len(parts) == 5 and parts[4] == "state":
        n["relays"][parts[3]] = payload == "ON"
    elif kind == "sensor":
        try:
            data = json.loads(payload)
            n["temp"] = data.get("temp")
            n["hum"] = data.get("hum")
        except json.JSONDecodeError:
            log.warning("Bad sensor payload: %s", payload)
            return False
    elif kind == "motion":
        n["motion"] = payload == "ON"
        n["last_motion"] = time.time()
    else:
        return False
    return True


# ---------------- Background tasks ----------------
async def mqtt_loop() -> None:
    while True:
        try:
            async with aiomqtt.Client(
                MQTT_HOST, MQTT_PORT, username=MQTT_USER, password=MQTT_PASS,
                identifier="office-backend",
            ) as client:
                hub.mqtt = client
                log.info("Connected to MQTT %s:%s", MQTT_HOST, MQTT_PORT)
                await client.subscribe("office/#", qos=1)
                await hub.broadcast()
                async for msg in client.messages:
                    payload = msg.payload.decode(errors="ignore") if isinstance(msg.payload, (bytes, bytearray)) else str(msg.payload)
                    if handle_message(msg.topic.value, payload):
                        await hub.broadcast()
        except aiomqtt.MqttError as e:
            log.warning("MQTT error: %s - retrying in 5 s", e)
        except asyncio.CancelledError:
            raise
        except Exception:  # never let the MQTT task die silently
            log.exception("Unexpected MQTT loop error - retrying in 5 s")
        hub.mqtt = None
        await hub.broadcast()
        await asyncio.sleep(5)


async def automation_loop() -> None:
    """No motion for AUTO_OFF_MINUTES -> switch that node's relays off."""
    while True:
        await asyncio.sleep(10)
        if not hub.automation_enabled or hub.mqtt is None:
            continue
        limit = AUTO_OFF_MINUTES * 60
        for node_id, n in list(hub.nodes.items()):
            idle = time.time() - n["last_motion"]
            if n["motion"] or idle < limit:
                continue
            for relay, on in n["relays"].items():
                if on:
                    log.info("Auto-off: %s relay %s (no motion for %.0f s)", node_id, relay, idle)
                    try:
                        await hub.set_relay(node_id, int(relay), "OFF")
                    except Exception as e:  # keep the loop alive
                        log.warning("Auto-off failed: %s", e)


@asynccontextmanager
async def lifespan(app: FastAPI):
    tasks = [asyncio.create_task(mqtt_loop()), asyncio.create_task(automation_loop())]
    yield
    for t in tasks:
        t.cancel()


# ---------------- API ----------------
app = FastAPI(title="Office Automation API", version="0.1.0", lifespan=lifespan)
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])


class RelayCommand(BaseModel):
    state: Literal["ON", "OFF", "TOGGLE"]


class AutomationSettings(BaseModel):
    enabled: bool


STATIC_DIR = os.path.join(os.path.dirname(__file__), "static")


@app.get("/", include_in_schema=False)
async def root():
    return RedirectResponse("/ui")


@app.get("/ui", include_in_schema=False)
async def ui():
    """Browser test page: same features as the Flutter app, no build needed."""
    return FileResponse(os.path.join(STATIC_DIR, "index.html"))


@app.get("/health")
async def health():
    return {"ok": True, "mqtt_connected": hub.mqtt is not None}


@app.get("/devices")
async def devices():
    return hub.snapshot()


@app.post("/devices/{node_id}/relay/{relay}")
async def relay(node_id: str, relay: int, cmd: RelayCommand):
    if node_id not in hub.nodes:
        raise HTTPException(404, f"Unknown node '{node_id}'")
    await hub.set_relay(node_id, relay, cmd.state)
    # Device confirms via .../state; the app updates when that arrives.
    return {"sent": True}


@app.post("/automation")
async def automation(settings: AutomationSettings):
    hub.automation_enabled = settings.enabled
    await hub.broadcast()
    return {"automation_enabled": hub.automation_enabled}


@app.websocket("/ws")
async def ws(websocket: WebSocket):
    await websocket.accept()
    hub.sockets.add(websocket)
    await websocket.send_text(json.dumps(hub.snapshot()))
    try:
        while True:
            await websocket.receive_text()  # keep-alive; app may send pings
    except WebSocketDisconnect:
        hub.sockets.discard(websocket)
