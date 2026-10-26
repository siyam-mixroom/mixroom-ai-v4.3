// Included by the Apple/Windows and Android engines after their definitions.
PreparedRecordingFileConfiguration JuceEngine::snapshotPreparedRecordingFile(int start, int count)
{
    // Device getters belong to the native routing owner, never a file worker.
    PreparedRecordingFileConfiguration configuration;
    auto *device = deviceManager.getCurrentAudioDevice();
    const std::lock_guard<std::recursive_mutex> lock(preparedRecordingState.controlMutex);
    if (!engineInitialized || wavCapture.isActive() || wavCapture.isPrepared() ||
        device == nullptr || !preparedRecordingState.deviceMatches(device) ||
        start < 0 || (count != 1 && count != 2) ||
        device->getActiveInputChannels().countNumberOfSetBits() < count ||
        start > device->getActiveInputChannels().countNumberOfSetBits() - count ||
        start + count != desiredInputOpenChannels.load(std::memory_order_relaxed) ||
        device->getActiveOutputChannels().isZero())
        return configuration;
    configuration.token = preparedRecordingState.token;
    configuration.deviceEpoch = preparedRecordingState.preparedEpoch;
    configuration.sampleRate = device->getCurrentSampleRate();
    configuration.channelStart = start;
    configuration.channelCount = count;
    configuration.latencyMs = recordingRoundTripLatencyMs(
        device->getInputLatencyInSamples(), device->getOutputLatencyInSamples(), configuration.sampleRate);
    // This is only a candidate while its first-callback/file work is pending.
    preparedRecordingState.retained.store(false, std::memory_order_release);
    return configuration;
}

bool JuceEngine::prepareRecordingFile(const juce::File &file,
                                    const PreparedRecordingFileConfiguration &configuration)
{
    // This method uses only copied values and atomics. Device replacement may
    // proceed during file/thread/FIFO creation; sealing rechecks it afterwards.
    if (configuration.token.isEmpty() ||
        configuration.deviceEpoch != preparedRecordingState.epoch.load(std::memory_order_acquire) ||
        !preparedRecordingState.owns(configuration.token) ||
        !wavCapture.prepare(file, configuration.sampleRate, configuration.channelCount,
                            configuration.channelStart, configuration.latencyMs))
        return false;
    recordingLatencyMs.store(configuration.latencyMs, std::memory_order_relaxed);
    return true;
}

juce::NamedValueSet JuceEngine::sealPreparedRecording(const PreparedRecordingFileConfiguration &configuration)
{
    const std::lock_guard<std::recursive_mutex> lock(preparedRecordingState.controlMutex);
    if (!preparedRecordingState.owns(configuration.token) ||
        configuration.deviceEpoch != preparedRecordingState.epoch.load(std::memory_order_acquire) ||
        !preparedRecordingState.configurationMatches(deviceManager.getCurrentAudioDevice()))
        return {};
    preparedRecordingState.retained.store(true, std::memory_order_release);
    return sealPreparedRecording((std::int64_t)configuration.deviceEpoch);
}

juce::NamedValueSet JuceEngine::sealPreparedRecording(std::int64_t generation)
{
    juce::NamedValueSet facts;
    auto *device = deviceManager.getCurrentAudioDevice();
    if (!wavCapture.isPrepared() || device == nullptr ||
        !preparedRecordingState.deviceMatches(device) || !device->isOpen() ||
        (device->getActiveInputChannels().countNumberOfSetBits() > 0 &&
         std::abs(device->getCurrentSampleRate() - wavCapture.getActualSampleRate()) >= 0.5))
        return facts;
    facts.set("token", preparedRecordingState.seal(*device, generation,
        preparedRecordingState.inputIdentity, preparedRecordingState.outputIdentity));
    facts.set("generation", (juce::int64)generation);
    facts.set("sampleRate", wavCapture.getActualSampleRate());
#if JUCE_MAC && !JUCE_IOS
    facts.set("bufferFrames", independentInputCaptureMode.load(std::memory_order_acquire)
        ? independentCaptureBufferFrames.load(std::memory_order_relaxed) : device->getCurrentBufferSizeSamples());
#else
    facts.set("bufferFrames", device->getCurrentBufferSizeSamples());
#endif
    facts.set("channelCount", wavCapture.getCaptureChannelCount());
    facts.set("success", true);
    return facts;
}

