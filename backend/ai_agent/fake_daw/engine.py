"""FakeDaw: the client-side protocol implementation over the in-memory model.

- Batches are atomic: the whole batch applies or the project is restored
  (snapshot/restore stands in for Flutter's captureActions + rollback).
- One undo entry per batch (Cmd-Z pops the last batch).
- Idempotent: a repeated batch_id returns the original result with duplicate=True.
- Destructive batches require confirmation; `auto_confirm` decides for tests.
- Queries return CoreContextV3-like snapshots and synthetic-but-consistent analysis.
"""
from __future__ import annotations

import json
import math
import random
from pathlib import Path
from typing import Any

from ai_agent.contracts import wire_command_params

from . import catalog
from .handlers import HANDLERS, CommandError
from .model import Clip, MidiNote, Project, Row

CONTRACTS = Path(__file__).resolve().parent.parent / "contracts"

# The shipping editor (lib/ai_agent/ai_agent_protocol.dart) has no handler for
# these yet. Tests that need one pass it in extra_commands.
NOT_ADVERTISED = frozenset({
    "project.set_master_gain_db",
    "effect.ensure_hosted_plugin", "midi.import_file", "project.duplicate", "project.export",
    "project.set_key", "project.set_time_signature",
})
CLIENT_QUERIES = (
    "analysis.clip", "analysis.key_tempo", "analysis.master", "analysis.overlap", "analysis.roles",
    "analysis.rows", "clip.notes", "clip.reference_notes", "effects.catalog", "instruments.catalog", "library.search", "project.snapshot",
)
MEASURED_QUERIES = ("analysis.clip", "analysis.master", "analysis.rows")
CLIENT_MAX_BATCH_BYTES = 512000
MAX_RENDER_SECONDS = 30.0
MAX_MEASURED_ROWS = 8

try:  # optional strict argument validation
    from jsonschema import Draft7Validator  # type: ignore
except Exception:  # pragma: no cover
    Draft7Validator = None  # type: ignore


def _plan_bytes(frame: dict[str, Any]) -> int:
    """Size of the V3 plan the editor builds from a batch (aiAgentPlan), with a velocity on every note."""
    commands = []
    for cmd in frame.get("commands") or []:
        args = dict(cmd.get("args") or {})
        if isinstance(args.get("notes"), list):
            args["notes"] = [{"velocity": 0.8, **note} for note in args["notes"] if isinstance(note, dict)]
        commands.append({"command_id": cmd.get("command_id"), "type": cmd.get("name"), "arguments": args})
    plan = {"schema_version": "ai_v3_plan_1", "outcome": "plan", "user_message": frame.get("label") or "", "commands": commands, "question_options": []}
    return len(json.dumps(plan, separators=(",", ":")).encode())


