"""Fake Mixroom client for backend development and tests.

Implements the capability manifest, the 60-command catalog, the 11 queries and
the transactional batch semantics of contracts/ws_frames.schema.json over an
in-memory project. Pure standard library except the optional WebSocket runner.

    from fake_daw import FakeDaw
    daw = FakeDaw.demo_project()
    frame = daw.handle_frame({"type": "command.exec_batch", ...})
"""
from .engine import FakeDaw  # noqa: F401
from .model import Clip, MidiNote, Project, Row  # noqa: F401
