#include "GeneralMidiRuntime.h"

#include <array>
#include <chrono>
#include <cmath>
#include <iostream>
#include <stdexcept>
#include <vector>

namespace
{
using namespace mixroom::midi;
constexpr int block = 512;
constexpr double rate = 48000;

void check(bool condition, const char* message)
{
    if (!condition) throw std::runtime_error(message);
}

void delta(std::vector<std::uint8_t>& out, unsigned value)
{
    std::array<std::uint8_t, 4> bytes{};
    size_t count = 1;
    bytes[0] = static_cast<std::uint8_t>(value & 127);
    while ((value >>= 7) != 0)
        bytes[count++] = static_cast<std::uint8_t>((value & 127) | 128);
    while (count != 0) out.push_back(bytes[--count]);
}

std::vector<std::uint8_t> sequence(int program, int channel, int key, bool longCase,
                                   int simultaneous = 1)
{
    std::vector<std::uint8_t> midi{
        0x4d, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 0, 0, 1, 0x5d, 0xc0,
        0x4d, 0x54, 0x72, 0x6b, 0, 0, 0, 0,
        0, 0xff, 0x51, 3, 0x07, 0xa1, 0x20,
    };
    const auto message = [&](unsigned frames, int status, int a, int b)
    {
        delta(midi, frames);
        midi.push_back(static_cast<std::uint8_t>(status | channel));
        midi.push_back(static_cast<std::uint8_t>(a));
        if (b >= 0) midi.push_back(static_cast<std::uint8_t>(b));
    };
    message(0, 0xc0, program, -1);
    if (longCase)
    {
        message(0, 0xb0, 64, 127);
        message(128, 0x90, key, 100);
        message(480, 0x90, key, 90);
        message(480, 0x80, key, 0);
        message(480, 0xe0, 0, 76);
        message(480, 0xb0, 123, 0); // Existing key releases still respect sustain.
        message(0, 0x80, key, 0); // Keep the SMF's physical note pairing explicit.
        message(200 * 48000, 0xb0, 64, 0);
        message(1000, 0x90, key, 96);
        message(48000, 0x80, key, 0);
    }
    else
    {
        for (int i = 0; i < simultaneous; ++i)
            message(i == 0 ? 128 : 0, 0x90, key, 100);
        for (int i = 0; i < simultaneous; ++i)
            message(i == 0 ? 48000 : 0, 0x80, key, 0);
    }
    midi.insert(midi.end(), {0, 0xff, 0x2f, 0});
    const auto size = midi.size() - 22;
    for (int byte = 0; byte < 4; ++byte)
        midi[18 + byte] = static_cast<std::uint8_t>(size >> (8 * (3 - byte)));
    return midi;
}

using Samples = std::array<float, block>;

float peak(const Samples& samples)
{
    float result = 0;
    for (float v : samples)
    {
        check(std::isfinite(v), "synth returned non-finite samples");
        result = std::max(result, std::abs(v));
    }
    return result;
}

Samples render(ClipSynth& synth, double seconds)
{
    Samples left{}, right{};
    synth.render(seconds, 1, left.data(), right.data(), block);
    return left;
}
}

