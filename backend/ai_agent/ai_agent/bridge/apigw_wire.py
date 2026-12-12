"""Bounded V4 messages over API Gateway's smaller WebSocket frames."""

from __future__ import annotations

import base64
import binascii
import json
from dataclasses import dataclass, field

MAX_MESSAGE_BYTES = 1024 * 1024
PART_BYTES = 16 * 1024
MAX_PARTS = MAX_MESSAGE_BYTES // PART_BYTES
MAX_ENVELOPE_BYTES = 24 * 1024
MAX_SEQUENCE = 2**31 - 1


def encode_message(message: str, sequence: int, *, sent_ms: int | None = None) -> list[bytes]:
    data = message.encode()
    if not (0 < len(data) <= MAX_MESSAGE_BYTES and 0 <= sequence <= MAX_SEQUENCE):
        raise ValueError("Invalid V4 transport message")
    count = (len(data) + PART_BYTES - 1) // PART_BYTES
    return [
        json.dumps({
            "type": "v4.transport", "v": 1, "seq": sequence, "part": index, "count": count,
            **({"sent_ms": sent_ms} if sent_ms is not None else {}),
            "data": base64.b64encode(data[index * PART_BYTES:(index + 1) * PART_BYTES]).decode("ascii"),
        }, separators=(",", ":")).encode()
        for index in range(count)
    ]


@dataclass
class PendingMessage:
    count: int
    parts: dict[int, bytes] = field(default_factory=dict)


class MessageDecoder:
    """Reassemble before delivery and keep message order across Lambda invocations."""

    def __init__(self) -> None:
        self.sequence = 0
        self.pending: dict[int, PendingMessage] = {}

    def feed(self, raw: str) -> list[str]:
        if len(raw.encode()) > MAX_ENVELOPE_BYTES:
            raise ValueError("Oversized transport envelope")
        frame = json.loads(raw)
        if (not isinstance(frame, dict) or frame.get("type") != "v4.transport"
                or type(frame.get("v")) is not int or frame["v"] != 1):
            raise ValueError("Invalid transport envelope")
        seq, part, count = (frame.get(key) for key in ("seq", "part", "count"))
        if type(seq) is not int or type(part) is not int or type(count) is not int:
            raise ValueError("Invalid transport sequence")
        if not (0 <= seq <= MAX_SEQUENCE and 0 <= part < count <= MAX_PARTS):
            raise ValueError("Invalid transport part")
        if seq < self.sequence:
            return []
        if seq >= self.sequence + 4:
            raise ValueError("Transport receive window exceeded")
        value = frame.get("data")
        if not isinstance(value, str):
            raise ValueError("Invalid transport bytes")
        try:
            data = base64.b64decode(value, validate=True)
        except (ValueError, binascii.Error) as exc:
            raise ValueError("Invalid transport encoding") from exc
        if not 0 < len(data) <= PART_BYTES or (part < count - 1 and len(data) != PART_BYTES):
            raise ValueError("Invalid transport part length")
        message = self.pending.setdefault(seq, PendingMessage(count))
        if message.count != count or (part in message.parts and message.parts[part] != data):
            raise ValueError("Conflicting transport parts")
        message.parts[part] = data

        complete: list[str] = []
        while (next_message := self.pending.get(self.sequence)) and len(next_message.parts) == next_message.count:
            complete.append(b"".join(next_message.parts[i] for i in range(next_message.count)).decode("utf-8"))
            del self.pending[self.sequence]
            self.sequence += 1
        return complete
