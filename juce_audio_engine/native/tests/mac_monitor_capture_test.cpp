#include <juce_audio_formats/juce_audio_formats.h>
#include "../MacIndependentMonitorBuffer.h"
#include "../RealtimeWavCapture.h"
#include "../RecordingTimelineClock.h"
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

int main(int argc, char** argv)
{
    try {
        require(argc == 2, "test directory required");
        testRecordingAlignment(juce::File(argv[1]));
        for (int channels : {1, 2})
            for (int block : {64, 256, 1024}) run(channels, block, juce::File(argv[1]));
        std::cout << "PASS: recording alignment/clock/latency, mono/stereo monitor continuity, WAV samples, repeated takes, cancellation, failed start, monitoring off\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "FAIL: " << error.what() << '\n';
        return 1;
    }
}
