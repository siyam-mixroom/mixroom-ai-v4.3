#pragma once

#include <juce_audio_basics/juce_audio_basics.h>
#include <algorithm>
#include <array>
#include <cstdint>
#include <deque>
#include <map>
#include <stdexcept>
#include <tuple>
#include <vector>

namespace mixroom::smf
{
constexpr int maxBytes = 8 * 1024 * 1024;
constexpr int maxTracks = 128;
constexpr int maxNotes = 50000;
constexpr int maxLaneNotes = 16384; // Native timeline MIDI capacity.
constexpr int maxEvents = 200000;
constexpr int maxTick = 0x0fffffff;
constexpr size_t maxPerformanceEvents = 100000;

inline void require(bool condition, const char* error = "The MIDI file is invalid or truncated.")
{
    if (!condition)
        throw std::runtime_error(error);
}

// Validate chunk and event framing before passing bounded messages to JUCE.
// MidiFile::readFrom accepts partial tracks and reorders simultaneous events.
class Reader
{
public:
    Reader(const void* bytes, size_t size)
        : cursor(static_cast<const uint8_t*>(bytes)), remaining(size) {}

    uint32_t read(int count)
    {
        const auto* bytes = take(count);
        uint32_t value = 0;
        for (int i = 0; i < count; ++i)
            value = (value << 8) | bytes[i];
        return value;
    }

    const uint8_t* take(size_t length)
    {
        require(length <= remaining);
        const auto* bytes = cursor;
        cursor += length;
        remaining -= length;
        return bytes;
    }

    uint8_t peek() const { require(remaining > 0); return *cursor; }
    size_t size() const { return remaining; }

    int variable()
    {
        int value = 0;
        for (int i = 0; i < 4; ++i)
        {
            const int byte = static_cast<int>(read(1));
            value = (value << 7) | (byte & 127);
            if (byte < 128)
                return value;
        }
        require(false);
        return 0;
    }

private:
    const uint8_t* cursor;
    size_t remaining;
};

inline juce::var object(std::initializer_list<std::pair<const char*, juce::var>> fields)
{
    auto* result = new juce::DynamicObject();
    for (const auto& [key, value] : fields)
        result->setProperty(key, value);
    return juce::var(result);
}

struct PendingNote
{
    int start, velocity, program;
};

struct StaticMixControl
{
    int value = -1;
    int count = 0;
    std::pair<int, int> lastEvent{-1, -1};
    bool varies = false;

    void add(int nextValue, int tick, int order)
    {
        varies |= value >= 0 && value != nextValue;
        value = nextValue;
        ++count;
        lastEvent = std::max(lastEvent, std::make_pair(tick, order));
    }

    bool appliesBefore(std::pair<int, int> firstNote) const
    {
        return count > 0 && !varies && lastEvent < firstNote;
    }
};

struct StaticChannelMix
{
    StaticMixControl volume, pan;
    std::pair<int, int> firstNote{maxTick + 1, 0};
    int lanes = 0;
};

struct WireEvent
{
    int tick, track, port, status, data1, data2;
};

class PerformanceCapture
{
public:
    explicit PerformanceCapture(bool enabled) : enabled(enabled) {}

    void add(WireEvent event)
    {
        if (!enabled || limited) return;
        if (events.size() == maxPerformanceEvents)
        {
            limited = true;
            events.clear();
            return;
        }
        events.push_back(event);
    }

    void addMarker(int tick, int track, const uint8_t* data, int length)
    {
        if (!enabled) return;
        if (markers.size() == 512) { limited = true; return; }
        markers.add(juce::var(juce::Array<juce::var>{tick, track,
            juce::String::createStringFromData(data, std::min(length, 320))}));
    }

