"""Exercise the shipping JUCE SMF codec with an independent Mido reader."""

import io
import json
import os
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import mido

ROOT = Path(__file__).resolve().parents[2]
MODULES = ROOT / "juce_audio_engine/android/src/main/cpp/juce/modules"
CODEC = ROOT / "juce_audio_engine/ios/Classes"
HOST_SOURCE = """
#include "StandardMidiFile.h"
#include <iostream>
#include <iterator>

int main(int argc, char** argv)
{
    const std::string input(std::istreambuf_iterator<char>(std::cin), {});
    const bool performance = argc == 2 && std::string(argv[1]) == "performance";
    auto output = mixroom::smf::process(input.data(), input.size(), argc == 1 || performance,
                                       performance);
    std::cout.write(static_cast<const char*>(output.getData()), output.getSize());
}
"""


def midi_bytes(midi):
    output = io.BytesIO()
    midi.save(file=output)
    return output.getvalue()


def raw_track(events, tracks=1, division=480):
    return (
        struct.pack(">4sIHHH", b"MThd", 6, int(tracks != 1), tracks, division)
        + struct.pack(">4sI", b"MTrk", len(events))
        + events
    )


def four_track_fixture():
    midi = mido.MidiFile(type=1, ticks_per_beat=997)
    conductor = midi.add_track()
    conductor.append(mido.MetaMessage("set_tempo", tempo=500000))
    conductor.append(mido.MetaMessage("time_signature", numerator=7, denominator=8))
    for name, channel, program, pitches in [
        ("Piano", 0, 0, [60, 64, 67]),
        ("Bass", 1, 34, [36]),
        ("Drums", 9, 0, [36, 42]),
        ("Strings", 2, 48, [69, 72]),
    ]:
        track = midi.add_track(name)
        track.append(mido.Message("program_change", channel=channel, program=program))
        for index, pitch in enumerate(pitches):
            track.append(mido.Message(
                "note_on", note=pitch, velocity=37 + index * 13, channel=channel,
                time=4000 if index == 0 else 0,
            ))
        for index, pitch in enumerate(pitches):
            track.append(mido.Message(
                "note_off", note=pitch, channel=channel, time=611 if index == 0 else 0,
            ))
        track.append(mido.MetaMessage("end_of_track", time=231))
    return midi


def mido_facts(midi):
    """Normalize absolute wire events independently of the JUCE reader."""
    result = {}
    for track in midi.tracks:
        notes, pending, programs = [], {}, {}
        tick = 0
        for event in track:
            tick += event.time
            if event.type == "program_change":
                programs[event.channel] = event.program
            if event.type == "note_on" and event.velocity:
                key = (event.channel, event.note)
                pending.setdefault(key, []).append(
                    (tick, event.velocity, programs.get(event.channel)),
                )
            if event.type == "note_off" or (event.type == "note_on" and not event.velocity):
                key = (event.channel, event.note)
                start, velocity, program = pending[key].pop(0)
                notes.append((event.channel, event.note, start, tick - start, velocity, program))
        if notes:
            result[track.name] = (tick, sorted(notes))
    return result


class StandardMidiFileTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        directory = tempfile.TemporaryDirectory()
        cls.addClassCleanup(directory.cleanup)
        source = Path(directory.name, "smf.cpp")
        source.write_text(HOST_SOURCE)
        cls.host = Path(directory.name, "smf")
        compiler = [os.environ.get("CXX", "g++")]
        link = ["-pthread", "-ldl"]
        if sys.platform == "darwin":
            compiler = ["xcrun", "clang++", "-x", "objective-c++"]
            link = [
                flag for framework in ("Foundation", "AppKit", "IOKit", "Security",
                                       "AudioToolbox", "CoreAudio", "Accelerate")
                for flag in ("-framework", framework)
            ]
        subprocess.run(
            [
                *compiler, "-std=c++17", "-O1", "-DNDEBUG",
                "-DJUCE_GLOBAL_MODULE_SETTINGS_INCLUDED=1", "-DJUCE_USE_CURL=0",
                "-I", str(MODULES), "-I", str(CODEC), str(source),
                str(MODULES / "juce_audio_basics/juce_audio_basics.cpp"),
                str(MODULES / "juce_core/juce_core.cpp"),
                str(MODULES / "juce_core/juce_core_CompilationTime.cpp"),
                *link, "-o", str(cls.host),
            ],
            check=True,
        )

    def decode(self, data):
        return json.loads(subprocess.check_output([self.host], input=data))

    def decode_performance(self, data):
        return json.loads(subprocess.check_output([self.host, "performance"], input=data))

    def encode(self, data):
        return subprocess.check_output([self.host, "write"], input=json.dumps(data).encode())

    def test_four_track_round_trip_at_source_division(self):
        source = four_track_fixture()
        preview = self.decode(midi_bytes(source))
        self.assertEqual(preview["ppq"], 997)
        self.assertEqual((preview["tempo"], preview["numerator"], preview["denominator"]), (120, 7, 8))
        self.assertAlmostEqual(preview["duration"], source.length)
        self.assertEqual([part["channel"] for part in preview["parts"]], [1, 2, 10, 3])
        tracks = []
        for part in preview["parts"]:
            notes = [
                [pitch, start, start + duration, velocity, part["channel"], part["program"]]
                for pitch, start, duration, velocity in part["notes"]
            ]
            tracks.append(dict(name=part["name"], end=part["end"], notes=sorted(notes, key=lambda n: (n[1], n[2]))))
        exported = mido.MidiFile(file=io.BytesIO(self.encode(dict(
            ppq=preview["ppq"], tempo=500000, numerator=7, denominator=8, tracks=tracks,
        ))))
        self.assertEqual(exported.type, 1)
        self.assertEqual(exported.ticks_per_beat, source.ticks_per_beat)
        self.assertEqual(mido_facts(exported), mido_facts(source))
        self.assertEqual(exported.tracks[0][0].tempo, 500000)
        self.assertEqual(exported.tracks[0][1].denominator, 8)

    def test_type_zero_running_status_and_fifo_note_pairs(self):
        # Overlapping C4 notes on ch. 1, a zero-velocity off and a ch. 10 hit.
        data = raw_track(bytes.fromhex(
            "00 90 3c 20 10 3c 64 10 3c 00 10 80 3c 00"
            " 00 99 24 7f 01 89 24 00 00 ff 2f 00"
        ), division=96)
        preview = self.decode(data)
        self.assertEqual(preview["ppq"], 96)
        self.assertEqual(preview["parts"][0]["notes"], [[60, 0, 32, 32], [60, 16, 32, 100]])
        self.assertEqual(preview["parts"][1]["notes"], [[36, 48, 1, 127]])

    def test_program_changes_split_at_note_on(self):
        data = raw_track(bytes.fromhex(
            "00 c0 22 00 90 3c 40 0a c0 30 00 90 40 41"
            " 0a 80 3c 00 00 80 40 00 00 ff 2f 00"
        ))
        preview = self.decode(data)
        self.assertEqual([part["program"] for part in preview["parts"]], [34, 48])
        self.assertEqual([part["notes"][0] for part in preview["parts"]],
                         [[60, 0, 20, 64], [64, 10, 10, 65]])

    def test_maps_sysex_control_and_incomplete_notes_are_reported(self):
        source = four_track_fixture()
        track = source.tracks[1]
        track.insert(1, mido.Message("sysex", data=[1, 2, 3]))
        track.insert(2, mido.Message("control_change", control=64, value=127))
        track.insert(-1, mido.Message("note_on", note=99, velocity=100))
        source.tracks[0].append(mido.MetaMessage("set_tempo", tempo=600000, time=1000))
        source.tracks[0].append(mido.MetaMessage("time_signature", numerator=3, denominator=4, time=20))
        preview = self.decode(midi_bytes(source))
        self.assertTrue(preview["mapChanges"])
        self.assertEqual(preview["unmatched"], 1)
        self.assertEqual(preview["ignored"], 2)
        self.assertAlmostEqual(preview["duration"], source.length)

    def test_christmas_parts_preserve_only_unambiguous_starting_mix(self):
        midi = mido.MidiFile(type=1, ticks_per_beat=480)
        for name, channel, program, pitch, volume, pan in (
            ("Bell lead", 0, 9, 76, 105, 64),
            ("Pizzicato", 1, 45, 72, 68, 38),
            ("Shared channel", 1, 45, 79, 68, 38),
            ("Late mix", 2, 32, 36, 95, 64),
            ("Muted celesta", 3, 8, 84, 0, 127),
        ):
            lane = midi.add_track(name=name)
            lane.append(mido.Message("program_change", channel=channel, program=program))
            lane.append(mido.Message("control_change", channel=channel, control=7, value=volume))
            if name != "Late mix":
                lane.append(mido.Message("control_change", channel=channel, control=10, value=pan))
            lane.append(mido.Message("note_on", channel=channel, note=pitch, velocity=76))
            if name == "Late mix":
                lane.append(mido.Message("control_change", channel=channel, control=10, value=pan))
                lane.append(mido.Message("control_change", channel=channel, control=7, value=82, time=1))
            lane.append(mido.Message("note_off", channel=channel, note=pitch, time=240))
        parts = {part["name"]: part for part in self.decode(midi_bytes(midi))["parts"]}
        self.assertEqual(parts["Bell lead"]["program"], 9)
        self.assertEqual(parts["Pizzicato"]["program"], 45)
        self.assertEqual(parts["Bell lead"]["initialMix"],
                         {"volume": 105, "pan": 64, "events": 2})
        self.assertEqual(parts["Muted celesta"]["initialMix"],
                         {"volume": 0, "pan": 127, "events": 2})
        for name in ("Pizzicato", "Shared channel", "Late mix"):
            self.assertNotIn("initialMix", parts[name])

    def test_performance_retains_channel_state_across_tracks_and_tempo_changes(self):
        source = mido.MidiFile(type=1, ticks_per_beat=480)
        conductor = source.add_track(name="Conductor")
        conductor.extend([
            mido.MetaMessage("set_tempo", tempo=500000),
            mido.MetaMessage("time_signature", numerator=4, denominator=4),
            mido.MetaMessage("marker", text="Variation", time=960),
            mido.MetaMessage("set_tempo", tempo=1000000),
            mido.MetaMessage("time_signature", numerator=3, denominator=4),
        ])
        setup = source.add_track(name="Part setup")
        setup.extend([
            mido.Message("sysex", data=[0x7e, 0x7f, 0x09, 0x01]),
            mido.Message("control_change", control=0, value=0),
            mido.Message("control_change", control=32, value=0),
            mido.Message("program_change", program=9),
            mido.Message("control_change", control=7, value=80),
        ])
        melody = source.add_track(name="Melody")
        melody.extend([
            mido.Message("note_on", note=76, velocity=90, time=480),
            mido.Message("control_change", control=64, value=127),
            mido.Message("pitchwheel", pitch=2048, time=240),
            mido.Message("note_off", note=76, time=720),
            mido.Message("control_change", control=64, value=0, time=480),
        ])
        encoded = midi_bytes(source)
        self.assertNotIn("performance", self.decode(encoded))
        result = self.decode_performance(encoded)
        self.assertAlmostEqual(result["duration"], 3.0)
        performance = result["performance"]
        self.assertFalse(performance["limited"])
        self.assertEqual(performance["tempos"], [[0, 500000], [960, 1000000]])
        self.assertEqual(performance["meters"], [[0, 4, 4], [960, 3, 4]])
        self.assertEqual(performance["markers"], [[960, 0, "Variation"]])
        self.assertEqual(performance["unsupportedDeviceMessages"], 0)
        expected = [[0, 1, 0, 0xf0, 0, 0]]
        for index, track in enumerate(source.tracks):
            tick = 0
            for message in track:
                tick += message.time
                if message.is_meta or message.type == "sysex":
                    continue
                status, arg, *values = message.bytes()
                expected.append([tick, index, 0, status, arg, values[0] if values else 0])
        self.assertEqual(performance["events"], expected)

    def test_rejects_invalid_and_unsupported_files(self):
        fixture = midi_bytes(four_track_fixture())
        for data in [
            b"", b"MThd", fixture[:-1], fixture + b"extra",
            fixture[:8] + b"\x00\x02" + fixture[10:],
            raw_track(b"\x00\xff\x2f\x00", division=0xe728),
            raw_track(b"\x00\xff\x2f\x00"),
            raw_track(b"\x00\x3c\x40\x00\xff\x2f\x00"),
            raw_track(b"\x81\x81\x81\x81\x00\xff\x2f\x00"),
            raw_track(bytes.fromhex("00 ff 51 03 00 00 00 00 ff 2f 00")),
            raw_track(bytes.fromhex("00 ff 58 04 00 01 18 08 00 ff 2f 00")),
            raw_track(bytes.fromhex("00 90 3c ff 00 ff 2f 00")),
            raw_track(bytes.fromhex("00 90 3c 40 00 f0 05 00 ff 2f 00")),
        ]:
            with self.subTest(data=data[:16]):
                self.assertIn("error", self.decode(data))

    def test_resource_limits(self):
        cases = [
            (bytes(8 * 1024 * 1024 + 1), "8 MiB"),
            (raw_track(b"", tracks=129), "128 tracks"),
            (raw_track(bytes.fromhex("00 90 3c 40") * 50001), "50,000 notes"),
            (raw_track(bytes.fromhex("00 90 3c 40 01 80 3c 00") * 16385), "clip note limit"),
            (raw_track(bytes.fromhex("00 b0 01 00") * 200001), "too many events"),
        ]
        for data, message in cases:
            with self.subTest(message=message):
                self.assertIn(message, self.decode(data)["error"])

    def test_nested_notes_fail_instead_of_exchanging_durations(self):
        data = dict(ppq=480, tempo=500000, numerator=4, denominator=4, tracks=[
            dict(name="Overlap", end=480, notes=[[60, 0, 480, 80, 1, 0], [60, 90, 240, 90, 1, 0]]),
        ])
        self.assertIn("Nested notes", json.loads(self.encode(data))["error"])


if __name__ == "__main__":
    unittest.main()
