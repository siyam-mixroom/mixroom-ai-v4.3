#include "GeneralMidiPreview.h"
#include "../ios/Classes/StandardMidiFile.h"
#include <juce_audio_formats/juce_audio_formats.h>
#include <memory>

// This renderer is used from a single preparation worker in developer builds.
// SoundFont decoder input is the pinned, locally installed reference bank.
#define STB_VORBIS_NO_STDIO
#include "third_party/stb/stb_vorbis.c"
#define TSF_STATIC
#define TSF_IMPLEMENTATION
#include "third_party/tinysoundfont/tsf.h"

namespace mixroom::midi
{
constexpr int sampleRate = 48000;
constexpr int bufferFrames = 512;
constexpr int maxPreviewSeconds = 120;
constexpr int releaseSeconds = 3;

namespace
{
using Synth = std::unique_ptr<tsf, decltype(&tsf_close)>;

// The worker retains only one decoded bank. Playback never uses this synth
// directly, so its channel and voice state cannot leak between clips.
struct PreparedBank
{
    juce::File file;
    Synth synth{nullptr, tsf_close};
};

PreparedBank& workerBank()
{
    static PreparedBank bank;
    return bank;
}

Synth loadBank(const juce::File& file)
{
    Synth synth(tsf_load_filename(file.getFullPathName().toRawUTF8()), tsf_close);
    smf::require(synth != nullptr, "The General MIDI sound bank could not be loaded.");
    for (int program = 0; program < 128; ++program)
        smf::require(tsf_get_presetindex(synth.get(), 0, program) >= 0,
                     "The General MIDI sound bank is incomplete.");
    return synth;
}
} // namespace

void releaseGeneralMidiPreviewBank(const juce::File& file)
{
    auto& bank = workerBank();
    if (file == juce::File{} || bank.file == file)
    {
        bank.synth.reset();
        bank.file = juce::File{};
    }
}

// GM1 uses bank zero for melodic channels and the standard percussion bank
// for channel ten. Extended bank messages are counted for the caller.
inline void resetGmChannels(tsf* synth)
{
    for (int channel = 0; channel < 16; ++channel)
    {
        tsf_channel_sounds_off_all(synth, channel);
        tsf_channel_midi_control(synth, channel, 121, 0);
        tsf_channel_set_sustain(synth, channel, 0);
        tsf_channel_set_pitchwheel(synth, channel, 8192);
        tsf_channel_midi_control(synth, channel, 7, 100);
        smf::require(tsf_channel_set_bank_preset(synth, channel, channel == 9 ? 128 : 0, 0) != 0,
                     "The General MIDI sound bank could not set up its channels.");
    }
}

inline bool applyGmMessage(tsf* synth, int status, int data1, int data2)
{
    if (status == 0xf0)
    {
        resetGmChannels(synth);
        return true;
    }
    const int channel = status & 15;
    switch (status & 0xf0)
    {
        case 0x80:
            tsf_channel_note_off(synth, channel, data1);
            return true;
        case 0x90:
            return tsf_channel_note_on(synth, channel, data1, data2 / 127.0f) != 0;
        case 0xc0:
            return channel == 9
                ? data1 == 0
                : tsf_channel_set_bank_preset(synth, channel, 0, data1) != 0;
        case 0xe0:
            return tsf_channel_set_pitchwheel(synth, channel, (data2 << 7) | data1) != 0;
        case 0xb0:
            switch (data1)
            {
                case 0: case 32: return data2 == 0;
                case 6: case 7: case 10: case 11: case 38: case 39: case 42:
                case 43: case 64: case 100: case 101: case 120: case 123:
                    return tsf_channel_midi_control(synth, channel, data1, data2) != 0;
                case 121:
                {
                    // Reset expressive controls while retaining channel volume and pan.
                    auto& state = synth->channels->channels[channel];
                    const unsigned volume = state.midiVolume, pan = state.midiPan;
                    tsf_channel_midi_control(synth, channel, 121, 0);
                    tsf_channel_midi_control(synth, channel, 7, static_cast<int>(volume >> 7));
                    tsf_channel_midi_control(synth, channel, 39, static_cast<int>(volume & 127));
                    tsf_channel_midi_control(synth, channel, 10, static_cast<int>(pan >> 7));
                    tsf_channel_midi_control(synth, channel, 42, static_cast<int>(pan & 127));
                    tsf_channel_set_sustain(synth, channel, 0);
                    tsf_channel_set_pitchwheel(synth, channel, 8192);
                    return true;
                }
                default: return false;
            }
        default: return false;
    }
}

juce::var renderGeneralMidiPreview(const void* bytes, size_t size,
                                  const juce::File& bank,
                                  const juce::File& output, double projectBpm,
                                  bool reuseBank)
{
    const auto decoded = smf::decode(bytes, size, true);
    const auto performance = decoded.getProperty("performance", {});
    smf::require(performance.isObject() && !static_cast<bool>(performance["limited"]),
                 "This MIDI file exceeds the General MIDI preview limits.");
    const auto duration = static_cast<double>(decoded["duration"]);
    const int ppq = performance["ppq"];
    const int endTick = performance["endTick"];
    const double seconds = projectBpm > 0 ? endTick * 60.0 / (ppq * projectBpm) : duration;
    smf::require(std::isfinite(seconds) && seconds > 0 && seconds <= maxPreviewSeconds,
                 "General MIDI preview is limited to two minutes.");
    smf::require(std::isfinite(projectBpm) && (projectBpm == 0 || (projectBpm >= 20 && projectBpm <= 400)),
                 "The preview tempo is unavailable.");
    smf::require(!output.exists() && output.hasFileExtension("wav") && output.getParentDirectory().isDirectory(),
                 "The preview audio destination is unavailable.");

    const auto& events = *performance["events"].getArray();
    for (const auto& event : events)
        smf::require(static_cast<int>(event[2]) == 0,
                     "The preview currently supports files with a single MIDI port.");
    smf::require(!static_cast<bool>(performance["conflictingMetadata"]),
                 "This MIDI file has conflicting tempo or meter messages.");
    Synth synth{nullptr, tsf_close};
    bool bankReused = false;
    if (reuseBank)
    {
        auto& prepared = workerBank();
        bankReused = prepared.synth != nullptr && prepared.file == bank && bank.existsAsFile();
        if (!bankReused)
        {
            releaseGeneralMidiPreviewBank();
            prepared.synth = loadBank(bank);
            prepared.file = bank;
        }
        synth.reset(tsf_copy(prepared.synth.get()));
        smf::require(synth != nullptr, "The General MIDI render could not prepare its channels.");
    }
    else
    {
        synth = loadBank(bank);
    }
    tsf_set_output(synth.get(), TSF_STEREO_INTERLEAVED, sampleRate, -12.0f);
    smf::require(tsf_set_max_voices(synth.get(), 256) != 0,
                 "The General MIDI voices could not be prepared.");
    resetGmChannels(synth.get());

    juce::TemporaryFile temporary(output);
    auto stream = temporary.getFile().createOutputStream();
    smf::require(stream != nullptr && stream->openedOk(), "Could not create preview audio.");
    juce::WavAudioFormat wav;
    std::unique_ptr<juce::AudioFormatWriter> writer(
        wav.createWriterFor(stream.get(), sampleRate, 2, 24, {}, 0));
    smf::require(writer != nullptr, "Could not encode preview audio.");
    stream.release();

    const auto& tempos = *performance["tempos"].getArray();
    const int contentFrames = static_cast<int>(std::llround(seconds * sampleRate));
    int previousTick = 0, tempo = 500000, tempoIndex = 0, cursor = 0;
    int skipped = performance["unsupportedDeviceMessages"];
    double secondsAtPreviousTick = 0;
    float peak = 0;
    juce::AudioBuffer<float> buffer(2, bufferFrames);
    std::array<float, bufferFrames * 2> frames{};
    auto renderThrough = [&](int end)
    {
        while (cursor < end)
        {
            const int count = std::min(bufferFrames, end - cursor);
            tsf_render_float(synth.get(), frames.data(), count, 0);
            for (int index = 0; index < count; ++index)
            {
                const float left = frames[2 * index], right = frames[2 * index + 1];
                smf::require(std::isfinite(left) && std::isfinite(right), "The preview produced invalid audio.");
                peak = std::max({peak, std::abs(left), std::abs(right)});
                buffer.setSample(0, index, left);
                buffer.setSample(1, index, right);
            }
            smf::require(writer->writeFromAudioSampleBuffer(buffer, 0, count),
                         "Could not write preview audio.");
            cursor += count;
        }
    };

    for (const auto& event : events)
    {
        const int tick = event[0];
        double at;
        if (projectBpm > 0)
        {
            at = tick * 60.0 / (ppq * projectBpm);
        }
        else
        {
            while (tempoIndex < tempos.size() && static_cast<int>(tempos[tempoIndex][0]) <= tick)
            {
                const int changeTick = tempos[tempoIndex][0];
                secondsAtPreviousTick += (changeTick - previousTick) * (tempo / (1000000.0 * ppq));
                tempo = tempos[tempoIndex++][1];
                previousTick = changeTick;
            }
            at = secondsAtPreviousTick + (tick - previousTick) * (tempo / (1000000.0 * ppq));
        }
        renderThrough(std::min(contentFrames, static_cast<int>(std::llround(at * sampleRate))));
        if (!applyGmMessage(synth.get(), event[3], event[4], event[5])) ++skipped;
    }
    renderThrough(contentFrames);
    for (int channel = 0; channel < 16; ++channel)
    {
        tsf_channel_set_sustain(synth.get(), channel, 0);
        tsf_channel_note_off_all(synth.get(), channel);
    }
    renderThrough(contentFrames + releaseSeconds * sampleRate);
    writer.reset();
    smf::require(peak > 0 && peak < 1.0f, "The General MIDI preview was silent or clipped.");
    smf::require(!output.exists(), "The preview audio destination is already in use.");
    smf::require(temporary.overwriteTargetFileWithTemporary(), "Could not publish preview audio.");
    return smf::object({{"seconds", seconds}, {"peak", peak}, {"skipped", skipped},
                        {"unmatchedNotes", performance["unmatchedNotes"]},
                        {"bankReused", bankReused}});
}
} // namespace mixroom::midi