    juce::var finish(int format, int ppq, int lastTick,
                     const std::map<int, int>& tempos,
                     const std::map<int, std::pair<int, int>>& meters,
                     bool conflictingMetadata, int unmatched)
    {
        if (!enabled) return {};
        if (limited)
            return object({{"version", 1}, {"limited", true}});

        // Track order is the tie breaker across tracks. Wire order within a
        // single source track must survive bank/program and controller edges.
        std::stable_sort(events.begin(), events.end(),
            [](const WireEvent& a, const WireEvent& b) { return a.tick < b.tick; });
        juce::Array<juce::var> timedEvents, tempoMap, meterMap;
        timedEvents.ensureStorageAllocated(static_cast<int>(events.size()));
        for (const auto& event : events)
            timedEvents.add(juce::var(juce::Array<juce::var>{
                event.tick, event.track, event.port, event.status, event.data1, event.data2}));
        for (const auto& [tick, tempo] : tempos)
            tempoMap.add(juce::var(juce::Array<juce::var>{tick, tempo}));
        for (const auto& [tick, meter] : meters)
            meterMap.add(juce::var(juce::Array<juce::var>{tick, meter.first, meter.second}));
        return object({
            {"version", 1}, {"limited", false}, {"format", format},
            {"ppq", ppq}, {"endTick", lastTick},
            {"events", juce::var(timedEvents)}, {"tempos", juce::var(tempoMap)},
            {"meters", juce::var(meterMap)}, {"markers", juce::var(markers)},
            {"unsupportedDeviceMessages", unsupportedDeviceMessages},
            {"conflictingMetadata", conflictingMetadata}, {"unmatchedNotes", unmatched},
        });
    }

