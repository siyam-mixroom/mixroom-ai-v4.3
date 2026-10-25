#include "../../ios/Classes/JuceEngine.h"
#include <iostream>
#include <stdexcept>
#include <thread>

// Only the device is simulated. This runs the linked production JuceEngine,
// its route reopen, project processors, transport, callbacks, and WAV exporter.
static void require(bool value, const char* message)
{
    if (!value) throw std::runtime_error(message);
}

class TestDevice final : public juce::AudioIODevice
{
public:
    explicit TestDevice(const juce::String& name) : AudioIODevice(name, "PRO167Test") {}
    ~TestDevice() override { close(); }
    juce::StringArray getOutputChannelNames() override { return {"L", "R"}; }
    juce::StringArray getInputChannelNames() override { return {}; }
    juce::Array<double> getAvailableSampleRates() override { return {44100, 48000}; }
    juce::Array<int> getAvailableBufferSizes() override { return {128, 256, 512, 1024}; }
    int getDefaultBufferSize() override { return 512; }
    juce::String open(const juce::BigInteger& inputs, const juce::BigInteger& outputs,
                      double newRate, int newFrames) override
    {
        require(inputs.isZero(), "recovery unexpectedly opened capture");
        if (failNextOpen) { failNextOpen = false; return "injected unavailable device"; }
        rate = newRate; frames = newFrames; outputChannels = outputs; opened = true;
        return {};
    }
    void close() override { stop(); opened = false; }
    bool isOpen() override { return opened; }
    void start(juce::AudioIODeviceCallback* value) override
    {
        stop(); callback = value;
        if (callback) callback->audioDeviceAboutToStart(this);
    }
    void stop() override
    {
        auto* previous = callback; callback = nullptr;
        if (previous) previous->audioDeviceStopped();
    }
    bool isPlaying() override { return callback != nullptr; }
    juce::String getLastError() override { return {}; }
    int getCurrentBufferSizeSamples() override { return frames; }
    double getCurrentSampleRate() override { return rate; }
    int getCurrentBitDepth() override { return 32; }
    juce::BigInteger getActiveOutputChannels() const override { return outputChannels; }
    juce::BigInteger getActiveInputChannels() const override { return {}; }
    int getOutputLatencyInSamples() override { return 0; }
    int getInputLatencyInSamples() override { return 0; }
    double render(int blocks)
    {
        require(opened && callback, "render without a running device callback");
        juce::AudioBuffer<float> output(2, frames);
        double energy = 0;
        for (int block = 0; block < blocks; ++block)
        {
            output.clear();
            callback->audioDeviceIOCallbackWithContext(nullptr, 0,
                output.getArrayOfWritePointers(), 2, frames, {});
            for (int channel = 0; channel < 2; ++channel)
                for (int sample = 0; sample < frames; ++sample)
                {
                    auto value = output.getSample(channel, sample);
                    require(std::isfinite(value), "non-finite rendered audio");
                    energy += value * value;
                }
        }
        return energy;
    }
    static inline bool failNextOpen = false;
private:
    juce::AudioIODeviceCallback* callback = nullptr;
    juce::BigInteger outputChannels;
    double rate = 48000;
    int frames = 512;
    bool opened = false;
};

class TestDeviceType final : public juce::AudioIODeviceType
{
public:
    TestDeviceType() : AudioIODeviceType("PRO167Test") {}
    void scanForDevices() override {}
    juce::StringArray getDeviceNames(bool input) const override
    {
        return input ? juce::StringArray{} : juce::StringArray{"Speaker", "Bluetooth", "Wired"};
    }
    int getDefaultDeviceIndex(bool) const override { return 0; }
    int getIndexOfDevice(juce::AudioIODevice* device, bool input) const override
    { return input || !device ? -1 : getDeviceNames(false).indexOf(device->getName()); }
    bool hasSeparateInputsAndOutputs() const override { return true; }
    juce::AudioIODevice* createDevice(const juce::String& name, const juce::String& input) override
    {
        require(input.isEmpty(), "unexpected input device");
        return getDeviceNames(false).contains(name) ? new TestDevice(name) : nullptr;
    }
};

