#pragma once
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <limits>

inline bool canCaptureRecordingBlock(bool playing, std::int64_t capturedSamples, bool preparedTake = false) noexcept
{
    return preparedTake || playing || capturedSamples > 0;
}

inline double recordingRoundTripLatencyMs(int inputSamples, int outputSamples,
                                         double sampleRate) noexcept
{
    return std::isfinite(sampleRate) && sampleRate > 0.0
        ? 1000.0 * (double(std::max(0, inputSamples)) + std::max(0, outputSamples)) / sampleRate
        : 0.0;
}

inline bool recordingStreamOverlapsChannels(unsigned streamStartingChannel,
                                            unsigned streamChannelCount,
                                            int selectedStart, int selectedCount) noexcept
{
    if (streamStartingChannel == 0 || streamChannelCount == 0 ||
        selectedStart < 0 || selectedCount <= 0)
        return false;
    const auto streamStart = std::int64_t(streamStartingChannel) - 1;
    return streamStart < std::int64_t(selectedStart) + selectedCount &&
           std::int64_t(selectedStart) < streamStart + streamChannelCount;
}

// CoreAudio input/output host timestamps refer to the hardware sample time.
// Their difference already accounts for I/O buffering and safety offsets.
class RecordingTimelineClock final
{
public:
    void publish(double timelineMs, std::uint64_t hostTimeNs, bool playing) noexcept
    {
        sequence.fetch_add(1, std::memory_order_acq_rel);
        timeline.store(timelineMs, std::memory_order_relaxed);
        hostTime.store(hostTimeNs, std::memory_order_relaxed);
        isPlaying.store(playing, std::memory_order_relaxed);
        sequence.fetch_add(1, std::memory_order_release);
    }

    unsigned generation() const noexcept { return sequence.load(std::memory_order_acquire); }

    double positionAt(std::uint64_t inputHostTimeNs, unsigned afterGeneration = 0) const noexcept
    {
        const auto before = sequence.load(std::memory_order_acquire);
        const auto outputTime = hostTime.load(std::memory_order_relaxed);
        const auto position = timeline.load(std::memory_order_relaxed);
        const auto playing = isPlaying.load(std::memory_order_relaxed);
        std::atomic_thread_fence(std::memory_order_acquire);
        const auto after = sequence.load(std::memory_order_relaxed);
        if ((before & 1) != 0 || before != after || before == afterGeneration || !playing ||
            inputHostTimeNs == 0 || outputTime == 0)
            return std::numeric_limits<double>::quiet_NaN();
        return position + (double(inputHostTimeNs) - double(outputTime)) / 1.0e6;
    }

private:
    std::atomic<unsigned> sequence{0};
    std::atomic<double> timeline{0.0};
    std::atomic<std::uint64_t> hostTime{0};
    std::atomic<bool> isPlaying{false};
};
