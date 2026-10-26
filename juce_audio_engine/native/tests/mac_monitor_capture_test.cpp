#include <juce_audio_formats/juce_audio_formats.h>
#include "../MacIndependentMonitorBuffer.h"
#include "../RealtimeWavCapture.h"
#include "../RecordingTimelineClock.h"
#include "../PreparedRecordingState.h"
#include <thread>
#include <iostream>
#include <stdexcept>

static void require(bool condition, const char* message)
{
    if (!condition) throw std::runtime_error(message);
}

// Exercises the real monitor FIFO and threaded WAV writer using the same
// callback fan-out as AUHAL, without opening a microphone or output device.
static void run(int channels, int blockFrames, const juce::File& directory)
{
    constexpr double rate = 48000;
    MacIndependentMonitorBuffer monitor;
    RealtimeWavCapture capture;
    require(monitor.configure(3, channels, rate, rate, blockFrames, blockFrames), "configure");
    monitor.activate();
    juce::AudioBuffer<float> input(channels, blockFrames), output(2, blockFrames);
    int inputBlock = 0, outputBlock = 0;
    auto sample = [](int block, int channel, int frame) {
        return float(((block * 17 + frame * 3 + channel * 101) % 1000) - 500) / 1024.0f;
    };
    auto push = [&] {
        for (int ch = 0; ch < channels; ++ch)
            for (int n = 0; n < blockFrames; ++n)
                input.setSample(ch, n, sample(inputBlock, ch, n));
        require(monitor.push(input.getArrayOfReadPointers(), channels, blockFrames), "monitor push");
        if (capture.isActive())
            capture.capture(input.getArrayOfReadPointers(), channels, blockFrames);
        ++inputBlock;
    };
    auto read = [&] {
        monitor.read(output);
        for (int ch = 0; ch < channels; ++ch)
            for (int n = 0; n < blockFrames; ++n)
                require(output.getSample(ch, n) == sample(outputBlock, ch, n), "monitor discontinuity");
        if (channels == 1)
            require(output.getMagnitude(1, 0, blockFrames) == 0, "unused channel not silent");
        ++outputBlock;
    };
    // Prime once. No re-prime is allowed at capture boundaries.
    push(); push(); read();
    for (int n = 0; n < 10; ++n) { push(); read(); }
    for (int take = 0; take < 3; ++take)
    {
        auto file = directory.getNonexistentChildFile("pro72-monitor-test", ".wav");
        const int captureFirstBlock = inputBlock;
        require(capture.start(file, rate, channels, 0), "capture start");
        require(!capture.start(file, rate, channels, 0), "double start accepted");
        constexpr int captureBlocks = 64;
        for (int n = 0; n < captureBlocks; ++n) { push(); read(); }
        const bool cancelled = take == 1;
        const auto result = capture.stop(cancelled);
        require(monitor.isActive(), "capture stop disabled monitoring");
        require(result.droppedSamples == 0 && result.invalidBlockCount == 0, "capture lost samples");
        if (cancelled)
            require(!file.existsAsFile(), "cancelled WAV retained");
        else
        {
            require(result.success, "capture stop");
            juce::WavAudioFormat wav;
            std::unique_ptr<juce::AudioFormatReader> reader(wav.createReaderFor(file.createInputStream().release(), true));
            require(reader != nullptr, "read WAV");
            require(reader->lengthInSamples == captureBlocks * blockFrames, "WAV length");
            require(reader->sampleRate == rate && reader->numChannels == (unsigned)channels, "WAV format");
            juce::AudioBuffer<float> recorded(channels, int(reader->lengthInSamples));
            require(reader->read(&recorded, 0, recorded.getNumSamples(), 0, true, true), "WAV samples");
            for (int ch = 0; ch < channels; ++ch)
                for (int n = 0; n < recorded.getNumSamples(); ++n)
                    require(std::abs(recorded.getSample(ch, n) - sample(captureFirstBlock + n / blockFrames, ch, n % blockFrames)) < 0.000001f, "WAV differs from input");
            reader.reset();
            require(file.deleteFile(), "remove WAV");
        }
        for (int n = 0; n < 10; ++n) { push(); read(); }
    }
    // Failed writer creation and recording with monitoring disabled.
    require(!capture.start(directory, rate, channels, 0), "writer accepted directory");
    push(); read();
    const auto facts = monitor.getFacts();
    require((juce::int64)facts["underflowCount"] == 0 && (juce::int64)facts["overflowCount"] == 0, "monitor buffering failed");
    require((int)facts["targetRow"] == 3, "capture retargeted monitoring");
    monitor.disableAndClear();
    auto offFile = directory.getNonexistentChildFile("pro72-monitor-off", ".wav");
    require(capture.start(offFile, rate, channels, 0), "off capture start");
    capture.capture(input.getArrayOfReadPointers(), channels, blockFrames);
    monitor.read(output);
    require(output.getMagnitude(0, blockFrames) == 0, "disabled monitor audible");
    require(capture.stop().success, "off capture stop");
    offFile.deleteFile();
}

