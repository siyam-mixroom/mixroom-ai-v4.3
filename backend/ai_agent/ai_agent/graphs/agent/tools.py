"""Every tool the agent model sees in one turn.

Queries and docs_search run when the model calls them. Command tools only carry
the catalog schema: the graph collects the calls of one model message into a
CommandBatch, checks it, and applies it as one undo step. compose and produce
are handled by the graph as well.
"""
from __future__ import annotations

from dataclasses import dataclass, field, replace
from typing import Any

from langchain_core.tools import StructuredTool

from ...bridge.daw_bridge import DawBridge
from ...composer.audio_evidence import MIDI_TRIAL_QUERY, PEAK_TRIAL_QUERY
from ...composer.brief import ROLES
from ...composer.motifs import KINDS
from ...composer.peak_refinement import supports_whole_song_peak
from ...composer.refinement_operators import RefinementRequest
from ...config import get_settings
from ...contracts import Contracts, get_contracts
from ...docs.search import DocStore
from ...tools.langchain_tools import make_tools
from ...tools.specs import ToolSpec, build_tool_specs
from .check import can_mutate
from .planning import PlanUpdate
from .project_checkpoints import MAX_NOTE_CLIPS
from .readers import conversation_tools

COMPOSE = "compose"
PRODUCE = "produce"
ASK = "ask_user"
DECIDE = "produce_decide"
PLAN_READ = "plan_read"
PLAN_UPDATE = "plan_update"
PROJECT_CHECKPOINT = "project_checkpoint"
PROJECT_COMPARE = "project_compare"
EVALUATE_MIDI = "evaluate_midi"
REFINE_TRUE_PEAK = "refine_true_peak"
REFINE_WHOLE_SONG_PEAK = "refine_whole_song_peak"
REFINE_MIDI = "refine_midi"
VERIFY_MIDI_REFINEMENT = "verify_midi_refinement"
RESUME_PRODUCTION = "resume_production"

_COMPOSITION = get_contracts().schemas["composition.schema.json"]["$defs"]
_RELATIONSHIP = _COMPOSITION["Relationship"]

