#pragma once

#include <array>
#include <atomic>
#include <cstdint>

// Opt-in foreground QA counters. One device callback writes the profile and
// diagnostics read it without taking an audio-thread lock or retaining blocks.
class RealtimeCallbackProfile
{
public:
    static constexpr int bucketCount = 1024;
    static constexpr double bucketWidthMs = 0.05;

    bool isEnabled() const noexcept { return active.load(std::memory_order_relaxed); }

    void reset(bool enabled) noexcept
    {
        active.store(false, std::memory_order_relaxed);
        for (auto& bucket : buckets)
            bucket.store(0, std::memory_order_relaxed);
        previousStart.store(0, std::memory_order_relaxed);
        gapCount.store(0, std::memory_order_relaxed);
        invalidShapeCount.store(0, std::memory_order_relaxed);
        longestTicks.store(0, std::memory_order_relaxed);
        longestGraphTicks.store(0, std::memory_order_relaxed);
        longestDeadlineTicks.store(0, std::memory_order_relaxed);
        active.store(enabled, std::memory_order_release);
    }

    void record(std::int64_t start, std::int64_t elapsed, std::int64_t graph,
                std::int64_t deadline, std::int64_t tickFrequency) noexcept
    {
        if (!isEnabled() || tickFrequency <= 0 || deadline <= 0)
            return;

        const auto bucket = static_cast<std::int64_t>(
            elapsed * (1000.0 / (bucketWidthMs * tickFrequency)));
        buckets[bucket < bucketCount ? bucket : bucketCount - 1].fetch_add(
            1, std::memory_order_relaxed);
        const auto previous = previousStart.exchange(start, std::memory_order_relaxed);
        if (previous > 0 && start - previous > deadline + deadline / 2)
            gapCount.fetch_add(1, std::memory_order_relaxed);

        if (elapsed > longestTicks.load(std::memory_order_relaxed))
        {
            longestGraphTicks.store(graph, std::memory_order_relaxed);
            longestDeadlineTicks.store(deadline, std::memory_order_relaxed);
            longestTicks.store(elapsed, std::memory_order_release);
        }
    }

    void recordInvalidShape() noexcept
    {
        if (isEnabled())
            invalidShapeCount.fetch_add(1, std::memory_order_relaxed);
    }

    std::array<std::atomic<std::uint64_t>, bucketCount> buckets{};
    std::atomic<std::uint64_t> gapCount{0};
    std::atomic<std::uint64_t> invalidShapeCount{0};
    std::atomic<std::int64_t> longestTicks{0};
    std::atomic<std::int64_t> longestGraphTicks{0};
    std::atomic<std::int64_t> longestDeadlineTicks{0};

private:
    std::atomic<bool> active{false};
    std::atomic<std::int64_t> previousStart{0};
};
