#pragma once
#include <array>
#include <bitset>

namespace mixroom
{
// A pause can arrive after the callback snapshots transport but before it
// consumes panic. Never reintroduce timeline voices after that full release.
inline bool hostedMidiTimelinePlayingAfterPanic(bool blockPlaying,
                                                bool fullPanicApplied,
                                                bool currentTransportPlaying) noexcept
{
    return blockPlaying && (!fullPanicApplied || currentTransportPlaying);
}

// Emit through the normal audio-thread MIDI processing path. Keep work bounded
// by tracked notes and MIDI keys, with no allocation or plugin reset here.
template <std::size_t NoteCount>
void appendHostedMidiPauseRelease(
    juce::MidiBuffer &midi,
    const std::bitset<NoteCount> &activeNotes,
    const std::array<int, NoteCount> &pitches)
{
    std::bitset<128> released;
    for (std::size_t index = 0; index < NoteCount; ++index)
    {
        if (!activeNotes.test(index)) continue;
        const auto pitch = static_cast<std::size_t>(pitches[index]);
        if (pitch >= released.size() || released.test(pitch)) continue;
        midi.addEvent(juce::MidiMessage::noteOff(1, static_cast<int>(pitch)), 0);
        released.set(pitch);
    }
    for (int channel = 1; channel <= 16; ++channel)
    {
        midi.addEvent(juce::MidiMessage::controllerEvent(channel, 64, 0), 0);
        midi.addEvent(juce::MidiMessage::controllerEvent(channel, 66, 0), 0);
        midi.addEvent(juce::MidiMessage::allNotesOff(channel), 0);
        midi.addEvent(juce::MidiMessage::allSoundOff(channel), 0);
    }
}
} // namespace mixroom