_COMPOSE_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "role": {"type": "string", "enum": sorted(ROLES), "description": "The musical job of the part."},
        "brief": {
            "type": "string",
            "maxLength": 1000,
            "description": "What the part should sound like and do, in your words: feel, rhythm, register, what to keep and what to change. Always include this for the notation provider.",
        },
        "clip_id": {
            "type": "string",
            "description": "A MIDI clip to rewrite. The composer starts from its current notes and keeps its row, instrument, start and length; the clip's notes are replaced as one undo step. Leave out to write a new clip.",
        },
        "style_tags": {"type": "array", "items": {"type": "string"}, "maxItems": 8, "description": "Up to 8 style words, for example lofi or dark."},
        "length_bars": {"type": "integer", "minimum": 1, "maximum": 32, "description": "New clip only: bars to write, 1 to 32. 8 when the user did not say."},
        "start_beat": {"type": "number", "minimum": 0, "description": "New clip only: beat where it starts. Defaults to the playhead."},
        "density": {"type": "string", "enum": ["low", "med", "high"], "description": "How busy the part is."},
        "row_id": {"type": "integer", "description": "New clip only: an existing MIDI row from the snapshot to write on. It keeps that row's instrument."},
        "new_row_name": {"type": "string", "description": "New clip only: name for a new row. Without row_id a new row is always created."},
        "instrument_id": {"type": "string", "description": "New row only: the instrument for it, from this device's instruments."},
        "n_candidates": {"type": "integer", "minimum": 1, "maximum": 3, "description": "In-memory alternatives for a creative brief. Default one."},
        "refinement_cycles": {"type": "integer", "minimum": 0, "maximum": 2,
                              "description": "Optional in-memory harmonic improvements for new parts, within n_candidates. Use only when the brief calls for refinement."},
        "seed": {"type": "integer", "minimum": 0, "maximum": 4294967295, "description": "Optional reproducible generation seed."},
        "hat_phrasing": {"type": "object", "additionalProperties": False,
                         "description": "Existing drum clip only. Vary the hi-hat accents once per phrase, preserve existing non-hat notes, optionally add a final tom fill.",
                         "properties": {"interval_bars": {"type": "integer", "minimum": 1, "maximum": 32},
                                        "ending_fill": {"type": "boolean"}},
                         "required": ["interval_bars", "ending_fill"]},
        "operation": {"type": "string", "enum": ["humanize", "variation", "harmonize", "reharmonize"],
                      "description": "Use for deterministic transformations. For creative drum fills or variations throughout a clip, pass clip_id and describe the changes in brief. Harmonize or reharmonize observed MIDI as new chords or pad on an overlapping target."},
        "variation_kind": {"type": "string", "enum": list(KINDS),
                           "description": "Optional explicit motif change for variation. Choose a pitch-changing option only if requested."},
        "variation_amount": {"type": "integer", "minimum": -12, "maximum": 12,
                             "description": "Optional signed steps for chromatic, diatonic or octave register variation."},
        "harmony": {**_COMPOSITION["Harmony"],
                    "description": "Explicit user-requested chords with durations in quarter-note beats. Omit for creative or inferred harmony."},
        "groove": {**_COMPOSITION["Groove"], "properties": {**_COMPOSITION["Groove"]["properties"],
                    "density": _COMPOSITION["Density"]}},
        "relationships": {"type": "array", "maxItems": 8, "items": {**_RELATIONSHIP, "properties": {
            name: schema for name, schema in _RELATIONSHIP["properties"].items() if name != "summary"}},
            "description": "Musical relationships to MIDI clips or rows from the project. These are references and are never edited."},
        "reference_clip_ids": {"type": "array", "maxItems": 8, "uniqueItems": True,
                               "items": {"type": "string", "minLength": 1, "maxLength": 160},
                               "description": "Existing MIDI clips to use as references, without editing their notes."},
        "selected_reference": {"type": "string", "enum": _RELATIONSHIP["properties"]["relation"]["enum"],
                               "description": "Use the project's actual selected MIDI clip or row as a reference with this relation."},
        "performance": {**_COMPOSITION["Performance"], "description": "Explicit audible timing and velocity controls."},
        "constraints": {
            "type": "object", "additionalProperties": False,
            "properties": {
                key: value for key, value in _COMPOSITION["CompositionBrief"]
                ["properties"]["constraints"]["properties"].items()
                if key in {"pitch_range", "avoid_pitch_classes", "max_notes", "diatonic_only"}
            },
        },
    },
    "required": ["role", "brief"],
    "additionalProperties": False,
}

_COMPOSE_DESCRIPTION = (
    "Have the composer write a musical part as MIDI: drums, bass, chords, pad, melody, lead or arp. It writes in the "
    "project key and meter, inside the instrument's range. With clip_id it rewrites that clip from its current notes "
    "(new rhythm, harmony, groove or register); without it, it writes a new clip on row_id or on a new row. Use it when "
    "the part itself should change or exist. For dense clip edits, use compose with clip_id even when the chat note "
    "preview is truncated. Compose reads the full source. For exact notes you have decided yourself (fixing a few pitches, "
    "timing or velocities), midi_replace_notes writes them directly; midi_transpose shifts every note; the mix tools "
    "change how the part sounds without touching its notes. Writes MIDI clips only; for audio clips or library sounds, "
    "sample_place places sounds."
)


def _compose_schema(manifest: dict[str, Any]) -> dict[str, Any]:
    ids = sorted({str(i["instrument_id"]) for i in manifest.get("instruments") or [] if isinstance(i, dict) and i.get("instrument_id")})
    properties = dict(_COMPOSE_SCHEMA["properties"])
    if ids and len(ids) <= 24:
        properties["instrument_id"] = {**properties["instrument_id"], "enum": ids}
    settings = get_settings()
    choices = ["llm", "rules", "hybrid"]
    if settings.is_local:
        choices.append("direct_midi")
        constraint_schema = properties["constraints"]
        direct_constraints = _COMPOSITION["CompositionBrief"]["properties"]["constraints"]["properties"]
        properties["constraints"] = {**constraint_schema, "properties": {
            **constraint_schema["properties"],
            **{name: direct_constraints[name] for name in ("preserve_pitch_sequence", "exact_harmony")},
        }}
    if settings.is_local and settings.composer_midi_llm_enabled:
        choices.append("midi_llm")
    properties["provider"] = {"type": "string", "enum": choices,
                              "description": "Optional provider when the user requests one. MIDI-LLM supports new short parts only."}
    return {**_COMPOSE_SCHEMA, "properties": properties}