static void testRecordingAlignment(const juce::File &directory)
{
    require(!canCaptureRecordingBlock(false, 0), "paused startup wait recorded");
    require(canCaptureRecordingBlock(true, 0), "playing take never starts");
    require(canCaptureRecordingBlock(false, 960), "stop tail discarded before finalization");
    require(canCaptureRecordingBlock(false, 0, true), "first prepared callback discarded before transport start");

    require(recordingRoundTripLatencyMs(240, 480, 48000) == 15.0, "48k round trip");
    require(recordingRoundTripLatencyMs(441, 441, 44100) == 20.0, "44.1k round trip");
    require(recordingRoundTripLatencyMs(480, 480, 96000) == 10.0, "96k round trip");
    require(recordingRoundTripLatencyMs(-1, 240, 48000) == 5.0, "unknown input latency");
    require(recordingRoundTripLatencyMs(1, 1, 0) == 0.0, "unknown rate");

    require(recordingStreamOverlapsChannels(1, 2, 0, 1), "first mono input stream");
    require(recordingStreamOverlapsChannels(3, 2, 2, 2), "later stereo input stream");
    require(recordingStreamOverlapsChannels(3, 2, 1, 2), "selection spans streams");
    require(!recordingStreamOverlapsChannels(3, 2, 0, 2), "unused stream latency included");
    require(!recordingStreamOverlapsChannels(1, 2, 2, 2), "earlier stream latency included");
    require(!recordingStreamOverlapsChannels(0, 2, 0, 1), "invalid channel origin");
    require(!recordingStreamOverlapsChannels(1, 2, -1, 1), "inactive output included");

    RecordingTimelineClock clock;
    require(!std::isfinite(clock.positionAt(100)), "uninitialized clock");
    clock.publish(1000.0, 5000000000, false);
    require(!std::isfinite(clock.positionAt(4990000000)), "paused capture admitted");
    const auto armedGeneration = clock.generation();
    clock.publish(1000.0, 5000000000, true);
    // Input is 10ms behind the scheduled output. Only the extra 5ms hardware
    // latency remains; subtracting the full buffer latency again is incorrect.
    const double alignedStart = clock.positionAt(4990000000, armedGeneration) - 5.0;
    require(alignedStart == 985.0, "independent timestamp alignment");
    require(!std::isfinite(clock.positionAt(4990000000, clock.generation())), "previous take clock reused");
    clock.publish(0.0, 6000000000, true);
    require(clock.positionAt(5990000000) - 5.0 == -15.0, "zero/loop-start alignment clamped");
    clock.publish(4000.0, 7000000000, false);
    require(!std::isfinite(clock.positionAt(7000000000)), "paused callback advances capture");

    RealtimeWavCapture capture;
    juce::AudioBuffer<float> input(1, 960);
    input.clear();
    input.setSample(0, 720, 0.5f); // 15ms into this take, exactly timeline 1000ms.
    for (int take = 0; take < 3; ++take)
    {
        auto file = directory.getNonexistentChildFile("recording-alignment", ".wav");
        const double start = take == 2 ? -15.0 : alignedStart;
        require(capture.start(file, 48000, 1, 0, 15.0), "alignment start");
        capture.capture(input.getArrayOfReadPointers(), 1, 960, -1, start);
        capture.capture(input.getArrayOfReadPointers(), 1, 960, -1, start + 20.0);
        const auto result = capture.stop(take == 1);
        require(result.timelineStartMs == start, "first-sample anchor changed");
        require(result.recordingLatencyMs == 15.0, "capture-time latency lost");
        if (take == 1)
            require(!result.success && !file.existsAsFile(), "cancelled take retained");
        else
        {
            require(result.success && result.acceptedSamples == 1920, "alignment finalize");
            juce::WavAudioFormat wav;
            std::unique_ptr<juce::AudioFormatReader> reader(wav.createReaderFor(file.createInputStream().release(), true));
            juce::AudioBuffer<float> recorded(1, 1920);
            require(reader->read(&recorded, 0, 1920, 0, true, false), "alignment read");
            require(recorded.getSample(0, 720) == 0.5f, "recorded impulse moved");
            require(result.timelineStartMs + 720.0 / 48.0 == (take == 2 ? 0.0 : 1000.0), "impulse timeline drift");
            reader.reset();
            file.deleteFile();
        }
        // A route or device change after capture cannot rewrite this result.
        clock.publish(9000.0, 8000000000, false);
        require(capture.stop().timelineStartMs == start, "stop-time route changed alignment");
    }
}


