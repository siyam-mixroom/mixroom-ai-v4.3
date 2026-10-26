#pragma once
#include <cstdint>
#include <mutex>

// Immutable values copied by the native device owner before worker-side I/O.
// A worker must never dereference an AudioIODevice to prepare a WAV writer.
struct PreparedRecordingFileConfiguration final
{
    juce::String token;
    std::uint64_t deviceEpoch = 0;
    double sampleRate = 0.0, latencyMs = 0.0;
    int channelStart = 0, channelCount = 0;
};

// Control-thread state. Device callbacks only revoke the epoch; no file work,
// allocation, or locks are performed on an audio callback.
class PreparedRecordingState final
{
public:
    void invalidate() noexcept
    {
        epoch.fetch_add(1, std::memory_order_acq_rel);
        retained.store(false, std::memory_order_release);
    }

    template <typename Device>
    juce::String seal(Device &device, std::int64_t generation,
                      const juce::String &inputId = {}, const juce::String &outputId = {})
    {
        const std::lock_guard<std::recursive_mutex> lock(controlMutex);
        token = juce::Uuid().toString();
        routeGeneration = generation;
        preparedEpoch = epoch.load(std::memory_order_acquire);
        inputIdentity = inputId.isNotEmpty() ? inputId : device.getName();
        outputIdentity = outputId.isNotEmpty() ? outputId : device.getName();
        input = device.getName();
        type = device.getTypeName();
        sampleRate = device.getCurrentSampleRate();
        frames = device.getCurrentBufferSizeSamples();
        inputs = device.getActiveInputChannels();
        outputs = device.getActiveOutputChannels();
        consumed = false;
        everPrepared.store(true, std::memory_order_release);
        retained.store(true, std::memory_order_release);
        return token;
    }

    template <typename Device>
    bool configurationMatches(Device *device) const
    {
        const std::lock_guard<std::recursive_mutex> lock(controlMutex);
        return preparedEpoch == epoch.load(std::memory_order_acquire) && device != nullptr &&
            device->isOpen() && device->getName() == input && device->getTypeName() == type &&
            std::abs(device->getCurrentSampleRate() - sampleRate) < 0.5 &&
            device->getCurrentBufferSizeSamples() == frames &&
            device->getActiveInputChannels() == inputs &&
            device->getActiveOutputChannels() == outputs;
    }

    template <typename Device>
    bool deviceMatches(Device *device) const
    {
        return retained.load(std::memory_order_acquire) && configurationMatches(device);
    }

    // Cross-thread status hint only. Device pointers belong to the routing
    // owner; activation still requires accepts() and its full device check.
    bool hasRetainedProof() const
    {
        const std::lock_guard<std::recursive_mutex> lock(controlMutex);
        return retained.load(std::memory_order_acquire) &&
            preparedEpoch == epoch.load(std::memory_order_acquire);
    }

    bool owns(const juce::String &id) const {
        const std::lock_guard<std::recursive_mutex> lock(controlMutex);
        return id.isNotEmpty() && token == id;
    }
    template <typename Device>
    bool accepts(const juce::String &id, std::int64_t generation,
                 Device *device) const
    {
        const std::lock_guard<std::recursive_mutex> lock(controlMutex);
        return owns(id) && !consumed && generation == routeGeneration && deviceMatches(device);
    }

    std::atomic<std::uint64_t> epoch{0};
    std::atomic<bool> retained{false};
    std::atomic<bool> everPrepared{false};
    void bindEndpoints(const juce::String &inputId, const juce::String &outputId) {
        const std::lock_guard<std::recursive_mutex> lock(controlMutex);
        inputIdentity = inputId;
        outputIdentity = outputId;
    }
    juce::String token, input, type, inputIdentity, outputIdentity, lastTakeId;
    double nativeRequestMs = 0.0;
    std::int64_t routeGeneration = 0;
    std::uint64_t preparedEpoch = 0;
    juce::BigInteger inputs, outputs;
    double sampleRate = 0.0;
    int frames = 0;
    std::atomic<bool> consumed{false};
    mutable std::recursive_mutex controlMutex;
};
