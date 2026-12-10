"""
Run the backend without Docker:   python run.py   (from the backend/ folder)

On Windows, plain `uvicorn app.main:app` uses the Proactor event loop, which
aiomqtt cannot use (no add_reader/add_writer), so MQTT never connects.
This launcher forces the Selector loop there. On Linux/macOS it is the same
as running uvicorn directly.
"""
import asyncio
import os
import sys

import uvicorn

config = uvicorn.Config(
    "app.main:app",
    host=os.getenv("HOST", "0.0.0.0"),
    port=int(os.getenv("PORT", "8000")),
)
server = uvicorn.Server(config)

if sys.platform == "win32":
    asyncio.run(server.serve(), loop_factory=asyncio.SelectorEventLoop)
else:
    asyncio.run(server.serve())
