"""Use the SidePulse LED interpreter to test finite programs. No card I/O."""
import json
import sys

from sidepulse.device_writer import validate_led_text
from sidepulse.led_wasm import SdLedWasmController

engine = SdLedWasmController(8)
timers = json.load(sys.stdin)
dark = [(0, 0, 0)] * 8
for spec in timers:
    text = spec["program"]
    validate_led_text(text)
    end = spec["seconds"] * 1000
    engine.reset(0)
    parsed = engine.parse(text, 0)
    assert parsed.ok, (spec, parsed)
    if not end or spec["effect"] == "off":
        assert all(engine.step(t) == dark for t in (0, 1000, end + 5000)), spec
        continue
    frames = [engine.step(t) for t in range(0, min(end, 8001), 100)]
    assert any(frame != dark for frame in frames), spec
    # Step through long intervals without exceeding the simulator's per-call loop cap.
    for t in range(30_000, end - 1, 30_000):
        visible = engine.step(t)
        if spec["effect"] == "solid":
            assert visible == [(0, 64, 96)] * 8, (spec, t, visible)
    last = engine.step(end - 1)
    if spec["effect"] == "solid":
        assert last == [(0, 64, 96)] * 8, spec
    for t in (end, end + 1, end + 20, end + 60_000, end + 1_200_000):
        assert engine.step(t) == dark, (t, spec)
print(f"{len(timers)} timed patterns passed. Longest program is {max(len(t['program']) for t in timers)} bytes.")
