"""Exercise the installed SidePulse service code with a simulated card. No daemon, writes or hooks."""
import json
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace as Box
from unittest.mock import patch

from sidepulse import service
from sidepulse.collector import COMPLETED_VISIBLE_SECONDS
from sidepulse.device_writer import DeviceCandidate, validate_led_text
from sidepulse.led_wasm import SdLedWasmController
from sidepulse.models import AgentMode
from sidepulse.settings import load_settings

fixture = json.load(sys.stdin)
assert fixture["tuner_auto_off"]["seconds"] == 1800
engine = SdLedWasmController(8)
writes = []
elapsed = 0
off = [(0, 0, 0)] * 8
lit = [(0, 64, 96)] * 8

with TemporaryDirectory() as folder:
    root = Path(folder)
    file = root / "settings.json"
    file.write_text(json.dumps(fixture))
    settings = load_settings(file)
    card = DeviceCandidate(root, root / "LEDS.LED", "fixture", device_id=fixture["devices"][0]["id"], model="SidePulse Pro", led_count=8)
    assert settings.display_for_device(card.device_id) == "agent"
    status = Box(aggregate=Box(mode=AgentMode.WORKING))
    state = Box(
        runtime=Box(devices=[card], last_battery_snapshot=None, lid_closed_led_hold_active=False),
        output_errors={}, outputs_enabled=True, ui_pause_until=0, manual_pause_until=0, animation_until=0,
        battery_preview_until=0, last_program_by_target={}, monitor=Box(snapshot=lambda **kwargs: status)
    )

    def send(text, *, device_path):
        assert device_path == card.target
        validate_led_text(text)
        assert engine.parse(text, elapsed).ok
        writes.append((elapsed, text))

    def sync(time_ms, mode):
        global elapsed
        elapsed = time_ms
        status.aggregate.mode = mode
        service.SidePulseService._sync_outputs(state)
        assert not state.output_errors, state.output_errors
        return engine.step(elapsed)

    with patch.object(service, "load_settings", return_value=settings), patch.object(service, "write_led_program", side_effect=send):
        engine.reset(0)
        sync(0, AgentMode.WORKING)
        assert sync(800, AgentMode.WORKING) != off
        assert sync(1000, AgentMode.COMPLETED) == lit
        for seconds in range(1, 2101):
            mode = AgentMode.COMPLETED if seconds <= COMPLETED_VISIBLE_SECONDS else AgentMode.IDLE_READY
            pixels = sync(1000 + seconds * 1000, mode)
            assert pixels == (lit if seconds < 1800 else off), (seconds, mode, pixels)
        assert len(writes) == 2, "The service restarted the timer or wrote an extra frame"
        sync(2_102_000, AgentMode.WORKING)
        assert sync(2_102_800, AgentMode.WORKING) != off
        assert sync(2_103_000, AgentMode.IDLE_READY) == lit
        assert sync(2_103_000 + 1_800_000, AgentMode.IDLE_READY) == off
        assert len(writes) == 4
        assert not card.target.exists()
print("Service and firmware passed. Done to Idle used one program. All eight lights switched off at 30 minutes. New work relit them.")