    int unsupportedDeviceMessages = 0;

private:
    bool enabled;
    bool limited = false;
    std::vector<WireEvent> events;
    juce::Array<juce::var> markers;
};

inline juce::var decode(const void* bytes, size_t size, bool includePerformance = false,
                        bool allowEmptyPerformance = false)
{
    require(size <= maxBytes, "MIDI files are limited to 8 MiB.");
    Reader file(bytes, size);
    require(file.read(4) == 0x4d546864);
    const auto headerSize = file.read(4);
    require(headerSize >= 6);
    Reader header(file.take(headerSize), headerSize);
    const auto format = header.read(2);
    require(format <= 1, "Only MIDI Type 0 and Type 1 files are supported.");
    const auto trackCount = header.read(2);
    require(trackCount > 0 && (format != 0 || trackCount == 1));
    require(trackCount <= maxTracks, "MIDI files are limited to 128 tracks.");
    const auto ppq = header.read(2);
    require(ppq > 0 && ppq < 0x8000, "SMPTE and invalid MIDI time divisions are unsupported.");

    int events = 0, noteCount = 0, lastTick = 0, unmatched = 0, ignored = 0;
    juce::Array<juce::var> lanes;
    std::map<int, int> tempos;
    std::map<int, std::pair<int, int>> meters;
    std::array<StaticChannelMix, 16> channelMix{};
    PerformanceCapture performance(includePerformance);
    bool unsupportedMixRouting = false;
    bool conflictingMetadata = false;
    for (uint32_t index = 0; index < trackCount; ++index)
    {
        require(file.read(4) == 0x4d54726b);
        const auto trackSize = file.read(4);
        Reader track(file.take(trackSize), trackSize);
        std::map<std::pair<int, int>, juce::Array<juce::var>> groups;
        std::map<std::pair<int, int>, std::deque<PendingNote>> active;
        std::array<int, 16> programs;
        programs.fill(-1);
        juce::String name;
        int tick = 0;
        int port = 0;
        int runningStatus = 0;
        bool ended = false;
        while (track.size() > 0)
        {
            require(++events <= maxEvents, "The MIDI file contains too many events.");
            const int delta = track.variable();
            require(delta <= maxTick - tick, "The MIDI timeline is too long.");
            tick += delta;
            const int first = track.peek();
            if (first >= 0x80)
                track.read(1);
            const int status = first >= 0x80 ? first : runningStatus;

            if (status == 0xff || status == 0xf0 || status == 0xf7)
            {
                runningStatus = 0;
                const int type = status == 0xff ? static_cast<int>(track.read(1)) : -1;
                const int length = track.variable();
                const auto* payload = track.take(static_cast<size_t>(length));
                require(type < 128);
                if (type == 0x2f)
                {
                    require(length == 0 && track.size() == 0);
                    ended = true;
                }
                else if (type == 0x03 && name.isEmpty() && length > 0)
                {
                    // JUCE handles Unicode and legacy file encodings.
                    name = juce::String::createStringFromData(payload, std::min(length, 320));
                    name = name.replaceCharacters("\r\n\t", "   ").trim().substring(0, 80);
                }
                else if (type == 0x51)
                {
                    require(length == 3);
                    const int tempo = (payload[0] << 16) | (payload[1] << 8) | payload[2];
                    require(tempo > 0);
                    const auto [it, added] = tempos.emplace(tick, tempo);
                    conflictingMetadata |= !added && it->second != tempo;
                }
                else if (type == 0x58)
                {
                    require(length == 4 && payload[0] > 0 && payload[1] <= 7);
                    const auto meter = std::make_pair(static_cast<int>(payload[0]), 1 << payload[1]);
                    const auto [it, added] = meters.emplace(tick, meter);
                    conflictingMetadata |= !added && it->second != meter;
                }
                else
                {
                    // Port routing and device-specific setup can change the
                    // meaning of channel controls. Leave those files to a
                    // renderer that understands the complete performance.
                    unsupportedMixRouting |= type == 0x21 || status != 0xff;
                    if (type == 0x21 && length == 1 && payload[0] < 128)
                        port = payload[0];
                    else if (type == 0x06 && length > 0)
                        performance.addMarker(tick, static_cast<int>(index), payload, length);
                    else if (status == 0xf0 && length == 5 && payload[0] == 0x7e &&
                             payload[1] == 0x7f && payload[2] == 0x09 &&
                             payload[3] == 0x01 && payload[4] == 0xf7)
                        performance.add({tick, static_cast<int>(index), port, 0xf0, 0, 0});
                    else if (type == 0x21 || status != 0xff)
                        ++performance.unsupportedDeviceMessages;
                    ++ignored;
                }
                continue;
            }

            require(status >= 0x80 && status < 0xf0);
            runningStatus = status;
            const int kind = status & 0xf0;
            const auto data1 = track.read(1);
            const auto data2 = (kind == 0xc0 || kind == 0xd0) ? 0 : track.read(1);
            require(data1 < 128 && data2 < 128);
            performance.add({tick, static_cast<int>(index), port, status,
                             static_cast<int>(data1), static_cast<int>(data2)});
            const uint8_t message[] = {static_cast<uint8_t>(status), static_cast<uint8_t>(data1),
                                       static_cast<uint8_t>(data2)};
            const juce::MidiMessage event(message, kind == 0xc0 || kind == 0xd0 ? 2 : 3);
            const int channel = event.getChannel();
            auto& mix = channelMix[static_cast<size_t>(channel - 1)];
            if (event.isProgramChange())
                programs[channel - 1] = event.getProgramChangeNumber();
            else if (event.isNoteOn())
            {
                require(++noteCount <= maxNotes, "MIDI files are limited to 50,000 notes.");
                mix.firstNote = std::min(mix.firstNote, std::make_pair(tick, events));
                active[{channel, event.getNoteNumber()}].push_back(
                    {tick, event.getVelocity(), programs[channel - 1]});
            }
            else if (event.isNoteOff())
            {
                auto& queue = active[{channel, event.getNoteNumber()}];
                if (queue.empty())
                {
                    ++unmatched;
                    continue;
                }
                const auto note = queue.front();
                queue.pop_front();
                if (note.start == tick)
                {
                    ++unmatched;
                    continue;
                }
                auto& notes = groups[{channel, note.program}];
                require(notes.size() < maxLaneNotes, "A MIDI part exceeds Mixroom's clip note limit.");
                notes.add(juce::var(juce::Array<juce::var>{
                    event.getNoteNumber(), note.start, tick - note.start, note.velocity}));
            }
            else
            {
                if (event.isController())
                {
                    switch (event.getControllerNumber())
                    {
                        case 7: mix.volume.add(event.getControllerValue(), tick, events); break;
                        case 10: mix.pan.add(event.getControllerValue(), tick, events); break;
                        case 39: mix.volume.varies = true; break;
                        case 42: mix.pan.varies = true; break;
                        case 121:
                            mix.volume.varies = true;
                            mix.pan.varies = true;
                            break;
                    }
                }
                ++ignored;
            }
        }

        require(ended);
        for (const auto& [key, queue] : active)
        {
            juce::ignoreUnused(key);
            unmatched += static_cast<int>(queue.size());
        }
        if (name.isEmpty())
            name = "MIDI Track " + juce::String(index + 1);
        for (const auto& [part, notes] : groups)
        {
            require(lanes.size() < maxTracks, "The MIDI file contains more than 128 playable parts.");
            const auto [channel, program] = part;
            ++channelMix[static_cast<size_t>(channel - 1)].lanes;
            const auto label = groups.size() == 1 ? name :
                name + " (Ch " + juce::String(channel) +
                (program < 0 ? juce::String() : ", Program " + juce::String(program + 1)) + ")";
            lanes.add(object({
                {"name", label}, {"track", static_cast<int>(index)}, {"channel", channel},
                {"program", program}, {"end", tick}, {"notes", juce::var(notes)},
            }));
        }
        lastTick = std::max(lastTick, tick);
    }
    require(file.size() == 0);
    require(!lanes.isEmpty() || (includePerformance && allowEmptyPerformance),
            "This MIDI file has no complete, playable notes.");

    if (!unsupportedMixRouting)
    {
        for (auto& lane : lanes)
        {
            const auto channel = static_cast<int>(lane.getProperty("channel", 0));
            const auto& mix = channelMix[static_cast<size_t>(channel - 1)];
            if (mix.lanes != 1) continue;
            const bool volume = mix.volume.appliesBefore(mix.firstNote);
            const bool pan = mix.pan.appliesBefore(mix.firstNote);
            if (!volume && !pan) continue;
            lane.getDynamicObject()->setProperty("initialMix", object({
                {"volume", volume ? mix.volume.value : -1},
                {"pan", pan ? mix.pan.value : -1},
                {"events", (volume ? mix.volume.count : 0) + (pan ? mix.pan.count : 0)},
            }));
        }
    }

    int previousTick = 0;
    int tempo = 500000;
    double duration = 0;
    for (const auto& [tick, nextTempo] : tempos)
    {
        duration += (tick - previousTick) * (tempo / 1000000.0 / ppq);
        previousTick = tick;
        tempo = nextTempo;
    }
    duration += (lastTick - previousTick) * (tempo / 1000000.0 / ppq);
    const auto initialMeter = meters.count(0) != 0 ? meters.at(0) : std::make_pair(4, 4);
    auto result = object({
        {"ppq", static_cast<int>(ppq)}, {"parts", juce::var(lanes)},
        {"duration", duration}, {"tempo", 60000000.0 / (tempos.count(0) != 0 ? tempos.at(0) : 500000)},
        {"numerator", initialMeter.first}, {"denominator", initialMeter.second},
        {"mapChanges", conflictingMetadata || (!tempos.empty() && tempos.rbegin()->first > 0)
                                            || (!meters.empty() && meters.rbegin()->first > 0)},
        {"unmatched", unmatched}, {"ignored", ignored},
    });
    if (includePerformance)
        result.getDynamicObject()->setProperty("performance",
            performance.finish(static_cast<int>(format), static_cast<int>(ppq), lastTick,
                               tempos, meters, conflictingMetadata, unmatched));
    return result;
}

inline juce::MemoryBlock encode(const void* bytes, size_t size)
{
    require(size <= maxBytes);
    const auto data = juce::JSON::parse(juce::String::fromUTF8(
        static_cast<const char*>(bytes), static_cast<int>(size)));
    const int ppq = data.getProperty("ppq", 0);
    const int tempo = data.getProperty("tempo", 0);
    const int numerator = data.getProperty("numerator", 0);
    const int denominator = data.getProperty("denominator", 0);
    const auto tracks = data.getProperty("tracks", {});
    require(ppq > 0 && ppq <= 32767 && tempo > 0 && tempo <= 0xffffff);
    require(numerator > 0 && numerator <= 255 && denominator > 0 &&
            denominator <= 128 && (denominator & (denominator - 1)) == 0);
    require(tracks.isArray() && tracks.size() > 0 && tracks.size() <= maxTracks);

    juce::MidiFile file;
    file.setTicksPerQuarterNote(ppq);
    juce::MidiMessageSequence conductor;
    conductor.addEvent(juce::MidiMessage::tempoMetaEvent(tempo));
    conductor.addEvent(juce::MidiMessage::timeSignatureMetaEvent(numerator, denominator));
    file.addTrack(conductor);
    int totalNotes = 0;
    for (int i = 0; i < tracks.size(); ++i)
    {
        const auto lane = tracks[i];
        const auto notes = lane.getProperty("notes", {});
        const int end = lane.getProperty("end", 0);
        require(notes.isArray() && notes.size() > 0 && end >= 0 && end <= maxTick);
        totalNotes += notes.size();
        require(totalNotes <= maxNotes);
        struct Edge { int tick, order; juce::MidiMessage message; };
        std::vector<Edge> edges;
        edges.reserve(static_cast<size_t>(notes.size()) * 3);
        std::map<int, int> programs;
        std::map<int, int> programTicks;
        std::map<std::pair<int, int>, int> previousEnds;
        for (int j = 0; j < notes.size(); ++j)
        {
            const auto note = notes[j]; // Sorted by start, then end.
            require(note.isArray() && note.size() == 6);
            const int pitch = note[0], start = note[1], stop = note[2];
            const int velocity = note[3], channel = note[4], program = note[5];
            require(pitch >= 0 && pitch < 128 && start >= 0 && stop > start && stop <= end);
            require(velocity > 0 && velocity < 128 && channel >= 1 && channel <= 16);
            require(program >= -1 && program < 128);
            const auto key = std::make_pair(channel, pitch);
            require(previousEnds[key] <= stop,
                    "Nested notes of the same pitch and MIDI channel cannot be exported faithfully.");
            previousEnds[key] = stop;
            if (program >= 0 &&
                (programs.count(channel) == 0 || programs[channel] != program))
            {
                require(programTicks.count(channel) == 0 || programTicks[channel] != start,
                        "Simultaneous program changes on the same MIDI channel cannot be exported faithfully.");
                programTicks[channel] = start;
                programs[channel] = program;
                edges.push_back({start, 1, juce::MidiMessage::programChange(channel, program)});
            }
            edges.push_back({start, 2, juce::MidiMessage::noteOn(channel, pitch, static_cast<uint8_t>(velocity))});
            edges.push_back({stop, 0, juce::MidiMessage::noteOff(channel, pitch)});
        }
        std::stable_sort(edges.begin(), edges.end(), [](const Edge& a, const Edge& b) {
            return std::tie(a.tick, a.order) < std::tie(b.tick, b.order);
        });
        juce::MidiMessageSequence sequence;
        sequence.addEvent(juce::MidiMessage::textMetaEvent(3, lane.getProperty("name", "MIDI").toString()));
        for (const auto& edge : edges)
        {
            // addEvent searches from the end; append equal-tick events in wire order.
            auto message = edge.message;
            message.setTimeStamp(edge.tick);
            sequence.addEvent(message);
        }
        auto endEvent = juce::MidiMessage::endOfTrack();
        endEvent.setTimeStamp(end);
        sequence.addEvent(endEvent);
        file.addTrack(sequence);
    }
    juce::MemoryOutputStream out;
    require(file.writeTo(out, 1), "Mixroom could not encode the MIDI file.");
    return out.getMemoryBlock();
}

inline juce::MemoryBlock process(const void* bytes, size_t size, bool importing,
                                 bool includePerformance = false)
{
    juce::var result;
    try
    {
        if (!importing)
            return encode(bytes, size);
        result = decode(bytes, size, includePerformance);
    }
    catch (const std::exception& error)
    {
        result = object({{"error", juce::String(error.what())}});
    }
    const auto json = juce::JSON::toString(result, true);
    return juce::MemoryBlock(json.toRawUTF8(), json.getNumBytesAsUTF8());
}
} // namespace mixroom::smf