struct PreparedDeviceFacts {
    const std::thread::id ownerThread = std::this_thread::get_id();
    void assertOwner() const { require(std::this_thread::get_id() == ownerThread, "worker dereferenced device state"); }
    juce::String name = "Built-in mic", type = "TestDevice";
    double rate = 48000; int frames = 256;
    juce::BigInteger inputs{1}, outputs{3}; bool open = true;
    juce::String getName() const { return name; }
    juce::String getTypeName() const { return type; }
    double getCurrentSampleRate() const { return rate; }
    int getCurrentBufferSizeSamples() const { return frames; }
    juce::BigInteger getActiveInputChannels() const { return inputs; }
    juce::BigInteger getActiveOutputChannels() const { return outputs; }
    bool isOpen() const { return open; }
    int getInputLatencyInSamples() const { assertOwner(); return 64; }
    int getOutputLatencyInSamples() const { assertOwner(); return 128; }
};

struct PreparedTestDeviceManager {
    PreparedDeviceFacts device;
    PreparedDeviceFacts *getCurrentAudioDevice() const {
        device.assertOwner();
        return const_cast<PreparedDeviceFacts *>(&device);
    }
};
// Compile the production activation implementation against an in-memory device
// and transport. File/thread/FIFO behavior is still the real JUCE WAV writer.
class JuceEngine {
public:
    PreparedTestDeviceManager deviceManager;
    PreparedRecordingState preparedRecordingState;
    RealtimeWavCapture wavCapture;
    bool engineInitialized = true;
    std::atomic<int> desiredInputOpenChannels{1};
    std::atomic<double> recordingLatencyMs{0.0};
    RecordingTimelineClock recordingTimelineClock;
    std::atomic<bool> independentInputCaptureMode{false}, independentPreparedCapture{false};
    std::atomic<int> independentCaptureBufferFrames{256};
    std::atomic<unsigned> independentCaptureClockGeneration{0};
    std::atomic<std::uint64_t> independentFirstInputHostTimeNs{0};
    bool playing = false, rejectTransportStart = false; double position = 0;
    void setTransportSeconds(double seconds) { position = seconds; }
    void setMetronomeTransportMs(double) {}
    void play() { if (!rejectTransportStart) playing = true; }
    bool isTransportPlaying() const { return playing; }
    juce::NamedValueSet sealPreparedRecording(std::int64_t);
    PreparedRecordingFileConfiguration snapshotPreparedRecordingFile(int, int);
    juce::NamedValueSet sealPreparedRecording(const PreparedRecordingFileConfiguration &);
    bool prepareRecordingFile(const juce::File &, const PreparedRecordingFileConfiguration &);
    bool activatePreparedRecording(const juce::String &, std::int64_t, const juce::String &, int, double);
    bool releasePreparedRecording(const juce::String &);
    juce::NamedValueSet getPreparedRecordingTiming() const;
    void retainPreparedInput(std::int64_t, const juce::String & = {}, const juce::String & = {});
};
#include "../PreparedRecordingEngine.inc"

