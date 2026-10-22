#include "../PluginScanProcessQueue.h"
#include <cstdlib>
#include <iostream>
#include <thread>
#include <signal.h>
#include <unistd.h>

void check(bool condition, const char *message)
{
    if (!condition)
    {
        std::cerr << message << '\n';
        std::exit(1);
    }
}

int main(int argc, char **argv)
{
    if (argc == 5 && juce::String(argv[1]) == "--mixroom-plugin-scan-child")
    {
        const juce::String candidate(argv[3]);
        const juce::File markers(argv[2]);
        if (markers.isDirectory())
            markers.getChildFile(juce::String((int)getpid())).replaceWithText(candidate);
        if (candidate == "crash")
            std::_Exit(139);
        juce::Thread::sleep(candidate == "hang" ? 5000 : candidate.getIntValue());
        juce::File(argv[4]).replaceWithText(candidate);
        return 0;
    }

    if (argc > 4 && juce::String(argv[1]) == "--benchmark")
    {
        juce::StringArray candidates;
        for (int i = 4; i < argc; ++i)
            candidates.add(argv[i]);
        std::atomic<bool> cancelled{false};
        for (int concurrency : {1, 2, 1, 2})
        {
            const auto started = std::chrono::steady_clock::now();
            PluginScanProcessQueue queue(argv[2], argv[3], candidates, cancelled, concurrency);
            for (auto result = queue.next(); result != nullptr; result = queue.next())
                check(result->failure.isEmpty() && result->resultFile.existsAsFile(), "benchmark candidate failed");
            const auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(
                std::chrono::steady_clock::now() - started).count();
            std::cout << concurrency << " concurrent: " << elapsed << " ms\n";
        }
        return 0;
    }

    const auto executable = juce::File::getSpecialLocation(juce::File::currentExecutableFile).getFullPathName();
    std::atomic<bool> cancelled{false};
    for (int count : {0, 1, 2, 7})
    {
        juce::StringArray candidates;
        for (int i = 0; i < count; ++i)
            candidates.add(juce::String(i == 0 ? 80 : i));
        PluginScanProcessQueue queue(executable, "fake", candidates, cancelled);
        juce::StringArray files;
        for (const auto &candidate : candidates)
        {
            auto result = queue.next();
            check(result != nullptr && result->candidate == candidate, "results lost scan order");
            check(result->failure.isEmpty(), "valid child failed");
            if (result->resultFile.loadFileAsString() != candidate)
                std::cerr << "expected " << candidate << " got " << result->resultFile.loadFileAsString() << " at " << result->resultFile.getFullPathName() << '\n';
            check(result->resultFile.loadFileAsString() == candidate, "child result was overwritten");
            files.add(result->resultFile.getFullPathName());
        }
        check(queue.next() == nullptr, "queue returned an extra result");
        for (const auto &file : files)
            check(!juce::File(file).exists(), "result file leaked");
    }

    {
        PluginScanProcessQueue queue(executable, "fake", {"crash", "hang", "1"}, cancelled, 2, 120);
        auto crash = queue.next();
        check(crash->failure.contains("fatal signal 11"), "crash was not reported");
        const auto started = std::chrono::steady_clock::now();
        auto timeout = queue.next();
        check(timeout->failure.contains("timed out"), "hung child did not time out");
        check(!timeout->child.isRunning(), "timed-out child survived");
        check(std::chrono::steady_clock::now() - started < std::chrono::seconds(1), "timeout was not wall-clock bounded");
        auto valid = queue.next();
        check(valid->failure.isEmpty() && valid->resultFile.loadFileAsString() == "1", "failure stopped later plugins");
    }
    {
        PluginScanProcessQueue queue(executable, "fake", {"hang", "1"}, cancelled, 2, 80);
        check(queue.next()->failure.contains("timed out"), "hung first candidate did not time out");
        check(queue.next()->failure.isEmpty(), "completed lookahead inherited the first candidate timeout");
    }
    {
        PluginScanProcessQueue queue(executable, "fake", {"hang", "hang", "1"}, cancelled);
        std::thread cancel([&] { juce::Thread::sleep(50); cancelled.store(true); });
        const auto started = std::chrono::steady_clock::now();
        auto result = queue.next();
        cancel.join();
        check(result->failure == "Plugin scan cancelled", "cancel was not reported");
        check(!result->child.isRunning(), "cancelled child survived");
        check(queue.next() == nullptr, "cancel launched another plugin");
        check(std::chrono::steady_clock::now() - started < std::chrono::seconds(1), "cancel was not prompt");
    }
    cancelled.store(false);
    {
        const auto markers = juce::File::getSpecialLocation(juce::File::tempDirectory)
                                 .getChildFile("mixroom-scan-test-" + juce::Uuid().toString());
        markers.createDirectory();
        juce::Array<juce::File> children;
        {
            PluginScanProcessQueue queue(executable, markers.getFullPathName(),
                                         {"hang", "hang", "hang"}, cancelled);
            const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
            do
            {
                juce::Thread::sleep(10);
                children = markers.findChildFiles(juce::File::findFiles, false);
            } while (children.size() < 2 && std::chrono::steady_clock::now() < deadline);
            check(children.size() == 2, "queue did not keep exactly two children in flight");
        }
        for (const auto &child : children)
            check(kill(child.getFileName().getIntValue(), 0) != 0, "queue destruction left a child running");
        check(markers.findChildFiles(juce::File::findFiles, false).size() == 2, "queue launched a third pending child");
        markers.deleteRecursively();
    }
    {
        PluginScanProcessQueue queue("/nonexistent/mixroom-scanner", "fake", {"1"}, cancelled);
        auto result = queue.next();
        check(result->failure.isNotEmpty(), "launch failure was not reported");
    }
    std::cout << "plugin scanner process tests passed\n";
}
