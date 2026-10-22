#include <juce_audio_basics/juce_audio_basics.h>
#include "../HostedMidiPauseRelease.h"
#include <cstdlib>
#include <iostream>

void check(bool value) { if (!value) std::abort(); }

// Model a synth which ignores channel-mode controllers, reproducing why
// CC123/120 alone cannot guarantee a paused timeline releases its voices.
struct Synth
{
    std::bitset<128> held, sounding;
    bool sustain = true, sostenuto = true;
    void process(const juce::MidiBuffer &midi)
    {
        for (const auto event : midi)
        {
            const auto message = event.getMessage();
            check(event.samplePosition == 0);
            if (message.getChannel() != 1) continue;
            if (message.isNoteOn()) {
                held.set(message.getNoteNumber()); sounding.set(message.getNoteNumber());
            }
            if (message.isNoteOff()) held.reset(message.getNoteNumber());
            if (message.isControllerOfType(64)) sustain = message.getControllerValue() >= 64;
            if (message.isControllerOfType(66)) sostenuto = message.getControllerValue() >= 64;
            if (!sustain && !sostenuto) sounding &= held;
        }
    }
};

int main()
{
    constexpr std::size_t count = 16384;
    std::bitset<count> active;
    std::array<int, count> pitches{};
    Synth synth;
    for (int pitch : {0, 60, 64, 67, 127})
    {
        active.set(pitch); pitches[pitch] = pitch;
        synth.held.set(pitch); synth.sounding.set(pitch);
    }
    // Duplicate timeline notes must not overflow the preallocated buffer.
    active.set(1000); pitches[1000] = 60;
    juce::MidiBuffer midi;
    midi.ensureSize(65536);
    mixroom::appendHostedMidiPauseRelease(midi, active, pitches);
    int noteOffs = 0;
    std::bitset<16> sustainOff, sostenutoOff, notesOff, soundOff;
    for (const auto event : midi)
    {
        const auto message = event.getMessage();
        const auto channel = message.getChannel() - 1;
        if (message.isNoteOff()) ++noteOffs;
        if (message.isControllerOfType(64) && message.getControllerValue() == 0) sustainOff.set(channel);
        if (message.isControllerOfType(66) && message.getControllerValue() == 0) sostenutoOff.set(channel);
        if (message.isAllNotesOff()) notesOff.set(channel);
        if (message.isAllSoundOff()) soundOff.set(channel);
    }
    check(noteOffs == 5 && sustainOff.all() && sostenutoOff.all() && notesOff.all() && soundOff.all());
    synth.process(midi);
    check(synth.held.none() && synth.sounding.none());
    // Repeated pause and a fully occupied timeline remain bounded.
    active.set();
    for (std::size_t index = 0; index < count; ++index) pitches[index] = index % 128;
    midi.clear();
    mixroom::appendHostedMidiPauseRelease(midi, active, pitches);
    check(midi.getNumEvents() == 128 + 16 * 4);
    synth.process(midi);
    check(synth.sounding.none());
    // Reproduce pause between the block transport read and panic consumption.
    // The same shared synth receives both clip sources' release events, then
    // neither stale-playing source may introduce another timeline note-on.
    active.reset();
    active.set(60); pitches[60] = 60;
    synth.held.set(60); synth.sounding.set(60);
    synth.sustain = synth.sostenuto = true;
    midi.clear();
    for (int source = 0; source < 2; ++source)
    {
        mixroom::appendHostedMidiPauseRelease(midi, active, pitches);
        const bool playing = mixroom::hostedMidiTimelinePlayingAfterPanic(
            true, true, false);
        if (playing) midi.addEvent(juce::MidiMessage::noteOn(1, 67, (juce::uint8)100), 1);
    }
    synth.process(midi);
    check(synth.held.none() && synth.sounding.none());
    check(!mixroom::hostedMidiTimelinePlayingAfterPanic(true, true, false));
    check(mixroom::hostedMidiTimelinePlayingAfterPanic(true, false, false));
    check(mixroom::hostedMidiTimelinePlayingAfterPanic(true, true, true));
    check(!mixroom::hostedMidiTimelinePlayingAfterPanic(false, false, true));
    std::cout << "hosted MIDI pause release tests passed\n";
}
