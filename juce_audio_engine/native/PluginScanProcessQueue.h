#pragma once

#include <juce_core/juce_core.h>
#include <atomic>
#include <chrono>
#include <deque>
#include <memory>

// Keep validation in separate processes. Only the caller reads results or updates
// the catalog, so a second candidate can load without concurrent catalog writes.
class PluginScanProcessQueue
{
public:
    struct Scan
    {
        juce::String candidate;
        juce::File resultFile;
        juce::String failure;
        juce::ChildProcess child;
        std::chrono::steady_clock::time_point started;
        bool finished = false;

        Scan(const juce::String &executable, const juce::String &format,
             const juce::String &identifier)
            : candidate(identifier),
              resultFile(juce::File::getSpecialLocation(juce::File::tempDirectory)
                             .getChildFile("mixroom-plugin-scan-" + juce::Uuid().toString() + ".xml")),
              started(std::chrono::steady_clock::now())
        {
            if (!child.start(juce::StringArray{executable, "--mixroom-plugin-scan-child",
                                              format, candidate, resultFile.getFullPathName()}, 0))
            {
                failure = "Unable to start isolated plugin scanner: " + candidate;
                finished = true;
            }
        }

        ~Scan()
        {
            stop();
            resultFile.deleteFile();
        }

        void stop()
        {
            if (!finished)
            {
                child.kill();
                finished = child.waitForProcessToFinish(2000);
            }
        }

        void wait(const std::atomic<bool> &cancelled, int timeoutMs)
        {
            if (failure.isNotEmpty())
                return;
            const auto deadline = started + std::chrono::milliseconds(timeoutMs);
            // Check completion even if a preceding candidate used the deadline.
            // Once JUCE reaps the child, do not poll isRunning again: some JUCE
            // versions overwrite the saved exit code when waitpid returns ECHILD.
            // JUCE's timed wait polls every 2 ms. Check directly at a lower
            // cadence to avoid hundreds of coordinator wakeups per second.
            while (!(finished = !child.isRunning()))
            {
                if (cancelled.load(std::memory_order_relaxed) ||
                    std::chrono::steady_clock::now() >= deadline)
                    break;
                juce::Thread::sleep(20);
            }

            if (cancelled.load(std::memory_order_relaxed))
                failure = "Plugin scan cancelled";
            else if (!finished)
                failure = "Plugin validation timed out after " +
                          juce::String(timeoutMs / 1000) + " seconds: " + candidate;
            else if (const auto code = child.getExitCode(); code != 0)
                failure = code >= 128 && code <= 255
                              ? "Isolated plugin scanner caught fatal signal " +
                                    juce::String((int)code - 128) + ": " + candidate
                              : "Isolated plugin validation failed (exit " +
                                    juce::String((int)code) + "): " + candidate;
        }
    };

    PluginScanProcessQueue(const juce::String &executable, const juce::String &format,
                           const juce::StringArray &candidates,
                           const std::atomic<bool> &cancelled,
                           int concurrency = 2, int timeoutMs = 15000)
        : executable(executable), format(format), candidates(candidates),
          cancelled(cancelled), concurrency(juce::jlimit(1, 2, concurrency)),
          timeoutMs(timeoutMs)
    {
        fill();
    }

    std::unique_ptr<Scan> next()
    {
        if (pending.empty() || cancelled.load(std::memory_order_relaxed))
            return nullptr;
        auto scan = std::move(pending.front());
        pending.pop_front();
        scan->wait(cancelled, timeoutMs);
        // Reap a timed-out child before launching its replacement.
        if (scan->failure.isNotEmpty())
            scan->stop();
        fill();
        return scan;
    }

private:
    void fill()
    {
        while (pending.size() < (size_t)concurrency && nextCandidate < candidates.size() &&
               !cancelled.load(std::memory_order_relaxed))
            pending.push_back(std::make_unique<Scan>(executable, format,
                                                     candidates[nextCandidate++]));
    }

    juce::String executable, format;
    juce::StringArray candidates;
    const std::atomic<bool> &cancelled;
    int concurrency, timeoutMs, nextCandidate = 0;
    std::deque<std::unique_ptr<Scan>> pending;
};
