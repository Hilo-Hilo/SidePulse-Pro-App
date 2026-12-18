"""Run with the SidePulse venv interpreter. Programs arrive on stdin. No card I/O."""
import json
import sys
from sidepulse.led_wasm import SdLedWasmController
from sidepulse.device_writer import validate_led_text

programs = json.load(sys.stdin)
engine = SdLedWasmController(8)
for program in programs:
    validate_led_text(program)
    engine.reset(0)
    answer = engine.parse(program, 0)
    assert answer.ok, (program, answer)
    frames = [engine.step(t) for t in range(0, 8_000, 50)]
    if program == "off":
        assert not any(max(max(pixel) for pixel in frame) for frame in frames)
    elif not program.startswith("brightness 1\n"):
        assert any(max(max(pixel) for pixel in frame) for frame in frames), program
print(f"{len(programs)} programs parsed and rendered on the 8-LED firmware simulator. Largest: {max(len(p.encode()) for p in programs)} bytes.")
