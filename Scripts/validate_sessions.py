"""Exercise the local SidePulse session selector against synthetic reports and a fixed clock."""
from datetime import datetime, timezone
from threading import RLock
from types import SimpleNamespace
from unittest.mock import patch

from sidepulse.models import AgentMode
from sidepulse.program_status import ProgramState, hook_scope
from sidepulse.program_presentation import ProgramMonitor


class Clock(datetime):
    @classmethod
    def now(cls, tz=None):
        return cls.fromtimestamp(1_800_000_000, tz or timezone.utc)


# Use only the service's read path. No real store, notifications, log files or threads.
store = ProgramState.__new__(ProgramState)
store.lock = RLock()
store._closed_sessions = {}
store._sessions = {}
monitor = ProgramMonitor(store)


def report(name, state, age_seconds):
    key = ("local", "synthetic", hook_scope("codex", name))
    store._sessions[key] = {
        "status": {"state": state},
        "seq": 1,
        "updated_at": 1_800_000_000_000 - int(age_seconds * 1000),
        "context": {"provider": "codex", "session_id": name},
    }


def expect(state, session=None):
    picked = monitor.snapshot().aggregate
    assert picked.mode == state, (picked.mode, state)
    if session:
        assert picked.representative.session_id == session
    print(f"{state.value:20}  {session or 'no session'}")


with patch("datetime.datetime", Clock), patch("sidepulse.settings.load_settings", return_value=SimpleNamespace(session_timeout_seconds=3600)):
    report("older", "error", 3599.9)
    report("input", "blocked", 60)
    report("worker", "working", 1)
    report("completed", "done", 3)
    expect(AgentMode.BLOCKED_ERROR, "older")
    report("older", "error", 3600)
    expect(AgentMode.BLOCKED_ERROR, "older")
    report("older", "error", 3600.1)
    expect(AgentMode.WAITING_FOR_INPUT, "input")
    report("second_wait", "blocked", 6)
    expect(AgentMode.WAITING_FOR_INPUT, "second_wait")
    report("second_wait", "working", 0)
    expect(AgentMode.WAITING_FOR_INPUT, "input")
    report("input", "idle", 0)
    expect(AgentMode.WORKING, "second_wait")
    report("worker", "idle", 0)
    report("second_wait", "done", 0)
    expect(AgentMode.COMPLETED, "second_wait")
    store._sessions.clear()
    report("last", "done", 1200)
    expect(AgentMode.COMPLETED, "last")
    report("last", "done", 1200.1)
    expect(AgentMode.IDLE_READY)
    report("abandoned", "error", 3600.1)
    expect(AgentMode.IDLE_READY)
    report("abandoned", "working", 0)
    expect(AgentMode.WORKING, "abandoned")
    report("abandoned", "error", 5)
    expect(AgentMode.BLOCKED_ERROR, "abandoned")
    report("abandoned", "idle", 0)
    expect(AgentMode.IDLE_READY, "abandoned")
print("Priority, equal-priority recency, inactivity, completion, resumption and interruption passed.")