static void testPreparedFileWorkers(const juce::File &directory) {
    for (int channels : {1, 2}) {
        JuceEngine engine;
        require(engine.snapshotPreparedRecordingFile(0, 1).token.isEmpty(), "unverified device produced a file configuration");
        engine.deviceManager.device.inputs.setRange(0, 2 + channels, true);
        engine.desiredInputOpenChannels.store(2 + channels);
        engine.retainPreparedInput(0);
        const auto configuration = engine.snapshotPreparedRecordingFile(2, channels);
        require(configuration.token.isNotEmpty() && configuration.sampleRate == 48000.0, "owner snapshot failed");
        require(!engine.preparedRecordingState.deviceMatches(engine.deviceManager.getCurrentAudioDevice()), "candidate advertised readiness before callback/file verification");
        const auto file = directory.getChildFile("worker-" + juce::String(channels) + ".wav");
        bool prepared = false;
        std::thread worker([&] { prepared = engine.prepareRecordingFile(file, configuration); });
        worker.join();
        require(prepared && engine.wavCapture.isPrepared(), "worker file preparation failed");
        require(engine.recordingLatencyMs.load() == 4.0, "snapshot latency lost");
        const auto token = engine.sealPreparedRecording(configuration)["token"].toString();
        require(engine.activatePreparedRecording(token, 0, "worker-take", 1, 0), "owner activation failed");
        juce::AudioBuffer<float> input(2 + channels, 64);
        input.clear(); input.setSample(2, 0, 0.25f);
        if (channels == 2) input.setSample(3, 0, -0.5f);
        engine.wavCapture.capture(input.getArrayOfReadPointers(), 2 + channels, 64);
        RealtimeWavCapture::StopResult result;
        std::thread finalizer([&] { result = engine.wavCapture.stop(); });
        finalizer.join();
        require(result.success && result.acceptedSamples == 64, "worker finalization failed");
        juce::WavAudioFormat wav;
        std::unique_ptr<juce::AudioFormatReader> reader(wav.createReaderFor(file.createInputStream().release(), true));
        juce::AudioBuffer<float> recorded(channels, 64);
        require(reader && reader->read(&recorded, 0, 64, 0, true, true), "worker WAV read failed");
        require(recorded.getSample(0, 0) == 0.25f, "worker changed selected channel");
        if (channels == 2) require(recorded.getSample(1, 0) == -0.5f, "worker changed stereo selection");
        reader.reset(); file.deleteFile();
    }
    JuceEngine engine;
    engine.retainPreparedInput(0);
    auto configuration = engine.snapshotPreparedRecordingFile(0, 1);
    const auto file = directory.getChildFile("stale-worker.wav");
    engine.preparedRecordingState.invalidate();
    bool prepared = true;
    std::thread staleWorker([&] { prepared = engine.prepareRecordingFile(file, configuration); });
    staleWorker.join();
    require(!prepared && !file.existsAsFile(), "stale snapshot opened a writer");
    engine.retainPreparedInput(1);
    configuration = engine.snapshotPreparedRecordingFile(0, 1);
    std::thread nextWorker([&] { prepared = engine.prepareRecordingFile(file, configuration); });
    nextWorker.join();
    require(prepared, "replacement worker preparation failed");
    engine.deviceManager.device.rate = 44100;
    engine.preparedRecordingState.invalidate();
    require(!(bool)engine.sealPreparedRecording(configuration)["success"], "changed device sealed a writer");
    std::thread releaser([&] { require(engine.releasePreparedRecording(configuration.token), "matching cleanup token rejected"); });
    releaser.join();
    require(!file.existsAsFile(), "unsealed writer leaked its temporary file");
}