bool JuceEngine::activatePreparedRecording(const juce::String &token,
                                          std::int64_t generation,
                                          const juce::String &takeId,
                                          int transportMode,
                                          double positionSeconds)
{
    const double requestMs = juce::Time::getMillisecondCounterHiRes();
    if (takeId.isEmpty() || !std::isfinite(positionSeconds) ||
        transportMode < 0 || transportMode > 2 ||
        !preparedRecordingState.accepts(token, generation, deviceManager.getCurrentAudioDevice()) ||
        !wavCapture.isPrepared())
        return false;
    {
        const std::lock_guard<std::recursive_mutex> lock(preparedRecordingState.controlMutex);
        preparedRecordingState.lastTakeId = takeId;
        preparedRecordingState.nativeRequestMs = requestMs;
    }
    // 0: punch in, 1: start at the paused playhead, 2: intentional loop restart.
    if (transportMode != 0)
    {
        setTransportSeconds(positionSeconds);
        setMetronomeTransportMs(positionSeconds * 1000.0);
    }
#if JUCE_MAC && !JUCE_IOS
    // Exclude a timestamp published before this take's intentional seek.
    // Punch-in can immediately use the already-playing output clock.
    if (independentInputCaptureMode.load(std::memory_order_acquire))
    {
        independentCaptureClockGeneration.store(transportMode == 0 ? 0 : recordingTimelineClock.generation(), std::memory_order_relaxed);
        independentFirstInputHostTimeNs.store(0, std::memory_order_relaxed);
        independentPreparedCapture.store(true, std::memory_order_release);
    }
#endif
    if (!wavCapture.activate()) return false;
    preparedRecordingState.consumed = true;
    if (!preparedRecordingState.deviceMatches(deviceManager.getCurrentAudioDevice())) {
        wavCapture.rejectActiveTake(); return false;
    }
    if (transportMode != 0)
        play();
    if (!isTransportPlaying() || !preparedRecordingState.deviceMatches(deviceManager.getCurrentAudioDevice()))
    {
        wavCapture.rejectActiveTake();
        return false;
    }
    return true;
}

bool JuceEngine::releasePreparedRecording(const juce::String &token)
{
    if (!preparedRecordingState.owns(token) || wavCapture.isActive()) return false;
    if (wavCapture.isPrepared()) wavCapture.stop(true);
    preparedRecordingState.consumed = true;
    return true;
}

juce::NamedValueSet JuceEngine::getPreparedRecordingTiming() const
{
    juce::NamedValueSet facts;
    const std::lock_guard<std::recursive_mutex> lock(preparedRecordingState.controlMutex);
    facts.set("takeId", preparedRecordingState.lastTakeId);
    facts.set("nativeRequestMs", preparedRecordingState.nativeRequestMs);
    facts.set("deviceEpoch", (juce::int64)preparedRecordingState.epoch.load(std::memory_order_acquire));
    facts.set("activationMs", wavCapture.getActivationTimeMs());
    facts.set("firstAcceptedMs", wavCapture.getFirstAcceptedTimeMs());
    facts.set("acceptedSamples", (juce::int64)wavCapture.getAcceptedSamples());
    return facts;
}

void JuceEngine::retainPreparedInput(std::int64_t generation, const juce::String &inputId, const juce::String &outputId)
{
    if (auto *device = deviceManager.getCurrentAudioDevice())
        preparedRecordingState.seal(*device, generation, inputId, outputId);
}