static juce::String projectState(JuceEngine& engine)
{
    juce::String result;
    for (const auto& row : engine.getRows())
    {
        auto object = std::make_unique<juce::DynamicObject>();
        object->getProperties() = row;
        result += juce::JSON::toString(juce::var(object.release())) + "\n";
    }
    for (const auto& clip : engine.clips)
    {
        if (!clip.alive) continue;
        result += juce::String(clip.clipId) + ":" + juce::String(clip.rowId) + ":" +
            juce::String(clip.startSec, 8) + ":" + juce::String(clip.lengthSec, 8) + ":" +
            clip.sourceFilePath + ":" + clip.midiInstrumentId + ":" + clip.midiInstrumentName + ":" +
            juce::String(clip.gainUi) + ":" + juce::String(clip.panNormalized) + "\n";
        for (const auto& note : clip.midiNotes)
            result += note.noteId + ":" + juce::String(note.pitch) + ":" +
                juce::String(note.startBeat, 8) + ":" + juce::String(note.lengthBeats, 8) + ":" +
                juce::String(note.velocity, 8) + "\n";
    }
    for (size_t rowIndex = 0; rowIndex < engine.rows.size(); ++rowIndex)
    {
        const auto& row = engine.rows[rowIndex];
        result += juce::String(row.gainUi) + ":" + juce::String(row.panUi) + ":" +
            juce::String(int(row.muted));
        result += engine.getTrackEffectInstanceIdsForRow(int(rowIndex)).joinIntoString(",");
        for (int i = 0; i < row.fxChain.size(); ++i)
            result += engine.getTrackEffectStateBase64(int(rowIndex), i);
        for (const auto& point : row.gainAutomationPoints)
            result += juce::String(point.timeMs) + ":" + juce::String(point.value);
    }
    result += engine.getMasterEffectInstanceIds().joinIntoString(",");
    for (int i = 0; i < engine.getMasterEffectInstanceIds().size(); ++i)
        result += engine.getMasterEffectStateBase64(i);
    result += juce::String(engine.loopStartSecAtomic.load()) + ":" +
        juce::String(engine.loopEndSecAtomic.load()) + ":" +
        juce::String(int(engine.loopEnabledAtomic.load()));
    return result;
}

static void configureTestEngine(JuceEngine& engine)
{
    // Test-only access (-fno-access-control) supplies an already-created
    // graph, avoiding plugin scanning and all real hardware during setup.
    auto& manager = engine.deviceManager;
    while (!manager.getAvailableDeviceTypes().isEmpty())
        manager.removeAudioDeviceType(manager.getAvailableDeviceTypes()[0]);
    manager.addAudioDeviceType(std::make_unique<TestDeviceType>());
    manager.setCurrentAudioDeviceType("PRO167Test", false);
    engine.audioRouteImplementation = JuceEngine::AudioRouteImplementation::v2Playback;
    if (!engine.formatsRegistered)
    {
        engine.formatManager.registerBasicFormats();
        engine.formatsRegistered = true;
    }
    engine.pluginsScanned = true;
    engine.audioPlayer.setProcessor(&engine.graph);
    engine.metronomeCallback = std::make_unique<MetronomeAudioCallback>(engine.audioPlayer, engine);
    using IO = juce::AudioProcessorGraph::AudioGraphIOProcessor;
    engine.inputNode = engine.graph.addNode(std::make_unique<IO>(IO::audioInputNode));
    engine.outputNode = engine.graph.addNode(std::make_unique<IO>(IO::audioOutputNode));
    require(engine.addRow("Unsaved audio", 0, 10) == 10, "create audio row");
    require(engine.addRow("Unsaved MIDI", 0, 20) == 20, "create MIDI row");
    engine.ensureBusGraphInitialised();
    engine.engineInitialized = true;
    engine.v2PlaybackCallbackDetached = true;
    require(engine.reconfigureMacPlaybackRouteV2("Speaker", 48000, 512), "initial simulated device");
}