static void testPreparedActivation(const juce::File &directory) {
    for (int mode : {0, 1, 2}) {
        JuceEngine engine;
        engine.playing = mode == 0; engine.position = 3.0;
        engine.independentInputCaptureMode.store(true);
        engine.recordingTimelineClock.publish(3000.0, 1000000000, engine.playing);
        engine.retainPreparedInput(8);
        const auto file = directory.getChildFile("activation-" + juce::String(mode) + ".wav");
        require(engine.wavCapture.prepare(file, 48000, 1, 0), "engine prepare");
        const auto token = engine.sealPreparedRecording(8)["token"].toString();
        require(token.isNotEmpty(), "engine token not sealed");
        require(!engine.activatePreparedRecording(token, 9, "take", mode, 0.5), "engine accepted stale generation");
        require(engine.activatePreparedRecording(token, 8, "take", mode, 0.5), "engine activation failed");
        require(engine.position == (mode == 0 ? 3.0 : 0.5), "punch-in or loop seek changed position");
        require(engine.playing, "prepared transport did not play");
        require(!engine.activatePreparedRecording(token, 8, "take", mode, 0.5), "engine activation replayed");
        juce::AudioBuffer<float> first(1, 64); first.clear(); first.setSample(0, 0, 0.5f);
        engine.wavCapture.capture(first.getArrayOfReadPointers(), 1, 64);
        require(engine.wavCapture.getAcceptedSamples() == 64, "opening block was dropped while waiting for clock");
        // A later output callback anchors the earlier input block exactly.
        engine.wavCapture.setFirstSampleTimelineMs(500.0);
        auto stopped = engine.wavCapture.stop();
        require(stopped.success && stopped.timelineStartMs == 500.0, "deferred first-input anchor lost");
        require(engine.preparedRecordingState.deviceMatches(engine.deviceManager.getCurrentAudioDevice()), "stop destroyed input readiness");
        file.deleteFile();
    }
    JuceEngine engine;
    const auto file = directory.getChildFile("revoked-activation.wav");
    engine.retainPreparedInput(1);
    require(engine.wavCapture.prepare(file, 48000, 1, 0), "revocation prepare");
    const auto token = engine.sealPreparedRecording(1)["token"].toString();
    engine.preparedRecordingState.invalidate();
    require(!engine.activatePreparedRecording(token, 1, "take", 1, 0), "invalid device activated");
    require(!engine.releasePreparedRecording("another-owner"), "stale release touched current writer");
    require(engine.releasePreparedRecording(token), "owned writer release failed");
    require(!file.existsAsFile(), "revoked prepared file leaked");

    JuceEngine rejected;
    const auto rejectedFile = directory.getChildFile("rejected-activation.wav");
    rejected.retainPreparedInput(0);
    require(rejected.wavCapture.prepare(rejectedFile, 48000, 1, 0), "rejected activation prepare");
    const auto rejectedToken = rejected.sealPreparedRecording(0)["token"].toString();
    rejected.rejectTransportStart = true;
    require(!rejected.activatePreparedRecording(rejectedToken, 0, "rejected-take", 1, 0), "failed transport accepted activation");
    require(!rejected.wavCapture.isActive() && rejectedFile.existsAsFile(), "rejected activation finalized on control thread");
    juce::AudioBuffer<float> block(1, 64); block.clear();
    rejected.wavCapture.capture(block.getArrayOfReadPointers(), 1, 64);
    require(rejected.wavCapture.getAcceptedSamples() == 0, "rejected activation still admitted samples");
    std::thread discard([&] { require(!rejected.wavCapture.stop().success, "rejected take was published"); });
    discard.join();
    require(!rejectedFile.existsAsFile(), "rejected activation file leaked");
}

static void testPreparedBinding() {
    PreparedDeviceFacts device;
    PreparedRecordingState state;
    require(!state.hasRetainedProof(), "unprepared input advertised retained proof");
    const auto original = state.seal(device, 5);
    bool retainedOnOtherThread = false;
    std::thread statusReader([&] { retainedOnOtherThread = state.hasRetainedProof(); });
    statusReader.join();
    require(retainedOnOtherThread, "status query lost valid input proof");
    require(state.accepts(original, 5, &device), "fresh session not accepted");
    require(!state.accepts(original, 6, &device), "stale route generation accepted");
    device.rate = 44100;
    require(state.hasRetainedProof(), "status hint unexpectedly inspected a device");
    require(!state.accepts(original, 5, &device), "changed device format accepted");
    device.rate = 48000;
    device.frames = 512;
    require(!state.accepts(original, 5, &device), "changed buffer accepted");
    device.frames = 256;
    state.invalidate();
    std::thread invalidatedReader([&] { retainedOnOtherThread = state.hasRetainedProof(); });
    invalidatedReader.join();
    require(!retainedOnOtherThread, "status query retained a revoked epoch");
    require(!state.accepts(original, 5, &device), "device stop failed to revoke token");
    const auto replacement = state.seal(device, 5);
    require(!state.accepts(original, 5, &device), "superseded writer accepted");
    require(state.accepts(replacement, 5, &device), "replacement not accepted");
    state.consumed = true;
    require(!state.accepts(replacement, 5, &device), "single-use token replayed");
    require(state.deviceMatches(&device), "consuming writer closed retained input");
    require(state.hasRetainedProof(), "consuming writer revoked reusable input proof");
}
static void testPreparedCapture(const juce::File &directory) {
    for (int channels : {1, 2}) for (int frames : {64, 256, 1024}) {
        RealtimeWavCapture capture;
        juce::AudioBuffer<float> input(channels, frames);
        input.clear(); input.setSample(0, 0, 0.5f);
        for (int take = 0; take < 30; ++take) {
            const auto file = directory.getChildFile("prepared-" + juce::String(channels) + "-" + juce::String(frames) + "-" + juce::String(take) + ".wav");
            require(capture.prepare(file, 48000, channels, 0, 15.0), "prepare writer");
            require(capture.isPrepared() && !capture.isActive(), "prepare opened sample admission");
            capture.capture(input.getArrayOfReadPointers(), channels, frames, 0, 1000.0);
            require(capture.getAcceptedSamples() == 0, "audio saved before Record");
            require(!capture.prepare(file, 48000, channels, 0), "duplicate preparation replaced writer");
            if (take == 29) {
                require(!capture.stop(true).success && !file.existsAsFile(), "unused prepared file leaked");
                require(!capture.activate(), "discarded writer activated");
                continue;
            }
            require(capture.activate(), "activate prepared writer");
            require(!capture.activate(), "activation replay accepted");
            capture.capture(input.getArrayOfReadPointers(), channels, frames, 0, 1000.0);
            require(capture.getAcceptedSamples() == frames, "first input block lost");
            require(capture.getFirstAcceptedTimeMs() >= capture.getActivationTimeMs(), "capture timing order");
            const auto result = capture.stop();
            require(result.success && result.acceptedSamples == frames && result.timelineStartMs == 1000.0, "prepared capture finalization");
            juce::WavAudioFormat format;
            std::unique_ptr<juce::AudioFormatReader> reader(format.createReaderFor(file.createInputStream().release(), true));
            juce::AudioBuffer<float> actual(channels, frames);
            require(reader && reader->read(&actual, 0, frames, 0, true, true), "prepared WAV read");
            require(actual.getSample(0, 0) == 0.5f, "first attack missing from prepared WAV");
            require(result.recordingLatencyMs == 15.0, "prepared input latency lost");
            reader.reset(); file.deleteFile();
        }
    }
}

