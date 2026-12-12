#pragma once

#include "GeneralMidiRuntime.h"
#if JUCE_ANDROID
#include "../android/src/main/cpp/JuceEngine.h"
#else
#include "../ios/Classes/JuceEngine.h"
#endif

namespace mixroom::midi
{
class GeneralMidiClipProcessor final : public juce::AudioProcessor, public TimelineClipProcessorBase
{
public:
    GeneralMidiClipProcessor(const ClipSchedulePtr& schedule,
                            std::atomic<double>* transport,
                            std::atomic<double>* rate,
                            std::atomic<bool>* playing)
        : AudioProcessor(BusesProperties().withOutput("Output", juce::AudioChannelSet::stereo(), true)),
          player(schedule), blockStart(transport), sampleRate(rate), isPlaying(playing) {}

    void setTimeline(double start, double duration, double trim) override
    {
        clipStart.store(start, std::memory_order_relaxed);
        length.store(duration, std::memory_order_relaxed);
        inFile.store(trim, std::memory_order_relaxed);
    }

    void setMuted(bool value) override { muted.store(value, std::memory_order_relaxed); }
    void setGainUi(float value) override { gain.store(value, std::memory_order_relaxed); }
    void setExtraGainLinear(float value) override { extraGain.store(value, std::memory_order_relaxed); }
    void setPanNormalized(float value) override { pan.store(value, std::memory_order_relaxed); }

    void setFades(double fadeIn, double fadeOut, int curve) override
    {
        inFade.store(fadeIn, std::memory_order_relaxed);
        outFade.store(fadeOut, std::memory_order_relaxed);
        fadeCurve.store(curve, std::memory_order_relaxed);
    }

    void setPitchSemitones(float) override {} // MIDI pitch edits are defined by the notes.
    void setReversed(bool) override {}
    void setStretchOptions(double ratio, bool) override
    {
        tempoRatio.store(std::clamp(ratio, 0.05, 20.0), std::memory_order_relaxed);
    }

    void prepareToPlay(double rate, int) override { player.setSampleRate(rate); reset(); }
    void releaseResources() override { reset(); }
    void reset() override { player.reset(); player.stopAudition(); wasActive = false; }
    void primeForOfflineRender() override { reset(); }

    void requestLiveMidiPanic(LiveMidiPanicMode mode) noexcept override
    {
        panic.fetch_or(static_cast<std::uint8_t>(mode), std::memory_order_release);
    }

    // Delivered by the graph's existing drained live MIDI queue.
    void liveNote(bool down, int pitch, float velocity) noexcept
    {
        applyPanic();
        player.audition(down, pitch, velocity);
    }

    void processBlock(juce::AudioBuffer<float>& output, juce::MidiBuffer&) override
    {
        output.clear();
        applyPanic();
        const double rate = sampleRate->load(std::memory_order_relaxed);
        player.setSampleRate(rate);
        if (output.getNumChannels() == 0 || rate < 8000 || rate > 384000)
            return;
        if (muted.load(std::memory_order_relaxed))
        {
            reset();
            return;
        }

        const int frames = output.getNumSamples();
        const double block = blockStart->load(std::memory_order_relaxed);
        const double start = clipStart.load(std::memory_order_relaxed);
        const double duration = length.load(std::memory_order_relaxed);
        const auto sampleIndex = [&](double time)
        {
            return static_cast<int>(std::clamp(std::ceil((time - block) * rate - 1e-6),
                                               0.0, static_cast<double>(frames)));
        };
        auto* left = output.getWritePointer(0);
        auto* right = output.getNumChannels() > 1 ? output.getWritePointer(1) : nullptr;
        const int first = sampleIndex(start);
        const int end = sampleIndex(start + duration);
        if (isPlaying->load(std::memory_order_relaxed) && first < end)
        {
            const double ratio = tempoRatio.load(std::memory_order_relaxed);
            const double source = inFile.load(std::memory_order_relaxed)
                + std::max(0.0, block + first / rate - start) * ratio;
            player.render(source, ratio, left + first, right ? right + first : nullptr, end - first);
            applyMixroomClipFades(output, block, rate, start, duration,
                                  inFade.load(std::memory_order_relaxed),
                                  outFade.load(std::memory_order_relaxed),
                                  fadeCurve.load(std::memory_order_relaxed));
            wasActive = true;
        }
        else if (wasActive)
        {
            player.reset();
            wasActive = false;
        }
        player.renderAudition(left, right, frames);
        applyMixroomGainAndPan(output, gain.load(std::memory_order_relaxed),
                              pan.load(std::memory_order_relaxed),
                              extraGain.load(std::memory_order_relaxed));
    }

    const juce::String getName() const override { return "GeneralMidiClipProcessor"; }
    bool acceptsMidi() const override { return false; }
    bool producesMidi() const override { return false; }
    double getTailLengthSeconds() const override { return 0.0; }
    int getNumPrograms() override { return 1; }
    int getCurrentProgram() override { return 0; }
    void setCurrentProgram(int) override {}
    const juce::String getProgramName(int) override { return {}; }
    void changeProgramName(int, const juce::String&) override {}
    void getStateInformation(juce::MemoryBlock&) override {}
    void setStateInformation(const void*, int) override {}
    bool hasEditor() const override { return false; }
    juce::AudioProcessorEditor* createEditor() override { return nullptr; }

private:
    void applyPanic() noexcept
    {
        const auto requested = panic.exchange(0, std::memory_order_acq_rel);
        if (requested == 0) return;
        player.stopAudition();
        if (requested == static_cast<std::uint8_t>(LiveMidiPanicMode::full))
        {
            player.reset();
            wasActive = false;
        }
    }

    ClipSynth player;
    std::atomic<double>* const blockStart;
    std::atomic<double>* const sampleRate;
    std::atomic<bool>* const isPlaying;
    std::atomic<double> clipStart{0}, length{0}, inFile{0}, tempoRatio{1};
    std::atomic<double> inFade{0}, outFade{0};
    std::atomic<float> gain{SimpleGainProcessor::kUiUnity}, extraGain{1}, pan{0};
    std::atomic<int> fadeCurve{0};
    std::atomic<bool> muted{false};
    std::atomic<std::uint8_t> panic{0};
    bool wasActive = false;
};
}