int main(int argc, char** argv)
{
    if (argc != 2 && argc != 3) return 2;
    try
    {
        const juce::File bank{juce::String(argv[1])};
        const auto prepare = [&](int program, int channel, int key, bool longCase = false)
        {
            auto data = sequence(program, channel, key, longCase);
            return prepareClipSchedule(data.data(), data.size(), bank, "synthetic-test-bank");
        };
        const auto start = std::chrono::steady_clock::now();
        auto arrangement = prepare(16, 0, 60, true);
        const auto warm = std::chrono::steady_clock::now();
        auto independent = prepare(16, 0, 60, true);
        const auto prepared = std::chrono::steady_clock::now();
        ClipSynth first(arrangement), second(independent);
        const auto onset = render(first, 0);
        for (int i = 0; i < 128; ++i) check(onset[i] == 0, "sound preceded the event frame");
        check(peak(onset) > .0001f, "first scheduled note was silent");
        check(render(second, 0) == onset, "independent schedule state diverged");
        for (int i = 1; i < 12; ++i)
            check(peak(render(first, i * block / rate)) > .0001f,
                  "All Notes Off bypassed the sustain pedal");
        check(peak(render(first, 100)) > .0001f, "seek did not restore pedal-held notes");
        check(peak(render(first, 200.05)) == 0, "seek restored notes after the pedal released");
        check(peak(render(first, 200.2)) > .0001f, "long arrangement lost its late note");
        first.reset();
        check(render(first, 0) == onset, "reset did not return to the same voice state");

        first.setSampleRate(44100);
        check(peak(render(first, 0)) > .0001f, "device-rate change lost playback");
        first.audition(true, 65, .8f);
        Samples audition{}, right{};
        first.renderAudition(audition.data(), right.data(), block);
        check(peak(audition) > .0001f, "audition did not trigger the selected program");
        first.stopAudition();
        audition.fill(0);
        first.renderAudition(audition.data(), right.data(), block);
        check(peak(audition) == 0, "panic left an audition voice active");

        // A new lane has a program but no recorded notes yet. Its timeline
        // must be silent and its keyboard must use the selected instrument.
        for (const auto [program, channel, pitch] : {
                 std::array<int, 3>{4, 0, 60}, std::array<int, 3>{0, 9, 38}})
        {
            auto empty = sequence(program, channel, pitch, false, 0);
            ClipSynth lane(prepareClipSchedule(empty.data(), empty.size(), bank, "synthetic-test-bank"));
            ClipSynth populated(prepare(program, channel, pitch));
            check(peak(render(lane, 0)) == 0, "empty GM lane played a timeline note");
            Samples actual{}, expected{}, right{};
            lane.audition(true, pitch, .8f);
            populated.audition(true, pitch, .8f);
            lane.renderAudition(actual.data(), right.data(), block);
            populated.renderAudition(expected.data(), right.data(), block);
            check(peak(actual) > .0001f && actual == expected, "empty lane audition used the wrong preset");
        }
        const auto verifyProgram = [&](int program, int channel, int key)
        {
            ClipSynth part(prepare(program, channel, key));
            float maximum = 0;
            for (int i = 0; i < 16; ++i)
                maximum = std::max(maximum, peak(render(part, i * block / rate)));
            check(maximum > .00001f, "instrument coverage fixture rendered silence");
        };
        for (int program = 0; program < 128; ++program) verifyProgram(program, 0, 60);
        for (int pitch = 35; pitch <= 81; ++pitch) verifyProgram(0, 9, pitch);
        auto full = sequence(16, 0, 60, false, 64);
        ClipSynth fullPolyphony(prepareClipSchedule(full.data(), full.size(), bank,
                                                   "synthetic-test-bank"));
        check(peak(render(fullPolyphony, 0)) > .0001f,
              "the admitted 64-voice schedule rendered silence");
        auto crowded = sequence(16, 0, 60, false, 65);
        bool rejected = false;
        try
        {
            prepareClipSchedule(crowded.data(), crowded.size(), bank, "synthetic-test-bank");
        }
        catch (const std::runtime_error& error)
        {
            rejected = std::string(error.what()).find("polyphony") != std::string::npos;
        }
        check(rejected, "excessive polyphony was not rejected during preparation");

        if (argc == 3)
        {
            const juce::File fixture{juce::String(argv[2])};
            juce::MemoryBlock data;
            check(fixture.loadFileAsData(data), "could not read the Dart controller fixture");
            ClipSynth controller(prepareClipSchedule(data.getData(), data.getSize(), bank,
                                                    "synthetic-test-bank"));
            check(peak(render(controller, 0.04)) > .0001f, "the note before CC120 was silent");
            check(peak(render(controller, 0.14)) == 0, "a seek resurrected a key silenced by CC120");
            check(peak(render(controller, 0.50)) > .0001f, "CC123 discarded pedal-held notes");
            check(peak(render(controller, 0.79)) == 0, "pedal release left a sounding key");
            check(peak(render(controller, 0.93)) > .0001f, "another note was lost after the reset");
            check(peak(render(controller, 1.25)) == 0, "the repeated key did not release");
            std::cout << "Dart controller projection rendered correctly through native seeks\n";
        }

        std::vector<std::unique_ptr<ClipSynth>> layers;
        for (int i = 0; i < 16; ++i)
            layers.push_back(std::make_unique<ClipSynth>(arrangement));
        std::vector<double> timings;
        timings.reserve(6000);
        for (int i = 0; i < 6000; ++i)
        {
            const auto before = std::chrono::steady_clock::now();
            for (const auto& layer : layers)
                render(*layer, (i % 512) * block / rate);
            timings.push_back(std::chrono::duration<double, std::milli>(
                std::chrono::steady_clock::now() - before).count());
        }
        std::sort(timings.begin(), timings.end());
        std::cout << "128 programs, 47 percussion keys, long schedule, seek and panic passed\n";
        std::cout << "coldMs=" << std::chrono::duration<double, std::milli>(warm - start).count()
                  << " warmMs=" << std::chrono::duration<double, std::milli>(prepared - warm).count()
                  << " blockP50Ms=" << timings[3000] << " blockP95Ms=" << timings[5700]
                  << " blockP99Ms=" << timings[5940] << " blockMaxMs=" << timings.back() << '\n';
    }
    catch (const std::exception& error)
    {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