static void testPreparedFailures(const juce::File &directory) {
    RealtimeWavCapture capture;
    const auto file = directory.getChildFile("prepared-failure.wav");
    require(!capture.prepare(directory, 48000, 1, 0), "writer accepted a directory");
    require(!capture.prepare(file, std::numeric_limits<double>::quiet_NaN(), 1, 0), "invalid format prepared");
    juce::AudioBuffer<float> oversized(1, 48000 * 3);
    oversized.clear();
    require(capture.prepare(file, 48000, 1, 0) && capture.activate(), "overrun preparation");
    capture.capture(oversized.getArrayOfReadPointers(), 1, oversized.getNumSamples());
    const auto overrun = capture.stop();
    require(!overrun.success && overrun.diagnosticCode == "capture_overrun" &&
        overrun.droppedSamples == oversized.getNumSamples() && !file.existsAsFile(), "bounded queue failure leaked a WAV");
    require(capture.prepare(file, 48000, 1, 0) && capture.activate(), "invalid shape preparation");
    capture.capture(nullptr, 0, 64);
    const auto invalid = capture.stop();
    require(!invalid.success && invalid.diagnosticCode == "capture_shape_invalid" && !file.existsAsFile(), "invalid input was published");
    require(capture.prepare(file, 48000, 1, 0) && capture.activate(), "device error preparation");
    capture.capture(oversized.getArrayOfReadPointers(), 1, 64);
    capture.invalidate();
    const auto deviceError = capture.stop();
    require(!deviceError.success && !file.existsAsFile(), "device error published an interrupted take");
    require(capture.prepare(file, 48000, 1, 0) && capture.activate(), "finalization preparation");
    capture.capture(oversized.getArrayOfReadPointers(), 1, 64);
    require(file.deleteFile(), "simulate file loss before finalization");
    const auto lostFile = capture.stop();
    require(!lostFile.success && lostFile.diagnosticCode == "writer_finalize_failed" && !file.existsAsFile(), "failed finalization was published");
}

int main(int argc, char** argv)
{
    try {
        require(argc == 2, "test directory required");
        testRecordingAlignment(juce::File(argv[1]));
        testPreparedBinding();
        testPreparedFileWorkers(juce::File(argv[1]));
        testPreparedActivation(juce::File(argv[1]));
        testPreparedCapture(juce::File(argv[1]));
        testPreparedFailures(juce::File(argv[1]));
        for (int channels : {1, 2})
            for (int block : {64, 256, 1024}) run(channels, block, juce::File(argv[1]));
        std::cout << "PASS: owner-only device access, worker file I/O, stale file snapshots, rejected activation cleanup, prepared tokens, zero pre-record admission, first-block capture, repeated prepared takes, recording alignment/clock/latency, mono/stereo monitor continuity, WAV samples, repeated takes, cancellation, failed start, monitoring off\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "FAIL: " << error.what() << '\n';
        return 1;
    }
}
