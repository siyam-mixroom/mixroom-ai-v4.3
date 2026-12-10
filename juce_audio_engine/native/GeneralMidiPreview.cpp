#include "GeneralMidiPreview.h"
#include "GeneralMidiRuntime.h"
#include "../ios/Classes/StandardMidiFile.h"
#include <juce_audio_formats/juce_audio_formats.h>
#include <atomic>
#include <memory>
#include <mutex>
#include <vector>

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
    auto stream = file.createInputStream();
    smf::require(stream != nullptr && stream->openedOk(),
                 "The General MIDI sound bank could not be opened.");
    tsf_stream input{
        stream.get(),
        [](void* context, void* data, unsigned length) -> int
        {
            auto& fileStream = *static_cast<juce::FileInputStream*>(context);
            return fileStream.read(data, static_cast<int>(
                std::min(length, static_cast<unsigned>(std::numeric_limits<int>::max()))));
        },
        [](void* context, unsigned length) -> int
        {
            auto& fileStream = *static_cast<juce::FileInputStream*>(context);
            const auto next = fileStream.getPosition() + length;
            return next <= fileStream.getTotalLength() && fileStream.setPosition(next);
        }};
    Synth synth(tsf_load(&input), tsf_close);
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
            // TinySoundFont releases sustained voices for CC123. GM treats
            // this as key release and keeps the damper active until CC64.
            if (data1 == 123 && synth->channels->channels[channel].sustain)
            {
                for (int i = 0; i < synth->voiceNum; ++i)
                {
                    auto& voice = synth->voices[i];
                    if (voice.playingPreset != -1 && voice.playingChannel == channel &&
                        voice.ampenv.segment < TSF_SEGMENT_RELEASE)
                        voice.heldSustain = 1;
                }
                return true;
            }
            switch (data1)
            {
                case 0: case 32: return data2 == 0;
                case 1: case 6: case 7: case 10: case 11: case 33: case 38: case 39: case 42:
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

namespace
{
constexpr int timelineVoices = 64;
constexpr int auditionVoices = 16;
constexpr int checkpointStride = 64;
constexpr int maxHeldNotes = 64;
constexpr int maxEventsInSecond = 512;
constexpr int maxSequenceSeconds = 30 * 60;
constexpr int synthesisChunk = 256;

struct RuntimeBank
{
    explicit RuntimeBank(const juce::File& file) : samples(loadBank(file))
    {
        const int drums = tsf_get_presetindex(samples.get(), 128, 0);
        smf::require(drums >= 0, "The General MIDI bank has no standard drum kit.");
        const auto& preset = samples->presets[drums];
        for (int key = 35; key <= 81; ++key)
        {
            auto* end = preset.regions + preset.regionNum;
            smf::require(std::any_of(preset.regions, end, [key](const tsf_region& region)
            {
                return region.lokey <= key && key <= region.hikey &&
                       region.lovel <= 80 && 80 <= region.hivel;
            }), "The General MIDI bank has incomplete percussion.");
        }
        for (int index = 0; index < samples->presetNum; ++index)
            smf::require(samples->presets[index].regionNum <= 1024,
                         "The General MIDI bank exceeds the preset region budget.");
    }
    Synth samples;
};

std::shared_ptr<const RuntimeBank> verifiedRuntimeBank(
    const juce::File& file, const juce::String& contentKey)
{
    static std::mutex preparationMutex;
    static juce::String cachedKey;
    static std::weak_ptr<const RuntimeBank> cached;
    const std::lock_guard<std::mutex> lock(preparationMutex);
    if (auto resident = cached.lock())
    {
        if (contentKey == cachedKey)
            return resident;
        // The maximum decoded resident bank count is one. Existing graphs
        // keep the old bank until their last playback or export lease retires.
        throw std::runtime_error("A different General MIDI bank is in use.");
    }
    smf::require(file.existsAsFile() && file.getSize() <= 64 * 1024 * 1024,
                 "The verified General MIDI bank is unavailable.");
    auto result = std::make_shared<RuntimeBank>(file);
    cachedKey = contentKey;
    cached = result;
    return result;
}

// tsf_copy uses a non-atomic sample refcount. A bank lease keeps the
// borrowed preset and sample arrays alive while each player exclusively
// owns its channel and voice allocations.
class RuntimeVoicePool
{
public:
    RuntimeVoicePool(const RuntimeBank& bank, int voices)
    {
        synth.presets = bank.samples->presets;
        synth.fontSamples = bank.samples->fontSamples;
        synth.presetNum = bank.samples->presetNum;
        smf::require(tsf_set_max_voices(&synth, voices) != 0,
                     "The General MIDI voice pool could not be prepared.");
        // Allocate all channel slots up front. GM reset and all later
        // controller calls operate on this fixed allocation.
        if (!tsf_channel_init(&synth, 15))
        {
            TSF_FREE(synth.voices);
            throw std::runtime_error("The General MIDI channels could not be prepared.");
        }
        setRate(sampleRate);
        resetGmChannels(&synth);
    }

    ~RuntimeVoicePool()
    {
        TSF_FREE(synth.channels);
        TSF_FREE(synth.voices);
    }

    void setRate(double rate) noexcept
    {
        tsf_set_output(&synth, TSF_STEREO_INTERLEAVED, static_cast<int>(rate), -12.0f);
    }

    void silence() noexcept
    {
        for (int index = 0; index < synth.voiceNum; ++index)
            synth.voices[index].playingPreset = -1;
        synth.voicePlayIndex = 0;
    }

    tsf synth{};
};

struct ScheduledEvent
{
    int frame;
    std::uint8_t status, data1, data2;
    std::uint16_t voices = 0;
};

struct HeldNote
{
    std::uint16_t preset;
    std::uint16_t voices;
    std::uint8_t key, velocity;
    bool keyDown;
};

struct ChannelCheckpoint
{
    tsf_channel controls{};
    std::array<HeldNote, maxHeldNotes> held{};
    int used = 0;
    int voices = 0;
};

int matchingVoiceCount(const tsf& synth, int preset, int key, int velocity)
{
    const auto& instrument = synth.presets[preset];
    if (instrument.regionNum <= 0) return 0;
    // Match TinySoundFont's fractional velocity conversion to an integer.
    const auto midiVelocity = static_cast<short>((velocity / 127.0f) * 127);
    return static_cast<int>(std::count_if(
        instrument.regions, instrument.regions + instrument.regionNum,
        [&](const tsf_region& region)
        {
            return region.lokey <= key && key <= region.hikey &&
                   region.lovel <= midiVelocity && midiVelocity <= region.hivel;
        }));
}

bool applyArrangedEvent(RuntimeVoicePool& pool, ChannelCheckpoint& state,
                        int channel, const ScheduledEvent& event) noexcept
{
    const int kind = event.status & 0xf0;
    auto& synth = pool.synth;
    if (kind == 0x90 && event.data2 != 0)
    {
        if (state.used == maxHeldNotes || state.voices + event.voices > timelineVoices)
            return false;
        state.voices += event.voices;
        state.held[state.used++] = {
            state.controls.presetIndex, event.voices, event.data1, event.data2, true};
    }
    else if (kind == 0x80 || kind == 0x90)
    {
        auto* end = state.held.data() + state.used;
        auto* first = std::find_if(state.held.data(), end, [&](const HeldNote& note)
        {
            return note.keyDown && note.key == event.data1;
        });
        if (first != end)
        {
            if (state.controls.sustain)
                first->keyDown = false;
            else
            {
                state.voices -= first->voices;
                std::move(first + 1, end, first);
                --state.used;
            }
        }
    }
    else
    {
        synth.channels->channels[channel] = state.controls;
        if (!applyGmMessage(&synth, event.status, event.data1, event.data2))
            return false;
        const auto next = synth.channels->channels[channel];
        if (kind == 0xf0 || (kind == 0xb0 && (event.data1 == 120 ||
            (event.data1 == 123 && !next.sustain))))
        {
            state.used = 0;
            state.voices = 0;
        }
        else if (kind == 0xb0 && event.data1 == 123)
        {
            for (int i = 0; i < state.used; ++i)
                state.held[i].keyDown = false;
        }
        else if (state.controls.sustain && !next.sustain)
        {
            auto* end = std::remove_if(state.held.data(), state.held.data() + state.used,
                                       [&](const HeldNote& note)
            {
                if (note.keyDown) return false;
                state.voices -= note.voices;
                return true;
            });
            state.used = static_cast<int>(end - state.held.data());
        }
        state.controls = next;
    }
    return true;
}
}

class ClipSchedule
{
public:
    std::shared_ptr<const RuntimeBank> bank;
    std::vector<ScheduledEvent> events;
    std::vector<ChannelCheckpoint> checkpoints;
    int channel = 0;
    int auditionPreset = 0;
};

ClipSchedulePtr prepareRowAudition(const juce::File& verifiedBank, const juce::String& instrumentId)
{
    const auto fields = juce::StringArray::fromTokens(instrumentId, ".", "");
    if (fields.size() != 4 || fields[0] != "mixroom" || fields[1] != "gm" ||
        fields[2].length() != 64 || !fields[2].containsOnly("0123456789abcdef"))
        return {};
    const bool drums = fields[3] == "kit";
    const int program = drums ? 0 : fields[3].getIntValue();
    if (!drums && (program < 0 || program > 127 || fields[3] != juce::String(program)))
        return {};
    try
    {
        auto schedule = std::make_shared<ClipSchedule>();
        schedule->bank = verifiedRuntimeBank(verifiedBank, fields[2]);
        schedule->channel = drums ? 9 : 0;
        schedule->auditionPreset = tsf_get_presetindex(schedule->bank->samples.get(), drums ? 128 : 0, program);
        if (schedule->auditionPreset < 0) return {};
        schedule->checkpoints.emplace_back();
        schedule->checkpoints.back().controls.presetIndex = schedule->auditionPreset;
        return schedule;
    }
    catch (const std::exception&)
    {
        return {};
    }
}

ClipSchedulePtr prepareClipSchedule(const void* bytes, size_t size,
                                   const juce::File& bank, const juce::String& contentKey)
{
    const auto decoded = smf::decode(bytes, size, true, true);
    const auto perf = decoded["performance"];
    smf::require(perf.isObject() && !static_cast<bool>(perf["limited"]) &&
                 !static_cast<bool>(perf["conflictingMetadata"]) &&
                 static_cast<int>(perf["unsupportedDeviceMessages"]) == 0 &&
                 static_cast<int>(perf["unmatchedNotes"]) == 0 &&
                 static_cast<int>(perf["ppq"]) == sampleRate / 2,
                 "The timeline MIDI schedule is unavailable.");
    const auto& tempos = *perf["tempos"].getArray();
    smf::require(tempos.size() == 1 && static_cast<int>(tempos[0][0]) == 0 &&
                 static_cast<int>(tempos[0][1]) == 500000 &&
                 static_cast<int>(perf["endTick"]) <= maxSequenceSeconds * sampleRate,
                 "The timeline MIDI schedule exceeds its clock budget.");

    const auto& raw = *perf["events"].getArray();
    auto schedule = std::make_shared<ClipSchedule>();
    schedule->events.reserve(static_cast<size_t>(raw.size()));
    int channel = -1;
    size_t windowStart = 0;
    bool hasNotes = false;
    for (const auto& event : raw)
    {
        const int status = event[3];
        if (status < 0xf0)
        {
            if (channel < 0) channel = status & 15;
            smf::require((status & 15) == channel && static_cast<int>(event[2]) == 0,
                         "The timeline MIDI schedule must address one channel.");
            hasNotes |= (status & 0xf0) == 0x90 && static_cast<int>(event[5]) != 0;
        }
        const int frame = event[0];
        while (windowStart < schedule->events.size() &&
               frame - schedule->events[windowStart].frame >= sampleRate)
            ++windowStart;
        smf::require(schedule->events.size() - windowStart < maxEventsInSecond,
                     "The timeline MIDI schedule exceeds its event density budget.");
        schedule->events.push_back({frame, static_cast<std::uint8_t>(status),
             static_cast<std::uint8_t>(static_cast<int>(event[4])),
             static_cast<std::uint8_t>(static_cast<int>(event[5]))});
    }
    // A newly added instrument has just its initial program. It must accept
    // live keyboard input before the user writes the first timeline note.
    const bool programOnly = schedule->events.size() == 1 &&
        schedule->events.front().frame == 0 && (schedule->events.front().status & 0xf0) == 0xc0;
    smf::require(channel >= 0 && (hasNotes || programOnly),
                 "The timeline MIDI schedule has no playable instrument.");
    schedule->bank = verifiedRuntimeBank(bank, contentKey);
    schedule->channel = channel;
    RuntimeVoicePool preparation(*schedule->bank, 1);
    ChannelCheckpoint state;
    state.controls = preparation.synth.channels->channels[channel];
    schedule->auditionPreset = state.controls.presetIndex;
    bool auditionPresetSet = false;
    for (size_t i = 0; i < schedule->events.size(); ++i)
    {
        if (i % checkpointStride == 0) schedule->checkpoints.push_back(state);
        auto& event = schedule->events[i];
        const int kind = event.status & 0xf0;
        if (kind == 0x90 && event.data2 != 0)
        {
            const auto needed = matchingVoiceCount(
                preparation.synth, state.controls.presetIndex, event.data1, event.data2);
            smf::require(needed > 0 && needed <= timelineVoices,
                         "The General MIDI bank cannot sound a note within the voice budget.");
            event.voices = static_cast<std::uint16_t>(needed);
        }
        if (!auditionPresetSet && kind == 0x90 && event.data2 != 0)
        {
            schedule->auditionPreset = state.controls.presetIndex;
            auditionPresetSet = true;
        }
        smf::require(applyArrangedEvent(preparation, state, channel, event),
                     "The timeline MIDI schedule contains unsupported controls or excessive polyphony.");
    }
    if (programOnly) schedule->auditionPreset = state.controls.presetIndex;
    if (schedule->events.size() % checkpointStride == 0)
        schedule->checkpoints.push_back(state);
    return schedule;
}

struct ClipSynth::Impl
{
    explicit Impl(const ClipSchedulePtr& value)
        : schedule(value), timeline(*value->bank, timelineVoices),
          preview(*value->bank, auditionVoices)
    {
        tsf_channel_set_presetindex(&preview.synth, schedule->channel, schedule->auditionPreset);
    }

    void restore(double frame) noexcept
    {
        timeline.silence();
        const auto& events = schedule->events;
        const auto next = std::lower_bound(events.begin(), events.end(), frame,
                                           [](const auto& event, double position)
                                           { return event.frame < position; });
        cursor = static_cast<size_t>(next - events.begin());
        const size_t checkpoint = cursor / checkpointStride;
        auto state = schedule->checkpoints[checkpoint];
        const int channel = schedule->channel;
        for (size_t i = checkpoint * checkpointStride; i < cursor; ++i)
            applyArrangedEvent(timeline, state, channel, events[i]);
        auto& synth = timeline.synth;
        synth.channels->channels[channel] = state.controls;
        if (channel == 9) return; // A seek does not retrigger old percussion.
        for (int i = 0; i < state.used; ++i)
        {
            const auto& held = state.held[i];
            synth.channels->channels[channel].presetIndex = held.preset;
            tsf_channel_note_on(&synth, channel, held.key, held.velocity / 127.0f);
            if (!held.keyDown) tsf_channel_note_off(&synth, channel, held.key);
        }
        synth.channels->channels[channel] = state.controls;
    }

    void renderPool(RuntimeVoicePool& pool, float* left, float* right, int count) noexcept
    {
        // The synth has no shared effect tail. A silent pool has no samples
        // to mix and needs neither a scratch render nor a sample-wise add.
        if (tsf_active_voice_count(&pool.synth) == 0)
            return;
        for (int offset = 0; offset < count; )
        {
            const int take = std::min(count - offset, synthesisChunk);
            tsf_render_float(&pool.synth, scratch.data(), take, 0);
            for (int i = 0; i < take; ++i)
            {
                left[offset + i] += scratch[2 * i];
                if (right) right[offset + i] += scratch[2 * i + 1];
            }
            offset += take;
        }
    }

    ClipSchedulePtr schedule;
    RuntimeVoicePool timeline, preview;
    std::array<float, synthesisChunk * 2> scratch{};
    size_t cursor = 0;
    double nextFrame = -1.0, rate = sampleRate, previousStep = 0.0;
};

ClipSynth::ClipSynth(const ClipSchedulePtr& schedule) : impl(std::make_unique<Impl>(schedule)) {}
ClipSynth::~ClipSynth() = default;

void ClipSynth::reset() noexcept
{
    impl->nextFrame = -1.0;
    impl->timeline.silence();
}

void ClipSynth::setSampleRate(double rate) noexcept
{
    if (rate == impl->rate || rate < 8000 || rate > 384000) return;
    impl->rate = rate;
    impl->timeline.setRate(rate);
    impl->preview.setRate(rate);
    reset();
    stopAudition();
}

void ClipSynth::render(double sourceSeconds, double tempoRatio,
                      float* left, float* right, int frames) noexcept
{
    if (frames <= 0) return;
    const double step = tempoRatio * sampleRate / impl->rate;
    const double start = sourceSeconds * sampleRate;
    // Remove floating point noise at an exact event boundary.
    if (impl->nextFrame < 0 || std::abs(impl->nextFrame - start) > 0.01 ||
        step != impl->previousStep)
        impl->restore(start - 0.00001);

    auto& events = impl->schedule->events;
    int output = 0;
    while (output < frames)
    {
        const double now = start + output * step;
        while (impl->cursor < events.size() && events[impl->cursor].frame <= now + 0.00001)
        {
            const auto& event = events[impl->cursor++];
            applyGmMessage(&impl->timeline.synth, event.status, event.data1, event.data2);
        }
        const int remain = frames - output;
        const double next = impl->cursor < events.size()
            ? (events[impl->cursor].frame - now) / step : remain;
        const int take = static_cast<int>(std::clamp(std::ceil(next - 0.000001), 1.0,
                                                       static_cast<double>(remain)));
        impl->renderPool(impl->timeline, left + output, right ? right + output : nullptr, take);
        output += take;
    }
    impl->nextFrame = start + frames * step;
    impl->previousStep = step;
}

void ClipSynth::audition(bool noteOn, int pitch, float velocity) noexcept
{
    const int channel = impl->schedule->channel;
    if (noteOn && velocity > 0)
        tsf_channel_note_on(&impl->preview.synth, channel, pitch, velocity);
    else
        tsf_channel_note_off(&impl->preview.synth, channel, pitch);
}

void ClipSynth::renderAudition(float* left, float* right, int frames) noexcept
{
    impl->renderPool(impl->preview, left, right, frames);
}

void ClipSynth::stopAudition() noexcept { impl->preview.silence(); }
} // namespace mixroom::midi