_PRODUCE_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "request": {
            "type": "string",
            "description": "The full brief in your words, written from the whole chat so it stands alone, including what the user wants kept or changed.",
        },
        "kind": {
            "type": "string",
            "enum": ["new_song", "improve"],
            "description": "new_song writes a new piece into the project. improve reworks the open song as a whole: its parts, arrangement, mix and master.",
        },
        "scope": {
            "type": "string",
            "enum": ["whole_song", "restyle"],
            "description": "For improve: whole_song keeps the song's style and tempo; restyle moves it to another genre or feel, which may change tempo and parts.",
        },
        "genre": {
            "type": "string",
            "maxLength": 40,
            "description": "The style the user named, implied, or chose, for example rock, lofi, or synthwave. Leave out to let the planner choose.",
        },
        "length_seconds": {
            "type": "integer",
            "minimum": 10,
            "maximum": 1200,
            "description": "Only when the user asked for a length: 180 for '3 min', 90 for 'a minute and a half'.",
        },
        "intended_use": {
            "type": "string", "enum": ["background", "featured", "loop", "accompaniment"],
            "description": "Preserve the user's intended use. Music under narration or speech is background. New parts under a selected melody are accompaniment.",
        },
        "reference_clip_ids": {
            "type": "array", "maxItems": 8, "uniqueItems": True,
            "items": {"type": "string", "minLength": 1, "maxLength": 160},
            "description": "Known MIDI clips to keep as read-only references. For accompaniment use kind new_song and the user's selected clip IDs.",
        },
        "continue_after_build": {
            "type": "boolean",
            "description": "True when the user asks for evaluation, creative refinement, or another task after this build.",
        },
    },
    "required": ["request", "kind"],
    "additionalProperties": False,
}

_ASK_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "question": {"type": "string", "minLength": 1, "maxLength": 600, "description": "One short question in the user's language."},
        "options": {
            "type": "array",
            "minItems": 2,
            "maxItems": 5,
            "items": {"type": "string", "minLength": 1, "maxLength": 80},
            "description": "2 to 5 answers written for this request. The first is the one you recommend.",
        },
        "allow_free_text": {"type": "boolean", "description": "Let the user type their own answer. True unless only these answers make sense."},
    },
    "required": ["question", "options"],
    "additionalProperties": False,
}

_DECIDE_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "decision": {
            "type": "string",
            "enum": ["build", "revise", "cancel"],
            "description": "build runs the plan as it is. revise plans again with note. cancel drops it.",
        },
        "note": {"type": "string", "maxLength": 600, "description": "For revise: the change the user asked for, in their words."},
    },
    "required": ["decision"],
    "additionalProperties": False,
}


@dataclass
class AgentTools:
    tools: list[StructuredTool]
    readers: dict[str, StructuredTool] = field(default_factory=dict)
    commands: dict[str, ToolSpec] = field(default_factory=dict)

    def kind_of(self, name: str) -> str:
        if name in self.readers:
            return "read"
        if name in self.commands or name == COMPOSE:
            return "command"
        if name == PRODUCE:
            return "produce"
        if name == ASK:
            return "ask"
        if name == DECIDE:
            return "decide"
        return "unknown"


async def _not_called(**_kwargs: Any) -> str:
    raise RuntimeError("the agent graph runs this tool itself")


def object_schema(schema: dict[str, Any]) -> dict[str, Any]:
    """Providers want an object at the root. A catalog anyOf becomes one object with every branch's fields.

    The catalog schema still checks the call before anything is applied.
    """
    if schema.get("type") == "object":
        return schema
    branches = [branch for branch in schema.get("anyOf") or schema.get("oneOf") or [] if isinstance(branch, dict)]
    objects = [branch for branch in branches if branch.get("type") == "object"]
    if not objects:
        return {"type": "object", "properties": {}}
    properties: dict[str, Any] = {}
    for branch in objects:
        for key, value in (branch.get("properties") or {}).items():
            if key.endswith("_ref"):
                continue
            properties.setdefault(key, value)
    objects = [branch for branch in objects if not any(key.endswith("_ref") for key in branch.get("required") or [])] or objects
    required = set.intersection(*(set(branch.get("required") or []) for branch in objects))
    choices = "; ".join(" + ".join(branch.get("required") or []) or "no fields" for branch in objects)
    return {
        "type": "object",
        "description": f"Send one of these field sets: {choices}.",
        "properties": properties,
        "required": sorted(required),
        "additionalProperties": False,
    }


