#pragma once

#include <juce_core/juce_core.h>
#include <memory>

namespace mixroom::midi
{
class ClipSchedule;
using ClipSchedulePtr = std::shared_ptr<const ClipSchedule>;
inline constexpr int maxRealtimeClips = 32;

// The caller has verified the bank against the content key. Decoding and
// schedule construction run on a preparation worker.
ClipSchedulePtr prepareClipSchedule(const void* bytes, size_t size,
                                   const juce::File& bank, const juce::String& contentKey);

ClipSchedulePtr prepareRowAudition(const juce::File& verifiedBank, const juce::String& instrumentId);

class ClipSynth
{
public:
    explicit ClipSynth(const ClipSchedulePtr&);
    ~ClipSynth();

    // The owner calls these only from the graph's processing thread or while
    // processing is suspended. Storage is reserved in the constructor.
    void reset() noexcept;
    void setSampleRate(double sampleRate) noexcept;
    void render(double sourceSeconds, double tempoRatio,
                float* left, float* right, int frames) noexcept;
    void audition(bool noteOn, int pitch, float velocity) noexcept;
    void renderAudition(float* left, float* right, int frames) noexcept;
    void stopAudition() noexcept;

private:
    struct Impl;
    std::unique_ptr<Impl> impl;
};
}