class FakeDaw:
    def __init__(self, project: Project | None = None, *, platform: str = "fake", auto_confirm: bool = True,
                 validate_args: bool = True, hosted_plugins: bool = False, max_batch_bytes: int | None = None,
                 extra_commands: tuple[str, ...] | list[str] | set[str] = ()):
        self.project = project or Project()
        self.platform = platform
        self.auto_confirm = auto_confirm
        self.hosted_plugins = hosted_plugins
        self.max_batch_bytes = max_batch_bytes
        self.extra_commands = set(extra_commands)
        if hosted_plugins:
            self.extra_commands.add("effect.ensure_hosted_plugin")
        self.undo_stack: list[tuple[str, Project]] = []
        self.redo_stack: list[tuple[str, Project]] = []
        self.applied_batches: dict[str, dict[str, Any]] = {}
        self.jobs: dict[str, dict[str, Any]] = {}
        self.catalog = json.loads((CONTRACTS / "command_catalog.json").read_text())
        self.queries = json.loads((CONTRACTS / "queries.json").read_text())
        self._by_name = {c["name"]: c for c in self.catalog["commands"]}
        self._validators: dict[str, Any] = {}
        if validate_args and Draft7Validator is not None:
            for c in self.catalog["commands"]:
                self._validators[c["name"]] = Draft7Validator(wire_command_params(c))
        missing = sorted(set(self._by_name) - set(HANDLERS))
        if missing:
            raise RuntimeError(f"fake client lacks handlers for: {missing}")

    # ---- construction --------------------------------------------------------
    @classmethod
    def demo_project(cls, **kw) -> FakeDaw:
        p = Project(project_id="proj_demo", tempo_bpm=90.0, key_tonic="A", key_mode="minor")
        drums = Row(p.new_row_id(), "Drums", "midi", "mixroom.drum_kit_lofi")
        bass = Row(p.new_row_id(), "Bass", "midi", "mixroom.sub_bass")
        keys = Row(p.new_row_id(), "Keys", "midi", "mixroom.ep_keys")
        vox = Row(p.new_row_id(), "Vocal", "audio")
        for r in (drums, bass, keys, vox):
            p.rows[r.row_id] = r
            p.row_order.append(r.row_id)
        kick = [MidiNote(36, b, 0.25, 0.9) for b in (0, 2, 4, 6)]
        snare = [MidiNote(38, b, 0.25, 0.8) for b in (1, 3, 5, 7)]
        hats = [MidiNote(42, b * 0.5, 0.2, 0.5) for b in range(16)]
        p.clips["clip_drums_1"] = Clip("clip_drums_1", drums.row_id, "midi", 0.0, 8.0, "Drums loop", instrument_id=drums.instrument_id, notes=kick + snare + hats)
        p.clips["clip_bass_1"] = Clip("clip_bass_1", bass.row_id, "midi", 0.0, 8.0, "Bass", instrument_id=bass.instrument_id,
                                      notes=[MidiNote(45, 0, 2, 0.8), MidiNote(41, 2, 2, 0.8), MidiNote(48, 4, 2, 0.8), MidiNote(43, 6, 2, 0.8)])
        p.clips["clip_keys_1"] = Clip("clip_keys_1", keys.row_id, "midi", 0.0, 8.0, "Chords", instrument_id=keys.instrument_id,
                                      notes=[MidiNote(pch, b, 2, 0.6) for b, chord in zip((0, 2, 4, 6), ((57, 60, 64), (53, 57, 60), (55, 60, 64), (55, 59, 62)), strict=True) for pch in chord])
        p.clips["clip_vox_1"] = Clip("clip_vox_1", vox.row_id, "audio", 0.0, 16.0, "Vocal take", asset_id="recording:vox_take_1", source_tempo_bpm=90.0)
        return cls(p, **kw)

    # ---- manifest ------------------------------------------------------------
    def manifest(self) -> dict[str, Any]:
        """The hello manifest the shipping editor sends, plus any extra_commands."""
        commands = [c["name"] for c in self.catalog["commands"] if c["name"] not in NOT_ADVERTISED or c["name"] in self.extra_commands]
        return {
            "schema_version": "ai_v4_capability_manifest_1",
            "app_version": "1.4.4+10",
            "platform": self.platform,
            "device_id": "fake-device-1",
            "commands": commands,
            "queries": list(CLIENT_QUERIES),
            "measured_queries": list(MEASURED_QUERIES),
            "renderers": [],
            "midi_create_clip_row_ref": True,
            "instruments": catalog.INSTRUMENTS,
            "effects": catalog.EFFECTS,
            "hosted_plugins": [],
            "limits": {
                "max_rows": 64, "max_notes_per_command": 256, "max_notes_per_replacement": 2048, "max_commands_per_batch": 16,
                "max_batch_bytes": self.batch_byte_cap,
            },
            "access": {"can_mutate": True, "can_export": True, "role": "owner"},
        }

    @property
    def batch_byte_cap(self) -> int:
        return self.max_batch_bytes or CLIENT_MAX_BATCH_BYTES

    # ---- frames ----------------------------------------------------------------
    def handle_frame(self, frame: dict[str, Any]) -> dict[str, Any] | None:
        t = frame.get("type")
        if t == "command.exec_batch":
            return self.exec_batch(frame)
        if t == "query.exec":
            return self.query(frame)
        if t == "ping":
            return {"type": "pong", "v": 1, "t": frame.get("t", 0)}
        return None

    # ---- batches ---------------------------------------------------------------
    def exec_batch(self, frame: dict[str, Any]) -> dict[str, Any]:
        batch_id = frame["batch_id"]
        if batch_id in self.applied_batches:
            return {**self.applied_batches[batch_id], "duplicate": True}

        def result(ok: bool, receipts: list, **extra) -> dict[str, Any]:
            out = {"type": "command.result", "v": 1, "batch_id": batch_id, "ok": ok, "receipts": receipts,
                   "state_digest": self.project.state_digest(), **extra}
            self.applied_batches[batch_id] = out
            return out

        expected = frame.get("expected_state_digest")
        if expected and expected != self.project.state_digest():
            return result(False, [], failed_command_id=None, rolled_back=True,
                          error={"code": "stale_state", "message": "project changed since the plan was made", "retryable": True})

        if frame.get("requires_confirmation") and not self.auto_confirm:
            return result(False, [], failed_command_id=None, rolled_back=True, user_declined=True,
                          error={"code": "user_declined", "message": "user declined the destructive batch", "retryable": False})

        # The editor serializes the batch as a V3 plan and refuses one over its byte cap.
        if _plan_bytes(frame) > self.batch_byte_cap:
            first = frame["commands"][0]["command_id"] if frame["commands"] else None
            return result(False, [], failed_command_id=first, rolled_back=True,
                          error={"code": "prepare_failed", "message": "v3_provider_plan_too_large", "retryable": False})

        # prepare: validate every command before touching the project
        advertised = set(self.manifest()["commands"])
        for cmd in frame["commands"]:
            spec = self._by_name.get(cmd["name"])
            if spec is None or cmd["name"] not in advertised:
                return result(False, [], failed_command_id=cmd["command_id"], rolled_back=True,
                              error={"code": "unknown_command", "message": f"unknown command {cmd['name']}", "retryable": False})
            v = self._validators.get(cmd["name"])
            if v is not None:
                errors = sorted(v.iter_errors(cmd.get("args", {})), key=lambda e: e.path)
                if errors:
                    return result(False, [], failed_command_id=cmd["command_id"], rolled_back=True,
                                  error={"code": "invalid_args", "message": errors[0].message, "retryable": False,
                                         "details": {"path": list(errors[0].absolute_path)}})

        snapshot = self.project.clone()
        receipts: list[dict[str, Any]] = []
        outputs: dict[str, dict[str, Any]] = {}
        for cmd in frame["commands"]:
            try:
                body = HANDLERS[cmd["name"]](self.project, cmd.get("args", {}), outputs)
            except CommandError as e:
                self.project = snapshot  # rollback everything
                receipts.append({"command_id": cmd["command_id"], "ok": False, "error": {"code": e.code, "message": e.message, "retryable": False, "details": e.details}})
                return result(False, receipts, failed_command_id=cmd["command_id"], rolled_back=True,
                              error={"code": e.code, "message": f"{cmd['name']}: {e.message}", "retryable": False})
            except Exception as e:  # pragma: no cover - defensive
                self.project = snapshot
                return result(False, receipts, failed_command_id=cmd["command_id"], rolled_back=True,
                              error={"code": "apply_failed", "message": f"{cmd['name']}: {e}", "retryable": False})
            outs = body.get("outputs", {})
            outputs[cmd["command_id"]] = outs
            receipt = {"command_id": cmd["command_id"], "ok": True, "outputs": outs, "readback": body.get("readback", {})}
            if "before" in body:
                receipt["before"] = body["before"]
            receipts.append(receipt)
            if body.get("job"):
                self.jobs[cmd["command_id"]] = {"state": "done", "progress": 1.0, "result": body.get("readback")}
        self.undo_stack.append((frame.get("label") or f"AI batch {batch_id[:8]}", snapshot))
        self.redo_stack.clear()
        return result(True, receipts, failed_command_id=None, rolled_back=False)

    def undo(self) -> str | None:
        if not self.undo_stack:
            return None
        label, snapshot = self.undo_stack.pop()
        self.redo_stack.append((label, self.project))
        self.project = snapshot
        return label

    def redo(self) -> str | None:
        if not self.redo_stack:
            return None
        label, state = self.redo_stack.pop()
        self.undo_stack.append((label, self.project))
        self.project = state
        return label

    # ---- queries -----------------------------------------------------------
    def query(self, frame: dict[str, Any]) -> dict[str, Any]:
        qid, name, args = frame["query_id"], frame["name"], frame.get("args", {})
        try:
            data = self._run_query(name, args)
        except CommandError as e:
            return {"type": "query.result", "v": 1, "query_id": qid, "ok": False, "error": {"code": e.code, "message": e.message, "retryable": False}}
        return {"type": "query.result", "v": 1, "query_id": qid, "ok": True, "result": data}

    def _run_query(self, name: str, a: dict[str, Any]) -> Any:
        p = self.project
        if name == "project.snapshot":
            snap = p.snapshot(a.get("profile", "essential"), catalog.INSTRUMENTS, catalog.EFFECTS, len(catalog.LIBRARY))
            for row in snap["rows"]:
                model = p.rows[row["row_id"]]
                row["role"] = self._role_for(model)
                row["role_source"] = self._role_source(model)
            return snap
        if name == "clip.notes":
            clip = p.clips.get(a["clip_id"])
            if clip is None or clip.kind != "midi":
                raise CommandError("query_failed", "no such MIDI clip")
            return {"clip_id": clip.clip_id, "length_beats": clip.length_beats, "notes": [n.to_json() for n in clip.notes]}
        if name == "clip.reference_notes":
            clip = p.clips.get(a["clip_id"])
            if clip is None or clip.kind != "midi" or a["revision"] != p.state_digest():
                raise CommandError("stale_state", "reference unavailable")
            left, right = a["start_beat"], a["end_beat"]
            notes = [n.to_json() for n in clip.notes if n.start_beat < right and n.start_beat + n.length_beats > left]
            return {"clip_id": clip.clip_id, "revision": a["revision"], "window": [left, right],
                    "length_beats": clip.length_beats, "note_count": len(notes), "truncated": len(notes) > 512, "notes": notes[:512]}
        if name == "analysis.clip":
            clip = p.clips.get(a["clip_id"])
            if clip is None:
                raise CommandError("query_failed", "no such clip")
            return self._rendered(self._analysis_for(clip), [clip])
        if name == "analysis.rows":
            # Like the editor: an estimate per row, replaced by a solo render for
            # the first rows that have clips (or the rows asked for).
            wanted = set(a["row_ids"]) if isinstance(a.get("row_ids"), list) else None
            rows = []
            measured = 0
            for rid in p.row_order:
                row = p.rows[rid]
                clips = p.clips_on_row(rid)
                entry = {"row_id": rid, "name": row.name, "role": self._role_for(row), "gain_db": row.gain_db,
                         "analysis": {**self._analysis_for(clips[0]), "source": "estimate"} if clips else None}
                if clips and measured < MAX_MEASURED_ROWS and (wanted is None or rid in wanted):
                    measured += 1
                    entry["analysis"] = self._rendered(self._analysis_for(clips[0]), clips)
                rows.append(entry)
            n = len(p.row_order)
            overlap = [[0.0 if i == j else round(0.2 + 0.1 * ((i + j) % 3), 2) for j in range(n)] for i in range(n)]
            return {"rows": rows, "overlap_matrix": overlap, "state_digest": p.state_digest()}
        if name == "analysis.master":
            out: dict[str, Any] = {"analysis": {**self._master_analysis(), "source": "export"},
                                   "preview_path": f"/fake/previews/{p.project_id}_master.wav"}
            if a.get("upload_preview"):
                out["preview_upload_id"] = f"upl_{p.state_digest()[7:15]}"
            return out
        if name == "analysis.key_tempo":
            known = bool(p.key_tonic and p.key_mode)
            return {
                "key": {"tonic": p.key_tonic if known else None, "mode": p.key_mode if known else None,
                        "source": "project" if known else "unset", "confidence": None},
                "tempo": {"bpm": p.tempo_bpm, "source": "project", "confidence": 1},
            }
        if name == "analysis.roles":
            return {"rows": [{"row_id": rid, "role": self._role_for(p.rows[rid]), "source": self._role_source(p.rows[rid])} for rid in p.row_order]}
        if name == "instruments.catalog":
            return catalog.INSTRUMENTS
        if name == "effects.catalog":
            return {"effects": catalog.EFFECTS, "hosted_plugins": []}
        if name == "library.search":
            items = catalog.LIBRARY
            if a.get("role"):
                items = [x for x in items if x["role"] == a["role"]]
            if a.get("tags"):
                items = [x for x in items if set(a["tags"]) & set(x["tags"])]
            if a.get("bpm_min") is not None:
                items = [x for x in items if x["bpm"] is None or x["bpm"] >= a["bpm_min"]]
            if a.get("bpm_max") is not None:
                items = [x for x in items if x["bpm"] is None or x["bpm"] <= a["bpm_max"]]
            if a.get("query"):
                q = a["query"].lower()
                items = [x for x in items if q in x["name"].lower() or any(q in t for t in x["tags"])]
            return items[: a.get("limit", 20)]
        if name == "job.status":
            job = self.jobs.get(a["job_id"])
            if job is None:
                raise CommandError("query_failed", "no such job")
            return {"job_id": a["job_id"], **job}
        raise CommandError("query_failed", f"unknown query {name}")

    # ---- synthetic analysis -------------------------------------------------
    def _rendered(self, analysis: dict[str, Any], clips: list[Clip]) -> dict[str, Any]:
        """Label synthetic numbers the way the editor labels a solo render, window capped at 30 s."""
        start = min(clip.start_beat for clip in clips)
        end = max(clip.start_beat + clip.length_beats for clip in clips)
        cap = MAX_RENDER_SECONDS * self.project.tempo_bpm / 60.0
        return {**analysis, "source": "render", "window_beats": [round(start, 3), round(min(end, start + cap), 3)]}

    def _role_source(self, row: Row) -> str:
        if row.role_override:
            return "override"
        return "name" if row.kind == "audio" and "vocal" in row.name.lower() else "analysis"

    def _role_for(self, row: Row) -> str:
        if row.role_override:
            return row.role_override
        inst = catalog.instrument(row.instrument_id or "") or {}
        cats = set(inst.get("categories", []))
        if "drums" in cats:
            return "drums"
        if "bass" in cats:
            return "bass"
        if row.kind == "audio" and "vocal" in row.name.lower():
            return "vocals"
        return "synth" if row.kind == "midi" else "other"

    def _analysis_for(self, clip: Clip) -> dict[str, Any]:
        row = self.project.rows[clip.row_id]
        rng = random.Random(clip.clip_id)
        role = self._role_for(row)
        base_lufs = {"drums": -16.0, "bass": -18.0, "vocals": -17.0, "synth": -20.0, "other": -21.0}[role] + row.gain_db
        centroid = {"drums": 2400, "bass": 180, "vocals": 1800, "synth": 1200, "other": 1500}[role]
        eq = next((e for e in row.effects if e.effect_id == "mixroom.eq"), None)
        if eq:
            centroid *= 1 + (eq.parameters.get("high_gain", 0.5) - 0.5) * 0.6 - (eq.parameters.get("low_mid_gain", 0.5) - 0.5) * 0.2
        comp = next((e for e in row.effects if e.effect_id == "mixroom.compressor"), None)
        lra = 9.0 - (3.0 if comp else 0.0)
        return {
            "clip_id": clip.clip_id, "row_id": row.row_id, "role": role,
            "integrated_lufs_est": round(base_lufs + rng.uniform(-0.5, 0.5), 2),
            "short_lufs_mean": round(base_lufs + 1.0, 2), "short_lufs_p95": round(base_lufs + 4.0, 2),
            "lra_est": round(lra, 2), "true_peak_dbfs": round(min(-0.1, base_lufs + 12.0), 2), "clip_ratio": 0.0,
            "spectral_centroid_hz": round(centroid, 1), "spectral_flatness": round(0.2 + rng.uniform(0, 0.1), 3),
            "spectral_rolloff_hz": round(centroid * 3.2, 1), "spectral_slope": -0.8, "spectral_flux": 0.3,
            "band_energies": {"sub": 0.3 if role == "bass" else 0.05, "low": 0.3, "low_mid": 0.25, "mid": 0.2, "high_mid": 0.15, "high": 0.1},
            "phase_corr": 0.9, "side_ratio": 0.15 if role in ("bass", "vocals") else 0.35, "onset_rate": 4.0 if role == "drums" else 1.2,
            "noise_floor_dbfs": -70.0, "chroma_key_profile": [0.1] * 12,
        }

    def _master_analysis(self) -> dict[str, Any]:
        p = self.project
        rows = [p.rows[r] for r in p.row_order if not p.rows[r].muted]
        if not rows:
            return {"integrated_lufs_est": -70.0, "true_peak_dbfs": -70.0}
        lin = sum(10 ** ((-18.0 + r.gain_db) / 10) for r in rows)
        lufs = 10 * math.log10(lin) + p.master.gain_db
        limiter = next((e for e in p.master.effects if e.effect_id == "mixroom.limiter"), None)
        ceiling = -1.0 - (limiter.parameters.get("ceiling", 0.5) - 0.5) * 2 if limiter else None
        tp = min(ceiling, lufs + 10.0) if ceiling is not None else lufs + 10.0
        return {
            "integrated_lufs_est": round(lufs, 2), "short_lufs_mean": round(lufs + 0.8, 2), "short_lufs_p95": round(lufs + 3.5, 2),
            "lra_est": 7.5, "true_peak_dbfs": round(tp, 2), "clip_ratio": 0.0 if tp <= 0 else 0.01,
            "spectral_centroid_hz": 1650.0, "spectral_slope": -0.9, "phase_corr": 0.85, "side_ratio": 0.3,
            "band_energies": {"sub": 0.12, "low": 0.28, "low_mid": 0.22, "mid": 0.18, "high_mid": 0.12, "high": 0.08},
        }