def provider_schema(schema: dict[str, Any]) -> dict[str, Any]:
    """A large device instrument list is available once through catalog lookup."""
    def compact(node: Any) -> Any:
        if isinstance(node, list):
            return [compact(item) for item in node]
        if not isinstance(node, dict):
            return node
        result = {key: compact(value) for key, value in node.items()}
        field = (result.get("properties") or {}).get("instrument_id", {})
        if len(field.get("enum", [])) > 24:
            field.pop("enum")
            field["description"] = "Exact device instrument ID from the project or instrument catalog."
        return result
    return compact(schema)


def agent_tools(manifest: dict[str, Any], contracts: Contracts, bridge: DawBridge, store: DocStore | None, *,
                language: str | None, app_version: str | None) -> AgentTools:
    readers = conversation_tools(manifest, contracts, bridge, store, language=language, app_version=app_version)
    mutable = can_mutate(manifest)
    specs = [
        replace(spec, parameters=object_schema(spec.parameters))
        for spec in build_tool_specs(contracts, manifest, include_queries=False)
        if mutable or not contracts.commands[spec.target].mutating
    ]
    tools = list(readers) + make_tools([replace(s, parameters=provider_schema(s.parameters)) for s in specs], bridge)
    tools.extend([
        StructuredTool(name=PLAN_READ, description="Read the current task plan and its revision.",
                       args_schema={"type": "object", "properties": {}, "additionalProperties": False}, coroutine=_not_called, func=None),
        StructuredTool(name=PLAN_UPDATE, description="Create or revise a multi-step task plan. Use revision 0 for a new plan. Include acceptance criteria, dependencies and evidence for completed or blocked steps.",
                       args_schema=PlanUpdate, coroutine=_not_called, func=None),
    ])
    if "project.snapshot" in (manifest.get("queries") or []):
        tools.extend([
            StructuredTool(name=PROJECT_CHECKPOINT,
                           description="Capture a bounded read-only project checkpoint before an edit. Optionally record notes in specific clips and technical levels from a local preview.",
                           args_schema={"type": "object", "properties": {
                               "clip_ids": {"type": "array", "maxItems": MAX_NOTE_CLIPS, "items": {"type": "string"}},
                               "measure_preview": {"type": "boolean"},
                           }, "additionalProperties": False}, coroutine=_not_called, func=None),
            StructuredTool(name=PROJECT_COMPARE,
                           description="Compare the current project against a saved checkpoint. Returns changed rows, clips, MIDI notes and render measurements where available.",
                           args_schema={"type": "object", "properties": {"checkpoint_id": {"type": "string"}},
                                        "required": ["checkpoint_id"], "additionalProperties": False},
                           coroutine=_not_called, func=None),
        ])
    available = set(manifest.get("commands") or [])
    if {MIDI_TRIAL_QUERY, "project.snapshot", "clip.notes"} <= set(manifest.get("queries") or []):
        tools.append(StructuredTool(
            name=VERIFY_MIDI_REFINEMENT,
            description="Read-only retry of unavailable audio verification for a committed MIDI refinement in this conversation. Never replays the edit.",
            args_schema={"type": "object", "properties": {}, "additionalProperties": False},
            coroutine=_not_called, func=None,
        ))
    if mutable and "midi.replace_notes" in available and {MIDI_TRIAL_QUERY, "project.snapshot", "clip.notes"} <= set(manifest.get("queries") or []):
        tools.append(StructuredTool(
            name=REFINE_MIDI,
            description=("Compare requested improvements to one existing MIDI clip using isolated local audio. "
                         "Choose exactly one requested objective and the allowed dimensions. Phrase and anchor beats are project beats. "
                         "Local macOS comparison supports default Upright Piano, default Acoustic Drum Kit or Soft Pad references, native Gain and EQ 3-Band, "
                         "and bounded windows with their release tail inside the first 25.9 seconds (56.9 for reference register). Voicing requires simultaneous, non-overlapping chords. "
                         "Use a complete read-only kick clip for bass alignment. For requested piano and pad register separation, use chord voicing "
                         "with reference_register and a complete pitched clip from the other track. For a style question or deliberately repeated groove, "
                         "leave it unchanged. The original remains available at approval."),
            args_schema=RefinementRequest.model_json_schema(),
            coroutine=_not_called, func=None,
        ))
    if mutable and "midi.create_clip" in available:
        tools.append(StructuredTool(
            name=RESUME_PRODUCTION,
            description="Continue missing work from the last approved incomplete production when the user asks to continue it. Verified parts and completed edits are preserved.",
            args_schema={"type": "object", "properties": {}, "additionalProperties": False},
            coroutine=_not_called, func=None,
        ))
    if mutable and supports_whole_song_peak(manifest):
        tools.append(StructuredTool(
            name=REFINE_WHOLE_SONG_PEAK,
            description="Diagnose excessive true peak on the complete song and audition a small native master fader trim. "
                        "Use only for a requested whole-song peak correction. Approval precedes any edit.",
            args_schema={"type": "object", "properties": {}, "additionalProperties": False},
            coroutine=_not_called, func=None,
        ))
    if mutable and "row.set_gain_db" in available and {PEAK_TRIAL_QUERY, "project.snapshot"} <= set(manifest.get("queries") or []):
        tools.append(StructuredTool(
            name=REFINE_TRUE_PEAK,
            description=("Only when the user requests a fix for excessive true peak, compare a small row fader trim in an isolated "
                         "render and apply it if the master reaches -1 dBTP with no more than 1 LU change. "
                         "The range must start at beat 0 and last no more than 30 seconds."),
            args_schema={"type": "object", "properties": {
                "row_id": {"type": "integer", "minimum": 0},
                "start_beat": {"type": "number", "enum": [0]},
                "end_beat": {"type": "number", "exclusiveMinimum": 0},
            }, "required": ["row_id", "start_beat", "end_beat"], "additionalProperties": False},
            coroutine=_not_called, func=None,
        ))
    if {"project.snapshot", "clip.notes"} <= set(manifest.get("queries") or []):
        tools.append(StructuredTool(
            name=EVALUATE_MIDI,
            description="Read musical evidence from existing MIDI, within one clip, a track, a beat range, or a bounded arrangement. Does not edit or render audio.",
            args_schema={"type": "object", "properties": {
                "scope": {"type": "string", "enum": ["selected", "clip", "track", "section", "arrangement"]},
                "clip_id": {"type": "string"}, "row_id": {"type": "integer", "minimum": 0},
                "start_beat": {"type": "number", "minimum": 0}, "end_beat": {"type": "number", "minimum": 0},
            }, "required": ["scope"], "additionalProperties": False}, coroutine=_not_called, func=None,
        ))
    if mutable and "midi.create_clip" in available:
        tools.append(StructuredTool(
            name=COMPOSE,
            description=_COMPOSE_DESCRIPTION,
            args_schema=_compose_schema(manifest), coroutine=_not_called, func=None,
        ))
    if mutable and available & {"midi.create_clip", "mix.apply_goal"}:
        tools.append(StructuredTool(
            name=PRODUCE,
            description=(
                "Plan and build work that spans the whole song: write a new song or beat with several parts, or rework the "
                "open song as a whole (parts, arrangement, mix and master together). Slow, and the user approves a plan "
                "first: it returns the plan and nothing changes until produce_decide says build. Not for one clip, one "
                "row or a single mix move; the edit tools do those directly."
            ),
            args_schema=_PRODUCE_SCHEMA, coroutine=_not_called, func=None,
        ))
        tools.append(StructuredTool(
            name=DECIDE,
            description="Pass the user's answer to the plan produce returned: build it, revise it with their note, or cancel it.",
            args_schema=_DECIDE_SCHEMA, coroutine=_not_called, func=None,
        ))
    tools.append(StructuredTool(
        name=ASK,
        description=(
            "Ask the user one question with 2 to 5 answers you write for this situation; they tap one or type their own. "
            "Use it when the target or a choice that changes the result is unclear and the snapshot can't settle it. "
            "Ends your turn until they answer."
        ),
        args_schema=_ASK_SCHEMA, coroutine=_not_called, func=None,
    ))
    return AgentTools(
        tools=tools,
        readers={tool.name: tool for tool in readers},
        commands={spec.name: spec for spec in specs},
    )