int main(int argc, char** argv)
{
    try
    {
        require(argc == 2, "temporary fixture directory required");
        juce::ScopedJuceInitialiser_GUI initialiser;
        auto cleanup = [](JuceEngine* value) { value->shutdownEngine(); delete value; };
        std::unique_ptr<JuceEngine, decltype(cleanup)> owner(new JuceEngine(), cleanup);
        auto& engine = *owner;
        configureTestEngine(engine);
        auto& manager = engine.deviceManager;

        // A route/worker operation can hold the engine lock while awaiting
        // message-thread work. Deferred cleanup must yield instead of waiting.
        juce::WaitableEvent workerHasLock, cleanupReturned;
        bool yieldedWhileBusy = false;
        std::thread busyWorker([&]
        {
            const std::lock_guard<std::recursive_mutex> lock(engine.graphRenderMutex);
            workerHasLock.signal();
            yieldedWhileBusy = cleanupReturned.wait(2000);
        });
        workerHasLock.wait();
        engine.timerCallback();
        cleanupReturned.signal();
        busyWorker.join();
        require(yieldedWhileBusy, "cleanup blocked the message thread on a busy engine");

        const juce::File directory(argv[1]);
        auto tone = directory.getChildFile("tone.wav");
        juce::WavAudioFormat wav;
        auto stream = tone.createOutputStream();
        std::unique_ptr<juce::AudioFormatWriter> writer(wav.createWriterFor(stream.release(), 48000, 2, 24, {}, 0));
        require(writer != nullptr, "fixture WAV writer");
        juce::AudioBuffer<float> source(2, 96000);
        for (int channel = 0; channel < 2; ++channel)
            for (int sample = 0; sample < source.getNumSamples(); ++sample)
                source.setSample(channel, sample, float(0.1 * std::sin(sample * 0.07)));
        require(writer->writeFromAudioSampleBuffer(source, 0, source.getNumSamples()), "fixture WAV samples");
        writer.reset();
        require(engine.loadClip(101, 10, tone, 0, 2), "load audio clip");
        juce::Array<TimelineMidiNote> notes;
        // Preserve the existing MIDI contract: seeking inside a held note
        // does not retrigger it. Include upcoming notes throughout the clip.
        for (int i = 0; i < 32; ++i)
        {
            TimelineMidiNote note;
            note.noteId = "retained-" + juce::String(i);
            note.startBeat = (i + 1) * 0.1;
            note.lengthBeats = 0.05;
            notes.add(note);
        }
        require(engine.loadMidiClip(202, 20, "mixroom.basic_synth", "Synth", notes,
                    {}, 120, 0, 2), "load MIDI instrument");
        require(engine.insertTrackEffect(0, "Gain"), "row effect");
        require(engine.insertMasterEffect("Gain"), "master effect");
        engine.setRowGainAutomationPoints(0, {{0, 0.75f}, {2000, 0.75f}});
        engine.setLoopRegion(true, 0, 2);
        engine.setTransportSeconds(0.25);
        // Production graph edits commit through JUCE's message queue.
        juce::MessageManager::getInstance()->runDispatchLoopUntil(20);
        const auto baseline = projectState(engine);
        std::vector<std::pair<unsigned, juce::AudioProcessor*>> nodes;
        for (auto* node : engine.graph.getNodes())
            nodes.emplace_back(node->nodeID.uid, node->getProcessor());
        std::vector<std::pair<int, juce::AudioProcessor*>> clipProcessors;
        for (const auto& clip : engine.clips)
            if (clip.alive) clipProcessors.emplace_back(clip.clipId, clip.playerProcessor.get());

        double minimumAudioEnergy = std::numeric_limits<double>::max();
        double minimumMidiEnergy = std::numeric_limits<double>::max();
        int failedOpens = 0;
        for (int cycle = 0; cycle < 20; ++cycle)
        {
            require(engine.play(), "Play before suspension");
            auto* device = dynamic_cast<TestDevice*>(manager.getCurrentAudioDevice());
            require(device && device->render(8) > 0, "audio before suspension");
            engine.pausePlaybackForRouteChangeV2();
            const auto playhead = engine.getTransportSeconds();
            engine.quiescePlaybackRouteV2(true);
            require(!engine.isPlayingAtomic.load(), "suspension did not pause");
            require(engine.getTransportSeconds() == playhead, "suspension moved playhead");
            require(projectState(engine) == baseline, "suspension changed project");
            if (cycle % 4 == 0)
            {
                TestDevice::failNextOpen = true;
                require(!engine.reconfigureMacPlaybackRouteV2("Speaker", 48000, 512), "failed open accepted");
                ++failedOpens;
                require(!engine.play(), "Play accepted an unavailable device");
                require(projectState(engine) == baseline, "failed open changed project");
            }
            const char* route = cycle % 3 == 0 ? "Speaker" : cycle % 3 == 1 ? "Bluetooth" : "Wired";
            const double rate = cycle % 2 == 0 ? 44100 : 48000;
            const int frames = cycle % 2 == 0 ? 256 : 1024;
            engine.beginMacOutputCallbackProofV2();
            require(engine.reconfigureMacPlaybackRouteV2(route, rate, frames), "device reopen");
            juce::MessageManager::getInstance()->runDispatchLoopUntil(10);
            device = dynamic_cast<TestDevice*>(manager.getCurrentAudioDevice());
            require(device != nullptr, "real device was opened");
            device->render(1);
            require(engine.waitForMacOutputCallbackProofV2(10), "fresh callback proof");
            require(engine.getMacOutputCallbackProofCountV2() > 0, "no callback progress");
            require(!engine.isPlayingAtomic.load(), "reopen resumed automatically");
            require(engine.getTransportSeconds() == playhead, "reopen moved playhead");
            require(projectState(engine) == baseline, "reopen changed project");
            for (auto [id, processor] : nodes)
                require(engine.graph.getNodeForId(juce::AudioProcessorGraph::NodeID(id))->getProcessor() == processor,
                        "recovery replaced a project processor/native ID");
            for (auto [id, processor] : clipProcessors)
                require(engine.clips[size_t(id)].alive && engine.clips[size_t(id)].playerProcessor.get() == processor,
                        "recovery replaced an audio/MIDI clip processor");
            require(engine.play(), "first Play after recovery");
            require(device->render(12) > 0, "no rendered audio after recovery");
            // Check each source independently; the audio clip must not hide a
            // silent MIDI instrument (or the reverse) in a mixed energy check.
            engine.muteRow(0, true);
            engine.setTransportSeconds(0.25);
            const auto midiEnergy = device->render(12);
            require(midiEnergy > 0, "MIDI instrument silent after recovery");
            minimumMidiEnergy = std::min(minimumMidiEnergy, midiEnergy);
            engine.muteRow(0, false);
            engine.muteRow(1, true);
            engine.setTransportSeconds(0.25);
            const auto audioEnergy = device->render(12);
            require(audioEnergy > 0, "audio clip silent after recovery");
            minimumAudioEnergy = std::min(minimumAudioEnergy, audioEnergy);
            engine.muteRow(1, false);
            engine.pause();
            engine.setTransportSeconds(0.25);
        }
        auto exported = directory.getChildFile("recovered.wav");
        require(engine.exportMix(exported).isNotEmpty(), "export after recovery failed");
        std::unique_ptr<juce::AudioFormatReader> reader(engine.formatManager.createReaderFor(exported));
        require(reader && reader->lengthInSamples > 0, "export not readable");
        juce::AudioBuffer<float> rendered(2, int(reader->lengthInSamples));
        require(reader->read(&rendered, 0, rendered.getNumSamples(), 0, true, true), "export samples");
        require(rendered.getMagnitude(0, rendered.getNumSamples()) > 0, "export silent");
        // Closing the editor must release buffers while Projects is idle:
        // no extra callback, edit, or explicit retirement drain after shutdown.
        const auto replacement = directory.getChildFile("replacement.wav");
        require(tone.copyFileTo(replacement), "replacement WAV fixture");
        for (int cycle = 0; cycle < 20; ++cycle)
        {
            if (cycle > 0)
            {
                configureTestEngine(engine);
                require(engine.loadClip(101, 10, tone, 0, 2), "reopen audio clip");
                require(engine.loadMidiClip(202, 20, "mixroom.basic_synth", "Synth", notes,
                            {}, 120, 0, 2), "reopen MIDI clip");
                juce::MessageManager::getInstance()->runDispatchLoopUntil(20);
                engine.setTransportSeconds(0.25);
                require(engine.play(), "Play after project reopen");
                auto* device = dynamic_cast<TestDevice*>(manager.getCurrentAudioDevice());
                require(device && device->render(8) > 0, "audio after project reopen");
            }
            std::weak_ptr<DecodedClipAudioAsset> original = engine.prepareClipAudioAsset(tone);
            std::weak_ptr<juce::AudioProcessor> midi = engine.clips[202].playerProcessor;
            require(engine.loadClip(101, 10, replacement, 0, 2), "replace clip");
            require(!original.expired(), "replacement freed audio before render grace");
            auto* device = dynamic_cast<TestDevice*>(manager.getCurrentAudioDevice());
            require(device != nullptr, "simulated device for render grace");
            if (cycle == 0)
            {
                juce::MessageManager::getInstance()->runDispatchLoopUntil(300);
                require(!original.expired(), "timer freed replacement without render grace");
                device->render(8);
                juce::MessageManager::getInstance()->runDispatchLoopUntil(300);
                require(!original.expired(), "timer freed snapshot before 16 render generations");
            }
            device->render(32);
            juce::MessageManager::getInstance()->runDispatchLoopUntil(350);
            require(original.expired(), "replacement retained audio after render grace");

            std::weak_ptr<DecodedClipAudioAsset> deleted = engine.prepareClipAudioAsset(replacement);
            require(engine.unloadClip(101), "delete clip before shutdown");
            require(!deleted.expired(), "delete freed audio before render grace");
            require(engine.loadClip(102, 10, tone, 0, 2), "active audio before shutdown");
            require(engine.loadClip(103, 10, tone, 0, 2), "shared audio before shutdown");
            std::weak_ptr<DecodedClipAudioAsset> active = engine.prepareClipAudioAsset(tone);
            device->render(32);
            juce::MessageManager::getInstance()->runDispatchLoopUntil(350);
            require(deleted.expired(), "idle editor retained deleted decoded audio");
            require(!active.expired(), "idle cleanup released shared active audio");
            require(!engine.isTimerRunning(), "idle cleanup did not stop after draining");
            require(replacement.existsAsFile(), "delete removed undo source file");
            // Undo reloads the source after its old decoded buffer has expired.
            require(engine.loadClip(104, 10, replacement, 0.125, 1.5, 0.25), "undo reload");
            engine.muteRow(1, true);
            engine.muteClip(102, true);
            engine.muteClip(103, true);
            engine.setTransportSeconds(0.25);
            require(engine.play() && device->render(8) > 0, "undo playback silent");
            require(engine.clips[104].sourceFilePath == replacement.getFullPathName() &&
                    engine.clips[104].startSec == 0.125 &&
                    engine.clips[104].lengthSec == 1.5 &&
                    engine.clips[104].inFileOffsetSec == 0.25, "undo clip placement/trim changed");
            engine.muteRow(1, false);
            engine.muteClip(102, false);
            engine.muteClip(103, false);
            deleted = engine.prepareClipAudioAsset(replacement);
            require(engine.unloadClip(104), "redo deletion after reload");
            require(!deleted.expired(), "redo freed audio before render grace");
            std::weak_ptr<JuceEngine::StereoMeterState> rowMeter = engine.rows.front().meter;
            juce::NamedValueSet group;
            group.set("id", "memory-group");
            group.set("rowIds", juce::var(juce::Array<juce::var>{10, 20}));
            group.set("gain", 1.0f);
            group.set("pan", 0.5f);
            engine.configureTrackGroups({group});
            std::weak_ptr<JuceEngine::StereoMeterState> groupMeter = engine.trackGroups.front().meter;
            juce::MessageManager::getInstance()->runDispatchLoopUntil(20);
            engine.setTransportSeconds(0.25);
            require(engine.play() && device->render(8) > 0, "grouped playback before shutdown");
            if (cycle % 2 == 1) engine.quiescePlaybackRouteV2(true);
            engine.shutdownEngine();
            require(active.expired(), "shutdown retained active decoded audio");
            require(deleted.expired(), "shutdown retained deleted decoded audio");
            require(midi.expired(), "shutdown retained MIDI processor");
            require(groupMeter.expired(), "shutdown retained group processor");
            require(rowMeter.expired(), "shutdown retained row processor through automation");
            require(!engine.isTimerRunning(), "shutdown left cleanup timer running");
            require(engine.clips.empty(), "shutdown retained clips");
            require(engine.retiredLiveClipProcessors.empty(), "shutdown retained retired processors");
            require(engine.retiredRoutedClipScheduleSnapshots.empty(), "shutdown retained schedules");
            require(engine.retiredRoutedClipItemSnapshots.empty(), "shutdown retained item snapshots");
            engine.shutdownEngine(); // Idempotent, without reopening the device.
        }
        auto facts = std::make_unique<juce::DynamicObject>();
        facts->setProperty("cycles", 20);
        facts->setProperty("shutdownMemoryCycles", 20);
        facts->setProperty("idleDeleteUndoCycles", 20);
        facts->setProperty("cleanupYieldsWhileBusy", yieldedWhileBusy);
        facts->setProperty("injectedFailedOpens", failedOpens);
        facts->setProperty("retainedGraphNodes", int(nodes.size()));
        facts->setProperty("minimumAudioOnlyEnergy", minimumAudioEnergy);
        facts->setProperty("minimumMidiOnlyEnergy", minimumMidiEnergy);
        facts->setProperty("exportFrames", reader->lengthInSamples);
        facts->setProperty("exportPeak", rendered.getMagnitude(0, rendered.getNumSamples()));
        std::cout << "PRO167_RESULT " << juce::JSON::toString(juce::var(facts.release()), true) << '\n';
        std::cout << "PASS: 20 device reopen cycles, transient open failures, preserved audio/MIDI/FX/automation/IDs/loop/playhead, fresh callbacks, first Play, nonzero realtime and exported samples; 20 project shutdown/reopen cycles release active/deleted audio and MIDI\n";
        return 0;
    }
    catch (const std::exception& error)
    {
        std::cerr << "FAIL: " << error.what() << '\n';
        return 1;
    }
}
