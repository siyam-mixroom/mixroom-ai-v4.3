#include "JuceEngine.h"
#include "ProducerPluginIdentity.h"
#include "../../native/GeneralMidiClipProcessor.h"
#include "../../native/HostedMidiPauseRelease.h"
#if JUCE_MAC && !JUCE_IOS
#include "../../native/PluginScanProcessQueue.h"
#endif
#if JUCE_IOS
#include "MixroomIOSAudioSessionPolicy.h"
#endif
#include <algorithm>
#include <array>
#include <cmath>
#include <unordered_set>

#if JUCE_MAC
#include <CoreAudio/CoreAudio.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <mach/machine.h>
#endif

using namespace juce;

namespace
{
void sanitiseAutomationPoints(std::vector<AutomationPoint> &points, float maxValue);
bool resolveKnownPluginDescription(const juce::KnownPluginList &list,
                                   const juce::String &idOrName,
                                   juce::PluginDescription &outDesc);
bool resolvePluginDescriptionFromFile(
    juce::AudioPluginFormatManager &formatManager,
    const juce::String &fileOrIdentifier,
    juce::PluginDescription &outDesc,
    bool requireInstrument,
    bool requireEffect);
constexpr auto kBatchGraphUpdate = juce::AudioProcessorGraph::UpdateKind::none;

void requestGraphRebuildAsync(juce::AudioProcessorGraph &graph)
{
    graph.removeIllegalConnections(juce::AudioProcessorGraph::UpdateKind::async);
}

void updateAtomicMax(std::atomic<std::int64_t> &target, std::int64_t value) noexcept
{
    auto current = target.load(std::memory_order_relaxed);
    while (value > current &&
           !target.compare_exchange_weak(current,
                                         value,
                                         std::memory_order_relaxed,
                                         std::memory_order_relaxed))
    {
    }
}

void updateAtomicMax(std::atomic<int> &target, int value) noexcept
{
    auto current = target.load(std::memory_order_relaxed);
    while (value > current &&
           !target.compare_exchange_weak(current,
                                         value,
                                         std::memory_order_relaxed,
                                         std::memory_order_relaxed))
    {
    }
}

double ticksToMilliseconds(std::int64_t ticks, std::int64_t ticksPerSecond) noexcept
{
    if (ticks <= 0 || ticksPerSecond <= 0)
        return 0.0;
    return (1000.0 * (double)ticks) / (double)ticksPerSecond;
}

TimelineClipProcessorBase *asTimelineProcessor(juce::AudioProcessorGraph::Node::Ptr &node)
{
    if (!node)
        return nullptr;
    return dynamic_cast<TimelineClipProcessorBase *>(node->getProcessor());
}

TimelineClipProcessorBase *asTimelineProcessor(juce::AudioProcessor *processor)
{
    return dynamic_cast<TimelineClipProcessorBase *>(processor);
}

bool captureHostedMidiClipState(juce::AudioProcessorGraph::Node::Ptr &node,
                                juce::MemoryBlock &stateOut);
bool captureHostedMidiProcessorState(juce::AudioProcessor *processor,
                                     juce::MemoryBlock &stateOut);
void applyHostedMidiProcessorState(juce::AudioProcessor *processor,
                                   const juce::MemoryBlock &state);

double clampSourceTempo(double bpm)
{
    return juce::jlimit(1.0, 400.0, bpm);
}

double estimateMidiMaterialLengthSec(const juce::Array<TimelineMidiNote> &notes,
                                     const juce::NamedValueSet &params,
                                     double sourceTempoBpm,
                                     double inFileOffsetSec)
{
    const double safeTempo = clampSourceTempo(sourceTempoBpm);
    const double secPerBeat = 60.0 / safeTempo;
    double endBeat = 4.0;

    for (const auto &note : notes)
        endBeat = juce::jmax(endBeat, note.startBeat + note.lengthBeats);

    double releaseMs = 180.0;
    if (auto *v = params.getVarPointer(juce::Identifier("releaseMs")))
    {
        if (v->isInt() || v->isInt64() || v->isDouble())
            releaseMs = (double)(*v);
    }
    releaseMs = juce::jlimit(0.0, 4000.0, releaseMs);

    const double minimumDurationSec = 1.2;
    const double renderedSec =
        juce::jmax(minimumDurationSec,
                   endBeat * secPerBeat + (releaseMs / 1000.0) + 0.12);
    return juce::jmax(0.01, renderedSec - juce::jmax(0.0, inFileOffsetSec));
}

std::string decodedClipAssetCacheKeyForFile(const juce::File &file)
{
    return file.getFullPathName().toStdString() + "\n" +
           juce::String(file.getSize()).toStdString() + "\n" +
           juce::String(file.getLastModificationTime().toMilliseconds()).toStdString();
}

std::shared_ptr<DecodedClipAudioAsset> decodeReaderToStereoAsset(
    juce::AudioFormatReader &reader)
{
    if (reader.numChannels <= 0 ||
        reader.lengthInSamples <= 0 ||
        reader.lengthInSamples > (juce::int64)std::numeric_limits<int>::max())
    {
        return nullptr;
    }

    const int totalSamples = (int)reader.lengthInSamples;
    auto decoded = std::make_shared<DecodedClipAudioAsset>();
    decoded->sampleRate = reader.sampleRate > 0.0 ? reader.sampleRate : 44100.0;
    decoded->audio.setSize(2, totalSamples, false, true, true);
    decoded->audio.clear();

    const bool readLeft = reader.numChannels > 0;
    const bool readRight = reader.numChannels > 1;
    if (!reader.read(&decoded->audio, 0, totalSamples, 0, readLeft, readRight))
        return nullptr;

    if (!readRight)
        decoded->audio.copyFrom(1, 0, decoded->audio, 0, 0, totalSamples);

    return decoded;
}

bool looksLikeHostedPluginIdentifier(const juce::String &identifier)
{
    const auto lower = identifier.trim().toLowerCase();
    if (lower.isEmpty())
        return false;
    return lower.startsWith("audiounit") ||
           lower.endsWith(".vst3") ||
           lower.contains("/audio/plug-ins/") ||
           lower.contains("\\");
}

juce::File hostedPluginGuardDirectory()
{
    return juce::File::getSpecialLocation(
               juce::File::userApplicationDataDirectory)
        .getChildFile("Mixroom")
        .getChildFile("PluginHostGuard");
}

juce::File hostedPluginListCacheFile()
{
    return juce::File::getSpecialLocation(
               juce::File::userApplicationDataDirectory)
        .getChildFile("Mixroom")
        .getChildFile("PluginCache")
        .getChildFile("known-plugins-v1.xml");
}

constexpr int kPluginCacheVersion = 2;

#if JUCE_MAC && !JUCE_IOS
bool readPluginScanResult(PluginScanProcessQueue::Scan &scan,
                          juce::Array<juce::PluginDescription> &descriptions,
                          juce::String &failure)
{
    failure = scan.failure;
    if (failure.isNotEmpty())
        return false;

    const auto &candidate = scan.candidate;
    auto xml = juce::XmlDocument::parse(scan.resultFile);
    if (xml == nullptr || !xml->hasTagName("KNOWNPLUGINS"))
    {
        failure = "Invalid isolated plugin scanner result: " + candidate;
        return false;
    }

    juce::KnownPluginList isolatedList;
    isolatedList.recreateFromXml(*xml);
    descriptions = isolatedList.getTypes();
    if (descriptions.isEmpty())
    {
        failure = "Plugin returned no valid types: " + candidate;
        return false;
    }

    return true;
}
#endif

juce::String hostedPluginGuardKey(const juce::String &identifier)
{
    const auto normalised = identifier.trim().toLowerCase();
    return juce::String::toHexString((juce::int64)normalised.hashCode64());
}

juce::File hostedPluginPendingLoadFile()
{
    return hostedPluginGuardDirectory().getChildFile("pending-load.txt");
}

juce::File hostedPluginQuarantineFile(const juce::String &identifier)
{
    return hostedPluginGuardDirectory()
        .getChildFile("quarantined-" + hostedPluginGuardKey(identifier) + ".txt");
}

juce::String hostedPluginGuardRecord(const juce::String &identifier,
                                     const juce::String &context)
{
    return identifier.trim() + "\n" +
           context.trim() + "\n" +
           juce::Time::getCurrentTime().toISO8601(true) + "\n";
}

juce::String readHostedPluginGuardIdentifier(const juce::File &file)
{
    if (!file.existsAsFile())
        return {};

    const auto lines = juce::StringArray::fromLines(file.loadFileAsString());
    return lines.size() > 0 ? lines[0].trim() : juce::String();
}

bool isHostedPluginIdentifierQuarantined(const juce::String &identifier)
{
    const auto trimmed = identifier.trim();
    if (trimmed.isEmpty())
        return false;
    return hostedPluginQuarantineFile(trimmed).existsAsFile();
}

#if JUCE_MAC && !JUCE_IOS
struct MacAudioInputDeviceInfo
{
    juce::String name;
    UInt32 transport = kAudioDeviceTransportTypeUnknown;
    bool isDefault = false;
};

constexpr AudioObjectPropertyElement kMixroomCoreAudioElement =
    kAudioObjectPropertyElementMain;

juce::String stringFromCoreAudioObject(AudioObjectID objectId,
                                       AudioObjectPropertySelector selector)
{
    AudioObjectPropertyAddress address{
        selector,
        kAudioObjectPropertyScopeGlobal,
        kMixroomCoreAudioElement,
    };
    if (!AudioObjectHasProperty(objectId, &address))
        return {};

    CFStringRef value = nullptr;
    UInt32 size = sizeof(value);
    if (AudioObjectGetPropertyData(objectId, &address, 0, nullptr, &size, &value) != noErr ||
        value == nullptr)
    {
        return {};
    }

    const CFIndex length = CFStringGetLength(value);
    const CFIndex maxSize =
        CFStringGetMaximumSizeForEncoding(length, kCFStringEncodingUTF8) + 1;
    juce::HeapBlock<char> buffer;
    buffer.calloc((size_t)maxSize);
    juce::String result;
    if (CFStringGetCString(value, buffer.get(), maxSize, kCFStringEncodingUTF8))
        result = juce::String::fromUTF8(buffer.get());
    CFRelease(value);
    return result;
}

UInt32 coreAudioDeviceTransport(AudioDeviceID deviceId)
{
    AudioObjectPropertyAddress address{
        kAudioDevicePropertyTransportType,
        kAudioObjectPropertyScopeGlobal,
        kMixroomCoreAudioElement,
    };
    UInt32 transport = kAudioDeviceTransportTypeUnknown;
    UInt32 size = sizeof(transport);
    if (AudioObjectHasProperty(deviceId, &address))
        AudioObjectGetPropertyData(deviceId, &address, 0, nullptr, &size, &transport);
    return transport;
}

// Query only while arming a take, never from an audio callback.
static double coreAudioRecordingLatencyMs(AudioDeviceID device, bool input,
                                         double sampleRate, bool includeBuffer,
                                         const juce::BigInteger &selectedChannels)
{
    const auto scope = input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput;
    const auto read = [](AudioObjectID object, AudioObjectPropertySelector selector,
                         AudioObjectPropertyScope propertyScope) -> UInt32
    {
        AudioObjectPropertyAddress address{selector, propertyScope, kMixroomCoreAudioElement};
        UInt32 value = 0, size = sizeof(value);
        AudioObjectGetPropertyData(object, &address, 0, nullptr, &size, &value);
        return value;
    };
    double frames = read(device, kAudioDevicePropertyLatency, scope);
    AudioObjectPropertyAddress streamsAddress{kAudioDevicePropertyStreams, scope, kMixroomCoreAudioElement};
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(device, &streamsAddress, 0, nullptr, &size) == noErr && size > 0)
    {
        std::vector<AudioStreamID> streams(size / sizeof(AudioStreamID));
        if (AudioObjectGetPropertyData(device, &streamsAddress, 0, nullptr, &size, streams.data()) == noErr)
        {
            UInt32 streamLatency = 0;
            for (auto stream : streams)
            {
                const auto startingChannel = read(stream, kAudioStreamPropertyStartingChannel,
                                                   kAudioObjectPropertyScopeGlobal);
                AudioStreamBasicDescription format{};
                AudioObjectPropertyAddress formatAddress{kAudioStreamPropertyVirtualFormat,
                                                           kAudioObjectPropertyScopeGlobal, kMixroomCoreAudioElement};
                UInt32 formatSize = sizeof(format);
                if (AudioObjectGetPropertyData(stream, &formatAddress, 0, nullptr, &formatSize, &format) != noErr)
                    continue;
                if (startingChannel == 0 || startingChannel > static_cast<unsigned>(std::numeric_limits<int>::max()))
                    continue;
                const int firstSelected = selectedChannels.findNextSetBit(static_cast<int>(startingChannel - 1));
                if (recordingStreamOverlapsChannels(startingChannel, format.mChannelsPerFrame, firstSelected, 1))
                    streamLatency = juce::jmax(streamLatency, read(stream, kAudioStreamPropertyLatency,
                                                                  kAudioObjectPropertyScopeGlobal));
            }
            frames += streamLatency;
        }
    }
    if (includeBuffer)
        frames += read(device, kAudioDevicePropertySafetyOffset, scope) +
                  read(device, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal);
    return sampleRate > 0.0 ? frames * 1000.0 / sampleRate : 0.0;
}

bool coreAudioDeviceHasInput(AudioDeviceID deviceId)
{
    AudioObjectPropertyAddress address{
        kAudioDevicePropertyStreams,
        kAudioDevicePropertyScopeInput,
        kMixroomCoreAudioElement,
    };
    UInt32 size = 0;
    return AudioObjectHasProperty(deviceId, &address) &&
           AudioObjectGetPropertyDataSize(deviceId, &address, 0, nullptr, &size) == noErr &&
           size > 0;
}

AudioDeviceID defaultCoreAudioInputDevice()
{
    AudioDeviceID deviceId = kAudioObjectUnknown;
    AudioObjectPropertyAddress address{
        kAudioHardwarePropertyDefaultInputDevice,
        kAudioObjectPropertyScopeGlobal,
        kMixroomCoreAudioElement,
    };
    UInt32 size = sizeof(deviceId);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject,
                                   &address,
                                   0,
                                   nullptr,
                                   &size,
                                   &deviceId) != noErr)
    {
        return kAudioObjectUnknown;
    }
    return deviceId;
}

juce::Array<MacAudioInputDeviceInfo> getMacAudioInputDeviceInfos()
{
    juce::Array<MacAudioInputDeviceInfo> infos;
    AudioObjectPropertyAddress address{
        kAudioHardwarePropertyDevices,
        kAudioObjectPropertyScopeGlobal,
        kMixroomCoreAudioElement,
    };
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject,
                                       &address,
                                       0,
                                       nullptr,
                                       &size) != noErr ||
        size == 0)
    {
        return infos;
    }

    juce::HeapBlock<AudioDeviceID> devices;
    const int deviceCount = (int)(size / sizeof(AudioDeviceID));
    devices.calloc((size_t)deviceCount);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject,
                                   &address,
                                   0,
                                   nullptr,
                                   &size,
                                   devices.get()) != noErr)
    {
        return infos;
    }

    const auto defaultInput = defaultCoreAudioInputDevice();
    for (int i = 0; i < deviceCount; ++i)
    {
        const auto deviceId = devices[i];
        if (!coreAudioDeviceHasInput(deviceId))
            continue;

        auto name = stringFromCoreAudioObject(deviceId, kAudioObjectPropertyName).trim();
        if (name.isEmpty())
            continue;

        MacAudioInputDeviceInfo info;
        info.name = name;
        info.transport = coreAudioDeviceTransport(deviceId);
        info.isDefault = deviceId == defaultInput;
        infos.add(info);
    }
    return infos;
}

bool isBluetoothCoreAudioTransport(UInt32 transport)
{
    return transport == kAudioDeviceTransportTypeBluetooth ||
           transport == kAudioDeviceTransportTypeBluetoothLE;
}

bool isBuiltInCoreAudioTransport(UInt32 transport)
{
    return transport == kAudioDeviceTransportTypeBuiltIn;
}

juce::String normaliseAudioDeviceNameForMatch(const juce::String &name)
{
    const auto cleaned = name.trim().toLowerCase()
        .replaceCharacters(".,;:/\\()[]{}_-", "              ")
        .retainCharacters("abcdefghijklmnopqrstuvwxyz0123456789 ");
    juce::StringArray tokens;
    tokens.addTokens(cleaned, " ", "");
    tokens.removeEmptyStrings();
    return tokens.joinIntoString(" ");
}

bool macInputDeviceNameLooksBluetooth(const juce::String &name)
{
    const auto normalized = name.trim().toLowerCase();
    return normalized.contains("airpods") ||
           normalized.contains("bluetooth") ||
           normalized.contains("beats") ||
           normalized.contains("buds") ||
           normalized.contains("headset");
}

bool macInputDeviceInfoIsBluetooth(const MacAudioInputDeviceInfo &info)
{
    return isBluetoothCoreAudioTransport(info.transport) ||
           macInputDeviceNameLooksBluetooth(info.name);
}

bool macInputDeviceInfoMatchesName(const MacAudioInputDeviceInfo &info,
                                   const juce::String &name)
{
    const auto needle = normaliseAudioDeviceNameForMatch(name);
    const auto candidate = normaliseAudioDeviceNameForMatch(info.name);
    return needle.isNotEmpty() &&
           (candidate == needle || candidate.contains(needle) || needle.contains(candidate));
}

juce::String chooseSafeMacInputDeviceName(const juce::String &preferredName,
                                          const juce::String &currentSetupName)
{
    const auto infos = getMacAudioInputDeviceInfos();
    const auto findSafeByName = [&infos](const juce::String &name) -> juce::String
    {
        if (name.trim().isEmpty())
            return {};
        for (const auto &info : infos)
        {
            if (macInputDeviceInfoMatchesName(info, name) &&
                !macInputDeviceInfoIsBluetooth(info))
            {
                return info.name;
            }
        }
        return {};
    };

    if (auto safe = findSafeByName(preferredName); safe.isNotEmpty())
        return safe;
    if (auto safe = findSafeByName(currentSetupName); safe.isNotEmpty())
        return safe;

    for (const auto &info : infos)
        if (info.isDefault && !macInputDeviceInfoIsBluetooth(info))
            return info.name;

    for (const auto &info : infos)
        if (isBuiltInCoreAudioTransport(info.transport) &&
            !macInputDeviceInfoIsBluetooth(info))
            return info.name;

    for (const auto &info : infos)
        if (!macInputDeviceInfoIsBluetooth(info) &&
            (info.transport == kAudioDeviceTransportTypeUSB ||
             info.transport == kAudioDeviceTransportTypeFireWire ||
             info.transport == kAudioDeviceTransportTypePCI ||
             info.transport == kAudioDeviceTransportTypeAggregate ||
             info.transport == kAudioDeviceTransportTypeVirtual))
        {
            return info.name;
        }

    for (const auto &info : infos)
        if (!macInputDeviceInfoIsBluetooth(info))
            return info.name;

    return {};
}
#endif

void clearHostedPluginPendingLoadAttempt()
{
    auto pending = hostedPluginPendingLoadFile();
    if (pending.existsAsFile())
        pending.deleteFile();
}

void beginHostedPluginLoadAttempt(const juce::String &identifier,
                                  const juce::String &context)
{
    const auto trimmed = identifier.trim();
    if (trimmed.isEmpty())
        return;

    auto dir = hostedPluginGuardDirectory();
    dir.createDirectory();
    hostedPluginPendingLoadFile().replaceWithText(
        hostedPluginGuardRecord(trimmed, context));
}

void quarantineHostedPluginIdentifier(const juce::String &identifier,
                                      const juce::String &context)
{
    const auto trimmed = identifier.trim();
    if (trimmed.isEmpty())
        return;

    auto dir = hostedPluginGuardDirectory();
    dir.createDirectory();
    hostedPluginQuarantineFile(trimmed).replaceWithText(
        hostedPluginGuardRecord(trimmed, context));
}

class HostedPluginLoadAttemptScope final
{
public:
    HostedPluginLoadAttemptScope(const juce::String &identifierIn,
                                 const juce::String &contextIn)
        : identifier(identifierIn.trim())
    {
        beginHostedPluginLoadAttempt(identifier, contextIn);
    }

    ~HostedPluginLoadAttemptScope()
    {
        clearHostedPluginPendingLoadAttempt();
    }

private:
    juce::String identifier;
};

#if JUCE_MAC
constexpr uint32_t readU32Little(const uint8_t *data) noexcept
{
    return (uint32_t)data[0] |
           ((uint32_t)data[1] << 8) |
           ((uint32_t)data[2] << 16) |
           ((uint32_t)data[3] << 24);
}

constexpr uint32_t readU32Big(const uint8_t *data) noexcept
{
    return ((uint32_t)data[0] << 24) |
           ((uint32_t)data[1] << 16) |
           ((uint32_t)data[2] << 8) |
           (uint32_t)data[3];
}

bool cpuTypeMatchesCurrentArchitecture(uint32_t cpuType) noexcept
{
#if defined(__arm64__) || defined(__aarch64__)
    return cpuType == CPU_TYPE_ARM64;
#elif defined(__x86_64__)
    return cpuType == CPU_TYPE_X86_64;
#else
    juce::ignoreUnused(cpuType);
    return true;
#endif
}

bool machOBinaryContainsCurrentArchitecture(const juce::File &binary)
{
    auto input = binary.createInputStream();
    if (input == nullptr || input->failedToOpen())
        return true;

    uint8_t header[4096] = {};
    const auto bytesRead = input->read(header, sizeof(header));
    if (bytesRead < 8)
        return true;

    const auto magicLittle = readU32Little(header);
    const auto magicBig = readU32Big(header);

    if (magicLittle == MH_MAGIC || magicLittle == MH_MAGIC_64)
        return bytesRead >= 8 && cpuTypeMatchesCurrentArchitecture(readU32Little(header + 4));

    if (magicBig == MH_CIGAM || magicBig == MH_CIGAM_64)
        return bytesRead >= 8 && cpuTypeMatchesCurrentArchitecture(readU32Big(header + 4));

    if (magicBig == FAT_MAGIC || magicBig == FAT_MAGIC_64)
    {
        if (bytesRead < 8)
            return true;

        const auto architectureCount = readU32Big(header + 4);
        const auto fatArchSize = magicBig == FAT_MAGIC_64 ? 32u : 20u;
        const auto maxReadableArchCount =
            (uint32_t)((size_t)(bytesRead - 8) / (size_t)fatArchSize);
        const auto readableArchCount = juce::jmin(architectureCount, maxReadableArchCount);

        for (uint32_t i = 0; i < readableArchCount; ++i)
        {
            const auto *arch = header + 8 + (size_t)i * fatArchSize;
            if (cpuTypeMatchesCurrentArchitecture(readU32Big(arch)))
                return true;
        }

        return architectureCount > readableArchCount;
    }

    return true;
}

juce::File findVST3BundleExecutable(const juce::File &bundle)
{
    const auto macOSDirectory = bundle.getChildFile("Contents").getChildFile("MacOS");
    if (!macOSDirectory.isDirectory())
        return {};

    const auto bundleName = bundle.getFileNameWithoutExtension();
    const auto namedExecutable = macOSDirectory.getChildFile(bundleName);
    if (namedExecutable.existsAsFile())
        return namedExecutable;

    const auto executables = macOSDirectory.findChildFiles(juce::File::findFiles, false);
    if (executables.size() == 1)
        return executables.getFirst();

    for (const auto &candidate : executables)
        if (!candidate.isHidden())
            return candidate;

    return {};
}

juce::StringArray filterMacVST3CandidatesForCurrentArchitecture(const juce::StringArray &candidates,
                                                                juce::StringArray &failures)
{
    juce::StringArray filtered;

    for (const auto &candidate : candidates)
    {
        const juce::File bundle(candidate);
        const auto executable = findVST3BundleExecutable(bundle);

        if (!executable.existsAsFile() ||
            machOBinaryContainsCurrentArchitecture(executable))
        {
            filtered.add(candidate);
            continue;
        }

        failures.add("Skipped incompatible VST3 architecture: " + candidate);
        juceLogToFlutter(("Skipped incompatible VST3 architecture: " + candidate).toRawUTF8());
    }

    return filtered;
}
#endif

class ExternalMidiPluginClipProcessor final : public juce::AudioProcessor,
                                              public TimelineClipProcessorBase
{
public:
    struct HostedInstrument
    {
        std::unique_ptr<juce::AudioPluginInstance> instrument;
        std::atomic<bool> editorReady{false};
        juce::CriticalSection pluginStateLock;
        juce::MemoryBlock lastKnownHostedState;
        juce::AudioBuffer<float> pluginScratchBuffer;
        juce::AudioBuffer<float> pluginScratchView;
        std::vector<float *> pluginScratchChannelData;
        int pluginScratchCapacitySamples = 0;
        int pluginScratchChannelCount = 0;
        int pluginProcessChannelCount = 0;
        int preparedBlockSize = 0;
        juce::AudioBuffer<float> clipMixGains;
        std::vector<double> clipMixPriorities;
        bool clipMixPending = false;
        float tailLeftGain = 1.0f;
        float tailRightGain = 1.0f;
        std::array<std::atomic<bool>, 16 * 128> pendingNoteOffs{};
        std::atomic<bool> hasPendingNoteOffs{false};
        ~HostedInstrument()
        {
            if (instrument != nullptr && editorReady.load()) instrument->releaseResources();
        }
    };

    struct PendingState
    {
        juce::Array<TimelineMidiNote> notes;
        double sourceTempoBpm = 120.0;
    };

    struct LiveMidiEvent
    {
        bool noteOn = false;
        int channel = 1;
        int pitch = 60;
        float velocity = 0.8f;
    };

    ExternalMidiPluginClipProcessor(std::unique_ptr<juce::AudioPluginInstance> instrumentProcessor,
                                    const juce::String &pluginIdentifierToMatch,
                                    const juce::String &displayName,
                                    std::atomic<double> *blockTransportStartSecPtr,
                                    std::atomic<double> *hostSampleRatePtr,
                                    std::atomic<bool> *isPlayingPtr)
        : juce::AudioProcessor(BusesProperties()
                                   .withOutput("Output", juce::AudioChannelSet::stereo(), true)),
          pluginIdentifier(pluginIdentifierToMatch),
          pluginName(displayName),
          blockTransportStartSec(blockTransportStartSecPtr),
          hostSampleRate(hostSampleRatePtr),
          isPlaying(isPlayingPtr)
    {
        hosted->instrument = std::move(instrumentProcessor);
        for (std::size_t i = 0; i < kLiveMidiEventQueueCapacity; ++i)
            liveMidiEventQueue[i].sequence.store(i, std::memory_order_relaxed);
    }

    ~ExternalMidiPluginClipProcessor() override { detachMidiEvents(); }

    void detachMidiEvents() noexcept
    {
        detached.store(true, std::memory_order_seq_cst);
        // Publish note-offs immediately, even while an editor or retired
        // schedule keeps this region alive. Other regions keep their voices.
        for (std::size_t key = 0; key < heldNoteKeys.size(); ++key)
            if (heldNoteKeys[key].exchange(false))
            {
                hosted->pendingNoteOffs[key].store(true);
                hosted->hasPendingNoteOffs.store(true, std::memory_order_release);
            }
    }

    enum class RenderMode { standalone, midiSource, midiInstrument };
    void setRenderMode(RenderMode mode) { renderMode = mode; }

    void shareHostedInstrumentFrom(const ExternalMidiPluginClipProcessor &other)
    {
        hosted = other.hosted;
    }

    const juce::String &getPluginIdentifier() const noexcept { return pluginIdentifier; }

    bool matchesPluginIdentifier(const juce::String &identifier) const
    {
        return pluginIdentifier == identifier.trim();
    }

    void setTimeline(double startSec, double lengthSec, double inFileOffsetSec = 0.0) override
    {
        clipStartSec.store(startSec, std::memory_order_relaxed);
        clipLengthSec.store(lengthSec, std::memory_order_relaxed);
        fileOffsetSec.store(inFileOffsetSec, std::memory_order_relaxed);
    }

    void setMuted(bool m) override { muted.store(m, std::memory_order_relaxed); }
    void setGainUi(float gainUi) override
    {
        clipGainUi.store(std::clamp(gainUi,
                                    SimpleGainProcessor::kUiMin,
                                    SimpleGainProcessor::kUiMax),
                         std::memory_order_relaxed);
    }
    void setExtraGainLinear(float gainLinear) override
    {
        clipExtraGainLinear.store(std::clamp(gainLinear, 0.0f, 64.0f),
                                  std::memory_order_relaxed);
    }
    void setPanNormalized(float panNormalized) override
    {
        clipPanNormalized.store(std::clamp(panNormalized, -1.0f, 1.0f),
                                std::memory_order_relaxed);
    }
    void setFades(double fadeInSec, double fadeOutSec, int fadeCurve) override
    {
        juce::ignoreUnused(fadeInSec, fadeOutSec, fadeCurve);
    }
    void setPitchSemitones(float semitones) override
    {
        pitchSemitones.store(juce::jlimit(-24.0f, 24.0f, semitones),
                             std::memory_order_relaxed);
    }
    void setReversed(bool shouldReverse) override
    {
        juce::ignoreUnused(shouldReverse);
    }
    void setStretchOptions(double tempoRatio, bool preservePitch) override
    {
        tempoPlaybackRatio.store(juce::jlimit(0.05, 20.0, tempoRatio),
                                 std::memory_order_relaxed);
        preserveTempoPitch.store(preservePitch, std::memory_order_relaxed);
    }

    void setMidiData(const juce::Array<TimelineMidiNote> &notes,
                     const juce::String &instrumentId,
                     const juce::String &instrumentName,
                     const juce::NamedValueSet &params,
                     double sourceTempoBpm)
    {
        juce::ignoreUnused(instrumentName, params);
        if (!matchesPluginIdentifier(instrumentId))
            return;

        auto next = std::make_shared<PendingState>();
        const int noteCount = juce::jmin((int)kMaxTimelineMidiNotes, notes.size());
        next->notes.ensureStorageAllocated(noteCount);
        for (int i = 0; i < noteCount; ++i)
        {
            const auto &note = notes.getReference(i);
            TimelineMidiNote n;
            n.pitch = juce::jlimit(0, 127, note.pitch);
            n.startBeat = juce::jmax(0.0, note.startBeat);
            n.lengthBeats = juce::jmax(0.03125, note.lengthBeats);
            n.velocity = juce::jlimit(0.0, 1.0, note.velocity);
            next->notes.add(n);
        }
        next->sourceTempoBpm = juce::jlimit(1.0, 400.0, sourceTempoBpm);

        std::shared_ptr<const PendingState> immutableState = std::move(next);
        const auto *immutableStateRaw = immutableState.get();
        auto previousState = std::atomic_exchange_explicit(
            &publishedState,
            immutableState,
            std::memory_order_acq_rel);
        if (previousState != nullptr)
        {
            retiredStates.push_back(
                {std::move(previousState), renderGeneration.load(std::memory_order_acquire)});
        }
        publishedStateRaw.store(immutableStateRaw, std::memory_order_release);
        drainRetiredStates();
    }

    void enqueueLiveMidiEvent(bool noteOn, int channel, int pitch, float velocity)
    {
        LiveMidiEvent event;
        event.noteOn = noteOn;
        event.channel = juce::jlimit(1, 16, channel);
        event.pitch = juce::jlimit(0, 127, pitch);
        event.velocity = juce::jlimit(0.0f, 1.0f, velocity);
        enqueueLiveMidiEventLockFree(event);
    }

    void requestLiveMidiPanic(LiveMidiPanicMode mode) noexcept override
    {
        liveMidiPanicRequest.fetch_or(
            static_cast<std::uint8_t>(mode),
            std::memory_order_release);
    }

    void prepareToPlay(double deviceSampleRate, int samplesPerBlock) override
    {
        if (hostSampleRate)
            hostSampleRate->store(deviceSampleRate, std::memory_order_relaxed);
        setPlayConfigDetails(0, 2, deviceSampleRate, samplesPerBlock);
        processMidiBuffer.ensureSize(kLiveMidiPanicReservedBytes);
        if (hosted->editorReady.load(std::memory_order_relaxed) &&
            hosted->instrument->getSampleRate() == deviceSampleRate &&
            samplesPerBlock == hosted->preparedBlockSize)
            return;
        if (hosted->instrument != nullptr)
        {
            // Keep the plugin's own bus layout. setPlayConfigDetails(0, N)
            // disables side buses and is rejected by wrappers like FL Studio's
            // Symbiosis AU, which then crashes in AudioUnitRender.
            hosted->instrument->enableAllBuses();
            hosted->instrument->setRateAndBufferSizeDetails(deviceSampleRate, samplesPerBlock);
            const int instrumentInputChannels =
                juce::jmax(0, hosted->instrument->getTotalNumInputChannels());
            const int instrumentOutputChannels =
                juce::jmax(0, hosted->instrument->getTotalNumOutputChannels());
            const int requiredProcessChannels =
                juce::jmax(instrumentInputChannels, instrumentOutputChannels);
            hosted->pluginProcessChannelCount = 0;
            if (requiredProcessChannels > 0 &&
                requiredProcessChannels <= kMaxHostedPluginScratchChannels)
            {
                hosted->pluginScratchChannelCount = juce::jmax(requiredProcessChannels, 2);
                hosted->pluginScratchCapacitySamples =
                    juce::jmax(samplesPerBlock, kMixroomRealtimeScratchMaxSamples);
                hosted->pluginScratchBuffer.setSize(hosted->pluginScratchChannelCount,
                                            hosted->pluginScratchCapacitySamples,
                                            false,
                                            false,
                                            true);
                hosted->clipMixGains.setSize(2, hosted->pluginScratchCapacitySamples);
                hosted->clipMixPriorities.resize((size_t)hosted->pluginScratchCapacitySamples);
                hosted->clipMixPending = false;
                hosted->pluginScratchChannelData.resize((size_t)hosted->pluginScratchChannelCount);
                for (int ch = 0; ch < hosted->pluginScratchChannelCount; ++ch)
                    hosted->pluginScratchChannelData[(size_t)ch] =
                        hosted->pluginScratchBuffer.getWritePointer(ch);
                hosted->pluginScratchView.setDataToReferTo(
                    hosted->pluginScratchChannelData.data(),
                    hosted->pluginScratchChannelCount,
                    hosted->pluginScratchCapacitySamples);
                hosted->instrument->prepareToPlay(deviceSampleRate, samplesPerBlock);
                hosted->instrument->reset();
                applyPendingHostedStateIfNeeded();
                hosted->pluginProcessChannelCount = requiredProcessChannels;
                hosted->preparedBlockSize = samplesPerBlock;
            }
        }
        hosted->editorReady.store(true, std::memory_order_relaxed);
    }

    void releaseResources() override
    {
        if (hosted.use_count() > 1) return;
        hosted->editorReady.store(false, std::memory_order_relaxed);
        hosted->pluginProcessChannelCount = 0;
        if (hosted->instrument != nullptr) hosted->instrument->releaseResources();
    }

    void reset() override
    {
        LiveMidiEvent dropped;
        while (dequeueLiveMidiEventLockFree(dropped))
        {
        }
        liveMidiPanicRequest.store(0, std::memory_order_relaxed);
        processMidiBuffer.clear();
        activeLiveNotes.reset();
        activeTimelineNotes.reset();
        cachedStateRaw = nullptr;
        cachedNotes = &emptyCachedNotes;
        pendingTimelineReset = false;
        sentStoppedIdleAllNotesOff = false;
        steadyBlockStartSec.store(std::numeric_limits<double>::quiet_NaN(),
                                  std::memory_order_relaxed);
        steadyWasPlaying.store(false, std::memory_order_relaxed);
        if (hosted->instrument != nullptr)
            hosted->instrument->reset();
    }

    void primeForOfflineRender() override
    {
        reset();
        if (hosted->instrument != nullptr)
            hosted->instrument->setNonRealtime(true);
        refreshCachedState();
    }

    void processBlock(juce::AudioBuffer<float> &buffer, juce::MidiBuffer &midi) override
    {
        if (renderMode == RenderMode::midiInstrument)
        {
            renderHostedInstrument(buffer, midi);
            return;
        }
        midi.clear();
        collectMidiEvents(midi, buffer.getNumSamples());
        if (renderMode == RenderMode::midiSource)
        {
            buffer.clear();
            return;
        }
        renderHostedInstrument(buffer, midi);
        if (muted.load(std::memory_order_relaxed)) buffer.clear();
    }

    void collectMidiEvents(juce::MidiBuffer &output, int numSamples)
    {
        renderGeneration.fetch_add(1, std::memory_order_acq_rel);
        if (detached.load(std::memory_order_seq_cst)) return;
        if (hosted->instrument == nullptr)
            return;
        if (!blockTransportStartSec || !hostSampleRate)
            return;

        const double sr = hostSampleRate->load(std::memory_order_relaxed);
        if (sr <= 0.0)
            return;

        if (numSamples <= 0)
            return;
        if (hosted->pluginProcessChannelCount <= 0 ||
            numSamples > hosted->pluginScratchCapacitySamples ||
            hosted->pluginScratchChannelData.empty() ||
            hosted->pluginScratchChannelCount < hosted->pluginProcessChannelCount)
        {
            return;
        }

        bool hostPlaying =
            (isPlaying == nullptr) || isPlaying->load(std::memory_order_relaxed);
        const double incomingBlockStart =
            blockTransportStartSec->load(std::memory_order_relaxed);
        const double blockDurationSec = (double)numSamples / sr;
        double blockStart = incomingBlockStart;
        bool discontinuity = true;

        const bool previousHostPlaying =
            steadyWasPlaying.exchange(hostPlaying, std::memory_order_relaxed);
        const double expectedBlockStart =
            steadyBlockStartSec.load(std::memory_order_relaxed);
        if (hostPlaying)
        {
            const bool hadExpected = std::isfinite(expectedBlockStart);
            const double continuityToleranceSec = juce::jmax(4.0 / sr, 0.002);
            discontinuity =
                !hadExpected ||
                !previousHostPlaying ||
                std::abs(incomingBlockStart - expectedBlockStart) >
                    continuityToleranceSec;
            if (!discontinuity)
                blockStart = expectedBlockStart;
            steadyBlockStartSec.store(blockStart + blockDurationSec,
                                      std::memory_order_relaxed);
        }
        else
        {
            steadyBlockStartSec.store(incomingBlockStart,
                                      std::memory_order_relaxed);
        }
        const double blockEnd = blockStart + blockDurationSec;

        refreshCachedState();

        processMidiBuffer.clear();
        auto &midiBuffer = processMidiBuffer;
        const bool fullPanicApplied = applyPendingLiveMidiPanic(midiBuffer);
        hostPlaying = mixroom::hostedMidiTimelinePlayingAfterPanic(
            hostPlaying, fullPanicApplied,
            isPlaying == nullptr || isPlaying->load(std::memory_order_relaxed));
        if (pendingTimelineReset ||
            (hostPlaying && discontinuity))
        {
            sendAllNotesOff(midiBuffer, 0);
            activeTimelineNotes.reset();
            pendingTimelineReset = false;
            sentStoppedIdleAllNotesOff = false;
        }
        else if (!hostPlaying && !activeLiveNotes.any())
        {
            if (!sentStoppedIdleAllNotesOff)
            {
                sendAllNotesOff(midiBuffer, 0);
                activeTimelineNotes.reset();
                sentStoppedIdleAllNotesOff = true;
            }
        }
        else
        {
            sentStoppedIdleAllNotesOff = false;
        }

        const bool hadLiveNotes = activeLiveNotes.any();
        const bool hadLiveEvents = drainPendingLiveMidiEvents(midiBuffer);
        publishClipMixControls(blockStart, blockEnd, sr, numSamples, hostPlaying,
                               hadLiveNotes || hadLiveEvents || activeLiveNotes.any());

        if (hostPlaying && !muted.load(std::memory_order_relaxed) && cachedNotes->size() > 0)
            appendTimelineMidiEvents(midiBuffer, sr, blockStart, blockEnd, numSamples);
        const double clipEnd = clipStartSec.load(std::memory_order_relaxed) +
                               clipLengthSec.load(std::memory_order_relaxed);
        if (hostPlaying && blockEnd >= clipEnd && activeTimelineNotes.any())
        {
            const int endSample = juce::jlimit(0, numSamples - 1,
                (int)std::ceil((clipEnd - blockStart) * sr));
            for (std::size_t i = 0; i < activeTimelineNotes.size(); ++i)
                if (activeTimelineNotes.test(i))
                    midiBuffer.addEvent(juce::MidiMessage::noteOff(1, activeTimelinePitches[i]), endSample);
            activeTimelineNotes.reset();
        }

        if (muted.load(std::memory_order_relaxed))
        {
            sendAllNotesOff(midiBuffer, 0);
            activeLiveNotes.reset();
            activeTimelineNotes.reset();
        }

        for (const auto event : midiBuffer)
        {
            const auto message = event.getMessage();
            if (message.isNoteOnOrOff())
                heldNoteKeys[(size_t)liveNoteKey(message.getChannel(), message.getNoteNumber())]
                    .store(message.isNoteOn());
            else if (message.isAllNotesOff() || message.isAllSoundOff())
                for (int pitch = 0; pitch < 128; ++pitch)
                    heldNoteKeys[(size_t)liveNoteKey(message.getChannel(), pitch)].store(false);
        }
        if (detached.load(std::memory_order_seq_cst))
        {
            detachMidiEvents();
            return;
        }
        output.addEvents(midiBuffer, 0, numSamples, 0);
    }

    void renderHostedInstrument(juce::AudioBuffer<float> &buffer, juce::MidiBuffer &midiBuffer)
    {
        buffer.clear();
        const int numSamples = buffer.getNumSamples();
        if (numSamples <= 0 || hosted->instrument == nullptr || hosted->pluginProcessChannelCount <= 0 ||
            numSamples > hosted->pluginScratchCapacitySamples) return;
        prepareClipMixControls(numSamples);
        if (hosted->hasPendingNoteOffs.exchange(false, std::memory_order_acq_rel))
            for (std::size_t key = 0; key < hosted->pendingNoteOffs.size(); ++key)
                if (hosted->pendingNoteOffs[key].exchange(false))
                    midiBuffer.addEvent(juce::MidiMessage::noteOff(
                        (int)(key / 128) + 1, (int)(key % 128)), numSamples - 1);
        hosted->pluginScratchView.setDataToReferTo(
            hosted->pluginScratchChannelData.data(),
            hosted->pluginProcessChannelCount,
            numSamples);
        hosted->pluginScratchView.clear();
        hosted->instrument->processBlock(hosted->pluginScratchView, midiBuffer);

        const int pluginChannels = hosted->pluginScratchView.getNumChannels();
        if (pluginChannels > 0)
        {
            buffer.copyFrom(0, 0, hosted->pluginScratchView, 0, 0, numSamples);
            if (buffer.getNumChannels() > 1)
            {
                if (pluginChannels > 1)
                    buffer.copyFrom(1, 0, hosted->pluginScratchView, 1, 0, numSamples);
                else
                    buffer.copyFrom(1, 0, hosted->pluginScratchView, 0, 0, numSamples);
            }
        }

        for (int ch = 0; ch < juce::jmin(2, buffer.getNumChannels()); ++ch)
            juce::FloatVectorOperations::multiply(buffer.getWritePointer(ch),
                hosted->clipMixGains.getReadPointer(ch), numSamples);
        hosted->tailLeftGain = hosted->clipMixGains.getSample(0, numSamples - 1);
        hosted->tailRightGain = hosted->clipMixGains.getSample(1, numSamples - 1);
        hosted->clipMixPending = false;

    }

    const juce::String getName() const override
    {
        return pluginName.isNotEmpty() ? pluginName : "ExternalMidiPluginClipProcessor";
    }
    bool acceptsMidi() const override { return true; }
    bool producesMidi() const override
    {
        return renderMode == RenderMode::midiSource ||
               (hosted->instrument != nullptr && hosted->instrument->producesMidi());
    }
    double getTailLengthSeconds() const override
    {
        return hosted->instrument != nullptr ? hosted->instrument->getTailLengthSeconds() : 0.0;
    }
    int getNumPrograms() override
    {
        return hosted->instrument != nullptr ? hosted->instrument->getNumPrograms() : 1;
    }
    int getCurrentProgram() override
    {
        return hosted->instrument != nullptr ? hosted->instrument->getCurrentProgram() : 0;
    }
    void setCurrentProgram(int index) override
    {
        if (hosted->instrument != nullptr)
            hosted->instrument->setCurrentProgram(index);
    }
    const juce::String getProgramName(int index) override
    {
        return hosted->instrument != nullptr ? hosted->instrument->getProgramName(index) : juce::String();
    }
    void changeProgramName(int index, const juce::String &newName) override
    {
        if (hosted->instrument != nullptr)
            hosted->instrument->changeProgramName(index, newName);
    }
    void getStateInformation(juce::MemoryBlock &destData) override
    {
        if (hosted->instrument != nullptr)
        {
            hosted->instrument->getStateInformation(destData);
            if (!destData.isEmpty())
            {
                const juce::ScopedLock lock(hosted->pluginStateLock);
                hosted->lastKnownHostedState = destData;
            }
        }
    }
    void setStateInformation(const void *data, int sizeInBytes) override
    {
        juce::MemoryBlock incomingState(data, (size_t)juce::jmax(0, sizeInBytes));
        {
            const juce::ScopedLock lock(hosted->pluginStateLock);
            if (hosted->lastKnownHostedState == incomingState) return;
            hosted->lastKnownHostedState = incomingState;
        }
        if (hosted->instrument != nullptr && !incomingState.isEmpty())
            hosted->instrument->setStateInformation(incomingState.getData(),
                                            (int)incomingState.getSize());
    }
    bool isBusesLayoutSupported(const BusesLayout &layouts) const override
    {
        const auto output = layouts.getMainOutputChannelSet();
        return output == juce::AudioChannelSet::mono() ||
               output == juce::AudioChannelSet::stereo();
    }
    bool hasEditor() const override
    {
        return hosted->instrument != nullptr && hosted->instrument->hasEditor();
    }
    juce::AudioProcessorEditor *createEditor() override
    {
        return hosted->instrument != nullptr ? hosted->instrument->createEditor() : nullptr;
    }

    juce::AudioPluginInstance *getHostedInstrumentProcessor() const noexcept
    {
        return hosted->instrument.get();
    }

    bool isEditorReady() const noexcept
    {
        return hosted->editorReady.load(std::memory_order_relaxed);
    }

private:
    std::atomic<bool> detached{false};
    std::array<std::atomic<bool>, 16 * 128> heldNoteKeys{};
    RenderMode renderMode = RenderMode::standalone;
    std::shared_ptr<HostedInstrument> hosted = std::make_shared<HostedInstrument>();
    void prepareClipMixControls(int numSamples)
    {
        if (hosted->clipMixPending) return;
        juce::FloatVectorOperations::fill(hosted->clipMixGains.getWritePointer(0),
                                          hosted->tailLeftGain, numSamples);
        juce::FloatVectorOperations::fill(hosted->clipMixGains.getWritePointer(1),
                                          hosted->tailRightGain, numSamples);
        std::fill_n(hosted->clipMixPriorities.begin(), numSamples,
                    -std::numeric_limits<double>::infinity());
        hosted->clipMixPending = true;
    }

    void publishClipMixControls(double blockStart, double blockEnd, double sr,
                                int numSamples, bool hostPlaying, bool livePreview)
    {
        // All region schedulers run before the shared render, including the
        // offline graph's MIDI sources. Only audio-thread code touches these arrays.
        prepareClipMixControls(numSamples);
        const double start = clipStartSec.load(std::memory_order_relaxed);
        const double end = start + clipLengthSec.load(std::memory_order_relaxed);
        if (!livePreview && (!hostPlaying || blockEnd <= start || blockStart >= end))
            return;
        const int firstSample = livePreview ? 0 : juce::jlimit(0, numSamples,
            (int)std::ceil((start - blockStart) * sr));
        const double priority = livePreview ? std::numeric_limits<double>::infinity() : start;
        const float gain = muted.load(std::memory_order_relaxed) ? 0.0f :
            mixroomUiGainToLinear(clipGainUi.load(std::memory_order_relaxed)) *
            clipExtraGainLinear.load(std::memory_order_relaxed);
        const float pan = clipPanNormalized.load(std::memory_order_relaxed);
        const float leftGain = gain * (pan <= 0.0f ? 1.0f : 1.0f - pan);
        const float rightGain = gain * (pan >= 0.0f ? 1.0f : 1.0f + pan);
        auto *left = hosted->clipMixGains.getWritePointer(0);
        auto *right = hosted->clipMixGains.getWritePointer(1);
        // One synth has one stereo output. The latest active region controls
        // that output; retain its level through gaps so release tails stay attenuated.
        for (int sample = firstSample; sample < numSamples; ++sample)
            if (priority >= hosted->clipMixPriorities[(size_t)sample])
            {
                hosted->clipMixPriorities[(size_t)sample] = priority;
                left[sample] = leftGain;
                right[sample] = rightGain;
            }
    }

    void applyPendingHostedStateIfNeeded()
    {
        juce::MemoryBlock stateToApply;
        {
            const juce::ScopedLock lock(hosted->pluginStateLock);
            stateToApply = hosted->lastKnownHostedState;
        }
        if (hosted->instrument != nullptr && !stateToApply.isEmpty())
            hosted->instrument->setStateInformation(stateToApply.getData(),
                                            (int)stateToApply.getSize());
    }

    void refreshCachedState()
    {
        const auto *state = publishedStateRaw.load(std::memory_order_acquire);
        if (state == nullptr || state == cachedStateRaw)
            return;

        cachedStateRaw = state;
        cachedNotes = &state->notes;
        cachedSourceTempoBpm = state->sourceTempoBpm;
        pendingTimelineReset = true;
    }

    void drainRetiredStates()
    {
        constexpr uint64_t kRetireAfterRenderGenerations = 16;
        const uint64_t currentGeneration =
            renderGeneration.load(std::memory_order_acquire);
        for (auto it = retiredStates.begin(); it != retiredStates.end();)
        {
            const bool renderGraceElapsed =
                currentGeneration >= it->retiredAtRenderGeneration &&
                (currentGeneration - it->retiredAtRenderGeneration) >=
                    kRetireAfterRenderGenerations;
            if (!renderGraceElapsed)
            {
                ++it;
                continue;
            }

            it = retiredStates.erase(it);
        }
    }

    bool applyPendingLiveMidiPanic(juce::MidiBuffer &midiBuffer) noexcept
    {
        const auto request = liveMidiPanicRequest.exchange(
            0, std::memory_order_acq_rel);
        if (request == 0)
            return false;

        LiveMidiEvent dropped;
        while (dequeueLiveMidiEventLockFree(dropped))
        {
        }

        for (std::size_t key = 0; key < activeLiveNotes.size(); ++key)
        {
            if (!activeLiveNotes.test(key))
                continue;
            const int channel = (int)(key / 128) + 1;
            const int pitch = (int)(key % 128);
            midiBuffer.addEvent(juce::MidiMessage::noteOff(channel, pitch), 0);
        }
        activeLiveNotes.reset();

        const auto fullMask =
            static_cast<std::uint8_t>(LiveMidiPanicMode::full);
        if ((request & fullMask) != fullMask)
            return false;

        // Release tracked timeline keys before clearing them. Some hosted
        // instruments ignore channel-mode panic controllers, and a sustain
        // pedal can keep an otherwise released voice sounding indefinitely.
        mixroom::appendHostedMidiPauseRelease(
            midiBuffer, activeTimelineNotes, activeTimelinePitches);
        activeTimelineNotes.reset();
        pendingTimelineReset = false;
        sentStoppedIdleAllNotesOff = true;
        return true;
    }

    bool drainPendingLiveMidiEvents(juce::MidiBuffer &midiBuffer)
    {
        std::size_t pendingCount = 0;
        LiveMidiEvent event;
        while (pendingCount < liveMidiBlockEvents.size() &&
               dequeueLiveMidiEventLockFree(event))
        {
            liveMidiBlockEvents[pendingCount++] = event;
        }

        for (std::size_t eventIndex = 0; eventIndex < pendingCount; ++eventIndex)
        {
            const auto &event = liveMidiBlockEvents[eventIndex];
            const int channel = juce::jlimit(1, 16, event.channel);
            const int pitch = juce::jlimit(0, 127, event.pitch);
            const bool isNoteOn = event.noteOn && event.velocity > 0.0f;
            const auto message = isNoteOn
                ? juce::MidiMessage::noteOn(channel, pitch,
                                            juce::jlimit(0.0f, 1.0f, event.velocity))
                : juce::MidiMessage::noteOff(channel, pitch);
            const int key = liveNoteKey(channel, pitch);
            if (isNoteOn)
                activeLiveNotes.set((size_t)key);
            else
                activeLiveNotes.reset((size_t)key);
            midiBuffer.addEvent(message, 0);
        }
        return pendingCount > 0;
    }

    bool enqueueLiveMidiEventLockFree(const LiveMidiEvent &event) noexcept
    {
        LiveMidiEventQueueCell *cell = nullptr;
        std::size_t position = liveMidiEnqueuePosition.load(std::memory_order_relaxed);

        for (;;)
        {
            cell = &liveMidiEventQueue[position & kLiveMidiEventQueueMask];
            const std::size_t sequence = cell->sequence.load(std::memory_order_acquire);
            const auto diff =
                static_cast<std::intptr_t>(sequence) -
                static_cast<std::intptr_t>(position);
            if (diff == 0)
            {
                if (liveMidiEnqueuePosition.compare_exchange_weak(
                        position,
                        position + 1,
                        std::memory_order_relaxed))
                    break;
            }
            else if (diff < 0)
            {
                return false;
            }
            else
            {
                position = liveMidiEnqueuePosition.load(std::memory_order_relaxed);
            }
        }

        cell->event = event;
        cell->sequence.store(position + 1, std::memory_order_release);
        return true;
    }

    bool dequeueLiveMidiEventLockFree(LiveMidiEvent &event) noexcept
    {
        LiveMidiEventQueueCell *cell = nullptr;
        std::size_t position = liveMidiDequeuePosition.load(std::memory_order_relaxed);

        for (;;)
        {
            cell = &liveMidiEventQueue[position & kLiveMidiEventQueueMask];
            const std::size_t sequence = cell->sequence.load(std::memory_order_acquire);
            const auto diff =
                static_cast<std::intptr_t>(sequence) -
                static_cast<std::intptr_t>(position + 1);
            if (diff == 0)
            {
                if (liveMidiDequeuePosition.compare_exchange_weak(
                        position,
                        position + 1,
                        std::memory_order_relaxed))
                    break;
            }
            else if (diff < 0)
            {
                return false;
            }
            else
            {
                position = liveMidiDequeuePosition.load(std::memory_order_relaxed);
            }
        }

        event = cell->event;
        cell->sequence.store(
            position + kLiveMidiEventQueueCapacity,
            std::memory_order_release);
        return true;
    }

    static int liveNoteKey(int channel, int pitch)
    {
        return (juce::jlimit(1, 16, channel) - 1) * 128 +
               juce::jlimit(0, 127, pitch);
    }

    void sendAllNotesOff(juce::MidiBuffer &midiBuffer, int samplePosition)
    {
        for (std::size_t key = 0; key < activeLiveNotes.size(); ++key)
            if (activeLiveNotes.test(key))
                midiBuffer.addEvent(juce::MidiMessage::noteOff(
                    (int)(key / 128) + 1, (int)(key % 128)), samplePosition);
        for (std::size_t i = 0; i < activeTimelineNotes.size(); ++i)
            if (activeTimelineNotes.test(i))
                midiBuffer.addEvent(juce::MidiMessage::noteOff(1, activeTimelinePitches[i]), samplePosition);
    }

    void appendTimelineMidiEvents(juce::MidiBuffer &midiBuffer,
                                  double sr,
                                  double blockStart,
                                  double blockEnd,
                                  int numSamples)
    {
        const double clipStart = clipStartSec.load(std::memory_order_relaxed);
        const double clipLength = clipLengthSec.load(std::memory_order_relaxed);
        const double clipEnd = clipStart + clipLength;
        if (blockEnd <= clipStart || blockStart >= clipEnd)
            return;

        const int writeStart = juce::jlimit(
            0, numSamples, (int)std::ceil((clipStart - blockStart) * sr));
        const int writeEnd = juce::jlimit(
            0, numSamples, (int)std::ceil((clipEnd - blockStart) * sr));
        const int framesToRender = juce::jmax(0, writeEnd - writeStart);
        if (framesToRender <= 0)
            return;

        const double inFile = fileOffsetSec.load(std::memory_order_relaxed);
        const double safeRatio = juce::jmax(0.05, tempoPlaybackRatio.load(std::memory_order_relaxed));
        juce::ignoreUnused(preserveTempoPitch.load(std::memory_order_relaxed));
        const double sourceSecPerBeat =
            60.0 / juce::jlimit(1.0, 400.0, cachedSourceTempoBpm);
        const double blockTimelineStartSec = blockStart + ((double)writeStart / sr);
        const double blockTimelineEndSec =
            blockTimelineStartSec + ((double)framesToRender / sr);
        const double roundedBlockSourceStartSec =
            ((blockTimelineStartSec - clipStart) * safeRatio) + inFile;
        const double blockSourceStartSec =
            mixroom::timelineMidiAdmissionSourceStartSec(
                blockStart,
                blockEnd,
                clipStart,
                roundedBlockSourceStartSec,
                inFile);
        const double blockSourceEndSec =
            ((blockTimelineEndSec - clipStart) * safeRatio) + inFile;
        const int transposeSemitones =
            (int)std::lround((double)pitchSemitones.load(std::memory_order_relaxed));

        const int timelineNoteCount =
            juce::jmin(cachedNotes->size(), (int)kMaxTimelineMidiNotes);
        for (int noteIndex = 0; noteIndex < timelineNoteCount; ++noteIndex)
        {
            const auto &note = cachedNotes->getReference(noteIndex);
            const double noteStartSourceSec = note.startBeat * sourceSecPerBeat;
            const double noteLengthSourceSec =
                juce::jmax(0.001, note.lengthBeats * sourceSecPerBeat);
            const double noteEndSourceSec =
                noteStartSourceSec + noteLengthSourceSec;
            if (noteEndSourceSec <= blockSourceStartSec ||
                noteStartSourceSec >= blockSourceEndSec)
            {
                continue;
            }

            const int channel = 1;
            const int pitch = juce::jlimit(0, 127, note.pitch + transposeSemitones);
            const auto velocity =
                juce::uint8(juce::jlimit(1, 127, (int)std::lround(
                    juce::jlimit(0.0, 1.0, note.velocity) * 127.0)));

            if (noteStartSourceSec >= blockSourceStartSec &&
                noteStartSourceSec < blockSourceEndSec)
            {
                const double timelineOffsetSec =
                    (noteStartSourceSec - blockSourceStartSec) / safeRatio;
                const int samplePosition = juce::jlimit(
                    writeStart,
                    juce::jmax(writeStart, numSamples - 1),
                    writeStart + (int)std::floor(timelineOffsetSec * sr));
                midiBuffer.addEvent(
                    juce::MidiMessage::noteOn(channel, pitch, velocity),
                    samplePosition);
                activeTimelinePitches[(size_t)noteIndex] = pitch;
                activeTimelineNotes.set((size_t)noteIndex);
            }

            if (noteEndSourceSec > blockSourceStartSec &&
                noteEndSourceSec <= blockSourceEndSec)
            {
                const double timelineOffsetSec =
                    (noteEndSourceSec - blockSourceStartSec) / safeRatio;
                const int samplePosition = juce::jlimit(
                    writeStart,
                    juce::jmax(writeStart, numSamples - 1),
                    writeStart + (int)std::ceil(timelineOffsetSec * sr));
                midiBuffer.addEvent(
                    juce::MidiMessage::noteOff(channel, pitch),
                    samplePosition);
                activeTimelineNotes.reset((size_t)noteIndex);
            }
        }
    }

    juce::String pluginIdentifier;
    juce::String pluginName;
    std::atomic<double> clipStartSec{0.0};
    std::atomic<double> clipLengthSec{0.0};
    std::atomic<double> fileOffsetSec{0.0};
    std::atomic<bool> muted{false};
    std::atomic<float> clipGainUi{SimpleGainProcessor::kUiUnity};
    std::atomic<float> clipExtraGainLinear{1.0f};
    std::atomic<float> clipPanNormalized{0.0f};
    std::atomic<float> pitchSemitones{0.0f};
    std::atomic<double> tempoPlaybackRatio{1.0};
    std::atomic<bool> preserveTempoPitch{true};
    std::atomic<double> *blockTransportStartSec = nullptr;
    std::atomic<double> *hostSampleRate = nullptr;
    std::atomic<bool> *isPlaying = nullptr;
    std::shared_ptr<const PendingState> publishedState;
    std::atomic<const PendingState *> publishedStateRaw{nullptr};
    struct RetiredPendingState
    {
        std::shared_ptr<const PendingState> state;
        uint64_t retiredAtRenderGeneration = 0;
    };
    std::vector<RetiredPendingState> retiredStates;
    std::atomic<uint64_t> renderGeneration{0};
    const PendingState *cachedStateRaw = nullptr;
    juce::Array<TimelineMidiNote> emptyCachedNotes;
    const juce::Array<TimelineMidiNote> *cachedNotes = &emptyCachedNotes;
    double cachedSourceTempoBpm = 120.0;
    bool pendingTimelineReset = true;
    bool sentStoppedIdleAllNotesOff = false;
    static constexpr std::size_t kLiveMidiEventQueueCapacity = 512;
    static constexpr std::size_t kLiveMidiEventQueueMask =
        kLiveMidiEventQueueCapacity - 1;
    static constexpr std::size_t kMaxLiveMidiNotes = 16 * 128;
    static constexpr std::size_t kMaxTimelineMidiNotes = 16384;
    static constexpr int kLiveMidiPanicReservedBytes = 65536;
    static_assert((kLiveMidiEventQueueCapacity & kLiveMidiEventQueueMask) == 0,
                  "Live MIDI event queue capacity must be a power of two.");
    struct LiveMidiEventQueueCell
    {
        std::atomic<std::size_t> sequence{0};
        LiveMidiEvent event;
    };
    std::array<LiveMidiEventQueueCell, kLiveMidiEventQueueCapacity> liveMidiEventQueue{};
    std::array<LiveMidiEvent, kLiveMidiEventQueueCapacity> liveMidiBlockEvents{};
    std::atomic<std::size_t> liveMidiEnqueuePosition{0};
    std::atomic<std::size_t> liveMidiDequeuePosition{0};
    std::bitset<kMaxLiveMidiNotes> activeLiveNotes;
    std::bitset<kMaxTimelineMidiNotes> activeTimelineNotes;
    std::array<int, kMaxTimelineMidiNotes> activeTimelinePitches{};
    std::atomic<std::uint8_t> liveMidiPanicRequest{0};
    juce::MidiBuffer processMidiBuffer;
    std::atomic<double> steadyBlockStartSec{std::numeric_limits<double>::quiet_NaN()};
    std::atomic<bool> steadyWasPlaying{false};
    static constexpr int kMaxHostedPluginScratchChannels = 64;
};

bool resolveHostedInstrumentPluginDescription(const juce::KnownPluginList &pluginList,
                                              const juce::String &identifier,
                                              juce::PluginDescription &description)
{
    if (!resolveKnownPluginDescription(pluginList, identifier, description))
        return false;
    return description.isInstrument;
}

std::unique_ptr<juce::AudioPluginInstance> createInstrumentPluginInstanceFromIdentifier(
    juce::AudioPluginFormatManager &pluginFormatManager,
    const juce::KnownPluginList &pluginList,
    const juce::String &instrumentId,
    double sampleRate,
    int blockSize,
    juce::String &resolvedPluginName,
    juce::String &error,
    bool &matchedExternalInstrument)
{
    matchedExternalInstrument = false;
    const auto requestedId = instrumentId.trim();
    if (requestedId.isEmpty())
        return {};

    juce::PluginDescription description;
    const bool resolvedExternal =
        resolveHostedInstrumentPluginDescription(pluginList, requestedId, description);
    if (resolvedExternal)
    {
        matchedExternalInstrument = true;
    }
    else if (resolvePluginDescriptionFromFile(
                 pluginFormatManager,
                 requestedId,
                 description,
                 true,
                 false))
    {
        matchedExternalInstrument = true;
    }
    else if (looksLikeHostedPluginIdentifier(requestedId))
    {
        matchedExternalInstrument = true;
        description.fileOrIdentifier = requestedId;
#if JUCE_MAC || JUCE_WINDOWS
        if (requestedId.toLowerCase().endsWith(".vst3"))
            description.pluginFormatName = "VST3";
#endif
#if JUCE_MAC
        if (requestedId.toLowerCase().startsWith("audiounit"))
            description.pluginFormatName = "AudioUnit";
#endif
#if JUCE_IOS
        description.pluginFormatName = "AudioUnit";
#endif
    }
    else
    {
        return {};
    }

    if (isHostedPluginIdentifierQuarantined(requestedId))
    {
        error = "plugin is quarantined after a previous crash during load";
        return {};
    }

    HostedPluginLoadAttemptScope loadAttempt(
        requestedId,
        "MIDI instrument plugin instance load");

    std::unique_ptr<juce::AudioPluginInstance> instance;
    try
    {
        instance = pluginFormatManager.createPluginInstance(
            description,
            sampleRate,
            blockSize,
            error);
    }
    catch (const std::exception &exception)
    {
        error = "exception: " + juce::String(exception.what());
    }
    catch (...)
    {
        error = "unknown exception";
    }

    if (instance == nullptr)
        return {};

    instance->enableAllBuses();
    instance->setRateAndBufferSizeDetails(sampleRate, blockSize);

    resolvedPluginName =
        description.name.isNotEmpty() ? description.name : instance->getName();
    if (!instance->acceptsMidi() && !resolvedExternal)
    {
        matchedExternalInstrument = false;
        return {};
    }
    return instance;
}

std::unique_ptr<juce::AudioProcessor> createMidiClipProcessorFromState(
    juce::AudioPluginFormatManager &pluginFormatManager,
    const juce::KnownPluginList &pluginList,
    const juce::String &instrumentId,
    const juce::String &instrumentName,
    const juce::Array<TimelineMidiNote> &notes,
    const juce::NamedValueSet &params,
    double sourceTempoBpm,
    std::atomic<double> *blockTransportStartSecPtr,
    std::atomic<double> *hostSampleRatePtr,
    std::atomic<bool> *isPlayingPtr,
    juce::String &error)
{
    const double sampleRate =
        hostSampleRatePtr != nullptr
            ? juce::jmax(1.0, hostSampleRatePtr->load(std::memory_order_relaxed))
            : 44100.0;
    const int blockSize = 512;

    juce::String resolvedPluginName;
    bool matchedExternalInstrument = false;
    if (auto instance = createInstrumentPluginInstanceFromIdentifier(
            pluginFormatManager,
            pluginList,
            instrumentId,
            sampleRate,
            blockSize,
            resolvedPluginName,
            error,
            matchedExternalInstrument))
    {
        auto processor = std::make_unique<ExternalMidiPluginClipProcessor>(
            std::move(instance),
            instrumentId,
            resolvedPluginName.isNotEmpty() ? resolvedPluginName : instrumentName,
            blockTransportStartSecPtr,
            hostSampleRatePtr,
            isPlayingPtr);
        processor->setMidiData(
            notes,
            instrumentId,
            instrumentName,
            params,
            sourceTempoBpm);
        return processor;
    }

    if (matchedExternalInstrument)
        return {};

    if (!TimelineMidiClipProcessor::canResolveSampledInstrument(
            instrumentId,
            instrumentName))
    {
        error = "Could not resolve MIDI instrument '" + instrumentId + "'.";
        return {};
    }

    auto processor = std::make_unique<TimelineMidiClipProcessor>(
        blockTransportStartSecPtr,
        hostSampleRatePtr,
        isPlayingPtr);
    processor->setMidiData(
        notes,
        instrumentId,
        instrumentName,
        params,
        sourceTempoBpm);
    return processor;
}

double getKnownDeviceSampleRate(const juce::AudioDeviceManager &deviceManager, double fallbackRate)
{
    if (auto *device = deviceManager.getCurrentAudioDevice())
    {
        const double sr = device->getCurrentSampleRate();
        if (sr > 1000.0)
            return sr;
    }
    return fallbackRate;
}

int getKnownDeviceBufferSize(const juce::AudioDeviceManager &deviceManager, int fallbackBufferSize)
{
    if (auto *device = deviceManager.getCurrentAudioDevice())
    {
        const int bs = device->getCurrentBufferSizeSamples();
        if (bs > 0)
            return bs;
    }
    return fallbackBufferSize;
}

class OfflineExportPlayHead final : public juce::AudioPlayHead
{
public:
    void setTransport(double timeSeconds, double sampleRate, double bpm, bool isPlaying)
    {
        juce::AudioPlayHead::PositionInfo next;
        const double safeSeconds = juce::jmax(0.0, timeSeconds);
        const double safeSampleRate = sampleRate > 0.0 ? sampleRate : 44100.0;
        const double safeBpm = juce::jlimit(1.0, 400.0, bpm);
        const double ppq = safeSeconds * safeBpm / 60.0;
        constexpr int numerator = 4;
        constexpr int denominator = 4;
        const double beatsPerBar =
            (double)numerator * (4.0 / (double)denominator);
        const double lastBarStartPpq =
            std::floor(ppq / juce::jmax(1.0, beatsPerBar)) *
            juce::jmax(1.0, beatsPerBar);

        next.setTimeInSeconds(safeSeconds);
        next.setTimeInSamples((int64_t)std::llround(safeSeconds * safeSampleRate));
        next.setBpm(safeBpm);
        next.setTimeSignature(juce::AudioPlayHead::TimeSignature{numerator, denominator});
        next.setPpqPosition(ppq);
        next.setPpqPositionOfLastBarStart(lastBarStartPpq);
        next.setIsPlaying(isPlaying);
        next.setIsRecording(false);
        position = next;
    }

    juce::Optional<juce::AudioPlayHead::PositionInfo> getPosition() const override
    {
        return position;
    }

private:
    juce::AudioPlayHead::PositionInfo position;
};

void prepareGraphForOfflineRender(juce::AudioProcessorGraph &graph,
                                  double sampleRate,
                                  int blockSize)
{
    graph.setNonRealtime(true);
    graph.setPlayConfigDetails(0, 2, sampleRate, blockSize);
    graph.releaseResources();
    graph.prepareToPlay(sampleRate, blockSize);
    graph.reset();
}

void connectStereo(juce::AudioProcessorGraph &graph,
                   juce::AudioProcessorGraph::NodeID src,
                   juce::AudioProcessorGraph::NodeID dst,
                   juce::AudioProcessorGraph::UpdateKind updateKind)
{
    for (int ch = 0; ch < 2; ++ch)
        graph.addConnection({{src, ch}, {dst, ch}}, updateKind);
}

void disconnectStereo(juce::AudioProcessorGraph &graph,
                      juce::AudioProcessorGraph::NodeID src,
                      juce::AudioProcessorGraph::NodeID dst,
                      juce::AudioProcessorGraph::UpdateKind updateKind)
{
    for (int ch = 0; ch < 2; ++ch)
        graph.removeConnection({{src, ch}, {dst, ch}}, updateKind);
}

void clearStereoConnectionsBetweenNodes(
    juce::AudioProcessorGraph &graph,
    const juce::Array<juce::AudioProcessorGraph::NodeID> &nodeIds,
    juce::AudioProcessorGraph::UpdateKind updateKind)
{
    std::unordered_set<juce::uint32> localNodeUids;
    localNodeUids.reserve((size_t)nodeIds.size());
    for (auto nodeId : nodeIds)
        localNodeUids.insert(nodeId.uid);

    juce::Array<juce::AudioProcessorGraph::Connection> toRemove;
    for (const auto &connection : graph.getConnections())
    {
        if (connection.source.channelIndex < 0 || connection.source.channelIndex >= 2 ||
            connection.destination.channelIndex < 0 || connection.destination.channelIndex >= 2)
            continue;
        if (localNodeUids.find(connection.source.nodeID.uid) == localNodeUids.end() ||
            localNodeUids.find(connection.destination.nodeID.uid) == localNodeUids.end())
            continue;
        toRemove.add(connection);
    }

    for (const auto &connection : toRemove)
        graph.removeConnection(connection, updateKind);
}
} // namespace

// ============================================================
// Singleton
// ============================================================
JuceEngine &JuceEngine::get()
{
    // The engine is explicitly quiesced by the application-termination
    // boundary. Keeping its storage alive until process exit prevents C++
    // static teardown from racing platform audio or dispatch callbacks.
    static JuceEngine *instance = new JuceEngine();
    return *instance;
}

// ============================================================
// Ctor / Dtor
// ============================================================
JuceEngine::JuceEngine()
{
    // Nothing heavy here – all real init happens in initialiseEngine()
    rows.reserve(kInitialRowReserve);
    clips.reserve(kInitialClipReserve);
    for (std::size_t i = 0; i < liveMidiInputAudioQueue.size(); ++i)
        liveMidiInputAudioQueue[i].sequence.store(i, std::memory_order_relaxed);
}

JuceEngine::~JuceEngine()
{
    stopTimer();
}

struct JuceEngine::PreparedMidiClipLoad
{
    int clipId = -1;
    int rowId = -1;
    juce::String instrumentId;
    juce::String instrumentName;
    juce::Array<TimelineMidiNote> notes;
    juce::NamedValueSet params;
    double sourceTempoBpm = 120.0;
    double startSec = 0.0;
    double lengthSec = 0.0;
    double inFileOffsetSec = 0.0;
    std::int64_t loadRequestId = 0;
    std::uint64_t engineGeneration = 0;
    std::shared_ptr<DecodedClipAudioAsset> audio;
    mixroom::midi::ClipSchedulePtr generalMidi;
    std::unique_ptr<juce::AudioProcessor> processor;
};

bool JuceEngine::isBuiltInMidiInstrumentIdentifier(
    const juce::String &instrumentId)
{
    const auto id = instrumentId.trim().toLowerCase();
    return id.startsWith("mixroom.") ||
           id.startsWith("sfz.") ||
           id.startsWith("sfz_asset:");
}

bool JuceEngine::attachAudioCallbackIfAllowed(
    juce::AudioIODeviceCallback *callback)
{
    if (callback == nullptr || isApplicationTerminating())
        return false;

    deviceManager.addAudioCallback(callback);
    if (!isApplicationTerminating())
        return true;

    deviceManager.removeAudioCallback(callback);
    return false;
}

juce::Array<juce::NamedValueSet> JuceEngine::getQuarantinedHostedPlugins() const
{
    juce::Array<juce::NamedValueSet> records;
    const auto dir = hostedPluginGuardDirectory();
    if (!dir.isDirectory())
        return records;

    juce::DirectoryIterator iter(
        dir,
        false,
        "quarantined-*.txt",
        juce::File::findFiles);
    while (iter.next())
    {
        const auto file = iter.getFile();
        const auto lines = juce::StringArray::fromLines(file.loadFileAsString());
        if (lines.size() == 0)
            continue;

        juce::NamedValueSet record;
        record.set("pluginId", lines[0].trim());
        record.set("reason", lines.size() > 1 ? lines[1].trim() : "previous-crash");
        record.set("timestamp", lines.size() > 2 ? lines[2].trim() : juce::String());
        records.add(record);
    }
    return records;
}

bool JuceEngine::isHostedPluginQuarantined(const juce::String &pluginId) const
{
    return isHostedPluginIdentifierQuarantined(pluginId);
}

void JuceEngine::clearHostedPluginQuarantine(const juce::String &pluginId)
{
    const auto trimmed = pluginId.trim();
    if (trimmed.isEmpty())
        return;

    auto file = hostedPluginQuarantineFile(trimmed);
    if (file.existsAsFile())
        file.deleteFile();
}

void JuceEngine::clearAllHostedPluginQuarantines()
{
    const auto dir = hostedPluginGuardDirectory();
    if (!dir.isDirectory())
        return;

    juce::DirectoryIterator iter(
        dir,
        false,
        "quarantined-*.txt",
        juce::File::findFiles);
    while (iter.next())
        iter.getFile().deleteFile();
}

void JuceEngine::logCurrentAudioDeviceState(const juce::String &reason) const
{
    auto *device = deviceManager.getCurrentAudioDevice();
    if (device == nullptr)
    {
        juceLogToFlutter(("AudioDevice[" + reason + "]: none").toRawUTF8());
        return;
    }

    const auto inActive = device->getActiveInputChannels().countNumberOfSetBits();
    const auto outActive = device->getActiveOutputChannels().countNumberOfSetBits();
    const auto inTotal = device->getInputChannelNames().size();
    const auto outTotal = device->getOutputChannelNames().size();
    const double sampleRate =
        getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed));
    const int bufferSize = getKnownDeviceBufferSize(deviceManager, 512);

    juceLogToFlutter(("AudioDevice[" + reason + "]: " + device->getName() +
                      " sr=" + juce::String(sampleRate, 2) +
                      " bs=" + juce::String(bufferSize) +
                      " inActive=" + juce::String(inActive) +
                      " outActive=" + juce::String(outActive) +
                      " inTotal=" + juce::String(inTotal) +
                      " outTotal=" + juce::String(outTotal))
                         .toRawUTF8());
}

bool JuceEngine::applyPreferredAudioDeviceSetup(int desiredInputChannels,
                                                bool forceReopen,
                                                const juce::String &reason,
                                                double requestedSampleRate,
                                                int requestedBufferSize)
{
    desiredInputChannels = juce::jmax(0, desiredInputChannels);
    const int previousDesiredInputs =
        desiredInputOpenChannels.load(std::memory_order_relaxed);

    double effectiveSampleRate = requestedSampleRate > 1000.0
                                     ? requestedSampleRate
                                     : preferredAudioSampleRate.load(std::memory_order_relaxed);
    int effectiveBufferSize = requestedBufferSize > 0
                                  ? requestedBufferSize
                                  : preferredAudioBufferSize.load(std::memory_order_relaxed);
    if (effectiveSampleRate > 1000.0)
        effectiveSampleRate = juce::jlimit(8000.0, 192000.0, effectiveSampleRate);
    if (effectiveBufferSize > 0)
        effectiveBufferSize = juce::jlimit(16, 8192, effectiveBufferSize);

    auto setup = deviceManager.getAudioDeviceSetup();
    const auto currentSetup = setup;
    if (effectiveSampleRate > 1000.0)
        setup.sampleRate = effectiveSampleRate;
    if (effectiveBufferSize > 0)
        setup.bufferSize = effectiveBufferSize;
    if (setup.outputDeviceName.isEmpty())
    {
        const auto currentOutputName = getCurrentOutputDeviceName();
        if (currentOutputName.isNotEmpty())
            setup.outputDeviceName = currentOutputName;
    }
    setup.useDefaultInputChannels = false;
    setup.inputChannels.clear();

    if (desiredInputChannels > 0)
    {
#if JUCE_MAC && !JUCE_IOS
        const auto safeInputName =
            chooseSafeMacInputDeviceName(preferredInputDeviceName, setup.inputDeviceName);
        if (safeInputName.isEmpty())
        {
            desiredInputOpenChannels.store(0, std::memory_order_relaxed);
            juceLogToFlutter(("setAudioDeviceSetup blocked [" + reason +
                              "]: no non-Bluetooth macOS input device available")
                                 .toRawUTF8());
            return false;
        }
        if (safeInputName != preferredInputDeviceName)
            juceLogToFlutter(("Using non-Bluetooth input device: " + safeInputName).toRawUTF8());
        preferredInputDeviceName = safeInputName;
        setup.inputDeviceName = safeInputName;
#else
        if (preferredInputDeviceName.isNotEmpty())
            setup.inputDeviceName = preferredInputDeviceName;
#endif
        desiredInputChannels = juce::jlimit(1, 32, desiredInputChannels);
        for (int ch = 0; ch < desiredInputChannels; ++ch)
            setup.inputChannels.setBit(ch);
    }
    else if (preferredInputDeviceName.isNotEmpty())
    {
        setup.inputDeviceName = preferredInputDeviceName;
    }

    desiredInputOpenChannels.store(desiredInputChannels, std::memory_order_relaxed);

    const bool nonBufferSetupChanged =
        currentSetup.useDefaultOutputChannels != setup.useDefaultOutputChannels ||
        currentSetup.outputDeviceName != setup.outputDeviceName ||
        currentSetup.outputChannels != setup.outputChannels ||
        currentSetup.useDefaultInputChannels != setup.useDefaultInputChannels ||
        currentSetup.inputDeviceName != setup.inputDeviceName ||
        currentSetup.inputChannels != setup.inputChannels;
    const bool sampleRateChanged =
        effectiveSampleRate > 1000.0 &&
        std::abs(currentSetup.sampleRate - setup.sampleRate) >= 1.0;
    const bool bufferSizeChanged =
        effectiveBufferSize > 0 && currentSetup.bufferSize != setup.bufferSize;

    const auto routeMatchesDesiredInputs = [&]() -> bool
    {
        auto *device = deviceManager.getCurrentAudioDevice();
        if (device == nullptr)
            return false;

        const int activeOutputs = device->getActiveOutputChannels().countNumberOfSetBits();
        if (activeOutputs <= 0)
            return false;

        const int activeInputs = device->getActiveInputChannels().countNumberOfSetBits();
        if (desiredInputChannels <= 0)
            return true;

        int availableInputs = device->getInputChannelNames().size();
        if (availableInputs <= 0)
            availableInputs = activeInputs;
        const int expectedInputs = juce::jlimit(
            1,
            32,
            juce::jmin(desiredInputChannels, juce::jmax(1, availableInputs)));
        return activeInputs >= expectedInputs;
    };

    if (!nonBufferSetupChanged &&
        !sampleRateChanged &&
        !bufferSizeChanged &&
        routeMatchesDesiredInputs())
    {
        const double sr =
            getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed));
        if (sr > 1000.0)
            hostSampleRateAtomic.store(sr, std::memory_order_relaxed);
        desiredInputOpenChannels.store(desiredInputChannels, std::memory_order_relaxed);
        return true;
    }

    if (currentSetup.useDefaultInputChannels == setup.useDefaultInputChannels &&
        currentSetup.inputDeviceName == setup.inputDeviceName &&
        currentSetup.outputDeviceName == setup.outputDeviceName &&
        currentSetup.inputChannels == setup.inputChannels &&
        (effectiveSampleRate <= 1000.0 || std::abs(currentSetup.sampleRate - setup.sampleRate) < 1.0) &&
        (effectiveBufferSize <= 0 || currentSetup.bufferSize == setup.bufferSize) &&
        !forceReopen)
    {
        return true;
    }

    const bool detachLiveCallback = forceReopen && metronomeCallback != nullptr;
    if (detachLiveCallback)
        deviceManager.removeAudioCallback(metronomeCallback.get());

    if (forceReopen)
        ignoredDeviceChangeCallbacks.fetch_add(1, std::memory_order_acq_rel);

    juce::String error = deviceManager.setAudioDeviceSetup(setup, forceReopen);
    if (!error.isEmpty() && !forceReopen)
    {
        error = deviceManager.setAudioDeviceSetup(setup, true);
    }

    if (!error.isEmpty())
    {
        if (detachLiveCallback)
            attachAudioCallbackIfAllowed(metronomeCallback.get());
        if (forceReopen)
            ignoredDeviceChangeCallbacks.fetch_sub(1, std::memory_order_acq_rel);
        juceLogToFlutter(("setAudioDeviceSetup failed [" + reason + "]: " + error).toRawUTF8());
        logCurrentAudioDeviceState(reason + "-error");
        desiredInputOpenChannels.store(previousDesiredInputs, std::memory_order_relaxed);
        return false;
    }

    if (!routeMatchesDesiredInputs())
    {
        if (detachLiveCallback)
            attachAudioCallbackIfAllowed(metronomeCallback.get());
        juceLogToFlutter(("setAudioDeviceSetup route mismatch [" + reason + "]").toRawUTF8());
        logCurrentAudioDeviceState(reason + "-post-verify-mismatch");
        desiredInputOpenChannels.store(previousDesiredInputs, std::memory_order_relaxed);
        return false;
    }

    if (detachLiveCallback)
        attachAudioCallbackIfAllowed(metronomeCallback.get());

    const double sr =
        getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed));
    if (sr > 1000.0)
        hostSampleRateAtomic.store(sr, std::memory_order_relaxed);

    armOutputSafetyForCurrentRouteLocked();
    logCurrentAudioDeviceState(reason);
    return true;
}

bool JuceEngine::configureAudioDevice(double sampleRate,
                                      int bufferSize,
                                      int desiredInputChannels,
                                      const juce::String &reason)
{
    if (isV2PlaybackSession())
        return false;
    if (wavCapture.isActive())
    {
        juceLogToFlutter(("configureAudioDevice blocked while recording [" + reason + "]").toRawUTF8());
        return false;
    }

    const double previousSampleRate =
        preferredAudioSampleRate.load(std::memory_order_relaxed);
    const int previousBufferSize =
        preferredAudioBufferSize.load(std::memory_order_relaxed);

    if (sampleRate > 1000.0)
        preferredAudioSampleRate.store(juce::jlimit(8000.0, 192000.0, sampleRate),
                                       std::memory_order_relaxed);
    if (bufferSize > 0)
        preferredAudioBufferSize.store(juce::jlimit(16, 8192, bufferSize),
                                       std::memory_order_relaxed);

    if (desiredInputChannels < 0)
        desiredInputChannels = desiredInputOpenChannels.load(std::memory_order_relaxed);

    const bool applied = applyPreferredAudioDeviceSetup(
        desiredInputChannels,
        true,
        reason,
        preferredAudioSampleRate.load(std::memory_order_relaxed),
        preferredAudioBufferSize.load(std::memory_order_relaxed));

    if (!applied)
    {
        preferredAudioSampleRate.store(previousSampleRate, std::memory_order_relaxed);
        preferredAudioBufferSize.store(previousBufferSize, std::memory_order_relaxed);
    }

    return applied;
}

void JuceEngine::setMidiInputChannelFilter(int channel) noexcept
{
    midiInputChannelFilter.store(juce::jlimit(0, 16, channel),
                                 std::memory_order_relaxed);
}

int JuceEngine::getMidiInputChannelFilter() const noexcept
{
    return midiInputChannelFilter.load(std::memory_order_relaxed);
}

void JuceEngine::requestAudioDeviceRefreshAsync(const juce::String &reason)
{
    if (isV2PlaybackSession())
        return;
    if (!engineInitialized)
        return;

    bool expected = false;
    if (!audioRouteRefreshPending.compare_exchange_strong(
            expected,
            true,
            std::memory_order_acq_rel,
            std::memory_order_relaxed))
    {
        return;
    }

    const auto why = reason;
    if (auto *mm = juce::MessageManager::getInstanceWithoutCreating())
    {
        mm->callAsync([why]
                      {
            auto& engine = JuceEngine::get();
            if (engine.engineInitialized)
                engine.refreshAudioRouteAsync(why);
            engine.audioRouteRefreshPending.store(false, std::memory_order_relaxed); });
        return;
    }

    audioRouteRefreshPending.store(false, std::memory_order_relaxed);
}

void JuceEngine::prepareRecordingInputsAsync(int desiredInputChannels,
                                             const juce::String &reason)
{
    if (isV2PlaybackSession())
        return;
    desiredInputChannels = juce::jmax(0, desiredInputChannels);
    applyPreferredAudioDeviceSetup(desiredInputChannels, true, reason + "-async");
}

bool JuceEngine::prepareRecordingInputs(int desiredInputChannels,
                                        const juce::String &reason)
{
    if (isV2PlaybackSession())
        return false;
    desiredInputChannels = juce::jmax(0, desiredInputChannels);
    return applyPreferredAudioDeviceSetup(desiredInputChannels, !hasRetainedRecordingInput(), reason);
}

bool JuceEngine::preparePlaybackRoute(const juce::String &reason)
{
    if (isV2PlaybackSession())
        return false;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        ensureMasterOutputRouting();
    }

    auto *dev = deviceManager.getCurrentAudioDevice();
    const bool missingOutputRoute =
        (dev == nullptr) || (dev->getActiveOutputChannels().countNumberOfSetBits() <= 0);
    if (!missingOutputRoute)
        return true;

    auto setup = deviceManager.getAudioDeviceSetup();
    setup.inputDeviceName = {};
    setup.useDefaultInputChannels = false;
    setup.inputChannels.clear();
    setup.useDefaultOutputChannels = true;
    const bool detachLiveCallback = metronomeCallback != nullptr;
    if (detachLiveCallback)
        deviceManager.removeAudioCallback(metronomeCallback.get());

    ignoredDeviceChangeCallbacks.fetch_add(1, std::memory_order_acq_rel);
    const auto error = deviceManager.setAudioDeviceSetup(setup, true);
    if (!error.isEmpty())
    {
        if (detachLiveCallback)
            attachAudioCallbackIfAllowed(metronomeCallback.get());
        ignoredDeviceChangeCallbacks.fetch_sub(1, std::memory_order_acq_rel);
        juceLogToFlutter(("preparePlaybackRoute failed [" + reason + "]: " + error).toRawUTF8());
        return false;
    }

    if (detachLiveCallback)
        attachAudioCallbackIfAllowed(metronomeCallback.get());

    const double sr =
        getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed));
    if (sr > 1000.0)
        hostSampleRateAtomic.store(sr, std::memory_order_relaxed);

    armOutputSafetyForCurrentRoute();
    logCurrentAudioDeviceState(reason);
    return true;
}

bool JuceEngine::preparePlaybackGraph(const juce::String &reason)
{
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        ensureMasterOutputRouting();
    }

    auto *device = deviceManager.getCurrentAudioDevice();
    const bool ready =
        device != nullptr &&
        device->getActiveOutputChannels().countNumberOfSetBits() > 0;
    if (!ready)
        juceLogToFlutter(("preparePlaybackGraph failed [" + reason + "]").toRawUTF8());
    return ready;
}

void JuceEngine::refreshAudioRouteAsync(const juce::String &reason)
{
    if (isV2PlaybackSession())
        return;
    applyPreferredAudioDeviceSetup(
        desiredInputOpenChannels.load(std::memory_order_relaxed),
        true,
        reason);
}

void JuceEngine::changeListenerCallback(juce::ChangeBroadcaster *source)
{
    if (source != &deviceManager || !engineInitialized || isV2PlaybackSession())
        return;

    int ignored = ignoredDeviceChangeCallbacks.load(std::memory_order_relaxed);
    while (ignored > 0)
    {
        if (ignoredDeviceChangeCallbacks.compare_exchange_weak(
                ignored,
                ignored - 1,
                std::memory_order_acq_rel,
                std::memory_order_relaxed))
            return;
    }

    if (preparedRecordingState.everPrepared.load(std::memory_order_acquire) &&
        !hasRetainedRecordingInput())
    {
        invalidatePreparedRecording();
        if (onRecordingDeviceChange) onRecordingDeviceChange();
    }

    const double sr =
        getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed));
    if (sr > 1000.0)
        hostSampleRateAtomic.store(sr, std::memory_order_relaxed);
    prepareLiveClipProcessorsForCurrentDevice();

    if (auto *device = deviceManager.getCurrentAudioDevice())
    {
        const int desiredInputs = desiredInputOpenChannels.load(std::memory_order_relaxed);
        const int activeInputs = device->getActiveInputChannels().countNumberOfSetBits();
        if (activeInputs != desiredInputs)
        {
            requestAudioDeviceRefreshAsync("device-change-resync");
            return;
        }
    }

    logCurrentAudioDeviceState("device-change");
    armOutputSafetyForCurrentRoute();

}

void JuceEngine::armOutputSafetyForCurrentRoute() noexcept
{
    armOutputSafetyForCurrentRouteLocked();
}

void JuceEngine::armOutputSafetyForCurrentRouteLocked() noexcept
{
    const int fadeSamples = juce::jlimit(
        64,
        9600,
        (int)std::lround(juce::jmax(
                             8000.0,
                             getKnownDeviceSampleRate(
                                 deviceManager,
                                 hostSampleRateAtomic.load(std::memory_order_relaxed))) *
                         0.05));
    outputSafetyRequestedFadeSamples.store(fadeSamples, std::memory_order_release);
    outputSafetyControlRequest.store(kOutputSafetyRequestFadeIn, std::memory_order_release);
}

void JuceEngine::recordRealtimeAudioCallback(int numSamples,
                                             double sampleRate,
                                             std::int64_t startTicks,
                                             std::int64_t elapsedTicks,
                                             std::int64_t graphTicks) noexcept
{
    if (elapsedTicks <= 0)
        return;

    auto ticksPerSecond = realtimeTicksPerSecond.load(std::memory_order_relaxed);
    if (ticksPerSecond <= 0)
    {
        const auto detectedTicksPerSecond =
            (std::int64_t)juce::Time::getHighResolutionTicksPerSecond();
        std::int64_t expected = 0;
        realtimeTicksPerSecond.compare_exchange_strong(
            expected,
            detectedTicksPerSecond,
            std::memory_order_relaxed,
            std::memory_order_relaxed);
        ticksPerSecond = realtimeTicksPerSecond.load(std::memory_order_relaxed);
    }

    realtimeCallbackCount.fetch_add(1, std::memory_order_relaxed);
    realtimeCallbackTotalTicks.fetch_add((std::uint64_t)elapsedTicks, std::memory_order_relaxed);
    realtimeCallbackLastTicks.store(elapsedTicks, std::memory_order_relaxed);
    updateAtomicMax(realtimeCallbackMaxTicks, elapsedTicks);
    updateAtomicMax(realtimeCallbackMaxSamples, juce::jmax(0, numSamples));

    if (sampleRate > 0.0 && numSamples > 0 && ticksPerSecond > 0)
    {
        const auto budgetTicks =
            (std::int64_t)(((double)ticksPerSecond * (double)numSamples) / sampleRate);
        if (budgetTicks > 0 && elapsedTicks > budgetTicks)
            realtimeCallbackOverBudgetCount.fetch_add(1, std::memory_order_relaxed);
        realtimeCallbackProfile.record(startTicks, elapsedTicks, graphTicks,
                                       budgetTicks, ticksPerSecond);
    }
}

void JuceEngine::resetRealtimePerformanceStats() noexcept
{
#if JUCE_MAC && !JUCE_IOS && JUCE_DEBUG
    const auto* profile = std::getenv("MIXROOM_MIDI_CALLBACK_PROFILE");
    realtimeCallbackProfile.reset(profile != nullptr && profile[0] == '1' && profile[1] == '\0');
#endif
    realtimeTicksPerSecond.store(
        (std::int64_t)juce::Time::getHighResolutionTicksPerSecond(),
        std::memory_order_relaxed);
    realtimeCallbackCount.store(0, std::memory_order_relaxed);
    realtimeCallbackTotalTicks.store(0, std::memory_order_relaxed);
    realtimeCallbackLastTicks.store(0, std::memory_order_relaxed);
    realtimeCallbackMaxTicks.store(0, std::memory_order_relaxed);
    realtimeCallbackOverBudgetCount.store(0, std::memory_order_relaxed);
    realtimeCallbackMaxSamples.store(0, std::memory_order_relaxed);
    graphRebuildImmediateCount.store(0, std::memory_order_relaxed);
    graphRebuildDeferredCount.store(0, std::memory_order_relaxed);
    graphRebuildBatchCommitCount.store(0, std::memory_order_relaxed);
    graphRebuildProjectLoadCommitCount.store(0, std::memory_order_relaxed);
}

void JuceEngine::recordGraphRebuildRequest(bool deferred,
                                           bool batchCommit,
                                           bool projectLoadCommit) noexcept
{
    if (deferred)
    {
        graphRebuildDeferredCount.fetch_add(1, std::memory_order_relaxed);
        return;
    }

    if (batchCommit)
    {
        graphRebuildBatchCommitCount.fetch_add(1, std::memory_order_relaxed);
        return;
    }

    if (projectLoadCommit)
    {
        graphRebuildProjectLoadCommitCount.fetch_add(1, std::memory_order_relaxed);
        return;
    }

    graphRebuildImmediateCount.fetch_add(1, std::memory_order_relaxed);
}

void JuceEngine::commitClipGraphMutationLocked(bool armOutputSafety) noexcept
{
    if (projectClipLoadDepth > 0)
    {
        recordGraphRebuildRequest(true, false, false);
        projectClipLoadNeedsGraphRebuild = true;
        projectClipLoadNeedsOutputSafety =
            projectClipLoadNeedsOutputSafety || armOutputSafety;
        return;
    }

    if (graphMutationBatchDepth > 0)
    {
        recordGraphRebuildRequest(true, false, false);
        graphMutationBatchNeedsRebuild = true;
        graphMutationBatchNeedsOutputSafety =
            graphMutationBatchNeedsOutputSafety || armOutputSafety;
        return;
    }

    recordGraphRebuildRequest(false, false, false);
    requestGraphRebuildAsync(graph);
    if (armOutputSafety)
        armOutputSafetyForCurrentRouteLocked();
}

void JuceEngine::commitGraphMutationLocked(bool armOutputSafety) noexcept
{
    if (graphMutationBatchDepth > 0)
    {
        recordGraphRebuildRequest(true, false, false);
        graphMutationBatchNeedsRebuild = true;
        graphMutationBatchNeedsOutputSafety =
            graphMutationBatchNeedsOutputSafety || armOutputSafety;
        return;
    }

    recordGraphRebuildRequest(false, false, false);
    requestGraphRebuildAsync(graph);
    if (armOutputSafety)
        armOutputSafetyForCurrentRouteLocked();
}

void JuceEngine::refreshMidiInputCallbacks()
{
    const auto devices = juce::MidiInput::getAvailableDevices();
    std::vector<juce::String> nextIds;
    nextIds.reserve((size_t)devices.size());

    for (const auto &device : devices)
    {
        nextIds.push_back(device.identifier);
        const bool alreadyRegistered = std::find(
                                           midiInputCallbackDeviceIds.begin(),
                                           midiInputCallbackDeviceIds.end(),
                                           device.identifier) != midiInputCallbackDeviceIds.end();

        deviceManager.setMidiInputDeviceEnabled(device.identifier, true);
        if (!alreadyRegistered)
        {
            deviceManager.addMidiInputDeviceCallback(device.identifier, this);
            midiInputCallbackDeviceIds.push_back(device.identifier);
        }
    }

    for (auto it = midiInputCallbackDeviceIds.begin();
         it != midiInputCallbackDeviceIds.end();)
    {
        if (std::find(nextIds.begin(), nextIds.end(), *it) != nextIds.end())
        {
            ++it;
            continue;
        }

        deviceManager.removeMidiInputDeviceCallback(*it, this);
        deviceManager.setMidiInputDeviceEnabled(*it, false);
        it = midiInputCallbackDeviceIds.erase(it);
    }

    midiInputCallbacksInitialized.store(true, std::memory_order_relaxed);
}

void JuceEngine::clearMidiInputCallbacks()
{
    for (const auto &id : midiInputCallbackDeviceIds)
    {
        deviceManager.removeMidiInputDeviceCallback(id, this);
        deviceManager.setMidiInputDeviceEnabled(id, false);
    }
    midiInputCallbackDeviceIds.clear();
    midiInputCallbacksInitialized.store(false, std::memory_order_relaxed);
}

// ============================================================
// Initialise / Shutdown
// ============================================================
void JuceEngine::initialiseEngine(const juce::String &v2OutputDeviceName,
                                  double v2OutputSampleRate,
                                  int v2OutputBufferFrames)
{
    const std::lock_guard<std::mutex> lifecycleLock(engineLifecycleMutex);
    juceLogToFlutter("Hello from JuceEngine::initialiseEngine()");

    if (isApplicationTerminating())
    {
        juceLogToFlutter("JuceEngine::initialiseEngine() rejected during application termination.");
        return;
    }

    if (engineInitialized)
    {
        juceLogToFlutter("JuceEngine::initialiseEngine() already called — skipping.");
        return;
    }

    if (audioRouteImplementation == AudioRouteImplementation::none)
        audioRouteImplementation = AudioRouteImplementation::legacy;

    const auto crashedPluginId =
        readHostedPluginGuardIdentifier(hostedPluginPendingLoadFile());
    if (crashedPluginId.isNotEmpty())
    {
        quarantineHostedPluginIdentifier(
            crashedPluginId,
            "Previous Mixroom session ended while loading this plugin.");
        clearHostedPluginPendingLoadAttempt();
        juceLogToFlutter(
            ("Quarantined hosted plugin after crashed load attempt: " +
             crashedPluginId)
                .toRawUTF8());
    }

    desiredInputOpenChannels.store(0, std::memory_order_relaxed);
    recordingRestoreDesiredInputs.store(0, std::memory_order_relaxed);
    ignoredDeviceChangeCallbacks.store(0, std::memory_order_relaxed);

    if (!formatsRegistered)
    {
        // Audio formats
        formatManager.registerBasicFormats();
        // Plugin formats
        pluginFormatManager.addDefaultFormats();
#if JUCE_IOS
        pluginFormatManager.addFormat(new juce::AudioUnitPluginFormat());
#endif
        formatsRegistered = true;
    }

    if (deviceManager.getCurrentAudioDevice() == nullptr)
    {
        juce::String deviceError;
        if (isV2PlaybackSession())
        {
            if (!openPlaybackOutputOnlyV2(v2OutputDeviceName,
                                          v2OutputSampleRate,
                                          v2OutputBufferFrames))
                deviceError = "V2 output-only device open failed";
        }
        else
        {
            deviceError = deviceManager.initialise(
#if (JUCE_MAC && !JUCE_IOS) || JUCE_WINDOWS
                0, // numInputChannels
#else
                2, // numInputChannels
#endif
                2, // numOutputChannels
                nullptr,
                true);
        }
        if (deviceError.isNotEmpty())
        {
            juceLogToFlutter(("Audio device initialization failed: " + deviceError).toRawUTF8());
            return;
        }

        if (!isV2PlaybackSession())
        {
            auto setup = deviceManager.getAudioDeviceSetup();

            setup.useDefaultInputChannels = false;
            setup.useDefaultOutputChannels = true;
            setup.inputChannels.clear();

            desiredInputOpenChannels.store(0, std::memory_order_relaxed);
            const auto setupError = deviceManager.setAudioDeviceSetup(setup, true);
            if (setupError.isNotEmpty())
            {
                juceLogToFlutter(("Playback-only device setup failed: " + setupError).toRawUTF8());
                deviceManager.closeAudioDevice();
                return;
            }
        }
        logCurrentAudioDeviceState("initialise");
    }

    // CoreAudio may synchronously invoke its first IO callback while start()
    // is returning. Opening the device while holding AudioDeviceManager's
    // callback lock can therefore deadlock project startup. No Mixroom audio
    // callback is attached until after this lock is acquired.
    GraphMutationScope renderLock(
        deviceManager.getAudioCallbackLock(), graphRenderMutex);

    if (!isV2PlaybackSession())
    {
        deviceManager.removeChangeListener(this);
        deviceManager.addChangeListener(this);
    }

    const double hostRate = getKnownDeviceSampleRate(deviceManager, 44100.0);

    audioPlayer.setProcessor(&graph);
    if (!metronomeCallback)
        metronomeCallback =
            std::make_unique<MetronomeAudioCallback>(audioPlayer, *this);

    // auto inputNode = graph.addNode(std::make_unique<AudioProcessorGraph::AudioGraphIOProcessor>(
    //     AudioProcessorGraph::AudioGraphIOProcessor::audioInputNode));
    inputNode = graph.addNode(
        std::make_unique<juce::AudioProcessorGraph::AudioGraphIOProcessor>(
            juce::AudioProcessorGraph::AudioGraphIOProcessor::audioInputNode));

    // Output node for device
    outputNode = graph.addNode(std::make_unique<AudioProcessorGraph::AudioGraphIOProcessor>(
        AudioProcessorGraph::AudioGraphIOProcessor::audioOutputNode));

    // Build default rows if empty
    if (rows.empty())
    {
        addRow("Track 1", 0);
    }

    // Build bus graph (rows + master)
    ensureBusGraphInitialised();

    hostSampleRateAtomic.store(hostRate, std::memory_order_relaxed);

    // audioDeviceAboutToStart is the single owner of the live graph clock and
    // preparation. AudioDeviceManager invokes it before admitting callbacks.
    engineInitialized = true;
    if (!attachAudioCallbackIfAllowed(metronomeCallback.get()))
        return;

    // Register plugin/MIDI input callbacks lazily on demand.
    // Eager scanning here can stall first project open on iOS route discovery.
}

bool JuceEngine::initialisePlaybackV2(const juce::String &outputDeviceName,
                                      double sampleRate,
                                      int bufferFrames)
{
#if (JUCE_MAC && !JUCE_IOS) || JUCE_IOS
    if (isApplicationTerminating())
        return false;
#if JUCE_MAC && !JUCE_IOS
    if (outputDeviceName.isEmpty() || sampleRate <= 1000.0 || bufferFrames <= 0)
        return false;
#endif
    if (engineInitialized)
        return audioRouteImplementation == AudioRouteImplementation::v2Playback;
    if (audioRouteImplementation != AudioRouteImplementation::none)
        return false;

    audioRouteImplementation = AudioRouteImplementation::v2Playback;
    initialiseEngine(outputDeviceName, sampleRate, bufferFrames);
    if (!engineInitialized)
    {
#if JUCE_IOS
        mixroomIOSSetAudioSessionPolicy(
            MixroomIOSAudioSessionPolicy::legacyManaged);
#endif
        audioRouteImplementation = AudioRouteImplementation::none;
        return false;
    }
    return true;
#else
    return false;
#endif
}

bool JuceEngine::initialiseDeferredPlaybackV2()
{
#if JUCE_IOS
    if (isApplicationTerminating())
        return false;
    if (engineInitialized)
        return playbackDeferredForAnotherApp;
    if (audioRouteImplementation != AudioRouteImplementation::none)
        return false;

    audioRouteImplementation = AudioRouteImplementation::v2Playback;
    const std::lock_guard<std::mutex> lifecycleLock(engineLifecycleMutex);
    if (isApplicationTerminating())
    {
        audioRouteImplementation = AudioRouteImplementation::none;
        return false;
    }

    const auto crashedPluginId =
        readHostedPluginGuardIdentifier(hostedPluginPendingLoadFile());
    if (crashedPluginId.isNotEmpty())
    {
        quarantineHostedPluginIdentifier(
            crashedPluginId,
            "Previous Mixroom session ended while loading this plugin.");
        clearHostedPluginPendingLoadAttempt();
    }

    desiredInputOpenChannels.store(0, std::memory_order_relaxed);
    recordingRestoreDesiredInputs.store(0, std::memory_order_relaxed);
    ignoredDeviceChangeCallbacks.store(0, std::memory_order_relaxed);

    if (!formatsRegistered)
    {
        formatManager.registerBasicFormats();
        pluginFormatManager.addDefaultFormats();
        pluginFormatManager.addFormat(new juce::AudioUnitPluginFormat());
        formatsRegistered = true;
    }

    // No device open. A call can own the session while the project graph
    // still loads. The callback stays detached until resumeDeferredPlaybackV2.
    GraphMutationScope renderLock(
        deviceManager.getAudioCallbackLock(), graphRenderMutex);

    const double hostRate = getKnownDeviceSampleRate(deviceManager, 44100.0);
    const int blockSize = getKnownDeviceBufferSize(deviceManager, 512);
    audioPlayer.setProcessor(&graph);
    if (!metronomeCallback)
        metronomeCallback =
            std::make_unique<MetronomeAudioCallback>(audioPlayer, *this);
    inputNode = graph.addNode(
        std::make_unique<juce::AudioProcessorGraph::AudioGraphIOProcessor>(
            juce::AudioProcessorGraph::AudioGraphIOProcessor::audioInputNode));
    outputNode = graph.addNode(std::make_unique<AudioProcessorGraph::AudioGraphIOProcessor>(
        AudioProcessorGraph::AudioGraphIOProcessor::audioOutputNode));
    if (rows.empty())
        addRow("Track 1", 0);
    ensureBusGraphInitialised();
    hostSampleRateAtomic.store(hostRate, std::memory_order_relaxed);
    graph.prepareToPlay(hostRate, blockSize);

    v2PlaybackCallbackDetached = true;
    playbackDeferredForAnotherApp = true;
    engineInitialized = true;
    return true;
#else
    return false;
#endif
}

bool JuceEngine::resumeDeferredPlaybackV2()
{
#if JUCE_IOS
    const std::lock_guard<std::mutex> lifecycleLock(engineLifecycleMutex);
    if (!playbackDeferredForAnotherApp || !engineInitialized ||
        !isV2PlaybackSession() || isApplicationTerminating())
        return false;
    if (!openPlaybackOutputOnlyV2({}, 0.0, 0))
        return false;

    const double hostRate = getKnownDeviceSampleRate(deviceManager, 44100.0);
    const int blockSize = getKnownDeviceBufferSize(deviceManager, 512);
    hostSampleRateAtomic.store(hostRate, std::memory_order_relaxed);
    {
        GraphMutationScope renderLock(
            deviceManager.getAudioCallbackLock(), graphRenderMutex);
        graph.prepareToPlay(hostRate, blockSize);
    }
    if (!metronomeCallback)
        metronomeCallback =
            std::make_unique<MetronomeAudioCallback>(audioPlayer, *this);
    if (v2PlaybackCallbackDetached)
    {
        if (!attachAudioCallbackIfAllowed(metronomeCallback.get()))
        {
            deviceManager.closeAudioDevice();
            return false;
        }
        v2PlaybackCallbackDetached = false;
    }
    playbackDeferredForAnotherApp = false;
    return true;
#else
    return false;
#endif
}

bool JuceEngine::openPlaybackOutputOnlyV2(const juce::String &outputDeviceName,
                                          double preferredSampleRate,
                                          int preferredBufferFrames)
{
#if (JUCE_MAC && !JUCE_IOS) || JUCE_IOS
#if JUCE_MAC && !JUCE_IOS
    if (!isV2PlaybackSession() || outputDeviceName.isEmpty())
        return false;
#else
    if (!isV2PlaybackSession())
        return false;
#endif

    // Close under the currently installed policy before selecting the policy
    // that will own the next device/session open.
    deviceManager.closeAudioDevice();
#if JUCE_IOS
    mixroomIOSSetAudioSessionPolicy(
        MixroomIOSAudioSessionPolicy::v2PlaybackOnly);
#endif
#if JUCE_MAC && !JUCE_IOS
    // A removed CoreAudio endpoint can remain in JUCE's cached device list
    // until the device type is scanned again. Resolve the already-verified
    // CoreAudio name to exactly one fresh JUCE mechanical open key before the
    // single open attempt; this is discovery, not a retry or route choice.
    juce::String resolvedOutputDeviceName;
    int outputNameMatchCount = 0;
    const auto normalizedOutputDeviceName = outputDeviceName.trim();
    for (auto *type : deviceManager.getAvailableDeviceTypes())
    {
        if (type == nullptr)
            continue;
        type->scanForDevices();
        for (const auto &candidate : type->getDeviceNames(false))
        {
            if (candidate.trim() == normalizedOutputDeviceName)
            {
                resolvedOutputDeviceName = candidate;
                ++outputNameMatchCount;
            }
        }
    }
    if (outputNameMatchCount != 1)
    {
        juceLogToFlutter(
            ("V2 output-only JUCE mapping unavailable: matches=" +
             juce::String(outputNameMatchCount))
                .toRawUTF8());
        return false;
    }

    juce::AudioDeviceManager::AudioDeviceSetup setup;
    setup.inputDeviceName = {};
    setup.outputDeviceName = resolvedOutputDeviceName;
    setup.sampleRate = preferredSampleRate;
    setup.bufferSize = preferredBufferFrames;
    setup.useDefaultInputChannels = false;
    setup.inputChannels.clear();
    setup.useDefaultOutputChannels = true;
    const auto error = deviceManager.initialise(
        0,
        2,
        nullptr,
        false,
        {},
        &setup);
#else
    juce::ignoreUnused(outputDeviceName);
    juce::AudioDeviceManager::AudioDeviceSetup setup;
    setup.inputDeviceName = {};
    setup.outputDeviceName = {};
    setup.sampleRate = preferredSampleRate;
    setup.bufferSize = preferredBufferFrames;
    setup.useDefaultInputChannels = false;
    setup.inputChannels.clear();
    setup.useDefaultOutputChannels = true;
    const auto error = deviceManager.initialise(
        0,
        2,
        nullptr,
        false,
        {},
        &setup);
#endif
    if (error.isNotEmpty())
    {
        juceLogToFlutter(("V2 output-only open failed: " + error).toRawUTF8());
        deviceManager.closeAudioDevice();
        return false;
    }

    desiredInputOpenChannels.store(0, std::memory_order_relaxed);
    liveInputMonitoringEnabled = false;
    auto *device = deviceManager.getCurrentAudioDevice();
    const bool valid = device != nullptr &&
        device->getActiveInputChannels().countNumberOfSetBits() == 0 &&
        device->getActiveOutputChannels().countNumberOfSetBits() > 0 &&
        device->getCurrentSampleRate() > 1000.0 &&
        device->getCurrentBufferSizeSamples() > 0
        ;
    if (!valid)
        deviceManager.closeAudioDevice();
    return valid;
#else
    juce::ignoreUnused(outputDeviceName,
                       preferredSampleRate,
                       preferredBufferFrames);
    return false;
#endif
}

#if JUCE_MAC && !JUCE_IOS
bool JuceEngine::reconfigureMacPlaybackRouteV2(
    const juce::String &outputDeviceName,
    double sampleRate,
    int bufferFrames)
{
    if (!engineInitialized || !isV2PlaybackSession() ||
        outputDeviceName.isEmpty() || sampleRate <= 1000.0 ||
        bufferFrames <= 0)
        return false;

    quiescePlaybackRouteV2(false);
    if (!openPlaybackOutputOnlyV2(outputDeviceName,
                                  sampleRate,
                                  bufferFrames))
        return false;

    armOutputSafetyForCurrentRoute();
    if (v2PlaybackCallbackDetached && metronomeCallback != nullptr &&
        attachAudioCallbackIfAllowed(metronomeCallback.get()))
    {
        v2PlaybackCallbackDetached = false;
    }
    logCurrentAudioDeviceState("v2-route-transition");
    return true;
}
#endif

bool JuceEngine::openRecordingInputV2(const juce::String &outputDeviceName,
                                      const juce::String &inputDeviceName,
                                      bool bluetoothHfp)
{
#if JUCE_IOS
    if (!isV2PlaybackSession())
        return false;
    juce::ignoreUnused(outputDeviceName, inputDeviceName);

    // Closing the old device must execute the old policy's teardown.
    deviceManager.closeAudioDevice();
    mixroomIOSSetAudioSessionPolicy(
        bluetoothHfp
            ? MixroomIOSAudioSessionPolicy::v2BluetoothHfpDuplex
            : MixroomIOSAudioSessionPolicy::v2BuiltInDuplex);
    const auto error = deviceManager.initialise(
        1,
        bluetoothHfp ? 1 : 2,
        nullptr,
        true);
    if (error.isNotEmpty())
    {
        juceLogToFlutter(("V2 recording input open failed: " + error).toRawUTF8());
        deviceManager.closeAudioDevice();
        return false;
    }

    desiredInputOpenChannels.store(1, std::memory_order_relaxed);
    liveInputMonitoringEnabled = false;
    auto *device = deviceManager.getCurrentAudioDevice();
    const bool valid = device != nullptr &&
        device->getActiveInputChannels().countNumberOfSetBits() == 1 &&
        device->getActiveOutputChannels().countNumberOfSetBits() > 0 &&
        device->getCurrentSampleRate() > 1000.0 &&
        device->getCurrentBufferSizeSamples() > 0;
    if (!valid)
        deviceManager.closeAudioDevice();
    return valid;
#else
    juce::ignoreUnused(outputDeviceName, inputDeviceName, bluetoothHfp);
    return false;
#endif
}

bool JuceEngine::quiescePlaybackRouteV2(bool closeRemovedDevice)
{
#if (JUCE_MAC && !JUCE_IOS) || JUCE_IOS
    if (!engineInitialized || !isV2PlaybackSession())
        return false;

    const bool wasPlaying = isPlayingAtomic.load(std::memory_order_relaxed);
    pause();
#if JUCE_IOS
    detachIOSBluetoothDuplexProbeCallback();
#endif
    if (!v2PlaybackCallbackDetached && metronomeCallback != nullptr)
    {
        deviceManager.removeAudioCallback(metronomeCallback.get());
        v2PlaybackCallbackDetached = true;
    }
    if (closeRemovedDevice)
        deviceManager.closeAudioDevice();
    return wasPlaying;
#else
    juce::ignoreUnused(closeRemovedDevice);
    return false;
#endif
}

bool JuceEngine::pausePlaybackForRouteChangeV2()
{
#if (JUCE_MAC && !JUCE_IOS) || JUCE_IOS
    if (!engineInitialized || !isV2PlaybackSession())
        return false;

    const bool wasPlaying = isPlayingAtomic.load(std::memory_order_relaxed);
    pause();
    return wasPlaying;
#else
    return false;
#endif
}

bool JuceEngine::reconfigurePlaybackRouteV2(
    const juce::String &outputDeviceName,
    double sampleRate,
    int bufferFrames)
{
#if (JUCE_MAC && !JUCE_IOS) || JUCE_IOS
    if (!engineInitialized || !isV2PlaybackSession())
        return false;
#if JUCE_MAC && !JUCE_IOS
    juce::ignoreUnused(outputDeviceName);
    return false;
#endif

    quiescePlaybackRouteV2(false);
    if (!openPlaybackOutputOnlyV2(outputDeviceName, sampleRate, bufferFrames))
        return false;

    auto *device = deviceManager.getCurrentAudioDevice();
    const double actualSampleRate = device->getCurrentSampleRate();
    hostSampleRateAtomic.store(actualSampleRate, std::memory_order_relaxed);
    armOutputSafetyForCurrentRoute();
    if (v2PlaybackCallbackDetached && metronomeCallback != nullptr &&
        attachAudioCallbackIfAllowed(metronomeCallback.get()))
    {
        v2PlaybackCallbackDetached = false;
    }
    logCurrentAudioDeviceState("v2-route-transition");
    return true;
#else
    juce::ignoreUnused(outputDeviceName);
    return false;
#endif
}

void JuceEngine::beginMacOutputCallbackProofV2() noexcept
{
    if (metronomeCallback != nullptr)
        metronomeCallback->beginFirstValidCallbackProof();
}

bool JuceEngine::waitForMacOutputCallbackProofV2(int timeoutMilliseconds) noexcept
{
    return metronomeCallback != nullptr &&
        metronomeCallback->waitForFirstValidCallback(timeoutMilliseconds);
}

void JuceEngine::cancelMacOutputCallbackProofV2() noexcept
{
    if (metronomeCallback != nullptr)
        metronomeCallback->cancelFirstValidCallbackProofWait();
}

std::uint64_t JuceEngine::getMacOutputCallbackProofCountV2() const noexcept
{
    return metronomeCallback != nullptr
        ? metronomeCallback->getFirstValidCallbackCount()
        : 0;
}

int JuceEngine::getMacOutputCallbackProofFramesV2() const noexcept
{
    return metronomeCallback != nullptr
        ? metronomeCallback->getFirstValidCallbackFrames()
        : 0;
}

double JuceEngine::getMacOutputCallbackProofSampleRateV2() const noexcept
{
    return metronomeCallback != nullptr
        ? metronomeCallback->getFirstValidCallbackSampleRate()
        : 0.0;
}

bool JuceEngine::reconfigureRecordingRouteV2(const juce::String &outputDeviceName,
                                              const juce::String &inputDeviceName)
{
#if JUCE_IOS
    if (!engineInitialized || !isV2PlaybackSession())
        return false;
    quiescePlaybackRouteV2(false);
    if (!openRecordingInputV2(outputDeviceName, inputDeviceName))
        return false;

    auto *device = deviceManager.getCurrentAudioDevice();
    hostSampleRateAtomic.store(device->getCurrentSampleRate(), std::memory_order_relaxed);
    prepareLiveClipProcessorsForCurrentDevice();
    armOutputSafetyForCurrentRoute();
    if (v2PlaybackCallbackDetached && metronomeCallback != nullptr &&
        attachAudioCallbackIfAllowed(metronomeCallback.get()))
    {
        v2PlaybackCallbackDetached = false;
    }
    logCurrentAudioDeviceState("v2-recording-input-prepared");
    return true;
#else
    juce::ignoreUnused(outputDeviceName, inputDeviceName);
    return false;
#endif
}

bool JuceEngine::prepareBluetoothDuplexSessionV2()
{
#if JUCE_IOS
    if (!engineInitialized || !isV2PlaybackSession())
        return false;
    quiescePlaybackRouteV2(false);
    deviceManager.closeAudioDevice();
    mixroomIOSSetAudioSessionPolicy(
        MixroomIOSAudioSessionPolicy::v2BluetoothHfpDuplex);
    return mixroomIOSPrepareAudioSessionPolicy();
#else
    return false;
#endif
}

bool JuceEngine::openPreparedBluetoothDuplexRouteV2(int timeoutMilliseconds)
{
#if JUCE_IOS
    return openPreparedSystemSelectedDuplexRouteV2(timeoutMilliseconds, 1, 1);
#else
    juce::ignoreUnused(timeoutMilliseconds);
    return false;
#endif
}

bool JuceEngine::prepareSystemSelectedDuplexSessionV2()
{
#if JUCE_IOS
    if (!engineInitialized || !isV2PlaybackSession())
        return false;
    quiescePlaybackRouteV2(false);
    deviceManager.closeAudioDevice();
    mixroomIOSSetAudioSessionPolicy(
        MixroomIOSAudioSessionPolicy::v2SystemSelectedDuplex);
    return mixroomIOSPrepareAudioSessionPolicy();
#else
    return false;
#endif
}

bool JuceEngine::openPreparedSystemSelectedDuplexRouteV2(
    int timeoutMilliseconds,
    int outputChannels,
    int inputChannels)
{
#if JUCE_IOS
    if (!engineInitialized || !isV2PlaybackSession() ||
        isIOSIntentRouteInvalidatedV2() || timeoutMilliseconds <= 0 ||
        inputChannels < 1 || inputChannels > 32)
        return false;

    const auto startedAtMs = juce::Time::getMillisecondCounterHiRes();
    const auto remainingTimeout = [&]() noexcept
    {
        const auto elapsed = juce::Time::getMillisecondCounterHiRes() -
            startedAtMs;
        return juce::jmax(
            0,
            timeoutMilliseconds - static_cast<int>(std::ceil(elapsed)));
    };

    const auto error = deviceManager.initialise(
        inputChannels,
        juce::jlimit(1, 2, outputChannels),
        nullptr,
        true);
    if (error.isNotEmpty())
    {
        deviceManager.closeAudioDevice();
        return false;
    }
    desiredInputOpenChannels.store(inputChannels, std::memory_order_relaxed);
    liveInputMonitoringEnabled = false;
    auto *device = deviceManager.getCurrentAudioDevice();
    if (device == nullptr ||
        device->getActiveInputChannels().countNumberOfSetBits() != inputChannels ||
        device->getActiveOutputChannels().countNumberOfSetBits() <= 0 ||
        device->getCurrentSampleRate() <= 1000.0 ||
        device->getCurrentBufferSizeSamples() <= 0)
    {
        deviceManager.closeAudioDevice();
        return false;
    }
    if (isIOSIntentRouteInvalidatedV2())
    {
        deviceManager.closeAudioDevice();
        return false;
    }

    if (iosBluetoothDuplexProbeCallback == nullptr)
        iosBluetoothDuplexProbeCallback =
            std::make_unique<IOSBluetoothDuplexProbeCallback>();
    if (!attachAudioCallbackIfAllowed(iosBluetoothDuplexProbeCallback.get()))
        return false;
    iosBluetoothDuplexProbeCallbackAttached = true;
    if (!iosBluetoothDuplexProbeCallback->waitForFirstValidCallback(
            remainingTimeout()))
    {
        detachIOSBluetoothDuplexProbeCallback();
        deviceManager.closeAudioDevice();
        return false;
    }
    if (isIOSIntentRouteInvalidatedV2())
    {
        detachIOSBluetoothDuplexProbeCallback();
        deviceManager.closeAudioDevice();
        return false;
    }

    // The isolated callback proves that iOS and RemoteIO have reached the
    // settled duplex shape. Hand the still-open device to the existing project callback so
    // graph preparation and recording use the same callback as every other
    // route. No AVAudioSession or device reopen occurs in this handoff.
    detachIOSBluetoothDuplexProbeCallback();
    if (metronomeCallback == nullptr || remainingTimeout() <= 0)
    {
        deviceManager.closeAudioDevice();
        return false;
    }
    metronomeCallback->beginFirstValidCallbackProof();
    if (!attachAudioCallbackIfAllowed(metronomeCallback.get()))
        return false;
    v2PlaybackCallbackDetached = false;
    if (!metronomeCallback->waitForFirstValidCallback(remainingTimeout()))
    {
        deviceManager.removeAudioCallback(metronomeCallback.get());
        v2PlaybackCallbackDetached = true;
        deviceManager.closeAudioDevice();
        return false;
    }
    if (isIOSIntentRouteInvalidatedV2())
    {
        deviceManager.removeAudioCallback(metronomeCallback.get());
        v2PlaybackCallbackDetached = true;
        deviceManager.closeAudioDevice();
        return false;
    }
    logCurrentAudioDeviceState("v2-system-selected-duplex-probe");
    return true;
#else
    juce::ignoreUnused(timeoutMilliseconds, outputChannels, inputChannels);
    return false;
#endif
}

bool JuceEngine::reconfigureBluetoothDuplexRouteV2()
{
#if JUCE_IOS
    return prepareBluetoothDuplexSessionV2() &&
        openPreparedBluetoothDuplexRouteV2(2000);
#else
    return false;
#endif
}

bool JuceEngine::isBluetoothDuplexProjectCallbackReadyV2() const noexcept
{
#if JUCE_IOS
    return engineInitialized && isV2PlaybackSession() &&
        !iosBluetoothDuplexProbeCallbackAttached &&
        !v2PlaybackCallbackDetached && metronomeCallback != nullptr &&
        metronomeCallback->hasCompletedFirstValidCallback();
#else
    return false;
#endif
}

bool JuceEngine::validateRecordingRouteV2() const
{
#if (JUCE_MAC && !JUCE_IOS) || JUCE_IOS
    bool callbackReady = !v2PlaybackCallbackDetached;
#if JUCE_IOS
    if (iosBluetoothDuplexProbeCallbackAttached)
        callbackReady = iosBluetoothDuplexProbeCallback != nullptr &&
            iosBluetoothDuplexProbeCallback->hasCompletedValidCallback();
#endif
    if (!engineInitialized || !isV2PlaybackSession() || !callbackReady)
        return false;
    auto *device = deviceManager.getCurrentAudioDevice();
    return device != nullptr &&
        desiredInputOpenChannels.load(std::memory_order_relaxed) > 0 &&
        device->getActiveInputChannels().countNumberOfSetBits() ==
            desiredInputOpenChannels.load(std::memory_order_relaxed) &&
        device->getActiveOutputChannels().countNumberOfSetBits() > 0 &&
        device->getCurrentSampleRate() > 1000.0 &&
        device->getCurrentBufferSizeSamples() > 0;
#else
    return false;
#endif
}

void JuceEngine::beginIOSIntentOperationV2() noexcept
{
#if JUCE_IOS
    iosIntentRouteInvalidatedV2.store(false, std::memory_order_release);
    iosIntentOperationActiveV2.store(true, std::memory_order_release);
#endif
}

void JuceEngine::endIOSIntentOperationV2() noexcept
{
#if JUCE_IOS
    iosIntentRouteInvalidatedV2.store(false, std::memory_order_release);
    iosIntentOperationActiveV2.store(false, std::memory_order_release);
#endif
}

void JuceEngine::detachIOSBluetoothDuplexProbeCallback() noexcept
{
#if JUCE_IOS
    if (iosBluetoothDuplexProbeCallbackAttached &&
        iosBluetoothDuplexProbeCallback != nullptr)
    {
        deviceManager.removeAudioCallback(
            iosBluetoothDuplexProbeCallback.get());
    }
    iosBluetoothDuplexProbeCallbackAttached = false;
#endif
}

void JuceEngine::markIOSIntentRouteInvalidatedV2() noexcept
{
#if JUCE_IOS
    if (iosIntentOperationActiveV2.load(std::memory_order_acquire))
        iosIntentRouteInvalidatedV2.store(true, std::memory_order_release);
#endif
}

bool JuceEngine::isIOSIntentRouteInvalidatedV2() const noexcept
{
#if JUCE_IOS
    return iosIntentOperationActiveV2.load(std::memory_order_acquire) &&
        iosIntentRouteInvalidatedV2.load(std::memory_order_acquire);
#else
    return false;
#endif
}

bool JuceEngine::isIOSIntentOperationActiveV2() const noexcept
{
#if JUCE_IOS
    return iosIntentOperationActiveV2.load(std::memory_order_acquire);
#else
    return false;
#endif
}

juce::String JuceEngine::getAudioRouteImplementationName() const
{
    switch (audioRouteImplementation)
    {
    case AudioRouteImplementation::legacy:
        return "legacy";
    case AudioRouteImplementation::v2Playback:
        return "v2";
    case AudioRouteImplementation::none:
        break;
    }
    return "none";
}

bool JuceEngine::isV2PlaybackSession() const noexcept
{
    return audioRouteImplementation == AudioRouteImplementation::v2Playback;
}

bool JuceEngine::isApplicationTerminating() const noexcept
{
    return applicationTerminationStarted.load(std::memory_order_acquire);
}

void JuceEngine::shutdownForApplicationTermination()
{
    bool expected = false;
    if (!applicationTerminationStarted.compare_exchange_strong(
            expected,
            true,
            std::memory_order_acq_rel,
            std::memory_order_acquire))
        return;

    shutdownEngine();
}

void JuceEngine::shutdownEngine()
{
    const std::lock_guard<std::mutex> lifecycleLock(engineLifecycleMutex);
    engineLifecycleGeneration.fetch_add(1, std::memory_order_acq_rel);
    juceLogToFlutter("JuceEngine::shutdownEngine called");
    requestLiveMidiPanicForAll(LiveMidiPanicMode::full);

    wavCapture.stop(true);
#if JUCE_MAC && !JUCE_IOS
    macIndependentMonitorBuffer.disableAndClear();
#endif

#if JUCE_IOS
    detachIOSBluetoothDuplexProbeCallback();
#endif

    if (!engineInitialized)
    {
        juceLogToFlutter("... skipped — engine not initialized yet.");
#if JUCE_IOS
        mixroomIOSSetAudioSessionPolicy(
            MixroomIOSAudioSessionPolicy::legacyManaged);
        iosBluetoothDuplexProbeCallback.reset();
#endif
        audioRouteImplementation = AudioRouteImplementation::none;
        return;
    }

    if (metronomeCallback)
    {
        deviceManager.removeAudioCallback(metronomeCallback.get());
        metronomeCallback.reset();
    }
#if JUCE_IOS
    iosBluetoothDuplexProbeCallback.reset();
#endif
    deviceManager.removeChangeListener(this);
    clearMidiInputCallbacks();
    closeAllHostedPluginEditorWindows();

    {
        GraphMutationScope renderLock(deviceManager.getAudioCallbackLock(), graphRenderMutex);
        audioPlayer.setProcessor(nullptr);
    }
    // CoreAudio stops under its device lock, while an in-flight IO callback
    // acquires AudioDeviceManager's callback lock under that same device lock.
    // Release our callback lock before stopping the device to avoid inversion.
    deviceManager.closeAudioDevice();
#if JUCE_IOS
    mixroomIOSSetAudioSessionPolicy(
        MixroomIOSAudioSessionPolicy::legacyManaged);
#endif

    GraphMutationScope renderLock(deviceManager.getAudioCallbackLock(), graphRenderMutex);
    graph.clear();
    graph.releaseRenderingSequencesAfterStop();

    // *** IMPORTANT: clear Node::Ptr handles to old graph nodes ***
    inputNode = nullptr;
    outputNode = nullptr;
#if JUCE_MAC && !JUCE_IOS
    macIndependentMonitorSourceNode = nullptr;
    macIndependentMonitorConnections.clear();
#endif
    videoAudioNode = nullptr;
    masterGainNode = nullptr;
    masterPanNode = nullptr;

    for (int t = 0; t < kNumTracks; ++t)
    {
        trackInputNodes[t] = nullptr;
        trackAutomationNodes[t] = nullptr;
        trackGainNodes[t] = nullptr;
        trackPanNodes[t] = nullptr;

        rowMeterTapNodes[t] = nullptr;
        rowMeterTaps[t] = nullptr;
    }

    // Clear clip structures
    trackNodes.clear();
    gainProcessors.clear();
    clipPanProcessors.clear();
    clipTrackAssignments.clear();
    trackEffectChains.clear();

    // Clear row structures
    for (int t = 0; t < kNumTracks; ++t)
    {
        trackInputNodes[t] = nullptr;
        trackAutomationNodes[t] = nullptr;
        trackGainNodes[t] = nullptr;
        trackPanNodes[t] = nullptr;

        trackInputProcessors[t] = nullptr;
        trackAutomationProcessors[t] = nullptr;
        trackGainProcessors[t] = nullptr;
        trackPanProcessors[t] = nullptr;

        rowMeterTapNodes[t] = nullptr;
        rowMeterTaps[t] = nullptr;
    }

    trackBusEffectChains.clear();
    liveRowVoiceSnapshotRaw.store(nullptr, std::memory_order_release);
    std::atomic_store_explicit(
        &liveRowVoiceSnapshot,
        std::shared_ptr<const LiveRowVoiceSnapshot>{},
        std::memory_order_release);
    retiredLiveRowVoiceSnapshots.clear();
    rowHostedInstrumentProcessors.clear();
    trackGroups.clear();
    rows.clear();
    rowIdToIndex.clear();
    rowIdToClipIds.clear();
    publishMeterReadoutSnapshotLocked();
    clearRoutedClipSchedules();
    nextRowId.store(1);
    clips.clear();
    // The device is closed and callbacks have finished. No render generation
    // will advance while the Projects screen is idle, so release old snapshots
    // and processors now rather than waiting for the next project to render.
    retiredRoutedClipScheduleSnapshots.clear();
    retiredRoutedClipItemSnapshots.clear();
    retiredLiveClipProcessors.clear();
    // Automation targets also own graph nodes, including row/effect processors.
    automationSnapshotRaw.store(nullptr, std::memory_order_release);
    automationSnapshot.reset();
    retiredAutomationSnapshots.clear();
    {
        const std::lock_guard<std::mutex> lock(decodedClipAssetCacheMutex);
        decodedClipAssetCache.clear();
    }

    // Master chain
    if (masterEffectChain != nullptr)
    {
        masterEffectChain->clear();
        delete masterEffectChain;
        masterEffectChain = nullptr;
    }
    masterEffectIds.clear();

    masterInputNode = nullptr;
    masterGainNode = nullptr;
    masterPanNode = nullptr;
    masterInputProcessor = nullptr;
    masterGainProcessor = nullptr;
    masterPanProcessor = nullptr;

    // Video lane
    videoAudioNode = nullptr;
    videoGainProc = nullptr;
    hasVideoAudio = false;

    desiredInputOpenChannels.store(0, std::memory_order_relaxed);
    recordingRestoreDesiredInputs.store(0, std::memory_order_relaxed);
    audioRouteRefreshPending.store(false, std::memory_order_relaxed);
    liveMidiInputTargetClip.store(-1, std::memory_order_relaxed);
    clearLiveMidiInputAudioQueue();
    {
        const std::lock_guard<std::mutex> lock(liveMidiInputQueueMutex);
        liveMidiInputPendingForFlutter.clear();
    }
    busGraphInitialised = false;
    playbackDeferredForAnotherApp = false;
    engineInitialized = false;
    v2PlaybackCallbackDetached = false;
    iosBluetoothDuplexProbeCallbackAttached = false;
    audioRouteImplementation = AudioRouteImplementation::none;
    stopTimer();
}

// ============================================================
// Helper: Build bus graph (rows + master)
// ============================================================
void JuceEngine::attachRowBusNodes(RowState &r,
                                   juce::AudioProcessorGraph::UpdateKind updateKind)
{
    auto ti = std::make_unique<TrackInputProcessor>();
    ti->setRoutedClipSource(this, r.rowId);
    if (rowRoutedClipScheduleSnapshot != nullptr)
    {
        if (const auto it = rowRoutedClipScheduleSnapshot->find(r.rowId);
            it != rowRoutedClipScheduleSnapshot->end() &&
            it->second != nullptr)
        {
            ti->setRoutedClipSchedule(it->second.get());
        }
    }
    ti->prepareToPlay(
        getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed)),
        getKnownDeviceBufferSize(deviceManager, 512));
    r.inputProc = ti.get();
    r.inputNode = graph.addNode(std::move(ti), std::nullopt, updateKind);

    if (r.meter == nullptr)
        r.meter = std::make_shared<StereoMeterState>();

    auto post = std::make_unique<RowPostProcessor>(
        r.meter,
        &rowMetersEnabled);
    r.postProc = post.get();
    r.automationProc = &post->automationProcessor();
    r.gainProc = &post->gainProcessor();
    r.panProc = &post->panProcessor();
    r.meterTapProc = &post->meterProcessor();
    r.postNode = graph.addNode(std::move(post), std::nullopt, updateKind);

    r.gainProc->gain->setValueNotifyingHost(
        juce::jlimit(kGainUiMin, kGainUiMax, r.gainUi) / kGainUiMax);
    r.gainProc->setMuted(r.muted);
    r.panProc->pan->setValueNotifyingHost(panUIToNormalized(r.panUi));

    if (r.automationProc != nullptr)
    {
        r.automationProc->setBlockTransportPtr(&blockTransportStartSec);
        r.automationProc->setAudioRenderGenerationPtr(&routedAudioRenderGeneration);
        if (!r.automationPoints.empty())
        {
            sanitiseAutomationPoints(r.automationPoints, 1.0f);
            r.automationProc->setAutomationPoints(r.automationPoints);
        }
    }

    for (int ch = 0; ch < 2; ++ch)
        graph.addConnection({{r.inputNode->nodeID, ch}, {r.postNode->nodeID, ch}}, updateKind);

    reconnectAllRowOutputsToBuses(updateKind);
}

void JuceEngine::ensureRowBusNodesAttached(int rowIndex,
                                           juce::AudioProcessorGraph::UpdateKind updateKind,
                                           bool callerHoldsGraphLock)
{
    if (rowIndex < 0 || rowIndex >= (int)rows.size())
        return;
    if (!engineInitialized)
        return;

    ensureBusGraphInitialised();
    if (!busGraphInitialised)
        return;

    auto &r = rows[(size_t)rowIndex];
    if (r.inputNode != nullptr && r.postNode != nullptr)
        return;

    attachRowBusNodes(r, updateKind);
    if (r.fxChain.size() > 0)
        rewireTrackBusFxChain(rowIndex, updateKind, callerHoldsGraphLock);

    if (updateKind == kBatchGraphUpdate)
        return;

    if (callerHoldsGraphLock)
        armOutputSafetyForCurrentRouteLocked();
    else
        armOutputSafetyForCurrentRouteLocked();
}

void JuceEngine::retargetRowMeterTapPointers()
{
    for (auto &r : rows)
    {
        if (r.meter == nullptr)
            r.meter = std::make_shared<StereoMeterState>();

        if (r.meterTapProc != nullptr)
        {
            r.meterTapProc->assertMeterTargets(
                &r.meter->peakL,
                &r.meter->peakR,
                &r.meter->rmsL,
                &r.meter->rmsR);
        }
    }

    for (auto &group : trackGroups)
    {
        if (group.meter == nullptr)
            group.meter = std::make_shared<StereoMeterState>();

        if (group.meterTapProc != nullptr)
        {
            group.meterTapProc->assertMeterTargets(
                &group.meter->peakL,
                &group.meter->peakR,
                &group.meter->rmsL,
                &group.meter->rmsR);
        }
    }
}

void JuceEngine::rebuildRowIdIndexCache()
{
    rowIdToIndex.clear();
    rowIdToIndex.reserve(rows.size());
    for (int i = 0; i < (int)rows.size(); ++i)
        rowIdToIndex[rows[(size_t)i].rowId] = i;
    publishMeterReadoutSnapshotLocked();
}

JuceEngine::TrackGroupState *JuceEngine::trackGroupForId(const juce::String &groupId)
{
    const auto normalized = groupId.trim();
    if (normalized.isEmpty())
        return nullptr;
    for (auto &group : trackGroups)
        if (group.id == normalized)
            return &group;
    return nullptr;
}

const JuceEngine::TrackGroupState *JuceEngine::trackGroupForId(const juce::String &groupId) const
{
    const auto normalized = groupId.trim();
    if (normalized.isEmpty())
        return nullptr;
    for (const auto &group : trackGroups)
        if (group.id == normalized)
            return &group;
    return nullptr;
}

JuceEngine::TrackGroupState *JuceEngine::trackGroupForLeadRowIndex(int rowIndex)
{
    if (rowIndex < 0 || rowIndex >= (int)rows.size())
        return nullptr;
    const int rowId = rows[(size_t)rowIndex].rowId;
    for (auto &group : trackGroups)
        if (!group.rowIds.isEmpty() && group.rowIds[0] == rowId)
            return &group;
    return nullptr;
}

const JuceEngine::TrackGroupState *JuceEngine::trackGroupForLeadRowIndex(int rowIndex) const
{
    if (rowIndex < 0 || rowIndex >= (int)rows.size())
        return nullptr;
    const int rowId = rows[(size_t)rowIndex].rowId;
    for (const auto &group : trackGroups)
        if (!group.rowIds.isEmpty() && group.rowIds[0] == rowId)
            return &group;
    return nullptr;
}

void JuceEngine::publishMeterReadoutSnapshotLocked()
{
    auto next = std::make_shared<MeterReadoutSnapshot>();
    next->rowMeters.reserve(rows.size());

    for (int row = 0; row < (int)rows.size(); ++row)
    {
        auto &rowState = rows[(size_t)row];
        if (rowState.meter == nullptr)
            rowState.meter = std::make_shared<StereoMeterState>();

        std::shared_ptr<StereoMeterState> meter = rowState.meter;
        const auto *group = trackGroupForLeadRowIndex(row);
        if (group != nullptr && group->meter != nullptr)
            meter = group->meter;

        next->rowMeters.push_back(std::move(meter));
    }

    std::shared_ptr<const MeterReadoutSnapshot> published = std::move(next);
    std::atomic_store_explicit(&meterReadoutSnapshot, published, std::memory_order_release);
}

JuceEngine::TrackGroupState *JuceEngine::trackGroupForMemberRowId(int rowId)
{
    for (auto &group : trackGroups)
        if (group.rowIds.contains(rowId))
            return &group;
    return nullptr;
}

void JuceEngine::attachTrackGroupBusNodes(
    TrackGroupState &group,
    juce::AudioProcessorGraph::UpdateKind updateKind,
    bool callerHoldsGraphLock)
{
    if (group.inputNode == nullptr)
    {
        auto input = std::make_unique<TrackInputProcessor>();
        group.inputProc = input.get();
        group.inputNode = graph.addNode(std::move(input), std::nullopt, updateKind);
    }

    if (group.gainNode == nullptr)
    {
        auto gain = std::make_unique<SimpleGainProcessor>();
        group.gainProc = gain.get();
        group.gainNode = graph.addNode(std::move(gain), std::nullopt, updateKind);
        group.gainProc->gain->setValueNotifyingHost(
            juce::jlimit(kGainUiMin, kGainUiMax, group.gainUi) / kGainUiMax);
        group.gainProc->setMuted(group.muted);
    }

    if (group.panNode == nullptr)
    {
        auto pan = std::make_unique<StereoPanProcessor>();
        group.panProc = pan.get();
        group.panNode = graph.addNode(std::move(pan), std::nullopt, updateKind);
        group.panProc->pan->setValueNotifyingHost(panUIToNormalized(group.panUi));
    }

    if (group.meterTapNode == nullptr)
    {
        if (group.meter == nullptr)
            group.meter = std::make_shared<StereoMeterState>();

        auto meterTap = std::make_unique<MeterTapProcessor>(
            group.meter,
            &rowMetersEnabled);
        group.meterTapProc = meterTap.get();
        group.meterTapNode = graph.addNode(std::move(meterTap), std::nullopt, updateKind);
    }

    rewireTrackGroupFxChain(group.id, updateKind, callerHoldsGraphLock);
}

void JuceEngine::ensureTrackGroupBusNodesAttached(
    TrackGroupState &group,
    juce::AudioProcessorGraph::UpdateKind updateKind,
    bool callerHoldsGraphLock)
{
    if (!engineInitialized || !busGraphInitialised)
        return;
    if (group.inputNode != nullptr && group.gainNode != nullptr &&
        group.panNode != nullptr && group.meterTapNode != nullptr)
        return;
    attachTrackGroupBusNodes(group, updateKind, callerHoldsGraphLock);
}

void JuceEngine::ensureBusGraphInitialised(bool commitImmediately)
{
    if (busGraphInitialised)
        return;

    if (outputNode == nullptr)
    {
        juceLogToFlutter("ensureBusGraphInitialised: outputNode is null");
        return;
    }

    const double sampleRate =
        getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed));
    const int blockSize = getKnownDeviceBufferSize(deviceManager, 512);

    hostSampleRateAtomic.store(sampleRate, std::memory_order_relaxed);

    // MASTER gain + pan
    {
        auto mi = std::make_unique<TrackInputProcessor>();
        masterInputProcessor = mi.get();
        masterInputNode = graph.addNode(std::move(mi), std::nullopt, kBatchGraphUpdate);

        auto mg = std::make_unique<SimpleGainProcessor>();
        masterGainProcessor = mg.get();
        masterGainNode = graph.addNode(std::move(mg), std::nullopt, kBatchGraphUpdate);
        masterGainProcessor->gain->setValueNotifyingHost(
            juce::jlimit(kGainUiMin, kGainUiMax, masterGainUi) / kGainUiMax);
        masterGainProcessor->setMuted(masterMuted);

        auto mp = std::make_unique<StereoPanProcessor>();
        masterPanProcessor = mp.get();
        masterPanNode = graph.addNode(std::move(mp), std::nullopt, kBatchGraphUpdate);
        masterPanProcessor->pan->setValueNotifyingHost(
            panUIToNormalized(masterPanUi));

        if (masterInputNode != nullptr)
            connectStereo(graph, masterInputNode->nodeID, masterGainNode->nodeID, kBatchGraphUpdate);
        connectStereo(graph, masterGainNode->nodeID, masterPanNode->nodeID, kBatchGraphUpdate);
        connectStereo(graph, masterPanNode->nodeID, outputNode->nodeID, kBatchGraphUpdate);
    }

    if (masterEffectChain == nullptr)
        masterEffectChain = new juce::Array<juce::AudioProcessorGraph::NodeID>();

    for (auto &group : trackGroups)
        attachTrackGroupBusNodes(group, kBatchGraphUpdate);

    // Row meters enabled already exist (atomic)
    // Create per-row chain: Input -> [Row FX] -> Automation -> Gain -> Pan -> MeterTap -> Master entry
    for (auto &r : rows)
        attachRowBusNodes(r, kBatchGraphUpdate);

    retargetRowMeterTapPointers();
    publishMeterReadoutSnapshotLocked();

    busGraphInitialised = true;
    if (commitImmediately)
        commitClipGraphMutationLocked();
    juceLogToFlutter("Bus graph initialised (dynamic rows + master)");
}

// ============================================================
// CLIP / TRACK (legacy name) loading
// ============================================================
void JuceEngine::loadTrack(int idx, const File &file)
{
    // Legacy API – treat as clip on row 0
    loadClip(idx, 0, file, 0.0, 0.0, 0.0);
}

std::shared_ptr<DecodedClipAudioAsset> JuceEngine::getOrDecodeClipAudioAsset(const juce::File &file)
{
    if (!file.existsAsFile())
        return nullptr;

    const auto cacheKey = decodedClipAssetCacheKeyForFile(file);
    {
        const std::lock_guard<std::mutex> lock(decodedClipAssetCacheMutex);
        if (auto cached = decodedClipAssetCache[cacheKey].lock())
            return cached;
    }

    std::unique_ptr<juce::AudioFormatReader> reader(formatManager.createReaderFor(file));
    if (!reader)
        return nullptr;

    auto decoded = decodeReaderToStereoAsset(*reader);
    if (decoded == nullptr)
        return nullptr;

    {
        const std::lock_guard<std::mutex> lock(decodedClipAssetCacheMutex);
        for (auto it = decodedClipAssetCache.begin(); it != decodedClipAssetCache.end();)
        {
            if (it->second.expired())
                it = decodedClipAssetCache.erase(it);
            else
                ++it;
        }

        if (auto cached = decodedClipAssetCache[cacheKey].lock())
            return cached;

        decodedClipAssetCache[cacheKey] = decoded;
    }

    return decoded;
}

std::shared_ptr<DecodedClipAudioAsset> JuceEngine::prepareClipAudioAsset(const juce::File &file)
{
    return getOrDecodeClipAudioAsset(file);
}

bool JuceEngine::loadClip(int clipId, int rowId, const juce::File &file,
                          double startSec, double lengthSec, double inFileOffsetSec)
{
    return loadClipDetailed(clipId, rowId, file, startSec, lengthSec,
                            inFileOffsetSec) == MutationResult::success;
}

JuceEngine::MutationResult JuceEngine::loadClipDetailed(
    int clipId, int rowId, const juce::File &file,
    double startSec, double lengthSec, double inFileOffsetSec)
{
    if (isApplicationTerminating() || clipId < 0 || rowId < 0)
        return MutationResult::invalidInput;
    try
    {
        auto decodedAsset = prepareClipAudioAsset(file);
        if (decodedAsset == nullptr)
            return MutationResult::missingMedia;
        return loadClipWithPreparedAudioAssetDetailed(
            clipId, rowId, file, std::move(decodedAsset), startSec, lengthSec,
            inFileOffsetSec);
    }
    catch (const std::bad_alloc &)
    {
        return MutationResult::resourceExhausted;
    }
    catch (...)
    {
        return MutationResult::internalFailure;
    }
}

bool JuceEngine::loadClipWithPreparedAudioAsset(
    int clipId,
    int rowId,
    const juce::File &file,
    std::shared_ptr<DecodedClipAudioAsset> decodedAsset,
    double startSec,
    double lengthSec,
    double inFileOffsetSec)
{
    return loadClipWithPreparedAudioAssetDetailed(
               clipId, rowId, file, std::move(decodedAsset), startSec,
               lengthSec, inFileOffsetSec) == MutationResult::success;
}

JuceEngine::MutationResult JuceEngine::loadClipWithPreparedAudioAssetDetailed(
    int clipId,
    int rowId,
    const juce::File &file,
    std::shared_ptr<DecodedClipAudioAsset> decodedAsset,
    double startSec,
    double lengthSec,
    double inFileOffsetSec)
{
    if (isApplicationTerminating() || clipId < 0 || rowId < 0)
        return MutationResult::invalidInput;

    if (decodedAsset == nullptr)
        return MutationResult::missingMedia;

    try
    {

    auto totalLength = (juce::int64)decodedAsset->audio.getNumSamples();
    const double fileSr = decodedAsset->sampleRate > 0.0 ? decodedAsset->sampleRate : 44100.0;
    const double fileTotalSec = (double)totalLength / fileSr;
    const double safeStartSec = juce::jmax(0.0, startSec);
    const double safeOffsetSec = juce::jmax(0.0, inFileOffsetSec);
    const double resolvedLengthSec =
        (lengthSec > 0.0) ? lengthSec : juce::jmax(0.0, fileTotalSec - safeOffsetSec);

    auto player = std::make_unique<TimelineClipProcessor>(
        decodedAsset,
        file,
        &blockTransportStartSec,
        &hostSampleRateAtomic,
        &blockIsPlayingAtomic);

    player->setTimeline(safeStartSec, resolvedLengthSec, safeOffsetSec);
    player->setStretchOptions(1.0, false);
    const double prepareSampleRate =
        getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed));
    const int prepareBlockSize = getKnownDeviceBufferSize(deviceManager, 512);
    player->setPlayConfigDetails(0, 2, prepareSampleRate, prepareBlockSize);
    player->prepareToPlay(prepareSampleRate, prepareBlockSize);

    ClipState previousClip;
    bool hadPreviousClip = false;
    bool previousHadGraphNodes = false;
    bool routedPublicationFailed = false;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (clipId >= (int)clips.size())
            clips.resize((size_t)clipId + 1);
        if (rows.empty() && addRow("Row 1", 0) < 0)
            return MutationResult::resourceExhausted;

        ensureBusGraphInitialised();
        const bool freshAdmission = !clips[(size_t)clipId].alive;
        if (!freshAdmission)
        {
            previousClip = clips[(size_t)clipId];
            hadPreviousClip = true;
            previousHadGraphNodes =
                !previousClip.fxChain.isEmpty() || previousClip.playerNode != nullptr;
        }
        beginRoutedClipScheduleMutationLocked();
        bool mutationOpen = true;
        try
        {
            if (hadPreviousClip)
                removeClipFromRowIndex(previousClip.rowId, clipId);

        // store state
        ClipState &c = clips[clipId];
        c.alive = true;
        c.isMidi = false;
        c.clipId = clipId;
        const int rowIndex = getRowIndexById(rowId);
        c.rowId = (rowIndex >= 0) ? rowId : rows[0].rowId;
        c.startSec = safeStartSec;
        c.lengthSec = resolvedLengthSec;
        c.inFileOffsetSec = safeOffsetSec;
        c.pitchSemitones = 0.0f;
        c.reversed = false;
        c.tempoRatio = 1.0;
        c.preservePitch = false;
        c.gainUi = kGainUiUnity;
        c.extraGainLinear = 1.0f;
        c.panNormalized = 0.0f;
        c.fadeInSec = 0.0;
        c.fadeOutSec = 0.0;
        c.fadeCurve = 0;
        c.sourceFilePath = file.getFullPathName();
        c.preparedMidiAudio.reset();
        c.generalMidi.reset();
        c.midiInstrumentId = {};
        c.midiInstrumentName = {};
        c.midiNotes.clear();
        c.midiParams = {};
        c.midiSourceTempoBpm = 120.0;

        std::atomic_store_explicit(
            &c.playerProcessor,
            std::shared_ptr<juce::AudioProcessor>(std::move(player)),
            std::memory_order_release);
        c.playerNode = nullptr;
        c.fxChain.clear();
        c.wired = true;
        c.lastRowInputNodeUid = 0;
        addClipToRowIndex(c.rowId, clipId);

        if (auto *p = timelineProcessorForClip(c))
        {
            p->setGainUi(kGainUiUnity);
            p->setPanNormalized(0.0f);
        }
            routedPublicationFailed = !endRoutedClipScheduleMutationLocked();
            mutationOpen = false;
            if (routedPublicationFailed)
            {
                beginRoutedClipScheduleMutationLocked();
                removeClipFromRowIndex(c.rowId, clipId);
                std::atomic_store_explicit(
                    &c.playerProcessor,
                    std::shared_ptr<juce::AudioProcessor>{},
                    std::memory_order_release);
                if (hadPreviousClip)
                {
                    c = std::move(previousClip);
                    addClipToRowIndex(c.rowId, clipId);
                }
                else
                {
                    c = ClipState{};
                }
                (void)endRoutedClipScheduleMutationLocked();
            }
        }
        catch (...)
        {
            auto &failedClip = clips[(size_t)clipId];
            removeClipFromRowIndex(failedClip.rowId, clipId);
            std::atomic_store_explicit(
                &failedClip.playerProcessor,
                std::shared_ptr<juce::AudioProcessor>{},
                std::memory_order_release);
            if (hadPreviousClip)
            {
                failedClip = std::move(previousClip);
                addClipToRowIndex(failedClip.rowId, clipId);
            }
            else
            {
                failedClip = ClipState{};
            }
            if (mutationOpen)
                (void)endRoutedClipScheduleMutationLocked();
            throw;
        }
    }

    if (routedPublicationFailed)
        return MutationResult::resourceExhausted;

    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        if (hadPreviousClip)
        {
            auto previousProcessor = std::atomic_exchange_explicit(
                &previousClip.playerProcessor,
                std::shared_ptr<juce::AudioProcessor>{},
                std::memory_order_acq_rel);
            if (auto *processor = dynamic_cast<TimelineClipProcessorBase *>(
                    previousProcessor.get()))
            {
                processor->requestLiveMidiPanic(LiveMidiPanicMode::liveOnly);
            }
            for (auto id : previousClip.fxChain)
                graph.removeNode(id, kBatchGraphUpdate);
            closePluginEditorWindowForKey(pluginEditorWindowKeyForClip(clipId));
            if (previousClip.playerNode != nullptr)
            {
                closePluginEditorWindowForNode(previousClip.playerNode->nodeID);
                graph.removeNode(previousClip.playerNode->nodeID, kBatchGraphUpdate);
            }
            if (previousHadGraphNodes)
                commitClipGraphMutationLocked();
            retireLiveClipProcessorLocked(std::move(previousProcessor));
        }
        drainRetiredLiveClipProcessorsLocked();
    }

    return MutationResult::success;
    }
    catch (const std::bad_alloc &)
    {
        return MutationResult::resourceExhausted;
    }
    catch (...)
    {
        return MutationResult::internalFailure;
    }
}

bool JuceEngine::prepareMidiClipSampleAssets(const juce::String &instrumentId,
                                             const juce::String &instrumentName,
                                             const juce::Array<TimelineMidiNote> &notes)
{
    return TimelineMidiClipProcessor::prepareSampledInstrumentAssets(
        instrumentId,
        instrumentName,
        notes);
}

bool JuceEngine::isMidiClipLoadRequestCancelled(
    int clipId,
    std::int64_t loadRequestId)
{
    if (loadRequestId <= 0)
        return false;
    const std::lock_guard<std::mutex> requestLock(midiLoadRequestMutex);
    const auto cancelled = cancelledMidiLoadRequestThrough.find(clipId);
    return cancelled != cancelledMidiLoadRequestThrough.end() &&
           loadRequestId <= cancelled->second;
}

JuceEngine::PreparedMidiClipLoadPtr JuceEngine::prepareBuiltInMidiClipLoad(
    int clipId,
    int rowId,
    const juce::String &instrumentId,
    const juce::String &instrumentName,
    const juce::Array<TimelineMidiNote> &notes,
    const juce::NamedValueSet &params,
    double sourceTempoBpm,
    double startSec,
    double lengthSec,
    double inFileOffsetSec,
    std::int64_t loadRequestId,
    const juce::File &preparedAudioFile,
    const juce::MemoryBlock &generalMidi,
    const juce::File &generalMidiBank,
    const juce::String &generalMidiBankKey)
{
    const auto requestLabel =
        "clip=" + juce::String(clipId) +
        " request=" + juce::String((juce::int64)loadRequestId);
    std::uint64_t engineGeneration = 0;
    {
        const std::lock_guard<std::mutex> lifecycleLock(engineLifecycleMutex);
        if (!engineInitialized || isApplicationTerminating())
            return nullptr;
        engineGeneration =
            engineLifecycleGeneration.load(std::memory_order_acquire);
    }
    if (isApplicationTerminating() ||
        clipId < 0 ||
        !isBuiltInMidiInstrumentIdentifier(instrumentId) ||
        isMidiClipLoadRequestCancelled(clipId, loadRequestId))
    {
        juceLogToFlutter(
            ("MidiLoad built-in prepare rejected " + requestLabel).toRawUTF8());
        return nullptr;
    }

    juce::String preparationStage = "sample assets";
    try
    {
        std::shared_ptr<DecodedClipAudioAsset> audio;
        mixroom::midi::ClipSchedulePtr sequence;
        if (generalMidi.getSize() > 0)
        {
            preparationStage = "General MIDI schedule";
            sequence = mixroom::midi::prepareClipSchedule(
                generalMidi.getData(), generalMidi.getSize(), generalMidiBank, generalMidiBankKey);
            if (sequence == nullptr)
                return nullptr;
        }
        else if (preparedAudioFile.getFullPathName().isNotEmpty())
        {
#if JUCE_MAC && !JUCE_IOS && defined(DEBUG)
            constexpr int maxFrames = 123 * 48000;
            constexpr auto maxWavBytes = static_cast<juce::int64>(maxFrames) * 6 + 4096;
            if (!preparedAudioFile.hasFileExtension("wav") ||
                preparedAudioFile.getSize() > maxWavBytes)
                return nullptr;
            audio = prepareClipAudioAsset(preparedAudioFile);
            if (audio == nullptr || audio->sampleRate != 48000 ||
                audio->audio.getNumSamples() > maxFrames)
                return nullptr;
#else
            return nullptr;
#endif
        }
        else if (!prepareMidiClipSampleAssets(instrumentId, instrumentName, notes))
            return nullptr;

        if (isApplicationTerminating() ||
            isMidiClipLoadRequestCancelled(clipId, loadRequestId))
        {
            juceLogToFlutter(
                ("MidiLoad cancelled during built-in prepare " + requestLabel)
                    .toRawUTF8());
            return nullptr;
        }

        const double safeSourceTempo = clampSourceTempo(sourceTempoBpm);
        const double safeStartSec = juce::jmax(0.0, startSec);
        const double safeOffsetSec = juce::jmax(0.0, inFileOffsetSec);
        const double resolvedLengthSec =
            lengthSec > 0.0
                ? juce::jmax(0.0, lengthSec)
                : estimateMidiMaterialLengthSec(
                      notes, params, safeSourceTempo, safeOffsetSec);

        preparationStage = "instrument resolution";
        if (audio == nullptr && sequence == nullptr &&
            !TimelineMidiClipProcessor::canResolveSampledInstrument(
                instrumentId, instrumentName))
        {
            juce::Logger::writeToLog(
                "Live MIDI built-in preparation failed instrument resolution. "
                "instrumentId=" + instrumentId +
                " instrumentName=" + instrumentName);
            return nullptr;
        }

        preparationStage = "processor construction";
        std::unique_ptr<juce::AudioProcessor> processor;
        if (sequence != nullptr)
        {
            processor = std::make_unique<mixroom::midi::GeneralMidiClipProcessor>(
                sequence, &blockTransportStartSec, &hostSampleRateAtomic, &blockIsPlayingAtomic);
        }
        else
        if (audio != nullptr)
        {
            processor = std::make_unique<TimelineClipProcessor>(
                audio, juce::File{}, &blockTransportStartSec,
                &hostSampleRateAtomic, &blockIsPlayingAtomic);
        }
        else
        {
            auto midi = std::make_unique<TimelineMidiClipProcessor>(
                &blockTransportStartSec, &hostSampleRateAtomic, &blockIsPlayingAtomic);
            midi->setMidiData(notes, instrumentId, instrumentName, params, safeSourceTempo);
            processor = std::move(midi);
        }
        auto &timeline = dynamic_cast<TimelineClipProcessorBase &>(*processor);
        timeline.setTimeline(safeStartSec, resolvedLengthSec, safeOffsetSec);
        timeline.setStretchOptions(1.0, true);

        const double prepareSampleRate = juce::jmax(
            1.0,
            hostSampleRateAtomic.load(std::memory_order_acquire));
        const int prepareBlockSize = juce::jmax(
            1,
            graphBufferFramesAtomic.load(std::memory_order_acquire));
        const int safePrepareBlockSize =
            prepareBlockSize > 1 ? prepareBlockSize : 512;
        processor->setPlayConfigDetails(
            0, 2, prepareSampleRate, safePrepareBlockSize);
        preparationStage = "prepareToPlay";
        processor->prepareToPlay(prepareSampleRate, safePrepareBlockSize);

        if (isApplicationTerminating() ||
            isMidiClipLoadRequestCancelled(clipId, loadRequestId))
        {
            juceLogToFlutter(
                ("MidiLoad cancelled after built-in prepare " + requestLabel)
                    .toRawUTF8());
            return nullptr;
        }

        auto prepared = std::make_shared<PreparedMidiClipLoad>();
        prepared->clipId = clipId;
        prepared->rowId = rowId;
        prepared->instrumentId = instrumentId;
        prepared->instrumentName = instrumentName;
        prepared->notes = notes;
        prepared->params = params;
        prepared->sourceTempoBpm = safeSourceTempo;
        prepared->startSec = safeStartSec;
        prepared->lengthSec = resolvedLengthSec;
        prepared->inFileOffsetSec = safeOffsetSec;
        prepared->loadRequestId = loadRequestId;
        prepared->engineGeneration = engineGeneration;
        prepared->audio = std::move(audio);
        prepared->generalMidi = std::move(sequence);
        prepared->processor = std::move(processor);
        return prepared;
    }
    catch (const std::exception &exception)
    {
        juce::Logger::writeToLog(
            "Live MIDI built-in preparation exception. " + requestLabel +
            " stage=" + preparationStage +
            " error=" + juce::String(exception.what()));
    }
    catch (...)
    {
        juce::Logger::writeToLog(
            "Live MIDI built-in preparation unknown exception. " +
            requestLabel + " stage=" + preparationStage);
    }
    return nullptr;
}

std::unique_ptr<juce::AudioProcessor> JuceEngine::createRowMidiClipProcessor(
    int rowId, const juce::String &instrumentId, const juce::String &instrumentName,
    const juce::Array<TimelineMidiNote> &notes, const juce::NamedValueSet &params,
    double sourceTempoBpm, juce::String &error)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    auto existing = rowHostedInstrumentProcessors.find(rowId);
    auto *hosted = existing == rowHostedInstrumentProcessors.end() ? nullptr :
        dynamic_cast<ExternalMidiPluginClipProcessor *>(existing->second.get());
    if (hosted != nullptr && hosted->matchesPluginIdentifier(instrumentId))
    {
        auto region = std::make_unique<ExternalMidiPluginClipProcessor>(
            nullptr, instrumentId, instrumentName, &blockTransportStartSec,
            &hostSampleRateAtomic, &blockIsPlayingAtomic);
        region->shareHostedInstrumentFrom(*hosted);
        region->setMidiData(notes, instrumentId, instrumentName, params, sourceTempoBpm);
        return region;
    }
    if (existing != rowHostedInstrumentProcessors.end())
        closePluginEditorWindowForKey(pluginEditorWindowKeyForRowVoice(rowId));
    auto created = createMidiClipProcessorFromState(
        pluginFormatManager, pluginList, instrumentId, instrumentName, notes, params,
        sourceTempoBpm, &blockTransportStartSec, &hostSampleRateAtomic,
        &blockIsPlayingAtomic, error);
    if (dynamic_cast<ExternalMidiPluginClipProcessor *>(created.get()) == nullptr)
    {
        if (created != nullptr) rowHostedInstrumentProcessors.erase(rowId);
        return created;
    }
    // The retained owner carries no region events. Region schedulers share only its plugin.
    auto owner = std::shared_ptr<juce::AudioProcessor>(std::move(created));
    rowHostedInstrumentProcessors[rowId] = owner;
    auto region = std::make_unique<ExternalMidiPluginClipProcessor>(
        nullptr, instrumentId, instrumentName, &blockTransportStartSec,
        &hostSampleRateAtomic, &blockIsPlayingAtomic);
    region->shareHostedInstrumentFrom(*static_cast<ExternalMidiPluginClipProcessor *>(owner.get()));
    region->setMidiData(notes, instrumentId, instrumentName, params, sourceTempoBpm);
    return region;
}

bool JuceEngine::loadMidiClip(int clipId,
                              int rowId,
                              const juce::String &instrumentId,
                              const juce::String &instrumentName,
                              const juce::Array<TimelineMidiNote> &notes,
                              const juce::NamedValueSet &params,
                              double sourceTempoBpm,
                              double startSec,
                              double lengthSec,
                              double inFileOffsetSec,
                              std::int64_t loadRequestId)
{
    if (isApplicationTerminating() || clipId < 0)
        return false;

    const auto requestLabel =
        "clip=" + juce::String(clipId) +
        " request=" + juce::String((juce::int64)loadRequestId);

    if (isApplicationTerminating() ||
        isMidiClipLoadRequestCancelled(clipId, loadRequestId))
    {
        juceLogToFlutter(("MidiLoad cancelled before prepare " + requestLabel).toRawUTF8());
        return false;
    }

    const double safeStartSec = juce::jmax(0.0, startSec);
    const double safeOffsetSec = juce::jmax(0.0, inFileOffsetSec);
    const double safeSourceTempo = clampSourceTempo(sourceTempoBpm);
    const double resolvedLengthSec = (lengthSec > 0.0)
                                         ? juce::jmax(0.0, lengthSec)
                                         : estimateMidiMaterialLengthSec(notes, params, safeSourceTempo, safeOffsetSec);

    // Project restore must not turn a saved plug-in identifier into a global
    // scan. Direct VST/AU identifiers resolve in
    // createMidiClipProcessorFromState; an unknown legacy identifier fails
    // safely and lets the caller use its preserved audio fallback instead.

    juce::String createError;
    auto player = createRowMidiClipProcessor(
        rowId,
        instrumentId,
        instrumentName,
        notes,
        params,
        safeSourceTempo,
        createError);
    if (player == nullptr)
    {
        juce::Logger::writeToLog(
            "Live MIDI load failed instrument resolution. instrumentId=" +
            instrumentId +
            " instrumentName=" + instrumentName +
            " error=" + createError);
        return false;
    }

    const double prepareSampleRate =
        getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed));
    const int prepareBlockSize = getKnownDeviceBufferSize(deviceManager, 512);
    player->setPlayConfigDetails(0, 2, prepareSampleRate, prepareBlockSize);
    player->prepareToPlay(prepareSampleRate, prepareBlockSize);

    if (isApplicationTerminating() ||
        isMidiClipLoadRequestCancelled(clipId, loadRequestId))
    {
        juceLogToFlutter(("MidiLoad cancelled after prepare " + requestLabel).toRawUTF8());
        return false;
    }

    if (auto *timelineProcessor = dynamic_cast<TimelineClipProcessorBase *>(player.get()))
    {
        timelineProcessor->setTimeline(safeStartSec, resolvedLengthSec, safeOffsetSec);
        timelineProcessor->setStretchOptions(1.0, true);
    }

    auto prepared = std::make_shared<PreparedMidiClipLoad>();
    prepared->clipId = clipId;
    prepared->rowId = rowId;
    prepared->instrumentId = instrumentId;
    prepared->instrumentName = instrumentName;
    prepared->notes = notes;
    prepared->params = params;
    prepared->sourceTempoBpm = safeSourceTempo;
    prepared->startSec = safeStartSec;
    prepared->lengthSec = resolvedLengthSec;
    prepared->inFileOffsetSec = safeOffsetSec;
    prepared->loadRequestId = loadRequestId;
    prepared->processor = std::move(player);
    return installPreparedMidiClipLoad(prepared);
}

bool JuceEngine::installPreparedMidiClipLoad(
    const PreparedMidiClipLoadPtr &preparedLoad)
{
    if (preparedLoad == nullptr || preparedLoad->processor == nullptr)
        return false;

    const int clipId = preparedLoad->clipId;
    const auto loadRequestId = preparedLoad->loadRequestId;
    const auto requestLabel =
        "clip=" + juce::String(clipId) +
        " request=" + juce::String((juce::int64)loadRequestId);
    std::unique_lock<std::mutex> lifecycleLock(
        engineLifecycleMutex, std::defer_lock);
    if (preparedLoad->engineGeneration != 0)
        lifecycleLock.lock();
    if ((preparedLoad->engineGeneration != 0 &&
         (!engineInitialized ||
          preparedLoad->engineGeneration !=
              engineLifecycleGeneration.load(std::memory_order_acquire))) ||
        isApplicationTerminating() ||
        clipId < 0 ||
        isMidiClipLoadRequestCancelled(clipId, loadRequestId))
    {
        juceLogToFlutter(
            ("MidiLoad cancelled before install " + requestLabel).toRawUTF8());
        return false;
    }

    ClipState previousClip;
    bool hadPreviousClip = false;
    bool previousHadGraphNodes = false;
    bool routedPublicationFailed = false;
    try
    {
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (isApplicationTerminating() ||
            isMidiClipLoadRequestCancelled(clipId, loadRequestId))
        {
            juceLogToFlutter(("MidiLoad cancelled before install " + requestLabel).toRawUTF8());
            return false;
        }

        if (preparedLoad->generalMidi != nullptr)
        {
            const auto resident = std::count_if(clips.begin(), clips.end(), [clipId](const auto &clip)
            {
                return clip.alive && clip.clipId != clipId && clip.generalMidi != nullptr;
            });
            if (resident >= mixroom::midi::maxRealtimeClips)
                return false;
        }
        if (clipId >= (int)clips.size())
            clips.resize((size_t)clipId + 1);
        if (rows.empty() && addRow("Row 1", 0) < 0)
            return false;

        ensureBusGraphInitialised();
        const bool freshAdmission = !clips[(size_t)clipId].alive;
        if (!freshAdmission)
        {
            previousClip = clips[(size_t)clipId];
            hadPreviousClip = true;
            previousHadGraphNodes =
                !previousClip.fxChain.isEmpty() || previousClip.playerNode != nullptr;
        }
        beginRoutedClipScheduleMutationLocked();
        bool mutationOpen = true;
        try
        {
            if (hadPreviousClip)
                removeClipFromRowIndex(previousClip.rowId, clipId);

        ClipState &c = clips[clipId];
        c.alive = true;
        c.isMidi = true;
        c.clipId = clipId;
        const int rowIndex = getRowIndexById(preparedLoad->rowId);
        c.rowId = rowIndex >= 0 ? preparedLoad->rowId : rows[0].rowId;
        c.startSec = preparedLoad->startSec;
        c.lengthSec = preparedLoad->lengthSec;
        c.inFileOffsetSec = preparedLoad->inFileOffsetSec;
        c.pitchSemitones = 0.0f;
        c.reversed = false;
        c.tempoRatio = 1.0;
        c.preservePitch = true;
        c.gainUi = kGainUiUnity;
        c.extraGainLinear = 1.0f;
        c.panNormalized = 0.0f;
        c.sourceFilePath = {};
        c.preparedMidiAudio = preparedLoad->audio;
        c.generalMidi = preparedLoad->generalMidi;
        c.midiInstrumentId = preparedLoad->instrumentId;
        c.midiInstrumentName = preparedLoad->instrumentName;
        c.midiNotes = preparedLoad->notes;
        c.midiParams = preparedLoad->params;
        c.midiSourceTempoBpm = preparedLoad->sourceTempoBpm;
        c.midiLoadRequestId = loadRequestId;

        std::atomic_store_explicit(
            &c.playerProcessor,
            std::shared_ptr<juce::AudioProcessor>(
                std::move(preparedLoad->processor)),
            std::memory_order_release);
        c.playerNode = nullptr;
        c.fxChain.clear();
        c.wired = true;
        c.lastRowInputNodeUid = 0;
        addClipToRowIndex(c.rowId, clipId);

        if (auto *p = timelineProcessorForClip(c))
        {
            p->setGainUi(kGainUiUnity);
            p->setPanNormalized(0.0f);
        }
            routedPublicationFailed = !endRoutedClipScheduleMutationLocked();
            mutationOpen = false;
            if (routedPublicationFailed)
            {
                beginRoutedClipScheduleMutationLocked();
                removeClipFromRowIndex(c.rowId, clipId);
                std::atomic_store_explicit(
                    &c.playerProcessor,
                    std::shared_ptr<juce::AudioProcessor>{},
                    std::memory_order_release);
                if (hadPreviousClip)
                {
                    c = std::move(previousClip);
                    addClipToRowIndex(c.rowId, clipId);
                }
                else
                {
                    c = ClipState{};
                }
                (void)endRoutedClipScheduleMutationLocked();
            }
        }
        catch (...)
        {
            auto &failedClip = clips[(size_t)clipId];
            removeClipFromRowIndex(failedClip.rowId, clipId);
            std::atomic_store_explicit(
                &failedClip.playerProcessor,
                std::shared_ptr<juce::AudioProcessor>{},
                std::memory_order_release);
            if (hadPreviousClip)
            {
                failedClip = std::move(previousClip);
                addClipToRowIndex(failedClip.rowId, clipId);
            }
            else
            {
                failedClip = ClipState{};
            }
            if (mutationOpen)
                (void)endRoutedClipScheduleMutationLocked();
            throw;
        }
    }

    if (routedPublicationFailed)
        return false;

    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        if (hadPreviousClip)
        {
            auto previousProcessor = std::atomic_exchange_explicit(
                &previousClip.playerProcessor,
                std::shared_ptr<juce::AudioProcessor>{},
                std::memory_order_acq_rel);
            if (auto *processor = dynamic_cast<TimelineClipProcessorBase *>(
                    previousProcessor.get()))
            {
                processor->requestLiveMidiPanic(LiveMidiPanicMode::liveOnly);
            }
            for (auto id : previousClip.fxChain)
                graph.removeNode(id, kBatchGraphUpdate);
            closePluginEditorWindowForKey(pluginEditorWindowKeyForClip(clipId));
            if (previousClip.playerNode != nullptr)
            {
                closePluginEditorWindowForNode(previousClip.playerNode->nodeID);
                graph.removeNode(previousClip.playerNode->nodeID, kBatchGraphUpdate);
            }
            if (previousHadGraphNodes)
                commitClipGraphMutationLocked();
            retireLiveClipProcessorLocked(std::move(previousProcessor));
        }
        drainRetiredLiveClipProcessorsLocked();
    }

    return true;
    }
    catch (...)
    {
        return false;
    }
}

bool JuceEngine::cancelMidiClipLoad(int clipId, std::int64_t loadRequestId)
{
    if (clipId < 0 || loadRequestId <= 0)
        return false;

    {
        const std::lock_guard<std::mutex> requestLock(midiLoadRequestMutex);
        auto &cancelledThrough = cancelledMidiLoadRequestThrough[clipId];
        cancelledThrough = juce::jmax(cancelledThrough, loadRequestId);
    }

    juceLogToFlutter(
        ("MidiLoad cancel requested clip=" + juce::String(clipId) +
         " request=" + juce::String((juce::int64)loadRequestId))
            .toRawUTF8());

    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    if (clips.empty() || clipId >= (int)clips.size())
        return true;

    const auto &clip = clips[(size_t)clipId];
    if (!clip.alive || !clip.isMidi ||
        clip.midiLoadRequestId != loadRequestId)
    {
        return true;
    }

    return unloadClip(clipId);
}

void JuceEngine::beginProjectClipLoad()
{
    int depth = 0;
    bool shouldDetachAudioCallback = false;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        shouldDetachAudioCallback =
            projectClipLoadDepth == 0 &&
            engineInitialized &&
            metronomeCallback != nullptr &&
            !projectClipLoadDetachedAudioCallback;
        if (projectClipLoadDepth == 0)
            projectClipLoadAutomationSnapshotDirty = false;
        ++projectClipLoadDepth;
        depth = projectClipLoadDepth;
        if (shouldDetachAudioCallback)
            projectClipLoadDetachedAudioCallback = true;
    }
    if (shouldDetachAudioCallback)
        deviceManager.removeAudioCallback(metronomeCallback.get());
    juceLogToFlutter(("ProjectClipLoad begin depth=" + juce::String(depth) +
                      " callbackDetachCount=" +
                      juce::String(shouldDetachAudioCallback ? 1 : 0))
                         .toRawUTF8());
}

void JuceEngine::endProjectClipLoad()
{
    (void)endProjectClipLoadDetailed();
}

JuceEngine::MutationResult JuceEngine::endProjectClipLoadDetailed()
{
    juceLogToFlutter("ProjectClipLoad end start");
    bool rebuiltGraph = false;
    bool armedOutputSafety = false;
    bool publishedRoutes = false;
    bool completed = false;
    bool shouldRestoreAudioCallback = false;
    bool callbackRestored = false;
    bool routedPublicationFailed = false;
    try
    {
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        if (projectClipLoadDepth <= 0)
            return MutationResult::invalidInput;

        --projectClipLoadDepth;
        if (projectClipLoadDepth > 0)
            return MutationResult::success;

        if (projectClipLoadAutomationSnapshotDirty)
        {
            projectClipLoadAutomationSnapshotDirty = false;
            publishAutomationSnapshotLocked();
        }

        if (projectClipLoadNeedsGraphRebuild)
        {
            if (graphMutationBatchDepth > 0)
            {
                recordGraphRebuildRequest(true, false, false);
                graphMutationBatchNeedsRebuild = true;
                graphMutationBatchNeedsOutputSafety =
                    graphMutationBatchNeedsOutputSafety || projectClipLoadNeedsOutputSafety;
            }
            else
            {
                recordGraphRebuildRequest(false, false, true);
                requestGraphRebuildAsync(graph);
                rebuiltGraph = true;
            }
            projectClipLoadNeedsGraphRebuild = false;
        }
        if (projectClipLoadNeedsOutputSafety)
        {
            if (graphMutationBatchDepth > 0)
            {
                graphMutationBatchNeedsOutputSafety = true;
            }
            else
            {
                armOutputSafetyForCurrentRouteLocked();
                armedOutputSafety = true;
            }
            projectClipLoadNeedsOutputSafety = false;
        }
        if (routedClipSchedulePublishPending)
        {
            routedClipSchedulePublishPending = false;
            routedPublicationFailed = !publishRoutedClipSchedulesLocked();
            publishedRoutes = !routedPublicationFailed;
        }
        shouldRestoreAudioCallback = projectClipLoadDetachedAudioCallback;
        projectClipLoadDetachedAudioCallback = false;
        completed = true;
    }
    if (shouldRestoreAudioCallback && engineInitialized &&
        !isApplicationTerminating() && metronomeCallback != nullptr)
        callbackRestored = attachAudioCallbackIfAllowed(metronomeCallback.get());
    if (completed)
        juceLogToFlutter(("ProjectClipLoad end done rebuilt=" +
                          juce::String(rebuiltGraph ? "true" : "false") +
                          " outputSafety=" +
                          juce::String(armedOutputSafety ? "true" : "false") +
                          " routes=" +
                          juce::String(publishedRoutes ? "true" : "false") +
                          " graphPublicationCount=" +
                          juce::String(rebuiltGraph ? 1 : 0) +
                          " callbackAttachCount=" +
                          juce::String(callbackRestored ? 1 : 0))
                             .toRawUTF8());
    return routedPublicationFailed
               ? MutationResult::resourceExhausted
               : MutationResult::success;
    }
    catch (const std::bad_alloc &)
    {
        shouldRestoreAudioCallback = false;
        {
            const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
            shouldRestoreAudioCallback = projectClipLoadDetachedAudioCallback;
            projectClipLoadDetachedAudioCallback = false;
        }
        if (shouldRestoreAudioCallback && engineInitialized &&
            !isApplicationTerminating() && metronomeCallback != nullptr)
            attachAudioCallbackIfAllowed(metronomeCallback.get());
        return MutationResult::resourceExhausted;
    }
    catch (...)
    {
        shouldRestoreAudioCallback = false;
        {
            const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
            shouldRestoreAudioCallback = projectClipLoadDetachedAudioCallback;
            projectClipLoadDetachedAudioCallback = false;
        }
        if (shouldRestoreAudioCallback && engineInitialized &&
            !isApplicationTerminating() && metronomeCallback != nullptr)
            attachAudioCallbackIfAllowed(metronomeCallback.get());
        return MutationResult::internalFailure;
    }
}

void JuceEngine::markGraphMutationBatchRowFxDirtyLocked(int rowIndex)
{
    if (graphMutationBatchDepth <= 0 || rowIndex < 0)
        return;
    graphMutationBatchDirtyRowFxChains.insert(rowIndex);
}

void JuceEngine::markGraphMutationBatchTrackGroupFxDirtyLocked(const juce::String &groupId)
{
    if (graphMutationBatchDepth <= 0 || groupId.trim().isEmpty())
        return;
    graphMutationBatchDirtyTrackGroupFxChains.addIfNotAlreadyThere(groupId);
}

void JuceEngine::markGraphMutationBatchMasterFxDirtyLocked()
{
    if (graphMutationBatchDepth <= 0)
        return;
    graphMutationBatchDirtyMasterFxChain = true;
}

void JuceEngine::flushGraphMutationBatchFxRewiresLocked()
{
    for (const auto &groupId : graphMutationBatchDirtyTrackGroupFxChains)
        rewireTrackGroupFxChain(groupId, kBatchGraphUpdate, true);
    graphMutationBatchDirtyTrackGroupFxChains.clear();

    for (const int rowIndex : graphMutationBatchDirtyRowFxChains)
        rewireTrackBusFxChain(rowIndex, kBatchGraphUpdate, true);
    graphMutationBatchDirtyRowFxChains.clear();

    if (graphMutationBatchDirtyMasterFxChain)
    {
        rewireMasterFxChain(kBatchGraphUpdate, true);
        graphMutationBatchDirtyMasterFxChain = false;
    }
}

void JuceEngine::beginGraphMutationBatch()
{
    int depth = 0;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        if (graphMutationBatchDepth == 0)
        {
            graphMutationBatchDirtyRowFxChains.clear();
            graphMutationBatchDirtyTrackGroupFxChains.clear();
            graphMutationBatchDirtyMasterFxChain = false;
        }
        ++graphMutationBatchDepth;
        depth = graphMutationBatchDepth;
    }
    juceLogToFlutter(("GraphMutationBatch begin depth=" + juce::String(depth)).toRawUTF8());
}

void JuceEngine::endGraphMutationBatch()
{
    bool rebuiltGraph = false;
    bool armedOutputSafety = false;
    bool completed = false;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        if (graphMutationBatchDepth <= 0)
            return;

        --graphMutationBatchDepth;
        if (graphMutationBatchDepth > 0)
            return;

        flushGraphMutationBatchFxRewiresLocked();

        if (graphMutationBatchNeedsRebuild)
        {
            if (projectClipLoadDepth > 0)
            {
                recordGraphRebuildRequest(true, false, false);
                projectClipLoadNeedsGraphRebuild = true;
                projectClipLoadNeedsOutputSafety =
                    projectClipLoadNeedsOutputSafety || graphMutationBatchNeedsOutputSafety;
            }
            else
            {
                recordGraphRebuildRequest(false, true, false);
                requestGraphRebuildAsync(graph);
                rebuiltGraph = true;
            }
            graphMutationBatchNeedsRebuild = false;
        }
        if (graphMutationBatchNeedsOutputSafety)
        {
            if (projectClipLoadDepth > 0)
            {
                projectClipLoadNeedsOutputSafety = true;
            }
            else
            {
                armOutputSafetyForCurrentRouteLocked();
                armedOutputSafety = true;
            }
            graphMutationBatchNeedsOutputSafety = false;
        }
        completed = true;
    }
    if (completed)
        juceLogToFlutter(("GraphMutationBatch end done rebuilt=" +
                          juce::String(rebuiltGraph ? "true" : "false") +
                          " outputSafety=" +
                          juce::String(armedOutputSafety ? "true" : "false"))
                             .toRawUTF8());
}

bool JuceEngine::updateMidiClipEvents(int clipId,
                                      const juce::String &instrumentId,
                                      const juce::String &instrumentName,
                                      const juce::Array<TimelineMidiNote> &notes,
                                      const juce::NamedValueSet &params,
                                      double sourceTempoBpm)
{
    // See loadMidiClip: MIDI updates must not introduce a hidden global scan
    // while a project is opening or recovering a plug-in.

    const double safeSourceTempo = clampSourceTempo(sourceTempoBpm);
    juce::PluginDescription hostedDescription;
    const bool requestedHostedInstrument =
        resolveHostedInstrumentPluginDescription(pluginList, instrumentId, hostedDescription) ||
        looksLikeHostedPluginIdentifier(instrumentId);

    if (requestedHostedInstrument)
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
            return false;

        auto &c = clips[(size_t)clipId];
        if (!c.alive || !c.isMidi || liveProcessorForClip(c) == nullptr)
            return false;

        auto *hosted = dynamic_cast<ExternalMidiPluginClipProcessor *>(
            liveProcessorForClip(c));
        if (hosted == nullptr || !hosted->matchesPluginIdentifier(instrumentId))
            return false;

        c.midiInstrumentId = instrumentId;
        c.midiInstrumentName = instrumentName;
        c.midiNotes = notes;
        c.midiParams = params;
        c.midiSourceTempoBpm = safeSourceTempo;
        hosted->setMidiData(notes, instrumentId, instrumentName, params, safeSourceTempo);
        return true;
    }

    if (!TimelineMidiClipProcessor::canResolveSampledInstrument(
            instrumentId,
            instrumentName))
    {
        juce::Logger::writeToLog(
            "Live MIDI update failed sampled instrument resolution. instrumentId=" +
            instrumentId +
            " instrumentName=" + instrumentName);
        return false;
    }

    double startSec = 0.0;
    double lengthSec = 0.0;
    double inFileOffsetSec = 0.0;
    float pitchSemitones = 0.0f;
    bool reversed = false;
    double tempoRatio = 1.0;
    bool preservePitch = true;
    float gainUi = kGainUiUnity;
    float extraGainLinear = 1.0f;
    float panNormalized = 0.0f;
    double fadeInSec = 0.0;
    double fadeOutSec = 0.0;
    int fadeCurve = 0;
    bool muted = false;

    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
            return false;

        auto &c = clips[(size_t)clipId];
        if (!c.alive || !c.isMidi || liveProcessorForClip(c) == nullptr)
            return false;

        if (dynamic_cast<TimelineMidiClipProcessor *>(liveProcessorForClip(c)) == nullptr)
            return false;

        startSec = c.startSec;
        lengthSec = c.lengthSec;
        inFileOffsetSec = c.inFileOffsetSec;
        pitchSemitones = c.pitchSemitones;
        reversed = c.reversed;
        tempoRatio = c.tempoRatio;
        preservePitch = c.preservePitch;
        gainUi = c.gainUi;
        extraGainLinear = c.extraGainLinear;
        panNormalized = c.panNormalized;
        fadeInSec = c.fadeInSec;
        fadeOutSec = c.fadeOutSec;
        fadeCurve = c.fadeCurve;
        muted = c.muted;
    }

    auto replacement = std::make_unique<TimelineMidiClipProcessor>(
        &blockTransportStartSec,
        &hostSampleRateAtomic,
        &blockIsPlayingAtomic);
    replacement->setMidiData(notes, instrumentId, instrumentName, params, safeSourceTempo);
    replacement->setTimeline(startSec, lengthSec, inFileOffsetSec);
    replacement->setStretchOptions(tempoRatio, preservePitch);
    replacement->setPitchSemitones(pitchSemitones);
    replacement->setReversed(reversed);
    replacement->setMuted(muted);
    replacement->setGainUi(gainUi);
    replacement->setExtraGainLinear(extraGainLinear);
    replacement->setPanNormalized(panNormalized);
    replacement->setFades(fadeInSec, fadeOutSec, fadeCurve);
    prepareLiveClipProcessor(*replacement);

    requestLiveMidiPanicForClip(clipId, LiveMidiPanicMode::liveOnly);
    std::shared_ptr<juce::AudioProcessor> detachedProcessor;
    bool routedProcessorReady = false;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
            return false;

        auto &c = clips[(size_t)clipId];
        if (!c.alive || !c.isMidi || liveProcessorForClip(c) == nullptr)
            return false;

        if (dynamic_cast<TimelineMidiClipProcessor *>(liveProcessorForClip(c)) == nullptr)
            return false;

        c.midiInstrumentId = instrumentId;
        c.midiInstrumentName = instrumentName;
        c.midiNotes = notes;
        c.midiParams = params;
        c.midiSourceTempoBpm = safeSourceTempo;
        c.midiPluginState.reset();
        beginRoutedClipScheduleMutationLocked();
        removeClipFromRoutedSchedule(c.rowId, clipId);
        detachedProcessor = std::atomic_exchange_explicit(
            &c.playerProcessor,
            std::shared_ptr<juce::AudioProcessor>(std::move(replacement)),
            std::memory_order_acq_rel);
        addClipToRoutedSchedule(c);
        endRoutedClipScheduleMutationLocked();

        const auto routedSnapshot =
            std::atomic_load_explicit(&routedClipItemSnapshot, std::memory_order_acquire);
        const auto *routedItem =
            routedSnapshot != nullptr ? routedSnapshot->findClip(clipId) : nullptr;
        routedProcessorReady =
            routedItem != nullptr &&
            routedItem->processor == liveProcessorSharedForClip(c);
    }

    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        retireLiveClipProcessorLocked(std::move(detachedProcessor));
        drainRetiredLiveClipProcessorsLocked();
    }

    return routedProcessorReady;
}

void JuceEngine::requestLiveMidiPanicForClip(
    int clipId,
    LiveMidiPanicMode mode) noexcept
{
    const auto snapshot = std::atomic_load_explicit(
        &routedClipItemSnapshot, std::memory_order_acquire);
    const auto *item =
        snapshot != nullptr ? snapshot->findClip(clipId) : nullptr;
    if (item == nullptr || !item->isMidi || item->processor == nullptr)
        return;
    if (auto *processor =
            dynamic_cast<TimelineClipProcessorBase *>(item->processor.get()))
    {
        processor->requestLiveMidiPanic(mode);
    }
}

void JuceEngine::requestLiveMidiPanicForAll(
    LiveMidiPanicMode mode) noexcept
{
    clearLiveMidiInputAudioQueue();
    const auto rowVoice = std::atomic_load_explicit(
        &liveRowVoiceSnapshot, std::memory_order_acquire);
    if (rowVoice != nullptr && rowVoice->processor != nullptr)
    {
        if (auto *processor = dynamic_cast<TimelineClipProcessorBase *>(
                rowVoice->processor.get()))
            processor->requestLiveMidiPanic(mode);
    }
    const auto snapshot = std::atomic_load_explicit(
        &routedClipItemSnapshot, std::memory_order_acquire);
    if (snapshot == nullptr)
        return;

    for (const auto &item : snapshot->itemsById)
    {
        if (!item.isMidi || item.processor == nullptr)
            continue;
        if (auto *processor = dynamic_cast<TimelineClipProcessorBase *>(
                item.processor.get()))
        {
            processor->requestLiveMidiPanic(mode);
        }
    }
}

void JuceEngine::panicLiveMidiNotesForApplicationDeactivation()
{
    requestLiveMidiPanicForAll(LiveMidiPanicMode::liveOnly);
}

namespace
{
void applyRowVoiceMidiData(juce::AudioProcessor &processor,
                           const juce::String &instrumentId,
                           const juce::String &instrumentName,
                           const juce::NamedValueSet &params)
{
    const juce::Array<TimelineMidiNote> notes;
    if (auto *timeline = dynamic_cast<TimelineMidiClipProcessor *>(&processor))
    {
        timeline->setMidiData(notes, instrumentId, instrumentName, params, 120.0);
        return;
    }
    if (auto *hosted = dynamic_cast<ExternalMidiPluginClipProcessor *>(&processor))
        hosted->setMidiData(notes, instrumentId, instrumentName, params, 120.0);
}

void configureRowVoiceTimeline(juce::AudioProcessor &processor)
{
    if (auto *timeline = dynamic_cast<TimelineClipProcessorBase *>(&processor))
    {
        timeline->setTimeline(0.0, 0.0, 0.0);
        timeline->setStretchOptions(1.0, true);
    }
}
} // namespace

std::string JuceEngine::pluginEditorWindowKeyForRowVoice(int rowId)
{
    return "row-live:" + std::to_string(rowId);
}

void JuceEngine::enqueueLiveMidiInputOnProcessor(
    juce::AudioProcessor *processor,
    const LiveMidiInputEvent &event) noexcept
{
    if (processor == nullptr)
        return;

    if (auto* gm = dynamic_cast<mixroom::midi::GeneralMidiClipProcessor*>(processor))
    {
        gm->liveNote(event.noteOn, event.pitch, event.velocity);
        return;
    }
    if (auto *timelineProc = dynamic_cast<TimelineMidiClipProcessor *>(processor))
    {
        timelineProc->enqueueLiveMidiEvent(
            event.noteOn,
            event.channel,
            event.pitch,
            event.velocity,
            event.preparedSample);
        return;
    }
    if (auto *hostedProc = dynamic_cast<ExternalMidiPluginClipProcessor *>(processor))
    {
        hostedProc->enqueueLiveMidiEvent(
            event.noteOn,
            event.channel,
            event.pitch,
            event.velocity);
    }
}

bool JuceEngine::prepareLiveRowVoiceMidiInputEvent(LiveMidiInputEvent &event)
{
    const auto snapshot = std::atomic_load_explicit(
        &liveRowVoiceSnapshot, std::memory_order_acquire);
    if (snapshot == nullptr || snapshot->processor == nullptr)
        return false;

    event.targetsRowVoice = true;
    event.clipId = -1;
    event.routedProcessorIdentity = snapshot->processor.get();
    if (dynamic_cast<mixroom::midi::GeneralMidiClipProcessor*>(snapshot->processor.get()))
        return true;
    if (!event.noteOn || event.velocity <= 0.0f)
        return true;

    if (auto *timelineProc = dynamic_cast<TimelineMidiClipProcessor *>(
            snapshot->processor.get()))
    {
        return timelineProc->prepareLiveMidiSample(
            event.pitch,
            event.velocity,
            event.preparedSample);
    }
    return dynamic_cast<ExternalMidiPluginClipProcessor *>(
               snapshot->processor.get()) != nullptr;
}

bool JuceEngine::sendLiveMidiInputEventToRowVoice(bool noteOn,
                                                   int channel,
                                                   int pitch,
                                                   float velocity)
{
    LiveMidiInputEvent event;
    event.targetsRowVoice = true;
    event.noteOn = noteOn;
    event.channel = juce::jlimit(1, 16, channel);
    event.pitch = juce::jlimit(0, 127, pitch);
    event.velocity = noteOn ? juce::jlimit(0.0f, 1.0f, velocity) : 0.0f;
    event.transportSec = transportSec.load(std::memory_order_relaxed);

    if (!prepareLiveRowVoiceMidiInputEvent(event) ||
        !enqueueLiveMidiInputAudioEvent(event))
        return false;

    {
        const std::lock_guard<std::mutex> lock(liveMidiInputQueueMutex);
        event.preparedSample = {};
        liveMidiInputPendingForFlutter.push_back(event);
        constexpr size_t kMaxBufferedEvents = 4096;
        if (liveMidiInputPendingForFlutter.size() > kMaxBufferedEvents)
        {
            liveMidiInputPendingForFlutter.erase(
                liveMidiInputPendingForFlutter.begin(),
                liveMidiInputPendingForFlutter.begin() +
                    (std::ptrdiff_t)(liveMidiInputPendingForFlutter.size() - kMaxBufferedEvents));
        }
    }
    return true;
}

void JuceEngine::clearLiveMidiClipTargetLocked()
{
    const int previousClipId =
        liveMidiInputTargetClip.exchange(-1, std::memory_order_acq_rel);
    clearLiveMidiInputAudioQueue();
    {
        const std::lock_guard<std::mutex> lock(liveMidiInputQueueMutex);
        liveMidiInputPendingForFlutter.clear();
    }
    if (previousClipId >= 0)
        requestLiveMidiPanicForClip(
            previousClipId, LiveMidiPanicMode::liveOnly);
}

void JuceEngine::publishLiveRowVoiceSnapshotLocked(
    int rowId,
    const std::shared_ptr<juce::AudioProcessor> &processor)
{
    auto next = std::make_shared<LiveRowVoiceSnapshot>();
    next->rowId = rowId;
    next->processor = processor;
    const auto *raw = next.get();
    auto previous = std::atomic_exchange_explicit(
        &liveRowVoiceSnapshot,
        std::shared_ptr<const LiveRowVoiceSnapshot>(std::move(next)),
        std::memory_order_acq_rel);
    liveRowVoiceSnapshotRaw.store(raw, std::memory_order_release);
    if (previous != nullptr)
    {
        retiredLiveRowVoiceSnapshots.push_back({
            std::move(previous),
            routedAudioRenderGeneration.load(std::memory_order_acquire)});
        scheduleRetiredResourceCleanupLocked();
    }
}

void JuceEngine::releaseLiveRowInstrumentVoiceLocked()
{
    auto previous = std::atomic_exchange_explicit(
        &liveRowVoiceSnapshot,
        std::shared_ptr<const LiveRowVoiceSnapshot>{},
        std::memory_order_acq_rel);
    liveRowVoiceSnapshotRaw.store(nullptr, std::memory_order_release);
    if (previous == nullptr)
        return;

    if (previous->processor != nullptr)
    {
        if (auto *processor = dynamic_cast<TimelineClipProcessorBase *>(
                previous->processor.get()))
            processor->requestLiveMidiPanic(LiveMidiPanicMode::liveOnly);
        closePluginEditorWindowForKey(
            pluginEditorWindowKeyForRowVoice(previous->rowId));
    }

    const int rowIndex = getRowIndexById(previous->rowId);
    if (rowIndex >= 0)
    {
        auto &row = rows[(size_t)rowIndex];
        row.liveInstrumentProcessor.reset();
        row.liveInstrumentId.clear();
    }

    retiredLiveRowVoiceSnapshots.push_back({
        std::move(previous),
        routedAudioRenderGeneration.load(std::memory_order_acquire)});
    scheduleRetiredResourceCleanupLocked();
}

void JuceEngine::drainRetiredLiveRowVoiceSnapshotsLocked()
{
    constexpr uint64_t kRetireAfterRenderGenerations = 8;
    const auto currentGeneration =
        routedAudioRenderGeneration.load(std::memory_order_acquire);

    for (auto it = retiredLiveRowVoiceSnapshots.begin();
         it != retiredLiveRowVoiceSnapshots.end();)
    {
        const bool renderGraceElapsed =
            currentGeneration >= it->retiredAtRenderGeneration &&
            (currentGeneration - it->retiredAtRenderGeneration) >=
                kRetireAfterRenderGenerations;
        if (!renderGraceElapsed)
        {
            ++it;
            continue;
        }

        std::shared_ptr<juce::AudioProcessor> processor;
        if (it->snapshot != nullptr)
            processor = it->snapshot->processor;
        it = retiredLiveRowVoiceSnapshots.erase(it);
        if (processor != nullptr)
            retireLiveClipProcessorLocked(std::move(processor));
    }
}

void JuceEngine::mixLiveRowVoiceIntoBuffer(
    int rowId,
    juce::AudioBuffer<float> &buffer,
    juce::AudioBuffer<float> &scratchBuffer,
    juce::MidiBuffer &scratchMidi)
{
    const auto *rowVoice =
        liveRowVoiceSnapshotRaw.load(std::memory_order_acquire);
    if (rowVoice == nullptr ||
        rowVoice->rowId != rowId ||
        rowVoice->processor == nullptr)
        return;

    const int numSamples = buffer.getNumSamples();
    if (numSamples <= 0)
        return;

    auto *processor = rowVoice->processor.get();
    scratchBuffer.clear();
    scratchMidi.clear();
    processor->processBlock(scratchBuffer, scratchMidi);

    const int channelsToMix =
        juce::jmin(buffer.getNumChannels(), scratchBuffer.getNumChannels());
    for (int ch = 0; ch < channelsToMix; ++ch)
        buffer.addFrom(ch, 0, scratchBuffer, ch, 0, numSamples);
}

bool JuceEngine::armLiveMidiInstrumentRow(
    int rowId,
    const juce::String &instrumentId,
    const juce::String &instrumentName,
    const juce::NamedValueSet &params,
    const juce::String &pluginStateBase64,
    const juce::String &generalMidiBankPath)
{
    if (isApplicationTerminating() || rowId < 0)
        return false;

    const auto trimmedId = instrumentId.trim();
    if (trimmedId.isEmpty())
        return false;

    juce::MemoryBlock pluginState;
    const auto trimmedState = pluginStateBase64.trim();
    if (trimmedState.isNotEmpty() && !pluginState.fromBase64Encoding(trimmedState))
        return false;

    const auto resolvedName = instrumentName.trim().isNotEmpty()
                                  ? instrumentName.trim()
                                  : trimmedId;
    bool needsMidiCallbacks = false;
    bool reusedExisting = false;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        const int rowIndex = getRowIndexById(rowId);
        if (rowIndex < 0)
            return false;

        auto &row = rows[(size_t)rowIndex];
        if (row.liveInstrumentProcessor != nullptr &&
            row.liveInstrumentId == trimmedId)
        {
            applyRowVoiceMidiData(
                *row.liveInstrumentProcessor, trimmedId, resolvedName, params);
            configureRowVoiceTimeline(*row.liveInstrumentProcessor);
            applyHostedMidiProcessorState(
                row.liveInstrumentProcessor.get(), pluginState);

            if (liveMidiInputTargetClip.load(std::memory_order_relaxed) >= 0)
                clearLiveMidiClipTargetLocked();

            const auto currentVoice = std::atomic_load_explicit(
                &liveRowVoiceSnapshot, std::memory_order_acquire);
            if (currentVoice == nullptr ||
                currentVoice->rowId != rowId ||
                currentVoice->processor != row.liveInstrumentProcessor)
            {
                publishLiveRowVoiceSnapshotLocked(
                    rowId, row.liveInstrumentProcessor);
            }
            needsMidiCallbacks =
                !midiInputCallbacksInitialized.load(std::memory_order_relaxed);
            reusedExisting = true;
        }
    }
    if (reusedExisting)
    {
        if (needsMidiCallbacks)
            refreshMidiInputCallbacks();
        return true;
    }

    std::unique_ptr<juce::AudioProcessor> created;
    if (trimmedId.startsWith("mixroom.gm."))
    {
        if (!juce::File::isAbsolutePath(generalMidiBankPath)) return false;
        auto schedule = mixroom::midi::prepareRowAudition(juce::File(generalMidiBankPath), trimmedId);
        if (!schedule) return false;
        created = std::make_unique<mixroom::midi::GeneralMidiClipProcessor>(
            schedule, &blockTransportStartSec, &hostSampleRateAtomic, &blockIsPlayingAtomic);
    }
    else
    {
        juce::String createError;
        created = createRowMidiClipProcessor(
            rowId,
            trimmedId,
            resolvedName,
            {},
            params,
            120.0,
            createError);
        if (created == nullptr)
        {
            juceLogToFlutter(
                ("Live row instrument arm failed. instrumentId=" + trimmedId +
                 " error=" + createError)
                    .toRawUTF8());
            return false;
        }
    }
    configureRowVoiceTimeline(*created);
    applyHostedMidiProcessorState(created.get(), pluginState);
    auto shared = std::shared_ptr<juce::AudioProcessor>(std::move(created));
    prepareLiveClipProcessor(*shared);

    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        const int rowIndex = getRowIndexById(rowId);
        if (rowIndex < 0)
        {
            retireLiveClipProcessorLocked(std::move(shared));
            return false;
        }

        releaseLiveRowInstrumentVoiceLocked();
        clearLiveMidiClipTargetLocked();
        auto &row = rows[(size_t)rowIndex];
        row.liveInstrumentProcessor = shared;
        row.liveInstrumentId = trimmedId;
        publishLiveRowVoiceSnapshotLocked(rowId, shared);
        needsMidiCallbacks =
            !midiInputCallbacksInitialized.load(std::memory_order_relaxed);
    }

    if (needsMidiCallbacks)
        refreshMidiInputCallbacks();
    return true;
}

bool JuceEngine::disarmLiveMidiInstrumentRow()
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    releaseLiveRowInstrumentVoiceLocked();
    return true;
}

bool JuceEngine::openLiveMidiInstrumentRowEditor(int rowId)
{
    HostedPluginEditorMetadata metadata;
    metadata.scope = HostedPluginEditorScopeKind::instrumentRow;
    metadata.row = rowId;

    HostedPluginEditorTarget target;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        const int rowIndex = getRowIndexById(rowId);
        if (rowIndex < 0)
            return false;

        target.sharedProcessor = rows[(size_t)rowIndex].liveInstrumentProcessor;
        auto *hosted = target.sharedProcessor != nullptr
                           ? dynamic_cast<ExternalMidiPluginClipProcessor *>(
                                 target.sharedProcessor.get())
                           : nullptr;
        if (hosted == nullptr || !hosted->isEditorReady())
            return false;

        const auto voice = std::atomic_load_explicit(
            &liveRowVoiceSnapshot, std::memory_order_acquire);
        if (voice == nullptr ||
            voice->rowId != rowId ||
            voice->processor != target.sharedProcessor)
            return false;
    }

    return openPluginEditorWindowForTarget(
        pluginEditorWindowKeyForRowVoice(rowId),
        std::move(target),
        "Instrument",
        metadata);
}

bool JuceEngine::setLiveMidiInputTargetClip(int clipId)
{
    const int previousClipId =
        liveMidiInputTargetClip.load(std::memory_order_relaxed);
    if (clipId >= 0)
    {
        const auto itemSnapshot =
            std::atomic_load_explicit(&routedClipItemSnapshot, std::memory_order_acquire);
        if (itemSnapshot == nullptr)
            return false;

        const auto *item = itemSnapshot->findClip(clipId);
        if (item == nullptr ||
            !item->isMidi ||
            item->processor == nullptr)
        {
            return false;
        }

        if (clips.empty() || clipId >= (int)clips.size())
            return false;
        const auto &clip = clips[(size_t)clipId];
        const auto currentProcessor = liveProcessorSharedForClip(clip);
        if (!clip.alive ||
            !clip.isMidi ||
            currentProcessor == nullptr ||
            item->processor != currentProcessor)
        {
            return false;
        }

        if (!midiInputCallbacksInitialized.load(std::memory_order_relaxed))
            refreshMidiInputCallbacks();

        {
            const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
            releaseLiveRowInstrumentVoiceLocked();
        }
    }

    if (previousClipId == clipId)
        return true;

    liveMidiInputTargetClip.store(clipId, std::memory_order_release);
    clearLiveMidiInputAudioQueue();
    {
        const std::lock_guard<std::mutex> lock(liveMidiInputQueueMutex);
        liveMidiInputPendingForFlutter.clear();
    }
    if (previousClipId >= 0)
        requestLiveMidiPanicForClip(
            previousClipId, LiveMidiPanicMode::liveOnly);
    return true;
}

bool JuceEngine::playPreviewMidiNote(int clipId,
                                     int pitch,
                                     float velocity,
                                     int durationMs)
{
    if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
        return false;

    auto &c = clips[(size_t)clipId];
    const auto currentProcessor = liveProcessorSharedForClip(c);
    if (!c.alive || !c.isMidi || currentProcessor == nullptr)
        return false;

    const auto routedSnapshot =
        std::atomic_load_explicit(&routedClipItemSnapshot, std::memory_order_acquire);
    const auto *routedItem =
        routedSnapshot != nullptr ? routedSnapshot->findClip(clipId) : nullptr;
    if (routedItem == nullptr ||
        routedItem->processor == nullptr ||
        routedItem->processor != currentProcessor)
    {
        return false;
    }

    const int safePitch = juce::jlimit(0, 127, pitch);
    const float safeVelocity = juce::jlimit(0.0f, 1.0f, velocity);
    const int safeDurationMs = juce::jlimit(60, 4000, durationMs);

    auto enqueueLiveEvent = [&](bool noteOn, int midiPitch, float midiVelocity)
    {
        if (dynamic_cast<mixroom::midi::GeneralMidiClipProcessor *>(routedItem->processor.get()))
            return sendLiveMidiInputEventForClip(clipId, noteOn, 1, midiPitch, midiVelocity);
        if (auto *timelineProc =
                dynamic_cast<TimelineMidiClipProcessor *>(routedItem->processor.get()))
        {
            TimelineMidiClipProcessor::PreparedLiveSample preparedSample;
            if (noteOn &&
                !timelineProc->prepareLiveMidiSample(
                    midiPitch,
                    midiVelocity,
                    preparedSample))
                return false;
            return timelineProc->enqueueLiveMidiEvent(
                noteOn,
                1,
                midiPitch,
                midiVelocity,
                preparedSample);
        }
        if (auto *hostedProc =
                dynamic_cast<ExternalMidiPluginClipProcessor *>(routedItem->processor.get()))
        {
            hostedProc->enqueueLiveMidiEvent(noteOn, 1, midiPitch, midiVelocity);
            return true;
        }
        return false;
    };

    if (!enqueueLiveEvent(false, safePitch, 0.0f))
        return false;

    if (!enqueueLiveEvent(true, safePitch, safeVelocity))
        return false;
    const std::weak_ptr<juce::AudioProcessor> previewProcessorIdentity =
        currentProcessor;
    juce::Timer::callAfterDelay(
        safeDurationMs,
        [clipId, safePitch, previewProcessorIdentity]
        {
            juce::MessageManager::callAsync(
                [clipId, safePitch, previewProcessorIdentity]
                {
                    auto &engine = JuceEngine::get();
                    if (engine.clips.empty() ||
                        clipId < 0 ||
                        clipId >= (int)engine.clips.size())
                        return;

                    auto &clip = engine.clips[(size_t)clipId];
                    const auto expectedProcessor =
                        previewProcessorIdentity.lock();
                    const auto currentProcessor =
                        engine.liveProcessorSharedForClip(clip);
                    if (!clip.alive || !clip.isMidi ||
                        expectedProcessor == nullptr ||
                        currentProcessor != expectedProcessor)
                        return;

                    if (dynamic_cast<mixroom::midi::GeneralMidiClipProcessor *>(currentProcessor.get()))
                    {
                        engine.sendLiveMidiInputEventForClip(clipId, false, 1, safePitch, 0.0f);
                        return;
                    }
                    if (auto *timelineProc = dynamic_cast<TimelineMidiClipProcessor *>(
                            currentProcessor.get()))
                    {
                        timelineProc->enqueueLiveMidiEvent(false, 1, safePitch, 0.0f);
                        return;
                    }
                    if (auto *hostedProc = dynamic_cast<ExternalMidiPluginClipProcessor *>(
                            currentProcessor.get()))
                    {
                        hostedProc->enqueueLiveMidiEvent(false, 1, safePitch, 0.0f);
                    }
                });
        });
    return true;
}

bool JuceEngine::openMidiClipPluginEditor(int clipId)
{
    HostedPluginEditorMetadata metadata;
    metadata.scope = HostedPluginEditorScopeKind::midiClip;
    metadata.clipId = clipId;
    setLiveMidiInputTargetClip(clipId);

    HostedPluginEditorTarget target;
    int rowId = -1;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
            return false;

        auto &clip = clips[(size_t)clipId];
        rowId = clip.rowId;
        target.sharedProcessor = liveProcessorSharedForClip(clip);
        if (!clip.alive || !clip.isMidi || target.sharedProcessor == nullptr)
            return false;
        if (auto *hostedProc = dynamic_cast<ExternalMidiPluginClipProcessor *>(
                target.sharedProcessor.get()))
        {
            if (!hostedProc->isEditorReady())
                return false;
            if (auto owner = rowHostedInstrumentProcessors.find(rowId);
                owner != rowHostedInstrumentProcessors.end())
                target.sharedProcessor = owner->second;
        }
    }

    // The shared processor keeps the plugin alive beyond the lock.
    // Third-party UI entrypoints run after graphRenderMutex is released.
    return openPluginEditorWindowForTarget(
        pluginEditorWindowKeyForRowVoice(rowId),
        std::move(target),
        "Instrument",
        metadata);
}

void JuceEngine::setMidiClipPluginParameter(
    int clipId,
    const juce::String &paramId,
    float normalizedValue)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
        return;
    const auto &clip = clips[(size_t)clipId];
    auto processor = liveProcessorSharedForClip(clip);
    auto *hosted = processor != nullptr
                       ? dynamic_cast<ExternalMidiPluginClipProcessor *>(processor.get())
                       : nullptr;
    auto *instrument = hosted != nullptr
                           ? hosted->getHostedInstrumentProcessor()
                           : nullptr;
    if (!clip.alive || !clip.isMidi || instrument == nullptr)
        return;

    const auto trimmedId = paramId.trim();
    for (auto *parameter : instrument->getParameters())
    {
        if (parameter == nullptr ||
            !automationParameterMatches(*parameter, trimmedId))
            continue;
        parameter->setValueNotifyingHost(
            juce::jlimit(0.0f, 1.0f, normalizedValue));
        return;
    }
}

void JuceEngine::setMidiClipPluginAutomationPoints(
    int clipId,
    const juce::String &paramId,
    const std::vector<AutomationPoint> &points)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
        return;
    if (!clips[(size_t)clipId].alive || !clips[(size_t)clipId].isMidi)
        return;

    const auto trimmedId = paramId.trim();
    if (trimmedId.isEmpty())
        return;
    auto safePoints = points;
    sanitiseAutomationPoints(safePoints, 1.0f);
    auto laneIt = std::find_if(
        midiClipPluginAutomationLanes.begin(),
        midiClipPluginAutomationLanes.end(),
        [&](const RowState::TrackEffectAutomationLane &lane)
        {
            return lane.effectIndex == clipId && lane.paramId == trimmedId;
        });
    if (safePoints.empty())
    {
        if (laneIt != midiClipPluginAutomationLanes.end())
            midiClipPluginAutomationLanes.erase(laneIt);
        publishAutomationSnapshotLocked();
        return;
    }
    if (laneIt == midiClipPluginAutomationLanes.end())
    {
        RowState::TrackEffectAutomationLane lane;
        lane.effectIndex = clipId;
        lane.paramId = trimmedId;
        lane.minValue = 0.0f;
        lane.maxValue = 1.0f;
        lane.points = std::move(safePoints);
        midiClipPluginAutomationLanes.push_back(std::move(lane));
    }
    else
    {
        laneIt->points = std::move(safePoints);
        laneIt->lastAppliedNormalized =
            std::numeric_limits<float>::quiet_NaN();
    }
    publishAutomationSnapshotLocked();
}

void JuceEngine::clearMidiClipPluginAutomation(int clipId)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    midiClipPluginAutomationLanes.erase(
        std::remove_if(
            midiClipPluginAutomationLanes.begin(),
            midiClipPluginAutomationLanes.end(),
            [clipId](const RowState::TrackEffectAutomationLane &lane)
            { return lane.effectIndex == clipId; }),
        midiClipPluginAutomationLanes.end());
    publishAutomationSnapshotLocked();
}

juce::String JuceEngine::getMidiClipPluginStateBase64(int clipId)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
        return {};

    auto &clip = clips[(size_t)clipId];
    if (!clip.alive || !clip.isMidi)
        return {};

    if (liveProcessorForClip(clip) != nullptr)
        captureHostedMidiProcessorState(liveProcessorForClip(clip), clip.midiPluginState);
    return clip.midiPluginState.isEmpty()
               ? juce::String()
               : clip.midiPluginState.toBase64Encoding();
}

bool JuceEngine::setMidiClipPluginStateBase64(int clipId,
                                              const juce::String &stateBase64)
{
    juce::MemoryBlock state;
    const auto trimmed = stateBase64.trim();
    if (trimmed.isNotEmpty() && !state.fromBase64Encoding(trimmed))
        return false;

    juce::String pluginId;
    bool hostedMidiPlugin = false;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
            return false;

        auto &clip = clips[(size_t)clipId];
        auto *processor = liveProcessorForClip(clip);
        if (!clip.alive || !clip.isMidi || processor == nullptr)
            return false;

        pluginId = clip.midiInstrumentId.trim();
        hostedMidiPlugin =
            dynamic_cast<ExternalMidiPluginClipProcessor *>(processor) != nullptr;
    }

    if (pluginId.isNotEmpty() &&
        isHostedPluginIdentifierQuarantined(pluginId))
    {
        return false;
    }

    std::unique_ptr<HostedPluginLoadAttemptScope> stateAttempt;
    if (pluginId.isNotEmpty() &&
        hostedMidiPlugin)
    {
        stateAttempt = std::make_unique<HostedPluginLoadAttemptScope>(
            pluginId,
            "MIDI instrument plugin state restore");
    }

    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
            return false;

        auto &clip = clips[(size_t)clipId];
        auto *processor = liveProcessorForClip(clip);
        if (!clip.alive || !clip.isMidi || processor == nullptr)
            return false;

        applyHostedMidiProcessorState(processor, state);
        clip.midiPluginState = std::move(state);
    }
    return true;
}

bool JuceEngine::sendLiveMidiInputEvent(bool noteOn,
                                        int channel,
                                        int pitch,
                                        float velocity)
{
    const auto *rowVoice =
        liveRowVoiceSnapshotRaw.load(std::memory_order_acquire);
    if (rowVoice != nullptr && rowVoice->processor != nullptr)
    {
        return sendLiveMidiInputEventToRowVoice(
            noteOn, channel, pitch, velocity);
    }

    const int clipId =
        liveMidiInputTargetClip.load(std::memory_order_relaxed);
    return sendLiveMidiInputEventForClip(
        clipId,
        noteOn,
        channel,
        pitch,
        velocity);
}

bool JuceEngine::prepareLiveMidiInputEventForAudioQueue(
    LiveMidiInputEvent &event)
{
    if (event.targetsRowVoice)
        return prepareLiveRowVoiceMidiInputEvent(event);

    std::shared_ptr<juce::AudioProcessor> routedProcessor;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        const auto itemSnapshot =
            std::atomic_load_explicit(&routedClipItemSnapshot, std::memory_order_acquire);
        const auto *item = itemSnapshot != nullptr
                               ? itemSnapshot->findClip(event.clipId)
                               : nullptr;
        if (item == nullptr || !item->isMidi || item->processor == nullptr ||
            event.clipId < 0 || event.clipId >= (int)clips.size())
            return false;

        const auto &clip = clips[(size_t)event.clipId];
        routedProcessor = liveProcessorSharedForClip(clip);
        if (!clip.alive || !clip.isMidi || item->processor != routedProcessor)
            return false;
    }

    event.routedProcessorIdentity = routedProcessor.get();
    if (!event.noteOn || event.velocity <= 0.0f)
        return true;
    if (dynamic_cast<mixroom::midi::GeneralMidiClipProcessor *>(routedProcessor.get()))
        return true;

    if (auto *timelineProc =
            dynamic_cast<TimelineMidiClipProcessor *>(routedProcessor.get()))
    {
        return timelineProc->prepareLiveMidiSample(
            event.pitch,
            event.velocity,
            event.preparedSample);
    }
    return dynamic_cast<ExternalMidiPluginClipProcessor *>(
               routedProcessor.get()) != nullptr;
}

bool JuceEngine::sendLiveMidiInputEventForClip(int clipId,
                                               bool noteOn,
                                               int channel,
                                               int pitch,
                                               float velocity)
{
    if (clipId < 0)
        return false;

    LiveMidiInputEvent event;
    event.clipId = clipId;
    event.noteOn = noteOn;
    event.channel = juce::jlimit(1, 16, channel);
    event.pitch = juce::jlimit(0, 127, pitch);
    event.velocity = noteOn ? juce::jlimit(0.0f, 1.0f, velocity) : 0.0f;
    event.transportSec = transportSec.load(std::memory_order_relaxed);

    if (!prepareLiveMidiInputEventForAudioQueue(event) ||
        !enqueueLiveMidiInputAudioEvent(event))
        return false;

    {
        const std::lock_guard<std::mutex> lock(liveMidiInputQueueMutex);
        event.preparedSample = {};
        liveMidiInputPendingForFlutter.push_back(event);

        constexpr size_t kMaxBufferedEvents = 4096;
        if (liveMidiInputPendingForFlutter.size() > kMaxBufferedEvents)
        {
            liveMidiInputPendingForFlutter.erase(
                liveMidiInputPendingForFlutter.begin(),
                liveMidiInputPendingForFlutter.begin() +
                    (std::ptrdiff_t)(liveMidiInputPendingForFlutter.size() - kMaxBufferedEvents));
        }
    }

    return true;
}

std::vector<JuceEngine::LiveMidiInputEvent> JuceEngine::consumeLiveMidiInputEvents()
{
    std::vector<LiveMidiInputEvent> out;
    const std::lock_guard<std::mutex> lock(liveMidiInputQueueMutex);
    out.swap(liveMidiInputPendingForFlutter);
    return out;
}

bool JuceEngine::enqueueLiveMidiInputAudioEvent(const LiveMidiInputEvent &event) noexcept
{
    auto position = liveMidiInputAudioEnqueuePosition.load(std::memory_order_relaxed);
    LiveMidiInputAudioQueueCell *cell = nullptr;

    for (;;)
    {
        cell = &liveMidiInputAudioQueue[position & kLiveMidiInputAudioQueueMask];
        const auto sequence = cell->sequence.load(std::memory_order_acquire);
        const auto diff =
            (std::intptr_t)sequence - (std::intptr_t)position;

        if (diff == 0)
        {
            if (liveMidiInputAudioEnqueuePosition.compare_exchange_weak(
                    position,
                    position + 1,
                    std::memory_order_relaxed))
            {
                break;
            }
        }
        else if (diff < 0)
        {
            return false;
        }
        else
        {
            position = liveMidiInputAudioEnqueuePosition.load(std::memory_order_relaxed);
        }
    }

    cell->event = event;
    cell->sequence.store(position + 1, std::memory_order_release);
    return true;
}

bool JuceEngine::dequeueLiveMidiInputAudioEvent(LiveMidiInputEvent &event) noexcept
{
    auto position = liveMidiInputAudioDequeuePosition.load(std::memory_order_relaxed);
    LiveMidiInputAudioQueueCell *cell = nullptr;

    for (;;)
    {
        cell = &liveMidiInputAudioQueue[position & kLiveMidiInputAudioQueueMask];
        const auto sequence = cell->sequence.load(std::memory_order_acquire);
        const auto diff =
            (std::intptr_t)sequence - (std::intptr_t)(position + 1);

        if (diff == 0)
        {
            if (liveMidiInputAudioDequeuePosition.compare_exchange_weak(
                    position,
                    position + 1,
                    std::memory_order_relaxed))
            {
                break;
            }
        }
        else if (diff < 0)
        {
            return false;
        }
        else
        {
            position = liveMidiInputAudioDequeuePosition.load(std::memory_order_relaxed);
        }
    }

    event = cell->event;
    cell->sequence.store(
        position + kLiveMidiInputAudioQueueCapacity,
        std::memory_order_release);
    return true;
}

void JuceEngine::clearLiveMidiInputAudioQueue() noexcept
{
    LiveMidiInputEvent dropped;
    while (dequeueLiveMidiInputAudioEvent(dropped))
    {
    }
}

void JuceEngine::dispatchQueuedLiveMidiInputEventsForAudioThread()
{
    std::size_t pendingCount = 0;
    while (pendingCount < liveMidiInputAudioBlockEvents.size() &&
           dequeueLiveMidiInputAudioEvent(liveMidiInputAudioBlockEvents[pendingCount]))
    {
        ++pendingCount;
    }
    if (pendingCount == 0)
        return;

    const auto *itemSnapshot =
        routedClipItemSnapshotRaw.load(std::memory_order_acquire);
    const auto *rowVoice =
        liveRowVoiceSnapshotRaw.load(std::memory_order_acquire);

    for (std::size_t i = 0; i < pendingCount; ++i)
    {
        const auto &event = liveMidiInputAudioBlockEvents[i];
        if (event.targetsRowVoice)
        {
            if (rowVoice == nullptr ||
                rowVoice->processor == nullptr ||
                event.routedProcessorIdentity != rowVoice->processor.get())
                continue;
            enqueueLiveMidiInputOnProcessor(rowVoice->processor.get(), event);
            continue;
        }
        if (itemSnapshot == nullptr)
            continue;

        const auto *item = itemSnapshot->findClip(event.clipId);
        if (item == nullptr)
            continue;

        if (!item->isMidi || item->processor == nullptr)
            continue;

        if (event.routedProcessorIdentity != item->processor.get())
            continue;

        if (auto *gm = dynamic_cast<mixroom::midi::GeneralMidiClipProcessor *>(item->processor.get()))
        {
            gm->liveNote(event.noteOn, event.pitch, event.velocity);
            continue;
        }

        if (auto *timelineProc =
                dynamic_cast<TimelineMidiClipProcessor *>(item->processor.get()))
        {
            timelineProc->enqueueLiveMidiEvent(
                event.noteOn,
                event.channel,
                event.pitch,
                event.velocity,
                event.preparedSample);
            continue;
        }
        if (auto *hostedProc =
                dynamic_cast<ExternalMidiPluginClipProcessor *>(item->processor.get()))
        {
            hostedProc->enqueueLiveMidiEvent(
                event.noteOn,
                event.channel,
                event.pitch,
                event.velocity);
        }
    }
}

void JuceEngine::handleIncomingMidiMessage(juce::MidiInput *source,
                                           const juce::MidiMessage &message)
{
    juce::ignoreUnused(source);

    if (!message.isNoteOnOrOff())
        return;

    const int messageChannel = juce::jlimit(1, 16, message.getChannel());
    const int channelFilter = midiInputChannelFilter.load(std::memory_order_relaxed);
    if (channelFilter >= 1 && channelFilter <= 16 && messageChannel != channelFilter)
        return;

    const auto *rowVoice =
        liveRowVoiceSnapshotRaw.load(std::memory_order_acquire);
    const bool rowVoiceArmed =
        rowVoice != nullptr && rowVoice->processor != nullptr;
    const int clipId = rowVoiceArmed
                           ? -1
                           : liveMidiInputTargetClip.load(std::memory_order_relaxed);
    if (!rowVoiceArmed && clipId < 0)
        return;

    LiveMidiInputEvent event;
    event.targetsRowVoice = rowVoiceArmed;
    event.clipId = clipId;
    event.noteOn = message.isNoteOn();
    event.channel = messageChannel;
    event.pitch = juce::jlimit(0, 127, message.getNoteNumber());
    event.velocity = juce::jlimit(0.0f, 1.0f, (float)message.getFloatVelocity());
    event.transportSec = transportSec.load(std::memory_order_relaxed);

    if (prepareLiveMidiInputEventForAudioQueue(event))
        juce::ignoreUnused(enqueueLiveMidiInputAudioEvent(event));

    const std::lock_guard<std::mutex> lock(liveMidiInputQueueMutex);
    event.preparedSample = {};
    liveMidiInputPendingForFlutter.push_back(event);
    constexpr size_t kMaxBufferedEvents = 4096;
    if (liveMidiInputPendingForFlutter.size() > kMaxBufferedEvents)
    {
        liveMidiInputPendingForFlutter.erase(
            liveMidiInputPendingForFlutter.begin(),
            liveMidiInputPendingForFlutter.begin() +
                (std::ptrdiff_t)(liveMidiInputPendingForFlutter.size() - kMaxBufferedEvents));
    }
}

bool JuceEngine::unloadClip(int clipId)
{
    std::shared_ptr<juce::AudioProcessor> detachedProcessor;

    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
            return false;

        ClipState &c = clips[(size_t)clipId];
        if (!c.alive)
            return true;

        midiClipPluginAutomationLanes.erase(
            std::remove_if(
                midiClipPluginAutomationLanes.begin(),
                midiClipPluginAutomationLanes.end(),
                [clipId](const RowState::TrackEffectAutomationLane &lane)
                { return lane.effectIndex == clipId; }),
            midiClipPluginAutomationLanes.end());
        publishAutomationSnapshotLocked();

        const bool hadGraphNodes = !c.fxChain.isEmpty() || c.playerNode != nullptr;
        detachedProcessor = clearClipGraphNodes(clipId, kBatchGraphUpdate);
        if (hadGraphNodes)
            commitClipGraphMutationLocked();
    }

    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        retireLiveClipProcessorLocked(std::move(detachedProcessor));
        drainRetiredLiveClipProcessorsLocked();
    }
    return true;
}

int JuceEngine::unloadClips(const juce::Array<int> &clipIds)
{
    if (clipIds.isEmpty())
        return 0;

    juce::Array<int> uniqueClipIds;
    std::vector<std::shared_ptr<juce::AudioProcessor>> detachedProcessors;
    try
    {
        uniqueClipIds.ensureStorageAllocated(clipIds.size());
        for (const int clipId : clipIds)
            uniqueClipIds.addIfNotAlreadyThere(clipId);
        detachedProcessors.reserve((size_t)uniqueClipIds.size());
    }
    catch (...)
    {
        return -1;
    }
    int removed = 0;
    bool routedPublicationSucceeded = true;

    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        if (clips.empty())
            return -1;

        // Validate the complete batch before changing any clip. This keeps a
        // bad/stale ID from producing a partially applied deletion.
        for (const int clipId : uniqueClipIds)
        {
            if (clipId < 0 || clipId >= (int)clips.size() ||
                !clips[(size_t)clipId].alive)
                return -1;
        }

        bool graphChanged = false;
        beginRoutedClipScheduleMutationLocked();
        for (const int clipId : uniqueClipIds)
        {
            ClipState &clip = clips[(size_t)clipId];
            midiClipPluginAutomationLanes.erase(
                std::remove_if(
                    midiClipPluginAutomationLanes.begin(),
                    midiClipPluginAutomationLanes.end(),
                    [clipId](const RowState::TrackEffectAutomationLane &lane)
                    { return lane.effectIndex == clipId; }),
                midiClipPluginAutomationLanes.end());

            graphChanged = graphChanged ||
                           !clip.fxChain.isEmpty() ||
                           clip.playerNode != nullptr;
            if (auto processor = clearClipGraphNodes(clipId, kBatchGraphUpdate))
                detachedProcessors.push_back(std::move(processor));
            ++removed;
        }
        routedPublicationSucceeded = endRoutedClipScheduleMutationLocked();

        if (removed > 0)
            publishAutomationSnapshotLocked();

        if (graphChanged)
            commitClipGraphMutationLocked();
    }

    if (!detachedProcessors.empty())
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        for (auto &processor : detachedProcessors)
            retireLiveClipProcessorLocked(std::move(processor));
        drainRetiredLiveClipProcessorsLocked();
    }

    return routedPublicationSucceeded ? removed : -1;
}

std::shared_ptr<juce::AudioProcessor> JuceEngine::clearClipGraphNodes(
    int clipId,
    juce::AudioProcessorGraph::UpdateKind updateKind)
{
    if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
        return {};

    ClipState &c = clips[(size_t)clipId];
    if (!c.alive)
        return {};

    const int previousRowId = c.rowId;
    std::shared_ptr<juce::AudioProcessor> detachedProcessor;
    c.wired = false;
    c.lastRowInputNodeUid = 0;

    for (auto id : c.fxChain)
        graph.removeNode(id, updateKind);

    closePluginEditorWindowForKey(pluginEditorWindowKeyForClip(clipId));

    detachedProcessor = std::atomic_exchange_explicit(
        &c.playerProcessor,
        std::shared_ptr<juce::AudioProcessor>{},
        std::memory_order_acq_rel);
    if (auto *processor = dynamic_cast<TimelineClipProcessorBase *>(
            detachedProcessor.get()))
    {
        processor->requestLiveMidiPanic(LiveMidiPanicMode::liveOnly);
    }

    if (c.playerNode)
    {
        closePluginEditorWindowForNode(c.playerNode->nodeID);
        graph.removeNode(c.playerNode->nodeID, updateKind);
    }

    removeClipFromRowIndex(previousRowId, clipId);
    c = ClipState();
    if (liveMidiInputTargetClip.load(std::memory_order_relaxed) == clipId)
    {
        liveMidiInputTargetClip.store(-1, std::memory_order_relaxed);
        clearLiveMidiInputAudioQueue();
        const std::lock_guard<std::mutex> lock(liveMidiInputQueueMutex);
        liveMidiInputPendingForFlutter.clear();
    }

    return detachedProcessor;
}

// ============================================================
// Remove clip (legacy name removeTrack)
// ============================================================
void JuceEngine::removeTrack(int trackIndex)
{
    juce::ignoreUnused(unloadClip(trackIndex));
}

// ============================================================
// Clip FX (legacy) chain management
// ============================================================
void JuceEngine::removePluginEffect(int trackIdx, int effectIndex)
{
    juce::ignoreUnused(trackIdx, effectIndex);
    juceLogToFlutter("Clip-level FX disabled (removePluginEffect ignored)");
}

void JuceEngine::reorderPluginEffects(int trackIdx, int fromIndex, int toIndex)
{
    juce::ignoreUnused(trackIdx, fromIndex, toIndex);
    juceLogToFlutter("Clip-level FX disabled (reorderPluginEffects ignored)");
}

void JuceEngine::rewireTrackChain(int clipId, juce::AudioProcessorGraph::UpdateKind updateKind)
{
    if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
        return;

    ClipState &c = clips[clipId];
    if (!c.alive || !c.playerNode)
        return;

    ensureBusGraphInitialised();

    if (c.wired)
    {
        const auto prevRowInputNodeId =
            juce::AudioProcessorGraph::NodeID((juce::uint32)c.lastRowInputNodeUid);
        auto removeConn = [this](juce::AudioProcessorGraph::NodeID src,
                                 juce::AudioProcessorGraph::NodeID dst,
                                 int ch,
                                 juce::AudioProcessorGraph::UpdateKind kind)
        {
            const juce::AudioProcessorGraph::Connection conn{
                {src, ch},
                {dst, ch}};
            graph.removeConnection(conn, kind);
        };
        for (int ch = 0; ch < 2; ++ch)
        {
            if (c.lastRowInputNodeUid != 0)
            {
                removeConn(c.playerNode->nodeID, prevRowInputNodeId, ch, updateKind);
            }
        }
    }

    // Find row input node by rowId
    auto rowInputNode = getRowInputNodeById(c.rowId);
    if (!rowInputNode)
        rowInputNode = rows.empty() ? nullptr : rows[0].inputNode;

    if (!rowInputNode)
        return;

    for (int ch = 0; ch < 2; ++ch)
        graph.addConnection({{c.playerNode->nodeID, ch}, {rowInputNode->nodeID, ch}}, updateKind);

    c.wired = true;
    c.lastRowInputNodeUid = (int)rowInputNode->nodeID.uid;
    armOutputSafetyForCurrentRouteLocked();
}

// ============================================================
// Position / duration
// ============================================================
double JuceEngine::getCurrentPosition(int trackIndex)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || trackIndex < 0 || trackIndex >= (int)clips.size())
        return 0.0;
    if (!clips[(size_t)trackIndex].alive)
        return 0.0;
    return getTransportSeconds();
}

double JuceEngine::getTrackDuration(int trackIndex)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || trackIndex < 0 || trackIndex >= (int)clips.size())
        return 0.0;
    const auto &c = clips[(size_t)trackIndex];
    return c.alive ? c.lengthSec : 0.0;
}

bool JuceEngine::setClipTime(int clipId, double startSec, double lengthSec, double inFileOffsetSec)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
        return false;

    ClipState &c = clips[clipId];
    if (!c.alive || liveProcessorForClip(c) == nullptr)
        return false;

    beginRoutedClipScheduleMutationLocked();
    removeClipFromRoutedSchedule(c.rowId, clipId);
    c.startSec = juce::jmax(0.0, startSec);
    c.lengthSec = juce::jmax(0.0, lengthSec);
    c.inFileOffsetSec = juce::jmax(0.0, inFileOffsetSec);

    if (auto *p = timelineProcessorForClip(c))
        p->setTimeline(c.startSec, c.lengthSec, c.inFileOffsetSec);
    addClipToRoutedSchedule(c);
    endRoutedClipScheduleMutationLocked();

    return true;
}

int JuceEngine::updateClipTimelineBatch(const juce::Array<juce::NamedValueSet> &updates)
{
    if (updates.isEmpty())
        return 0;

    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    if (clips.empty() || rows.empty())
        return 0;

    int applied = 0;
    beginRoutedClipScheduleMutationLocked();
    for (const auto &update : updates)
    {
        const int clipId = (int)update["clip"];
        if (clipId < 0 || clipId >= (int)clips.size())
            continue;

        ClipState &c = clips[(size_t)clipId];
        if (!c.alive || liveProcessorForClip(c) == nullptr)
            continue;

        const bool scheduleChanged = update.contains("rowId") ||
                                     update.contains("startSec") ||
                                     update.contains("lengthSec") ||
                                     update.contains("inFileOffsetSec");

        int resolvedRowId = c.rowId;
        if (update.contains("rowId"))
        {
            const int requestedRow = (int)update["rowId"];
            int rowIndex = getRowIndexById(requestedRow);
            if (rowIndex < 0 && requestedRow >= 0 && requestedRow < (int)rows.size())
            {
                rowIndex = requestedRow;
                resolvedRowId = rows[(size_t)rowIndex].rowId;
            }
            else if (rowIndex >= 0)
            {
                resolvedRowId = requestedRow;
            }

            if (rowIndex < 0)
                continue;
        }

        if (scheduleChanged)
            removeClipFromRoutedSchedule(c.rowId, clipId);
        if (c.rowId != resolvedRowId)
        {
            const auto previousIt = rowIdToClipIds.find(c.rowId);
            if (previousIt != rowIdToClipIds.end())
            {
                previousIt->second.removeAllInstancesOf(clipId);
                if (previousIt->second.isEmpty())
                    rowIdToClipIds.erase(previousIt);
            }
            c.rowId = resolvedRowId;
            rowIdToClipIds[c.rowId].addIfNotAlreadyThere(clipId);
        }

        if (update.contains("startSec"))
            c.startSec = juce::jmax(0.0, (double)update["startSec"]);
        if (update.contains("lengthSec"))
            c.lengthSec = juce::jmax(0.0, (double)update["lengthSec"]);
        if (update.contains("inFileOffsetSec"))
            c.inFileOffsetSec = juce::jmax(0.0, (double)update["inFileOffsetSec"]);

        if (auto *p = timelineProcessorForClip(c))
        {
            if (scheduleChanged)
                p->setTimeline(c.startSec, c.lengthSec, c.inFileOffsetSec);
            if (update.contains("gain"))
            {
                c.gainUi = juce::jlimit(kGainUiMin, kGainUiMax, (float)update["gain"]);
                p->setGainUi(c.gainUi);
            }
            if (update.contains("extraGainLinear"))
            {
                c.extraGainLinear = juce::jlimit(0.0f, 64.0f, (float)update["extraGainLinear"]);
                p->setExtraGainLinear(c.extraGainLinear);
            }
            if (update.contains("reversed"))
            {
                c.reversed = (bool)update["reversed"];
                p->setReversed(c.reversed);
            }
            if (update.contains("tempoRatio") || update.contains("preservePitch"))
            {
                if (update.contains("tempoRatio"))
                    c.tempoRatio = juce::jlimit(0.05, 20.0, (double)update["tempoRatio"]);
                if (update.contains("preservePitch"))
                    c.preservePitch = (bool)update["preservePitch"];
                p->setStretchOptions(c.tempoRatio, c.preservePitch);
            }
            if (update.contains("pitchSemitones"))
            {
                c.pitchSemitones = juce::jlimit(-24.0f, 24.0f, (float)update["pitchSemitones"]);
                p->setPitchSemitones(c.pitchSemitones);
            }
            if (update.contains("muted"))
            {
                c.muted = (bool)update["muted"];
                p->setMuted(c.muted);
            }
        }

        if (scheduleChanged)
            addClipToRoutedSchedule(c);
        ++applied;
    }
    endRoutedClipScheduleMutationLocked();
    return applied;
}

int JuceEngine::updateClipFadesBatch(const juce::Array<juce::NamedValueSet> &updates)
{
    if (updates.isEmpty())
        return 0;

    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    if (clips.empty())
        return 0;

    int applied = 0;
    for (const auto &update : updates)
    {
        const int clipId = (int)update["clip"];
        if (clipId < 0 || clipId >= (int)clips.size())
            continue;

        ClipState &clip = clips[(size_t)clipId];
        if (!clip.alive || liveProcessorForClip(clip) == nullptr)
            continue;

        clip.fadeInSec = juce::jmax(0.0, (double)update["fadeInSec"]);
        clip.fadeOutSec = juce::jmax(0.0, (double)update["fadeOutSec"]);
        clip.fadeCurve = juce::jlimit(0, 2, (int)update["fadeCurve"]);
        if (auto *processor = timelineProcessorForClip(clip))
            processor->setFades(clip.fadeInSec, clip.fadeOutSec, clip.fadeCurve);
        ++applied;
    }
    return applied;
}

void JuceEngine::setClipFades(int clipIndex, double fadeInSec, double fadeOutSec, int fadeCurve)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || clipIndex < 0 || clipIndex >= (int)clips.size())
        return;

    ClipState &c = clips[clipIndex];
    if (!c.alive || liveProcessorForClip(c) == nullptr)
        return;

    c.fadeInSec = juce::jmax(0.0, fadeInSec);
    c.fadeOutSec = juce::jmax(0.0, fadeOutSec);
    c.fadeCurve = juce::jlimit(0, 2, fadeCurve);

    if (auto *p = timelineProcessorForClip(c))
        p->setFades(c.fadeInSec, c.fadeOutSec, c.fadeCurve);
}

bool JuceEngine::moveClipToRow(int clipId, int newRowId)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
        return false;

    ClipState &c = clips[clipId];
    if (!c.alive)
        return false;

    int resolvedRowId = newRowId;
    int idx = getRowIndexById(newRowId);

    // Backward compatibility: if caller passed row index, map to rowId.
    if (idx < 0 && newRowId >= 0 && newRowId < (int)rows.size())
    {
        resolvedRowId = rows[(size_t)newRowId].rowId;
        idx = newRowId;
    }

    if (idx < 0)
        return false;

    if (c.rowId == resolvedRowId)
        return true; // no-op avoids expensive rewiring when row didn't change

    std::shared_ptr<juce::AudioProcessor> nextProcessor;
    if (dynamic_cast<ExternalMidiPluginClipProcessor *>(liveProcessorForClip(c)) != nullptr)
    {
        auto destinationId = c.midiInstrumentId;
        auto destinationName = c.midiInstrumentName;
        if (auto owner = rowHostedInstrumentProcessors.find(resolvedRowId);
            owner != rowHostedInstrumentProcessors.end())
        {
            auto *destination = static_cast<ExternalMidiPluginClipProcessor *>(owner->second.get());
            destinationId = destination->getPluginIdentifier();
            destinationName = destination->getName();
        }
        juce::String error;
        auto player = createRowMidiClipProcessor(resolvedRowId, destinationId,
            destinationName, c.midiNotes, c.midiParams, c.midiSourceTempoBpm, error);
        if (player == nullptr) return false;
        prepareLiveClipProcessor(*player);
        nextProcessor = std::shared_ptr<juce::AudioProcessor>(std::move(player));
        c.midiInstrumentId = destinationId;
        c.midiInstrumentName = destinationName;
        c.preparedMidiAudio.reset();
        c.generalMidi.reset();
        if (auto *timeline = dynamic_cast<TimelineClipProcessorBase *>(nextProcessor.get()))
        {
            timeline->setTimeline(c.startSec, c.lengthSec, c.inFileOffsetSec);
            timeline->setStretchOptions(c.tempoRatio, c.preservePitch);
            timeline->setPitchSemitones(c.pitchSemitones);
            timeline->setMuted(c.muted);
        }
    }
    beginRoutedClipScheduleMutationLocked();
    removeClipFromRowIndex(c.rowId, clipId);
    c.rowId = resolvedRowId;
    if (nextProcessor != nullptr)
        retireLiveClipProcessorLocked(std::atomic_exchange_explicit(
            &c.playerProcessor, std::move(nextProcessor), std::memory_order_acq_rel));
    addClipToRowIndex(c.rowId, clipId);
    endRoutedClipScheduleMutationLocked();
    return true;
}

// ============================================================
// Clip-level effect parameter info (legacy, but used by Dart)
// ============================================================
juce::Array<juce::NamedValueSet> JuceEngine::getPluginParameterInfo(int trackIndex, int effectIndex)
{
    juce::ignoreUnused(trackIndex, effectIndex);
    Array<NamedValueSet> results;
    juceLogToFlutter("Clip-level FX disabled (getPluginParameterInfo empty)");
    return results;
}

// ============================================================
// Clip-level track effect names (legacy)
// ============================================================
juce::StringArray JuceEngine::getTrackEffects(int trackIndex)
{
    juce::ignoreUnused(trackIndex);
    juce::StringArray names;
    juceLogToFlutter("Clip-level FX disabled (getTrackEffects empty)");
    return names;
}

// ============================================================
// insertPluginEffect (clip-level, legacy)
// ============================================================
void JuceEngine::insertPluginEffect(int trackIdx, const juce::String &pluginPath, std::function<void(bool)> callback)
{
    juce::ignoreUnused(trackIdx, pluginPath);
    juceLogToFlutter("Clip-level FX disabled (insertPluginEffect ignored)");
    if (callback)
        callback(false);
}

// ============================================================
// Clip/master/general parameter setters
// ============================================================
void JuceEngine::setEffectParameter(int trackIndex,
                                    int effectIndex,
                                    const juce::String &paramName,
                                    const juce::var &newValue)
{
    juce::ignoreUnused(trackIndex, effectIndex, paramName, newValue);
    juceLogToFlutter("Clip-level FX disabled (setEffectParameter ignored)");
}

void JuceEngine::setTrackVolume(int trackIdx, float volume)
{
    setClipGain(trackIdx, volume);
}

// ============================================================
// Export functions (kept as you had – you said you'll revisit)
// ============================================================
namespace
{
JuceEngine::ExportOptions sanitiseExportOptions(const JuceEngine::ExportOptions &input)
{
    JuceEngine::ExportOptions out = input;
    out.format = out.format.toLowerCase();
    if (!(out.format == "wav" || out.format == "mp3"))
        out.format = "wav";

    out.sampleRate = juce::jlimit(8000.0, 192000.0, out.sampleRate);
    out.timelineStartSeconds = juce::jmax(0.0, out.timelineStartSeconds);
    if (!(out.wavBitDepth == 16 || out.wavBitDepth == 24 || out.wavBitDepth == 32))
        out.wavBitDepth = 16;
    out.mp3BitrateKbps = juce::jlimit(32, 320, out.mp3BitrateKbps);
    return out;
}

double getGraphTailLengthSeconds(juce::AudioProcessorGraph &graph)
{
    double tailSeconds = 0.0;

    for (auto *node : graph.getNodes())
    {
        if (node == nullptr)
            continue;
        auto *processor = node->getProcessor();
        if (processor == nullptr)
            continue;

        const double reportedTail = processor->getTailLengthSeconds();
        if (!std::isfinite(reportedTail) || reportedTail <= 0.0)
            continue;

        tailSeconds = juce::jmax(tailSeconds, reportedTail);
    }

    return juce::jlimit(0.0, 20.0, tailSeconds);
}

void applyTpdfDither(juce::AudioBuffer<float> &buffer, int bitDepth)
{
    if (bitDepth >= 32)
        return;

    const float lsb = 1.0f / (float)(1 << (bitDepth - 1));
    juce::Random rng(0x4d697852);
    for (int ch = 0; ch < buffer.getNumChannels(); ++ch)
    {
        float *data = buffer.getWritePointer(ch);
        for (int i = 0; i < buffer.getNumSamples(); ++i)
        {
            const float n = (rng.nextFloat() - rng.nextFloat()) * lsb;
            data[i] += n;
        }
    }
}

double evaluateAutomationValueAtMs(const std::vector<AutomationPoint> &points,
                                   double timeMs,
                                   double fallbackValue = 0.0)
{
    if (points.empty())
        return fallbackValue;

    if (timeMs <= points.front().timeMs)
        return points.front().value;
    if (timeMs >= points.back().timeMs)
        return points.back().value;

    int lo = 0;
    int hi = (int)points.size() - 1;
    while (hi - lo > 1)
    {
        const int mid = (lo + hi) / 2;
        if (timeMs < points[(size_t)mid].timeMs)
            hi = mid;
        else
            lo = mid;
    }

    const auto &a = points[(size_t)lo];
    const auto &b = points[(size_t)hi];
    const double spanMs = b.timeMs - a.timeMs;
    if (std::abs(spanMs) < 1.0e-9)
        return b.value;

    const double t = juce::jlimit(0.0, 1.0, (timeMs - a.timeMs) / spanMs);
    return juce::jmap(t, (double)a.value, (double)b.value);
}

void sanitiseAutomationPoints(std::vector<AutomationPoint> &points, float maxValue)
{
    for (auto &point : points)
    {
        point.timeMs = juce::jmax(0.0, point.timeMs);
        point.value = juce::jlimit(0.0f, maxValue, point.value);
    }

    std::sort(points.begin(),
              points.end(),
              [](const AutomationPoint &a, const AutomationPoint &b)
              { return a.timeMs < b.timeMs; });
}

bool resolveKnownPluginDescription(const juce::KnownPluginList &list,
                                   const juce::String &idOrName,
                                   juce::PluginDescription &outDesc);

juce::String getProcessorParameterIdentifier(juce::AudioProcessorParameter *parameter)
{
    if (parameter == nullptr)
        return {};

    if (auto *withID = dynamic_cast<juce::AudioProcessorParameterWithID *>(parameter))
        return withID->paramID;

    return parameter->getName(128).trim();
}

float normalizePanUiValue(float uiPan)
{
    return juce::jlimit(0.0f, 1.0f, uiPan);
}

bool isBuiltInEffectIdentifier(const juce::String &pluginId)
{
    static const juce::StringArray builtInEffects{
        "Gain",
        "EQ 3-Band",
        "Compressor",
        "Dynamic Softener",
        "Transient Shaper",
        "Limiter",
        "Clipper",
        "De-Esser",
        "Distortion",
        "Degrade",
        "Delay",
        "Reverb",
        "EQ Parametric",
        "Pitch Shift",
        "Pitch Corrector",
        "Chorus",
        "Vibrato",
        "Stereo",
        "Stereo Pro",
        "Volume Shaper",
        "Time Shaper",
    };

    return builtInEffects.contains(pluginId);
}

struct ExportParameterSnapshot
{
    juce::String identifier;
    float normalizedValue = 0.0f;
};

struct ExportEffectSnapshot
{
    juce::String pluginId;
    juce::MemoryBlock state;
    std::vector<ExportParameterSnapshot> parameters;
    bool bypassed = false;
};

struct ExportEffectAutomationLane
{
    int effectIndex = -1;
    juce::String paramId;
    float minValue = 0.0f;
    float maxValue = 1.0f;
    std::vector<AutomationPoint> points;
    float lastAppliedNormalized = std::numeric_limits<float>::quiet_NaN();
};

struct ExportClipSnapshot
{
    bool alive = false;
    bool isMidi = false;
    bool muted = false;
    int clipId = -1;
    int rowId = 0;
    double startSec = 0.0;
    double lengthSec = 0.0;
    double inFileOffsetSec = 0.0;
    float pitchSemitones = 0.0f;
    bool reversed = false;
    double tempoRatio = 1.0;
    bool preservePitch = false;
    float gainUi = SimpleGainProcessor::kUiUnity;
    float extraGainLinear = 1.0f;
    float panNormalized = 0.0f;
    double fadeInSec = 0.0;
    double fadeOutSec = 0.0;
    int fadeCurve = 0;
    juce::String sourceFilePath;
    std::shared_ptr<DecodedClipAudioAsset> preparedMidiAudio;
    mixroom::midi::ClipSchedulePtr generalMidi;
    juce::String midiInstrumentId;
    juce::String midiInstrumentName;
    juce::Array<TimelineMidiNote> midiNotes;
    juce::NamedValueSet midiParams;
    double midiSourceTempoBpm = 120.0;
    juce::MemoryBlock midiPluginState;
    std::vector<ExportEffectAutomationLane> midiPluginAutomationLanes;
};

struct ExportRowSnapshot
{
    int rowId = 0;
    float gainUi = SimpleGainProcessor::kUiUnity;
    float panUi = 0.5f;
    bool muted = false;
    std::vector<AutomationPoint> automationPoints;
    std::vector<AutomationPoint> gainAutomationPoints;
    std::vector<AutomationPoint> panAutomationPoints;
    std::vector<ExportEffectAutomationLane> effectAutomationLanes;
    std::vector<ExportEffectSnapshot> effects;
};

struct ExportGroupSnapshot
{
    juce::String id;
    juce::Array<int> rowIds;
    float gainUi = SimpleGainProcessor::kUiUnity;
    float panUi = 0.5f;
    bool muted = false;
    std::vector<ExportEffectSnapshot> effects;
};

struct ExportProjectSnapshot
{
    std::vector<ExportClipSnapshot> clips;
    std::vector<ExportRowSnapshot> rows;
    std::vector<ExportGroupSnapshot> groups;
    std::vector<ExportEffectSnapshot> masterEffects;
    std::vector<ExportEffectAutomationLane> masterEffectAutomationLanes;
    std::vector<AutomationPoint> masterGainAutomationPoints;
    std::vector<AutomationPoint> masterPanAutomationPoints;
    float masterGainUi = SimpleGainProcessor::kUiUnity;
    float masterPanUi = 0.5f;
    bool masterMuted = false;
    double tempoBpm = 120.0;
};

void applyDryClipRenderOptions(ExportProjectSnapshot &snapshot)
{
    snapshot.masterEffects.clear();
    snapshot.masterEffectAutomationLanes.clear();
    snapshot.masterGainAutomationPoints.clear();
    snapshot.masterPanAutomationPoints.clear();
    snapshot.masterGainUi = SimpleGainProcessor::kUiUnity;
    snapshot.masterPanUi = 0.5f;
    snapshot.masterMuted = false;

    for (auto &row : snapshot.rows)
    {
        row.effects.clear();
        row.effectAutomationLanes.clear();
        row.automationPoints.clear();
        row.gainAutomationPoints.clear();
        row.panAutomationPoints.clear();
        row.gainUi = SimpleGainProcessor::kUiUnity;
        row.panUi = 0.5f;
        row.muted = false;
    }
}

void applyBypassMasterProcessingOptions(ExportProjectSnapshot &snapshot)
{
    snapshot.masterEffects.clear();
    snapshot.masterEffectAutomationLanes.clear();
    snapshot.masterGainAutomationPoints.clear();
    snapshot.masterPanAutomationPoints.clear();
    snapshot.masterGainUi = SimpleGainProcessor::kUiUnity;
    snapshot.masterPanUi = 0.5f;
    snapshot.masterMuted = false;
}

struct OfflineClipRenderState
{
    ExportClipSnapshot clip;
    TimelineClipProcessorBase *processor = nullptr;
    juce::AudioProcessorGraph::Node::Ptr playerNode;
};

struct OfflineStereoMeterState
{
    std::atomic<float> peakL{0.0f};
    std::atomic<float> peakR{0.0f};
    std::atomic<float> rmsL{0.0f};
    std::atomic<float> rmsR{0.0f};
};

struct OfflineRowRenderState
{
    juce::AudioProcessorGraph::Node::Ptr hostedInstrumentNode;
    int rowId = 0;
    float gainUi = SimpleGainProcessor::kUiUnity;
    float panUi = 0.5f;
    bool muted = false;
    VolumeAutomationProcessor *automationProc = nullptr;
    SimpleGainProcessor *gainProc = nullptr;
    StereoPanProcessor *panProc = nullptr;
    juce::AudioProcessorGraph::Node::Ptr inputNode;
    juce::AudioProcessorGraph::Node::Ptr postNode;
    std::vector<AutomationPoint> automationPoints;
    std::vector<AutomationPoint> gainAutomationPoints;
    std::vector<AutomationPoint> panAutomationPoints;
    std::vector<ExportEffectAutomationLane> effectAutomationLanes;
    juce::Array<juce::AudioProcessorGraph::NodeID> fxChain;
    float lastAppliedGainAutomationNormalized = std::numeric_limits<float>::quiet_NaN();
    float lastAppliedPanAutomationNormalized = std::numeric_limits<float>::quiet_NaN();
};

struct OfflineMasterRenderState
{
    float gainUi = SimpleGainProcessor::kUiUnity;
    float panUi = 0.5f;
    bool muted = false;
    TrackInputProcessor *inputProc = nullptr;
    SimpleGainProcessor *gainProc = nullptr;
    StereoPanProcessor *panProc = nullptr;
    juce::AudioProcessorGraph::Node::Ptr inputNode;
    juce::Array<juce::AudioProcessorGraph::NodeID> fxChain;
    std::vector<AutomationPoint> gainAutomationPoints;
    std::vector<AutomationPoint> panAutomationPoints;
    std::vector<ExportEffectAutomationLane> effectAutomationLanes;
    float lastAppliedGainAutomationNormalized = std::numeric_limits<float>::quiet_NaN();
    float lastAppliedPanAutomationNormalized = std::numeric_limits<float>::quiet_NaN();
};

struct OfflineGroupRenderState
{
    juce::String id;
    juce::Array<int> rowIds;
    float gainUi = SimpleGainProcessor::kUiUnity;
    float panUi = 0.5f;
    bool muted = false;
    TrackInputProcessor *inputProc = nullptr;
    SimpleGainProcessor *gainProc = nullptr;
    StereoPanProcessor *panProc = nullptr;
    juce::AudioProcessorGraph::Node::Ptr inputNode;
    juce::Array<juce::AudioProcessorGraph::NodeID> fxChain;
};

struct OfflineExportContext
{
    juce::AudioProcessorGraph graph;
    juce::AudioProcessorGraph::Node::Ptr outputNode;
    std::vector<OfflineClipRenderState> clips;
    std::vector<OfflineRowRenderState> rows;
    std::vector<OfflineGroupRenderState> groups;
    std::unordered_map<int, int> rowIdToIndex;
    std::unordered_map<int, int> rowIdToGroupIndex;
    OfflineMasterRenderState master;
    OfflineExportPlayHead playHead;
    std::atomic<double> blockTransportStartSec{0.0};
    std::atomic<double> hostSampleRate{44100.0};
    std::atomic<bool> blockIsPlaying{true};
};

std::vector<ExportParameterSnapshot> captureProcessorParameters(juce::AudioProcessor &processor)
{
    std::vector<ExportParameterSnapshot> snapshots;
    const auto parameters = processor.getParameters();
    snapshots.reserve(parameters.size());

    for (auto *parameter : parameters)
    {
        if (parameter == nullptr)
            continue;

        const auto identifier = getProcessorParameterIdentifier(parameter);
        if (identifier.isEmpty())
            continue;

        ExportParameterSnapshot snapshot;
        snapshot.identifier = identifier;
        snapshot.normalizedValue = juce::jlimit(0.0f, 1.0f, parameter->getValue());
        snapshots.push_back(std::move(snapshot));
    }

    return snapshots;
}

ExportEffectSnapshot captureEffectSnapshot(const juce::String &pluginId,
                                          const juce::AudioProcessorGraph::Node::Ptr &node)
{
    ExportEffectSnapshot snapshot;
    snapshot.pluginId = pluginId;

    if (node == nullptr || node->getProcessor() == nullptr)
        return snapshot;

    node->getProcessor()->getStateInformation(snapshot.state);
    snapshot.parameters = captureProcessorParameters(*node->getProcessor());
    snapshot.bypassed = node->isBypassed();
    return snapshot;
}

bool captureHostedMidiProcessorState(juce::AudioProcessor *processor,
                                     juce::MemoryBlock &stateOut)
{
    stateOut.reset();
    auto *hosted =
        dynamic_cast<ExternalMidiPluginClipProcessor *>(processor);
    if (hosted == nullptr)
        return false;

    hosted->getStateInformation(stateOut);
    return true;
}

bool captureHostedMidiClipState(juce::AudioProcessorGraph::Node::Ptr &node,
                                juce::MemoryBlock &stateOut)
{
    if (node == nullptr)
    {
        stateOut.reset();
        return false;
    }
    return captureHostedMidiProcessorState(node->getProcessor(), stateOut);
}

void applyHostedMidiProcessorState(juce::AudioProcessor *processor,
                                   const juce::MemoryBlock &state)
{
    if (processor == nullptr || state.isEmpty())
        return;

    auto *hosted =
        dynamic_cast<ExternalMidiPluginClipProcessor *>(processor);
    if (hosted == nullptr)
        return;

    hosted->setStateInformation(state.getData(), (int)state.getSize());
}

void applyNormalizedParameterSnapshots(
    juce::AudioProcessor &processor,
    const std::vector<ExportParameterSnapshot> &snapshots)
{
    for (const auto &snapshot : snapshots)
    {
        for (auto *parameter : processor.getParameters())
        {
            if (parameter == nullptr)
                continue;

            const bool matches =
                getProcessorParameterIdentifier(parameter) == snapshot.identifier ||
                parameter->getName(128) == snapshot.identifier;
            if (!matches)
                continue;

            parameter->setValueNotifyingHost(
                juce::jlimit(0.0f, 1.0f, snapshot.normalizedValue));
            break;
        }
    }
}

void setProcessorParameterValue(juce::AudioProcessor &processor,
                                const juce::String &paramName,
                                const juce::var &newValue)
{
    for (auto *parameter : processor.getParameters())
    {
        if (parameter == nullptr)
            continue;

        bool matchesParam = (parameter->getName(128) == paramName);
        if (!matchesParam)
            if (auto *withID = dynamic_cast<juce::AudioProcessorParameterWithID *>(parameter))
                matchesParam = (withID->paramID == paramName);

        if (!matchesParam)
            continue;

        float normalized = 0.0f;

        if (newValue.isBool())
        {
            normalized = (bool)newValue ? 1.0f : 0.0f;
        }
        else if (newValue.isDouble() || newValue.isInt())
        {
            normalized = (float)newValue;
        }
        else
        {
            const auto text = newValue.toString();
            const int steps = parameter->getNumSteps();
            for (int i = 0; i < steps; ++i)
            {
                const float stepNormalized = (steps > 1) ? (float)i / (steps - 1) : 0.0f;
                if (parameter->getText(stepNormalized, 128) == text)
                {
                    normalized = stepNormalized;
                    break;
                }
            }
        }

        if (auto *withID = dynamic_cast<juce::AudioProcessorParameterWithID *>(parameter))
        {
            if (auto *floatParameter = dynamic_cast<juce::AudioParameterFloat *>(parameter))
            {
                const auto &range = floatParameter->range;
                const float clamped = juce::jlimit(range.start, range.end, normalized);
                const float normalizedValue = range.convertTo0to1(clamped);
                floatParameter->setValueNotifyingHost(normalizedValue);
            }
            else
            {
                withID->setValueNotifyingHost(normalized);
            }
        }
        else
        {
            parameter->setValueNotifyingHost(normalized);
        }

        return;
    }
}

std::unique_ptr<juce::AudioProcessor> createEffectProcessorFromIdentifier(
    juce::AudioPluginFormatManager &pluginFormatManager,
    const juce::KnownPluginList &pluginList,
    const juce::String &pluginId,
    double sampleRate,
    int blockSize,
    juce::String &error)
{
    if (isBuiltInEffectIdentifier(pluginId))
    {
        if (pluginId == "Reverb")
            return std::make_unique<ReverbAudioProcessor>();
        if (pluginId == "EQ Parametric")
            return std::make_unique<EQAudioProcessor>();
        if (pluginId == "EQ 3-Band")
            return std::make_unique<EQ3AudioProcessor>();
        if (pluginId == "Delay")
            return std::make_unique<DelayAudioProcessor>();
        if (pluginId == "Distortion")
            return std::make_unique<DistortionAudioProcessor>();
        if (pluginId == "Degrade")
            return std::make_unique<DegradeAudioProcessor>();
        if (pluginId == "De-Esser")
            return std::make_unique<DeesserAudioProcessor>();
        if (pluginId == "Compressor")
            return std::make_unique<CompressorAudioProcessor>();
        if (pluginId == "Dynamic Softener")
            return std::make_unique<DynamicSoftenerAudioProcessor>();
        if (pluginId == "Transient Shaper")
            return std::make_unique<TransientShaperAudioProcessor>();
        if (pluginId == "Limiter")
            return std::make_unique<LimiterAudioProcessor>();
        if (pluginId == "Clipper")
            return std::make_unique<ClipperAudioProcessor>();
        if (pluginId == "Pitch Shift")
            return std::make_unique<PitchShiftAudioProcessor>();
        if (pluginId == "Pitch Corrector")
            return std::make_unique<PitchCorrectorAudioProcessor>();
        if (pluginId == "Chorus")
            return std::make_unique<ChorusAudioProcessor>();
        if (pluginId == "Vibrato")
            return std::make_unique<VibratoAudioProcessor>();
        if (pluginId == "Stereo")
            return std::make_unique<StereoAudioProcessor>();
        if (pluginId == "Stereo Pro")
            return std::make_unique<StereoProAudioProcessor>();
        if (pluginId == "Volume Shaper")
            return std::make_unique<VolumeShaperAudioProcessor>();
        if (pluginId == "Time Shaper")
            return std::make_unique<TimeShaperAudioProcessor>();
        if (pluginId == "Gain")
            return std::make_unique<SimpleGainProcessor>();

        error = "Unknown built-in effect: " + pluginId;
        return {};
    }

    const auto requestedId = pluginId.trim();
    if (requestedId.isEmpty())
    {
        error = "Empty plugin identifier";
        return {};
    }

    juce::PluginDescription description;
    const bool resolved = resolveKnownPluginDescription(pluginList, requestedId, description);
    const bool resolvedFromFile =
        !resolved &&
        resolvePluginDescriptionFromFile(
            pluginFormatManager,
            requestedId,
            description,
            false,
            false);
    if (!resolved && !resolvedFromFile)
    {
        description.fileOrIdentifier = requestedId;
#if JUCE_MAC || JUCE_WINDOWS
        if (requestedId.toLowerCase().endsWith(".vst3"))
            description.pluginFormatName = "VST3";
#endif
#if JUCE_MAC
        if (requestedId.toLowerCase().startsWith("audiounit"))
            description.pluginFormatName = "AudioUnit";
#endif
#if JUCE_IOS
        description.pluginFormatName = "AudioUnit";
#endif
    }

    try
    {
        return pluginFormatManager.createPluginInstance(
            description,
            sampleRate,
            blockSize,
            error);
    }
    catch (const std::exception &exception)
    {
        error = "exception: " + juce::String(exception.what());
    }
    catch (...)
    {
        error = "unknown exception";
    }

    return {};
}

void applyClipSnapshotToProcessor(const ExportClipSnapshot &clip,
                                  TimelineClipProcessorBase &processor)
{
    processor.setTimeline(clip.startSec, clip.lengthSec, clip.inFileOffsetSec);
    processor.setStretchOptions(clip.tempoRatio, clip.preservePitch);
    processor.setPitchSemitones(clip.pitchSemitones);
    processor.setReversed(clip.reversed);
    processor.setMuted(clip.muted);
    processor.setGainUi(clip.gainUi);
    processor.setExtraGainLinear(clip.extraGainLinear);
    processor.setPanNormalized(clip.panNormalized);
    processor.setFades(clip.fadeInSec, clip.fadeOutSec, clip.fadeCurve);
}

bool shouldUseOfflineStaticAudioClipProcessor(const ExportClipSnapshot &clip)
{
    constexpr double epsilon = 1.0e-6;
    return !clip.reversed &&
           std::abs(clip.tempoRatio - 1.0) <= epsilon &&
           std::abs((double)clip.pitchSemitones) <= epsilon;
}

double readJsonDoubleProperty(juce::DynamicObject *object,
                              const char *propertyName,
                              double fallback)
{
    if (object == nullptr || !object->hasProperty(propertyName))
        return fallback;

    const auto value = object->getProperty(propertyName);
    if (value.isDouble() || value.isInt() || value.isInt64())
        return (double)value;

    return fallback;
}

int readJsonIntProperty(juce::DynamicObject *object,
                        const char *propertyName,
                        int fallback)
{
    return (int)std::lround(readJsonDoubleProperty(object, propertyName, (double)fallback));
}

bool readJsonBoolProperty(juce::DynamicObject *object,
                          const char *propertyName,
                          bool fallback)
{
    if (object == nullptr || !object->hasProperty(propertyName))
        return fallback;

    const auto value = object->getProperty(propertyName);
    if (value.isBool())
        return (bool)value;
    if (value.isDouble() || value.isInt() || value.isInt64())
        return std::abs((double)value) > 0.5;

    const auto text = value.toString().trim().toLowerCase();
    if (text == "true" || text == "1")
        return true;
    if (text == "false" || text == "0")
        return false;
    return fallback;
}

juce::String readJsonStringProperty(juce::DynamicObject *object,
                                    const char *propertyName,
                                    const juce::String &fallback = {})
{
    if (object == nullptr || !object->hasProperty(propertyName))
        return fallback;
    return object->getProperty(propertyName).toString();
}

void parseJsonMidiNotes(const juce::var &rawNotes,
                        juce::Array<TimelineMidiNote> &notesOut)
{
    notesOut.clear();
    const auto *notesArray = rawNotes.getArray();
    if (notesArray == nullptr)
        return;

    for (const auto &noteVar : *notesArray)
    {
        auto *noteObject = noteVar.getDynamicObject();
        if (noteObject == nullptr)
            continue;

        TimelineMidiNote note;
        note.noteId = readJsonStringProperty(noteObject, "id");
        note.pitch = juce::jlimit(0, 127, readJsonIntProperty(noteObject, "pitch", 60));
        note.startBeat = juce::jmax(0.0, readJsonDoubleProperty(noteObject, "startBeat", 0.0));
        note.lengthBeats = juce::jmax(0.001, readJsonDoubleProperty(noteObject, "lengthBeats", 1.0));
        note.velocity = juce::jlimit(0.0, 1.0, readJsonDoubleProperty(noteObject, "velocity", 0.8));
        notesOut.add(note);
    }
}

void parseJsonNamedValueSet(const juce::var &rawValues,
                            juce::NamedValueSet &valuesOut)
{
    valuesOut = {};
    auto *valueObject = rawValues.getDynamicObject();
    if (valueObject == nullptr)
        return;

    const auto &properties = valueObject->getProperties();
    for (int propertyIndex = 0; propertyIndex < properties.size(); ++propertyIndex)
        valuesOut.set(properties.getName(propertyIndex), properties.getValueAt(propertyIndex));
}

bool parseExportClipSnapshotJson(const juce::String &clipSnapshotJson,
                                 std::vector<ExportClipSnapshot> &clipsOut,
                                 juce::String &error)
{
    clipsOut.clear();
    if (clipSnapshotJson.trim().isEmpty())
        return true;

    const auto parsed = juce::JSON::parse(clipSnapshotJson);
    if (parsed.isVoid())
    {
        error = "Export clip snapshot JSON could not be parsed.";
        return false;
    }

    const auto *clipArray = parsed.getArray();
    if (clipArray == nullptr)
    {
        error = "Export clip snapshot JSON must be an array.";
        return false;
    }

    clipsOut.reserve((size_t)clipArray->size());
    for (const auto &clipVar : *clipArray)
    {
        auto *clipObject = clipVar.getDynamicObject();
        if (clipObject == nullptr)
            continue;

        if (!clipObject->hasProperty("clipId"))
        {
            error = "Export clip snapshot JSON is missing clipId.";
            return false;
        }

        if (!clipObject->hasProperty("rowId") ||
            !clipObject->hasProperty("startSec") ||
            !clipObject->hasProperty("lengthSec"))
        {
            error = "Export clip snapshot JSON is missing required clip timing or routing fields.";
            return false;
        }

        ExportClipSnapshot clip;
        clip.alive = readJsonBoolProperty(clipObject, "alive", true);
        clip.isMidi = readJsonBoolProperty(clipObject, "isMidi", false);
        clip.muted = readJsonBoolProperty(clipObject, "muted", false);
        clip.clipId = readJsonIntProperty(clipObject, "clipId", -1);
        clip.rowId = readJsonIntProperty(clipObject, "rowId", 0);
        clip.startSec = juce::jmax(0.0, readJsonDoubleProperty(clipObject, "startSec", 0.0));
        clip.lengthSec = juce::jmax(0.0, readJsonDoubleProperty(clipObject, "lengthSec", 0.0));
        clip.inFileOffsetSec = juce::jmax(0.0, readJsonDoubleProperty(clipObject, "inFileOffsetSec", 0.0));
        clip.pitchSemitones = (float)juce::jlimit(-24.0, 24.0, readJsonDoubleProperty(clipObject, "pitchSemitones", 0.0));
        clip.reversed = readJsonBoolProperty(clipObject, "reversed", false);
        clip.tempoRatio = juce::jlimit(0.05, 20.0, readJsonDoubleProperty(clipObject, "tempoRatio", 1.0));
        clip.preservePitch = readJsonBoolProperty(clipObject, "preservePitch", false);
        clip.gainUi = (float)juce::jlimit(
            (double)SimpleGainProcessor::kUiMin,
            (double)SimpleGainProcessor::kUiMax,
            readJsonDoubleProperty(clipObject, "gainUi", SimpleGainProcessor::kUiUnity));
        clip.extraGainLinear = (float)juce::jlimit(
            0.0,
            64.0,
            readJsonDoubleProperty(clipObject, "extraGainLinear", 1.0));
        clip.panNormalized = (float)juce::jlimit(-1.0, 1.0, readJsonDoubleProperty(clipObject, "panNormalized", 0.0));
        clip.fadeInSec = juce::jmax(0.0, readJsonDoubleProperty(clipObject, "fadeInSec", 0.0));
        clip.fadeOutSec = juce::jmax(0.0, readJsonDoubleProperty(clipObject, "fadeOutSec", 0.0));
        clip.fadeCurve = juce::jlimit(0, 2, (int)std::round(readJsonDoubleProperty(clipObject, "fadeCurve", 0.0)));
        clip.sourceFilePath = readJsonStringProperty(clipObject, "sourceFilePath");
        clip.midiInstrumentId = readJsonStringProperty(clipObject, "midiInstrumentId");
        clip.midiInstrumentName = readJsonStringProperty(clipObject, "midiInstrumentName");
        clip.midiSourceTempoBpm =
            juce::jlimit(1.0, 400.0, readJsonDoubleProperty(clipObject, "midiSourceTempoBpm", 120.0));
        if (clipObject->hasProperty("midiNotes"))
            parseJsonMidiNotes(clipObject->getProperty("midiNotes"), clip.midiNotes);
        if (clipObject->hasProperty("midiParams"))
            parseJsonNamedValueSet(clipObject->getProperty("midiParams"), clip.midiParams);
        if (clipObject->hasProperty("hostedInstrumentStateB64"))
            clip.midiPluginState.fromBase64Encoding(
                readJsonStringProperty(clipObject, "hostedInstrumentStateB64"));

        if (clip.clipId < 0)
            continue;

        clipsOut.push_back(std::move(clip));
    }

    return true;
}

bool mergeExportClipSnapshotsIntoProject(std::vector<ExportClipSnapshot> &projectClips,
                                         std::vector<ExportClipSnapshot> &&overrideClips,
                                         juce::String &error)
{
    if (overrideClips.empty())
        return true;

    std::unordered_map<int, size_t> projectIndexByClipId;
    projectIndexByClipId.reserve(projectClips.size());
    for (size_t i = 0; i < projectClips.size(); ++i)
        projectIndexByClipId[projectClips[i].clipId] = i;

    std::unordered_set<int> seenOverrideClipIds;
    seenOverrideClipIds.reserve(overrideClips.size());

    for (auto &overrideClip : overrideClips)
    {
        if (!seenOverrideClipIds.insert(overrideClip.clipId).second)
        {
            error = "Export clip snapshot JSON contains duplicate clip ids.";
            return false;
        }

        const auto projectIt = projectIndexByClipId.find(overrideClip.clipId);
        if (projectIt != projectIndexByClipId.end())
        {
            // The live engine snapshot owns routing identity. Dart supplies
            // timing/source overrides for a clip that already exists in this
            // graph, but its UI row cache can briefly lag a row insertion or
            // reorder. Letting that stale rowId replace the snapshot row makes
            // the offline graph impossible to construct.
            auto &live = projectClips[projectIt->second];
            overrideClip.rowId = live.rowId;
            if ((live.preparedMidiAudio != nullptr || live.generalMidi != nullptr) &&
                overrideClip.alive && overrideClip.isMidi)
            {
                const bool sameNotes = live.midiNotes.size() == overrideClip.midiNotes.size() &&
                    std::equal(live.midiNotes.begin(), live.midiNotes.end(),
                               overrideClip.midiNotes.begin(), [](const auto &a, const auto &b)
                               {
                                   constexpr double precision = 1.0e-9;
                                   return a.pitch == b.pitch &&
                                          std::abs(a.startBeat - b.startBeat) <= precision &&
                                          std::abs(a.lengthBeats - b.lengthBeats) <= precision &&
                                          std::abs(a.velocity - b.velocity) <= precision;
                               });
                if (!sameNotes || live.midiInstrumentId != overrideClip.midiInstrumentId ||
                    live.midiSourceTempoBpm != overrideClip.midiSourceTempoBpm)
                {
                    error = "Timeline MIDI changed while its audio was preparing.";
                    return false;
                }
                overrideClip.preparedMidiAudio = live.preparedMidiAudio;
                overrideClip.generalMidi = live.generalMidi;
            }
            live = std::move(overrideClip);
            continue;
        }

        // clipSnapshotJson is an override layer for the captured live graph,
        // not an instruction to create new offline clips. A Dart clip can be
        // stale for one frame after removal/reload, in which case adding it
        // creates a clip that has no corresponding destination row.
        juceLogToFlutter(
            "Ignoring stale offline export clip override that is absent from the native graph.");
    }

    return true;
}

void applyEffectSnapshotToNode(const ExportEffectSnapshot &snapshot,
                               const juce::AudioProcessorGraph::Node::Ptr &node)
{
    if (node == nullptr || node->getProcessor() == nullptr)
        return;

    if (!snapshot.state.isEmpty())
        node->getProcessor()->setStateInformation(snapshot.state.getData(),
                                                  (int)snapshot.state.getSize());
    applyNormalizedParameterSnapshots(*node->getProcessor(), snapshot.parameters);
    node->setBypassed(snapshot.bypassed);
}

void reapplyOfflineEffectSnapshots(OfflineExportContext &context,
                                   const ExportProjectSnapshot &snapshot)
{
    for (int effectIndex = 0; effectIndex < context.master.fxChain.size() &&
                              effectIndex < (int)snapshot.masterEffects.size();
         ++effectIndex)
    {
        applyEffectSnapshotToNode(
            snapshot.masterEffects[(size_t)effectIndex],
            context.graph.getNodeForId(context.master.fxChain.getReference(effectIndex)));
    }

    for (size_t groupIndex = 0; groupIndex < context.groups.size() &&
                                groupIndex < snapshot.groups.size();
         ++groupIndex)
    {
        auto &group = context.groups[groupIndex];
        const auto &groupSnapshot = snapshot.groups[groupIndex];
        for (int effectIndex = 0; effectIndex < group.fxChain.size() &&
                                  effectIndex < (int)groupSnapshot.effects.size();
             ++effectIndex)
        {
            applyEffectSnapshotToNode(
                groupSnapshot.effects[(size_t)effectIndex],
                context.graph.getNodeForId(group.fxChain.getReference(effectIndex)));
        }
    }

    for (size_t rowIndex = 0; rowIndex < context.rows.size() &&
                              rowIndex < snapshot.rows.size();
         ++rowIndex)
    {
        auto &row = context.rows[rowIndex];
        const auto &rowSnapshot = snapshot.rows[rowIndex];
        for (int effectIndex = 0; effectIndex < row.fxChain.size() &&
                                  effectIndex < (int)rowSnapshot.effects.size();
             ++effectIndex)
        {
            applyEffectSnapshotToNode(
                rowSnapshot.effects[(size_t)effectIndex],
                context.graph.getNodeForId(row.fxChain.getReference(effectIndex)));
        }
    }
}

void applyOfflineRowStaticState(OfflineRowRenderState &row,
                                std::atomic<double> &blockTransportStartSec)
{
    if (row.automationProc != nullptr)
    {
        row.automationProc->setBlockTransportPtr(&blockTransportStartSec);
        row.automationProc->setAutomationPoints(row.automationPoints);
    }

    if (row.gainProc != nullptr)
    {
        row.gainProc->gain->setValueNotifyingHost(
            juce::jlimit(SimpleGainProcessor::kUiMin, SimpleGainProcessor::kUiMax, row.gainUi) /
            SimpleGainProcessor::kUiMax);
        row.gainProc->setMuted(row.muted);
    }

    if (row.panProc != nullptr)
        row.panProc->pan->setValueNotifyingHost(normalizePanUiValue(row.panUi));
}

void applyOfflineMasterStaticState(OfflineMasterRenderState &master)
{
    if (master.gainProc != nullptr)
    {
        master.gainProc->gain->setValueNotifyingHost(
            juce::jlimit(SimpleGainProcessor::kUiMin, SimpleGainProcessor::kUiMax, master.gainUi) /
            SimpleGainProcessor::kUiMax);
        master.gainProc->setMuted(master.muted);
    }

    if (master.panProc != nullptr)
        master.panProc->pan->setValueNotifyingHost(normalizePanUiValue(master.panUi));
}

void applyOfflineGroupStaticState(OfflineGroupRenderState &group)
{
    if (group.gainProc != nullptr)
    {
        group.gainProc->gain->setValueNotifyingHost(
            juce::jlimit(SimpleGainProcessor::kUiMin, SimpleGainProcessor::kUiMax, group.gainUi) /
            SimpleGainProcessor::kUiMax);
        group.gainProc->setMuted(group.muted);
    }

    if (group.panProc != nullptr)
        group.panProc->pan->setValueNotifyingHost(normalizePanUiValue(group.panUi));
}

bool buildOfflineExportContext(
    const ExportProjectSnapshot &snapshot,
    double sampleRate,
    int blockSize,
    juce::AudioFormatManager &formatManager,
    juce::AudioPluginFormatManager &pluginFormatManager,
    const juce::KnownPluginList &pluginList,
    OfflineExportContext &context,
    juce::String &error)
{
    constexpr int numChannels = 2;

    context.blockTransportStartSec.store(0.0, std::memory_order_relaxed);
    context.hostSampleRate.store(sampleRate, std::memory_order_relaxed);
    context.blockIsPlaying.store(false, std::memory_order_relaxed);
    context.rows.clear();
    context.rowIdToIndex.clear();
    context.groups.clear();
    context.rowIdToGroupIndex.clear();
    context.clips.clear();
    context.playHead.setTransport(0.0, sampleRate, snapshot.tempoBpm, false);
    context.graph.setPlayHead(&context.playHead);
    context.graph.setPlayConfigDetails(0, numChannels, sampleRate, blockSize);

    context.outputNode = context.graph.addNode(
        std::make_unique<juce::AudioProcessorGraph::AudioGraphIOProcessor>(
            juce::AudioProcessorGraph::AudioGraphIOProcessor::audioOutputNode),
        std::nullopt,
        kBatchGraphUpdate);
    if (context.outputNode == nullptr)
    {
        error = "Offline export graph could not create output node.";
        return false;
    }
    if (auto *outputProcessor = context.outputNode->getProcessor())
        outputProcessor->setPlayConfigDetails(numChannels, 0, sampleRate, blockSize);

    {
        auto inputProcessor = std::make_unique<TrackInputProcessor>();
        context.master.inputProc = inputProcessor.get();
        context.master.inputNode = context.graph.addNode(
            std::move(inputProcessor),
            std::nullopt,
            kBatchGraphUpdate);

        auto gainProcessor = std::make_unique<SimpleGainProcessor>();
        context.master.gainProc = gainProcessor.get();
        auto masterGainNode = context.graph.addNode(
            std::move(gainProcessor),
            std::nullopt,
            kBatchGraphUpdate);

        auto panProcessor = std::make_unique<StereoPanProcessor>();
        context.master.panProc = panProcessor.get();
        auto masterPanNode = context.graph.addNode(
            std::move(panProcessor),
            std::nullopt,
            kBatchGraphUpdate);

        if (context.master.inputNode == nullptr || masterGainNode == nullptr || masterPanNode == nullptr)
        {
            error = "Offline export graph could not create master bus nodes.";
            return false;
        }

        context.master.gainUi = snapshot.masterGainUi;
        context.master.panUi = snapshot.masterPanUi;
        context.master.muted = snapshot.masterMuted;
        context.master.gainAutomationPoints = snapshot.masterGainAutomationPoints;
        context.master.panAutomationPoints = snapshot.masterPanAutomationPoints;
        context.master.effectAutomationLanes = snapshot.masterEffectAutomationLanes;

        juce::AudioProcessorGraph::NodeID previousNodeId = context.master.inputNode->nodeID;
        for (const auto &effectSnapshot : snapshot.masterEffects)
        {
            juce::String pluginError;
            auto processor = createEffectProcessorFromIdentifier(
                pluginFormatManager,
                pluginList,
                effectSnapshot.pluginId,
                sampleRate,
                blockSize,
                pluginError);
            if (!processor)
            {
                error = "Offline export could not create master effect '" +
                        effectSnapshot.pluginId + "': " + pluginError;
                return false;
            }

            if (!effectSnapshot.state.isEmpty())
                processor->setStateInformation(effectSnapshot.state.getData(),
                                               (int)effectSnapshot.state.getSize());
            applyNormalizedParameterSnapshots(*processor, effectSnapshot.parameters);

            auto node = context.graph.addNode(
                std::move(processor),
                std::nullopt,
                kBatchGraphUpdate);
            if (node == nullptr)
            {
                error = "Offline export graph could not add master effect node.";
                return false;
            }

            node->setBypassed(effectSnapshot.bypassed);
            context.master.fxChain.add(node->nodeID);
            connectStereo(context.graph, previousNodeId, node->nodeID, kBatchGraphUpdate);
            previousNodeId = node->nodeID;
        }

        connectStereo(context.graph, previousNodeId, masterGainNode->nodeID, kBatchGraphUpdate);
        connectStereo(context.graph, masterGainNode->nodeID, masterPanNode->nodeID, kBatchGraphUpdate);
        connectStereo(context.graph, masterPanNode->nodeID, context.outputNode->nodeID, kBatchGraphUpdate);
    }

    context.groups.reserve(snapshot.groups.size());
    for (const auto &groupSnapshot : snapshot.groups)
    {
        if (groupSnapshot.id.trim().isEmpty() || groupSnapshot.rowIds.isEmpty())
            continue;

        OfflineGroupRenderState group;
        group.id = groupSnapshot.id;
        group.rowIds = groupSnapshot.rowIds;
        group.gainUi = groupSnapshot.gainUi;
        group.panUi = groupSnapshot.panUi;
        group.muted = groupSnapshot.muted;

        auto inputProcessor = std::make_unique<TrackInputProcessor>();
        group.inputProc = inputProcessor.get();
        group.inputNode = context.graph.addNode(std::move(inputProcessor), std::nullopt, kBatchGraphUpdate);

        auto gainProcessor = std::make_unique<SimpleGainProcessor>();
        group.gainProc = gainProcessor.get();
        auto gainNode = context.graph.addNode(std::move(gainProcessor), std::nullopt, kBatchGraphUpdate);

        auto panProcessor = std::make_unique<StereoPanProcessor>();
        group.panProc = panProcessor.get();
        auto panNode = context.graph.addNode(std::move(panProcessor), std::nullopt, kBatchGraphUpdate);

        if (group.inputNode == nullptr || gainNode == nullptr || panNode == nullptr)
        {
            error = "Offline export graph could not create group bus nodes.";
            return false;
        }

        juce::AudioProcessorGraph::NodeID previousNodeId = group.inputNode->nodeID;
        for (const auto &effectSnapshot : groupSnapshot.effects)
        {
            juce::String pluginError;
            auto processor = createEffectProcessorFromIdentifier(
                pluginFormatManager,
                pluginList,
                effectSnapshot.pluginId,
                sampleRate,
                blockSize,
                pluginError);
            if (!processor)
            {
                error = "Offline export could not create group effect '" +
                        effectSnapshot.pluginId + "': " + pluginError;
                return false;
            }

            if (!effectSnapshot.state.isEmpty())
                processor->setStateInformation(effectSnapshot.state.getData(),
                                               (int)effectSnapshot.state.getSize());
            applyNormalizedParameterSnapshots(*processor, effectSnapshot.parameters);

            auto node = context.graph.addNode(std::move(processor), std::nullopt, kBatchGraphUpdate);
            if (node == nullptr)
            {
                error = "Offline export graph could not add group effect node.";
                return false;
            }

            node->setBypassed(effectSnapshot.bypassed);
            group.fxChain.add(node->nodeID);
            connectStereo(context.graph, previousNodeId, node->nodeID, kBatchGraphUpdate);
            previousNodeId = node->nodeID;
        }

        connectStereo(context.graph, previousNodeId, gainNode->nodeID, kBatchGraphUpdate);
        connectStereo(context.graph, gainNode->nodeID, panNode->nodeID, kBatchGraphUpdate);
        connectStereo(context.graph, panNode->nodeID, context.master.inputNode->nodeID, kBatchGraphUpdate);

        const int groupIndex = (int)context.groups.size();
        for (int i = 0; i < group.rowIds.size(); ++i)
            context.rowIdToGroupIndex[group.rowIds[i]] = groupIndex;
        context.groups.push_back(std::move(group));
    }

    context.rows.reserve(snapshot.rows.size());
    for (const auto &rowSnapshot : snapshot.rows)
    {
        OfflineRowRenderState row;
        row.rowId = rowSnapshot.rowId;
        row.gainUi = rowSnapshot.gainUi;
        row.panUi = rowSnapshot.panUi;
        row.muted = rowSnapshot.muted;
        row.automationPoints = rowSnapshot.automationPoints;
        row.gainAutomationPoints = rowSnapshot.gainAutomationPoints;
        row.panAutomationPoints = rowSnapshot.panAutomationPoints;
        row.effectAutomationLanes = rowSnapshot.effectAutomationLanes;

        auto inputProcessor = std::make_unique<TrackInputProcessor>();
        row.inputNode = context.graph.addNode(
            std::move(inputProcessor),
            std::nullopt,
            kBatchGraphUpdate);

        auto meter = std::make_shared<OfflineStereoMeterState>();
        auto postProcessor = std::make_unique<RowPostProcessor>(meter, nullptr);
        row.automationProc = &postProcessor->automationProcessor();
        row.gainProc = &postProcessor->gainProcessor();
        row.panProc = &postProcessor->panProcessor();
        row.postNode = context.graph.addNode(
            std::move(postProcessor),
            std::nullopt,
            kBatchGraphUpdate);

        if (row.inputNode == nullptr || row.postNode == nullptr)
        {
            error = "Offline export graph could not create row bus nodes.";
            return false;
        }

        row.automationProc->setBlockTransportPtr(&context.blockTransportStartSec);
        row.automationProc->setAutomationPoints(rowSnapshot.automationPoints);

        juce::AudioProcessorGraph::NodeID previousNodeId = row.inputNode->nodeID;
        for (const auto &effectSnapshot : rowSnapshot.effects)
        {
            juce::String pluginError;
            auto processor = createEffectProcessorFromIdentifier(
                pluginFormatManager,
                pluginList,
                effectSnapshot.pluginId,
                sampleRate,
                blockSize,
                pluginError);
            if (!processor)
            {
                error = "Offline export could not create row effect '" +
                        effectSnapshot.pluginId + "': " + pluginError;
                return false;
            }

            if (!effectSnapshot.state.isEmpty())
                processor->setStateInformation(effectSnapshot.state.getData(),
                                               (int)effectSnapshot.state.getSize());
            applyNormalizedParameterSnapshots(*processor, effectSnapshot.parameters);

            auto node = context.graph.addNode(
                std::move(processor),
                std::nullopt,
                kBatchGraphUpdate);
            if (node == nullptr)
            {
                error = "Offline export graph could not add row effect node.";
                return false;
            }

            node->setBypassed(effectSnapshot.bypassed);
            row.fxChain.add(node->nodeID);
            connectStereo(context.graph, previousNodeId, node->nodeID, kBatchGraphUpdate);
            previousNodeId = node->nodeID;
        }

        connectStereo(context.graph, previousNodeId, row.postNode->nodeID, kBatchGraphUpdate);
        auto groupIt = context.rowIdToGroupIndex.find(row.rowId);
        if (groupIt != context.rowIdToGroupIndex.end() &&
            groupIt->second >= 0 &&
            groupIt->second < (int)context.groups.size() &&
            context.groups[(size_t)groupIt->second].inputNode != nullptr)
        {
            connectStereo(
                context.graph,
                row.postNode->nodeID,
                context.groups[(size_t)groupIt->second].inputNode->nodeID,
                kBatchGraphUpdate);
        }
        else
        {
            connectStereo(context.graph, row.postNode->nodeID, context.master.inputNode->nodeID, kBatchGraphUpdate);
        }

        context.rowIdToIndex[row.rowId] = (int)context.rows.size();
        context.rows.push_back(std::move(row));
    }

    context.clips.reserve(snapshot.clips.size());
    for (const auto &clipSnapshot : snapshot.clips)
    {
        if (!clipSnapshot.alive)
            continue;

        const auto rowIt = context.rowIdToIndex.find(clipSnapshot.rowId);
        if (rowIt == context.rowIdToIndex.end())
        {
            error = "Offline export clip could not resolve its destination row.";
            return false;
        }
        const int rowIndex = rowIt->second;

        OfflineClipRenderState clip;
        clip.clip = clipSnapshot;

        const juce::File renderedSourceFile(clipSnapshot.sourceFilePath);
        const bool canUseRenderedSource =
            clipSnapshot.isMidi &&
            clipSnapshot.midiNotes.isEmpty() &&
            clipSnapshot.sourceFilePath.isNotEmpty() &&
            renderedSourceFile.existsAsFile();

        if (clipSnapshot.generalMidi != nullptr)
        {
            auto processor = std::make_unique<mixroom::midi::GeneralMidiClipProcessor>(
                clipSnapshot.generalMidi, &context.blockTransportStartSec,
                &context.hostSampleRate, &context.blockIsPlaying);
            applyClipSnapshotToProcessor(clipSnapshot, *processor);
            clip.processor = processor.get();
            clip.playerNode = context.graph.addNode(
                std::move(processor), std::nullopt, kBatchGraphUpdate);
        }
        else
        if (clipSnapshot.preparedMidiAudio != nullptr)
        {
            auto processor = std::make_unique<TimelineClipProcessor>(
                clipSnapshot.preparedMidiAudio, juce::File{},
                &context.blockTransportStartSec, &context.hostSampleRate,
                &context.blockIsPlaying);
            applyClipSnapshotToProcessor(clipSnapshot, *processor);
            clip.processor = processor.get();
            clip.playerNode = context.graph.addNode(
                std::move(processor), std::nullopt, kBatchGraphUpdate);
        }
        else if (canUseRenderedSource || !clipSnapshot.isMidi)
        {
            const juce::File sourceFile =
                canUseRenderedSource ? renderedSourceFile
                                     : juce::File(clipSnapshot.sourceFilePath);
            std::unique_ptr<juce::AudioFormatReader> reader(
                formatManager.createReaderFor(sourceFile));
            if (!reader)
            {
                if (!canUseRenderedSource)
                {
                    error = "Offline export could not reopen clip source file: " +
                            clipSnapshot.sourceFilePath;
                    return false;
                }
            }

            if (reader)
            {
                auto decodedAsset = decodeReaderToStereoAsset(*reader);
                if (decodedAsset == nullptr)
                {
                    error = "Offline export could not decode clip source file: " +
                            clipSnapshot.sourceFilePath;
                    return false;
                }

                if (shouldUseOfflineStaticAudioClipProcessor(clipSnapshot))
                {
                    auto processor = std::make_unique<OfflineStaticAudioClipProcessor>(
                        decodedAsset,
                        sourceFile,
                        &context.blockTransportStartSec,
                        &context.hostSampleRate,
                        &context.blockIsPlaying);
                    applyClipSnapshotToProcessor(clipSnapshot, *processor);
                    clip.processor = processor.get();
                    clip.playerNode = context.graph.addNode(
                        std::move(processor),
                        std::nullopt,
                        kBatchGraphUpdate);
                }
                else
                {
                    auto processor = std::make_unique<TimelineClipProcessor>(
                        decodedAsset,
                        sourceFile,
                        &context.blockTransportStartSec,
                        &context.hostSampleRate,
                        &context.blockIsPlaying);
                    applyClipSnapshotToProcessor(clipSnapshot, *processor);
                    clip.processor = processor.get();
                    clip.playerNode = context.graph.addNode(
                        std::move(processor),
                        std::nullopt,
                        kBatchGraphUpdate);
                }
            }
        }

        if (clip.playerNode == nullptr && clipSnapshot.isMidi)
        {
            juce::String createError;
            auto &row = context.rows[(size_t)rowIndex];
            std::unique_ptr<juce::AudioProcessor> processor;
            if (row.hostedInstrumentNode != nullptr)
            {
                auto region = std::make_unique<ExternalMidiPluginClipProcessor>(
                    nullptr, clipSnapshot.midiInstrumentId, clipSnapshot.midiInstrumentName,
                    &context.blockTransportStartSec, &context.hostSampleRate, &context.blockIsPlaying);
                region->shareHostedInstrumentFrom(*static_cast<ExternalMidiPluginClipProcessor *>(
                    row.hostedInstrumentNode->getProcessor()));
                region->setMidiData(clipSnapshot.midiNotes, clipSnapshot.midiInstrumentId,
                    clipSnapshot.midiInstrumentName, clipSnapshot.midiParams, clipSnapshot.midiSourceTempoBpm);
                processor = std::move(region);
            }
            else processor = createMidiClipProcessorFromState(
                pluginFormatManager,
                pluginList,
                clipSnapshot.midiInstrumentId,
                clipSnapshot.midiInstrumentName,
                clipSnapshot.midiNotes,
                clipSnapshot.midiParams,
                clipSnapshot.midiSourceTempoBpm,
                &context.blockTransportStartSec,
                &context.hostSampleRate,
                &context.blockIsPlaying,
                createError);
            if (processor == nullptr)
            {
                error = "Offline export could not resolve MIDI instrument for clip " +
                        juce::String(clipSnapshot.clipId) + ": " + createError;
                return false;
            }
            if (auto *hosted = dynamic_cast<ExternalMidiPluginClipProcessor *>(processor.get()))
            {
                if (row.hostedInstrumentNode == nullptr)
                {
                    applyHostedMidiProcessorState(hosted, clipSnapshot.midiPluginState);
                    auto instrument = std::make_unique<ExternalMidiPluginClipProcessor>(
                        nullptr, clipSnapshot.midiInstrumentId, clipSnapshot.midiInstrumentName,
                        &context.blockTransportStartSec, &context.hostSampleRate, &context.blockIsPlaying);
                    instrument->shareHostedInstrumentFrom(*hosted);
                    instrument->setRenderMode(ExternalMidiPluginClipProcessor::RenderMode::midiInstrument);
                    row.hostedInstrumentNode = context.graph.addNode(std::move(instrument),
                        std::nullopt, kBatchGraphUpdate);
                    connectStereo(context.graph, row.hostedInstrumentNode->nodeID,
                        row.inputNode->nodeID, kBatchGraphUpdate);
                }
                hosted->setRenderMode(ExternalMidiPluginClipProcessor::RenderMode::midiSource);
            }
            auto *timelineProcessor =
                dynamic_cast<TimelineClipProcessorBase *>(processor.get());
            if (timelineProcessor != nullptr)
            {
                applyClipSnapshotToProcessor(clipSnapshot, *timelineProcessor);
            }
            clip.processor = timelineProcessor;
            clip.playerNode = context.graph.addNode(
                std::move(processor),
                std::nullopt,
                kBatchGraphUpdate);
        }

        if (clip.playerNode == nullptr)
        {
            error = "Offline export clip is missing a renderable source.";
            return false;
        }

        if (clip.playerNode == nullptr || clip.processor == nullptr)
        {
            error = "Offline export graph could not add clip node.";
            return false;
        }

        auto &renderRow = context.rows[(size_t)rowIndex];
        if (dynamic_cast<ExternalMidiPluginClipProcessor *>(clip.playerNode->getProcessor()) != nullptr &&
            renderRow.hostedInstrumentNode != nullptr)
        {
            context.graph.addConnection({
                {clip.playerNode->nodeID, juce::AudioProcessorGraph::midiChannelIndex},
                {renderRow.hostedInstrumentNode->nodeID, juce::AudioProcessorGraph::midiChannelIndex}},
                kBatchGraphUpdate);
        }
        else connectStereo(context.graph, clip.playerNode->nodeID,
                           renderRow.inputNode->nodeID, kBatchGraphUpdate);
        context.clips.push_back(std::move(clip));
    }

    context.graph.rebuild();
    prepareGraphForOfflineRender(context.graph, sampleRate, blockSize);

    reapplyOfflineEffectSnapshots(context, snapshot);
    applyOfflineMasterStaticState(context.master);
    for (auto &group : context.groups)
        applyOfflineGroupStaticState(group);
    for (auto &row : context.rows)
        applyOfflineRowStaticState(row, context.blockTransportStartSec);
    for (auto &clip : context.clips)
    {
        if (clip.processor == nullptr)
            continue;

        applyClipSnapshotToProcessor(clip.clip, *clip.processor);
        clip.processor->primeForOfflineRender();
    }

    return true;
}

void applyOfflineAutomationAtTimeSeconds(OfflineExportContext &context, double timeSeconds)
{
    constexpr float kAutomationEpsilon = 1.0e-4f;
    const double timeMs = juce::jmax(0.0, timeSeconds) * 1000.0;

    for (auto &row : context.rows)
    {
        if (!row.gainAutomationPoints.empty())
        {
            const float normalized = juce::jlimit(
                0.0f,
                1.0f,
                (float)evaluateAutomationValueAtMs(row.gainAutomationPoints, timeMs, 0.0));
            if (!std::isfinite(row.lastAppliedGainAutomationNormalized) ||
                std::abs(normalized - row.lastAppliedGainAutomationNormalized) > kAutomationEpsilon)
            {
                const float gain = SimpleGainProcessor::kUiMin +
                                   (SimpleGainProcessor::kUiMax - SimpleGainProcessor::kUiMin) *
                                       normalized;
                row.gainUi = gain;
                if (row.gainProc != nullptr)
                {
                    row.gainProc->gain->setValueNotifyingHost(gain / SimpleGainProcessor::kUiMax);
                    row.gainProc->setMuted(row.muted);
                }
                row.lastAppliedGainAutomationNormalized = normalized;
            }
        }

        if (!row.panAutomationPoints.empty())
        {
            const float pan = juce::jlimit(
                0.0f,
                1.0f,
                (float)evaluateAutomationValueAtMs(row.panAutomationPoints, timeMs, 0.5));
            if (!std::isfinite(row.lastAppliedPanAutomationNormalized) ||
                std::abs(pan - row.lastAppliedPanAutomationNormalized) > kAutomationEpsilon)
            {
                row.panUi = pan;
                if (row.panProc != nullptr)
                    row.panProc->pan->setValueNotifyingHost(normalizePanUiValue(pan));
                row.lastAppliedPanAutomationNormalized = pan;
            }
        }

        for (auto &lane : row.effectAutomationLanes)
        {
            if (lane.effectIndex < 0 || lane.effectIndex >= row.fxChain.size())
                continue;
            if (lane.paramId.trim().isEmpty() || lane.points.empty())
                continue;

            const float normalized = juce::jlimit(
                0.0f,
                1.0f,
                (float)evaluateAutomationValueAtMs(lane.points, timeMs, 0.0));
            if (std::isfinite(lane.lastAppliedNormalized) &&
                std::abs(normalized - lane.lastAppliedNormalized) <= kAutomationEpsilon)
                continue;

            auto node = context.graph.getNodeForId(row.fxChain.getReference(lane.effectIndex));
            if (node == nullptr || node->getProcessor() == nullptr)
                continue;

            const float value = lane.minValue + (lane.maxValue - lane.minValue) * normalized;
            setProcessorParameterValue(*node->getProcessor(), lane.paramId, juce::var((double)value));
            lane.lastAppliedNormalized = normalized;
        }
    }

    for (auto &clip : context.clips)
    {
        if (!clip.clip.isMidi || clip.playerNode == nullptr ||
            clip.playerNode->getProcessor() == nullptr)
            continue;
        auto *hosted = dynamic_cast<ExternalMidiPluginClipProcessor *>(
            clip.playerNode->getProcessor());
        auto *instrument = hosted != nullptr
                               ? hosted->getHostedInstrumentProcessor()
                               : nullptr;
        if (instrument == nullptr)
            continue;
        for (auto &lane : clip.clip.midiPluginAutomationLanes)
        {
            if (lane.paramId.trim().isEmpty() || lane.points.empty())
                continue;
            const float normalized = juce::jlimit(
                0.0f,
                1.0f,
                (float)evaluateAutomationValueAtMs(lane.points, timeMs, 0.0));
            if (std::isfinite(lane.lastAppliedNormalized) &&
                std::abs(normalized - lane.lastAppliedNormalized) <=
                    kAutomationEpsilon)
                continue;
            for (auto *parameter : instrument->getParameters())
            {
                if (parameter == nullptr ||
                    getProcessorParameterIdentifier(parameter) != lane.paramId)
                    continue;
                parameter->setValue(normalized);
                lane.lastAppliedNormalized = normalized;
                break;
            }
        }
    }

    if (!context.master.gainAutomationPoints.empty())
    {
        const float normalized = juce::jlimit(
            0.0f,
            1.0f,
            (float)evaluateAutomationValueAtMs(context.master.gainAutomationPoints, timeMs, 0.0));
        if (!std::isfinite(context.master.lastAppliedGainAutomationNormalized) ||
            std::abs(normalized - context.master.lastAppliedGainAutomationNormalized) > kAutomationEpsilon)
        {
            const float gain = SimpleGainProcessor::kUiMin +
                               (SimpleGainProcessor::kUiMax - SimpleGainProcessor::kUiMin) *
                                   normalized;
            context.master.gainUi = gain;
            if (context.master.gainProc != nullptr)
            {
                context.master.gainProc->gain->setValueNotifyingHost(
                    gain / SimpleGainProcessor::kUiMax);
                context.master.gainProc->setMuted(context.master.muted);
            }
            context.master.lastAppliedGainAutomationNormalized = normalized;
        }
    }

    if (!context.master.panAutomationPoints.empty())
    {
        const float pan = juce::jlimit(
            0.0f,
            1.0f,
            (float)evaluateAutomationValueAtMs(context.master.panAutomationPoints, timeMs, 0.5));
        if (!std::isfinite(context.master.lastAppliedPanAutomationNormalized) ||
            std::abs(pan - context.master.lastAppliedPanAutomationNormalized) > kAutomationEpsilon)
        {
            context.master.panUi = pan;
            if (context.master.panProc != nullptr)
                context.master.panProc->pan->setValueNotifyingHost(normalizePanUiValue(pan));
            context.master.lastAppliedPanAutomationNormalized = pan;
        }
    }

    for (auto &lane : context.master.effectAutomationLanes)
    {
        if (lane.effectIndex < 0 || lane.effectIndex >= context.master.fxChain.size())
            continue;
        if (lane.paramId.trim().isEmpty() || lane.points.empty())
            continue;

        const float normalized = juce::jlimit(
            0.0f,
            1.0f,
            (float)evaluateAutomationValueAtMs(lane.points, timeMs, 0.0));
        if (std::isfinite(lane.lastAppliedNormalized) &&
            std::abs(normalized - lane.lastAppliedNormalized) <= kAutomationEpsilon)
            continue;

        auto node = context.graph.getNodeForId(context.master.fxChain.getReference(lane.effectIndex));
        if (node == nullptr || node->getProcessor() == nullptr)
            continue;

        const float value = lane.minValue + (lane.maxValue - lane.minValue) * normalized;
        setProcessorParameterValue(*node->getProcessor(), lane.paramId, juce::var((double)value));
        lane.lastAppliedNormalized = normalized;
    }
}

double getSnapshotEndTimeSeconds(const ExportProjectSnapshot &snapshot)
{
    double endTime = 0.0;
    for (const auto &clip : snapshot.clips)
    {
        if (!clip.alive)
            continue;
        endTime = juce::jmax(endTime, clip.startSec + clip.lengthSec);
    }
    return endTime;
}

void sanitiseExportBuffer(juce::AudioBuffer<float> &buffer)
{
    for (int ch = 0; ch < buffer.getNumChannels(); ++ch)
    {
        auto *samples = buffer.getWritePointer(ch);
        for (int i = 0; i < buffer.getNumSamples(); ++i)
        {
            if (!std::isfinite(samples[i]))
                samples[i] = 0.0f;
        }
    }
}

juce::String renderOfflineSnapshotToFile(
    const ExportProjectSnapshot &snapshot,
    const juce::File &outFile,
    const JuceEngine::ExportOptions &options,
    int blockSize,
    double contentDurationSeconds,
    juce::AudioFormatManager &formatManager,
    juce::AudioPluginFormatManager &pluginFormatManager,
    const juce::KnownPluginList &pluginList,
    const std::function<void(double)> &progressCallback)
{
    if (options.format == "mp3")
    {
        juceLogToFlutter("❌ JUCE native MP3 export is not available on this iOS build.");
        return {};
    }

    const bool bounded = options.renderBudgetMs > 0;
    const auto cancellationFile = outFile.getSiblingFile(outFile.getFileName() + ".cancel");
    const double deadline = juce::Time::getMillisecondCounterHiRes() + options.renderBudgetMs;
    const auto stopped = [&] {
        return bounded && (juce::Time::getMillisecondCounterHiRes() >= deadline || cancellationFile.existsAsFile());
    };
    if (stopped() || (bounded && outFile.exists()))
        return {};

    juce::WavAudioFormat format;
    auto stream = std::unique_ptr<juce::FileOutputStream>(outFile.createOutputStream());
    if (!stream)
        return {};

    const double sampleRate = options.sampleRate;
    const int clampedBlockSize = juce::jlimit(64, 4096, blockSize > 0 ? blockSize : 512);
    constexpr int numChannels = 2;
    const int bitDepth = options.wavBitDepth;

    auto writer = std::unique_ptr<juce::AudioFormatWriter>(
        format.createWriterFor(stream.get(),
                               sampleRate,
                               (unsigned int)numChannels,
                               bitDepth,
                               {},
                               0));
    if (!writer)
        return {};

    stream.release();

    auto context = std::make_unique<OfflineExportContext>();
    juce::String error;
    bool contextBuilt = false;
    const auto buildContext = [&]
    {
        const bool analysis = options.analysisDurationSeconds > 0.0 || options.wholeSongMasterAnalysis;
        mixroom::fx::ScopedOfflineTransport analysisClock(analysis);
        if (analysis)
            mixroom::fx::setGlobalTempoBpm(snapshot.tempoBpm);
        contextBuilt = buildOfflineExportContext(snapshot,
                                                 sampleRate,
                                                 clampedBlockSize,
                                                 formatManager,
                                                 pluginFormatManager,
                                                 pluginList,
                                                 *context,
                                                 error);
    };
    auto *messageManager = juce::MessageManager::getInstance();
    if (messageManager != nullptr && !messageManager->isThisTheMessageThread())
        messageManager->callSync(buildContext);
    else
        buildContext();

    const auto releaseContext = [&]
    {
        if (context == nullptr)
            return;
        const auto reset = [&] { context.reset(); };
        if (messageManager != nullptr && !messageManager->isThisTheMessageThread())
            messageManager->callSync(reset);
        else
            reset();
    };

    if (!contextBuilt)
    {
        if (error.isNotEmpty())
            juceLogToFlutter(error.toRawUTF8());
        releaseContext();
        return {};
    }

    const double duration = options.analysisDurationSeconds > 0.0
        ? options.analysisDurationSeconds
        : contentDurationSeconds + getGraphTailLengthSeconds(context->graph);
    const int64 totalSamples = (int64)std::ceil(duration * sampleRate);
    if (totalSamples <= 0)
    {
        if (progressCallback)
            progressCallback(1.0);
        releaseContext();
        return outFile.getFullPathName();
    }

    juce::AudioBuffer<float> buffer(numChannels, clampedBlockSize);
    juce::MidiBuffer midi;
    constexpr double kOfflineStartupPrerollSeconds = 4.0;
    const int64 minPrerollSamples = std::max<int64>(
        (int64)clampedBlockSize * 2,
        (int64)std::ceil(kOfflineStartupPrerollSeconds * sampleRate));
    const int64 prerollSamples =
        ((minPrerollSamples + (int64)clampedBlockSize - 1) / (int64)clampedBlockSize) *
        (int64)clampedBlockSize;
    // Refined MIDI auditions reproduce the full effect history from beat
    // zero and discard the prefix from the artifact instead of shifting clips.
    const int64 projectPrefixSamples = options.analysisWithProjectHistory
        ? (int64)std::llround(options.timelineStartSeconds * sampleRate) : 0;
    const int64 firstWrittenSample = prerollSamples + projectPrefixSamples;
    const int64 totalRenderSamples = firstWrittenSample + totalSamples;
    // An extended prefix requires a cancellable native deadline.
    const auto maxHistorySamples = (int64)((bounded ? 61.0 : 30.0) * sampleRate);
    if (options.analysisWithProjectHistory && totalRenderSamples > maxHistorySamples)
    {
        releaseContext();
        return {};
    }
    double transportSeconds = -((double)prerollSamples / sampleRate);

    context->blockTransportStartSec.store(transportSeconds, std::memory_order_relaxed);
    context->blockIsPlaying.store(false, std::memory_order_relaxed);
    context->playHead.setTransport(0.0, sampleRate, snapshot.tempoBpm, false);
    mixroom::fx::setGlobalTransportSeconds(0.0);
    mixroom::fx::setGlobalTransportPlaying(false);

    int64 rendered = 0;
    int64 written = 0;
    while (rendered < totalRenderSamples)
    {
        if ((rendered / clampedBlockSize) % 16 == 0 && stopped())
        {
            releaseContext();
            return {};
        }
        const int samplesThisBlock =
            (int)std::min<int64>((int64)clampedBlockSize, totalRenderSamples - rendered);
        if (buffer.getNumSamples() != samplesThisBlock)
            buffer.setSize(numChannels, samplesThisBlock, false, false, true);
        buffer.clear();
        midi.clear();

        // Derive transport from integer sample positions. Accumulating block
        // durations can leave the first post-preroll block a tiny negative
        // time, suppressing its beat-zero MIDI note while transport is stopped.
        transportSeconds = (double)(rendered - prerollSamples) / sampleRate;
        const bool hostIsPlaying = rendered >= prerollSamples;
        const double hostTransportSeconds = hostIsPlaying ? transportSeconds : 0.0;
        context->blockTransportStartSec.store(transportSeconds, std::memory_order_relaxed);
        context->blockIsPlaying.store(hostIsPlaying, std::memory_order_relaxed);
        context->playHead.setTransport(hostTransportSeconds, sampleRate, snapshot.tempoBpm, hostIsPlaying);
        // Clip scheduling runs in the compact artifact's local timeline, but
        // automation belongs to the source project timeline. Keep those
        // concepts separate so a stem printed from bar 17 starts with the
        // same automated parameter values it had at bar 17.
        const double sourceProjectSeconds =
            hostTransportSeconds + (options.analysisWithProjectHistory ? 0.0 : options.timelineStartSeconds);
        mixroom::fx::setGlobalTransportSeconds(sourceProjectSeconds);
        mixroom::fx::setGlobalTransportPlaying(hostIsPlaying);
        const double automationSeconds = sourceProjectSeconds;
        applyOfflineAutomationAtTimeSeconds(*context, automationSeconds);
        context->graph.processBlock(buffer, midi);
        sanitiseExportBuffer(buffer);

        const int64 validStartSample = std::max<int64>(
            0,
            firstWrittenSample - rendered);
        const int64 validEndSample = std::min<int64>(
            (int64)samplesThisBlock,
            totalRenderSamples - rendered);
        const int validCount = (int)std::max<int64>(
            0,
            validEndSample - validStartSample);
        if (validCount > 0)
        {
            if (options.wavDithering)
                applyTpdfDither(buffer, bitDepth);
            if (!writer->writeFromAudioSampleBuffer(buffer, (int)validStartSample, validCount))
            {
                releaseContext();
                return {};
            }
            written += (int64)validCount;
        }

        rendered += samplesThisBlock;

        if (progressCallback)
        {
            progressCallback(
                juce::jlimit(0.0, 1.0, (double)written / (double)totalSamples));
        }
    }

    if (progressCallback)
        progressCallback(1.0);
    releaseContext();
    return stopped() ? juce::String{} : outFile.getFullPathName();
}
} // namespace

void JuceEngine::reapplyClipProcessorStateLocked()
{
    for (auto &clip : clips)
    {
        if (!clip.alive || liveProcessorForClip(clip) == nullptr)
            continue;

        if (auto *processor = timelineProcessorForClip(clip))
        {
            processor->setTimeline(
                clip.startSec,
                clip.lengthSec,
                clip.inFileOffsetSec);
            processor->setStretchOptions(
                clip.tempoRatio,
                clip.preservePitch);
            processor->setPitchSemitones(clip.pitchSemitones);
            processor->setReversed(clip.reversed);
            processor->setMuted(clip.muted);
            processor->setGainUi(clip.gainUi);
            processor->setExtraGainLinear(clip.extraGainLinear);
            processor->setPanNormalized(clip.panNormalized);
        }
    }
}

void JuceEngine::rebuildClipProcessorsFromStoredStateLocked(
    juce::AudioProcessorGraph::UpdateKind updateKind)
{
    juce::ignoreUnused(updateKind);
    ensureBusGraphInitialised();
    scanPluginsIfNeeded();

    auto applyClipProcessorState = [](ClipState &clip, TimelineClipProcessorBase &processor)
    {
        processor.setTimeline(
            clip.startSec,
            clip.lengthSec,
            clip.inFileOffsetSec);
        processor.setStretchOptions(
            clip.tempoRatio,
            clip.preservePitch);
        processor.setPitchSemitones(clip.pitchSemitones);
        processor.setReversed(clip.reversed);
        processor.setMuted(clip.muted);
        processor.setGainUi(clip.gainUi);
        processor.setExtraGainLinear(clip.extraGainLinear);
        processor.setPanNormalized(clip.panNormalized);
    };

    beginRoutedClipScheduleMutationLocked();
    for (size_t clipIndex = 0; clipIndex < clips.size(); ++clipIndex)
    {
        auto &clip = clips[clipIndex];
        if (!clip.alive)
            continue;

        if (clip.isMidi && liveProcessorForClip(clip) != nullptr)
            captureHostedMidiProcessorState(liveProcessorForClip(clip), clip.midiPluginState);

        std::unique_ptr<juce::AudioProcessor> rebuiltPlayer;

        if (clip.generalMidi != nullptr)
        {
            auto player = std::make_unique<mixroom::midi::GeneralMidiClipProcessor>(
                clip.generalMidi, &blockTransportStartSec, &hostSampleRateAtomic,
                &blockIsPlayingAtomic);
            applyClipProcessorState(clip, *player);
            rebuiltPlayer = std::move(player);
        }
        else
        if (clip.preparedMidiAudio != nullptr)
        {
            auto player = std::make_unique<TimelineClipProcessor>(
                clip.preparedMidiAudio, juce::File{}, &blockTransportStartSec,
                &hostSampleRateAtomic, &blockIsPlayingAtomic);
            applyClipProcessorState(clip, *player);
            rebuiltPlayer = std::move(player);
        }
        else if (clip.isMidi)
        {
            juce::String createError;
            auto player = createRowMidiClipProcessor(
                clip.rowId,
                clip.midiInstrumentId,
                clip.midiInstrumentName,
                clip.midiNotes,
                clip.midiParams,
                clip.midiSourceTempoBpm,
                createError);
            if (player == nullptr)
            {
                juceLogToFlutter(
                    ("Skipping clip rebuild for export: unresolved MIDI instrument. " +
                     createError)
                        .toRawUTF8());
                continue;
            }
            if (auto *timelineProcessor =
                    dynamic_cast<TimelineClipProcessorBase *>(player.get()))
            {
                applyClipProcessorState(clip, *timelineProcessor);
            }
            applyHostedMidiProcessorState(player.get(), clip.midiPluginState);
            rebuiltPlayer = std::move(player);
        }
        else
        {
            if (clip.sourceFilePath.isEmpty())
            {
                juceLogToFlutter(
                    "Skipping clip rebuild for export: missing audio source path.");
                continue;
            }

            const juce::File sourceFile(clip.sourceFilePath);
            auto decodedAsset = getOrDecodeClipAudioAsset(sourceFile);
            if (decodedAsset == nullptr)
            {
                juceLogToFlutter(
                    "Skipping clip rebuild for export: could not decode audio source.");
                continue;
            }
            auto player = std::make_unique<TimelineClipProcessor>(
                decodedAsset,
                sourceFile,
                &blockTransportStartSec,
                &hostSampleRateAtomic,
                &blockIsPlayingAtomic);
            applyClipProcessorState(clip, *player);
            rebuiltPlayer = std::move(player);
        }

        if (rebuiltPlayer == nullptr)
            continue;

        removeClipFromRoutedSchedule(clip.rowId, (int)clipIndex);
        auto oldProcessor = std::atomic_exchange_explicit(
            &clip.playerProcessor,
            std::shared_ptr<juce::AudioProcessor>{},
            std::memory_order_acq_rel);
        retireLiveClipProcessorLocked(std::move(oldProcessor));
        closePluginEditorWindowForKey(pluginEditorWindowKeyForClip((int)clipIndex));
        if (clip.playerNode != nullptr)
        {
            closePluginEditorWindowForNode(clip.playerNode->nodeID);
            graph.removeNode(clip.playerNode->nodeID, updateKind);
            clip.playerNode = nullptr;
        }
        auto sharedPlayer =
            std::shared_ptr<juce::AudioProcessor>(std::move(rebuiltPlayer));
        prepareLiveClipProcessor(*sharedPlayer);
        std::atomic_store_explicit(
            &clip.playerProcessor,
            std::move(sharedPlayer),
            std::memory_order_release);
        addClipToRoutedSchedule(clip);
        clip.wired = true;
        clip.lastRowInputNodeUid = 0;
    }
    endRoutedClipScheduleMutationLocked();

    drainRetiredLiveClipProcessorsLocked();
}

void JuceEngine::primeClipProcessorsForOfflineRenderLocked()
{
    for (auto &clip : clips)
    {
        if (!clip.alive || liveProcessorForClip(clip) == nullptr)
            continue;

        if (auto *processor = timelineProcessorForClip(clip))
            processor->primeForOfflineRender();
    }
}

juce::String JuceEngine::exportMix(const juce::File &outFile)
{
    return exportMix(outFile, ExportOptions{});
}

double JuceEngine::getExportProgress() const
{
    const auto value = exportProgressAtomic.load(std::memory_order_relaxed);
    return juce::jlimit(0.0, 1.0, value);
}

juce::String JuceEngine::exportMix(const juce::File &outFile, const ExportOptions &rawOptions)
{
    const auto options = sanitiseExportOptions(rawOptions);
    const bool rowTrial = options.isolatedRowGainId >= 0;
    const bool wholeSong = options.wholeSongMasterAnalysis;
    const bool isolated = rowTrial || wholeSong;
    const bool analysis = options.analysisDurationSeconds > 0.0 || wholeSong;
    if (options.renderBudgetMs < 0 || options.renderBudgetMs > 180000)
        return {};
    if (wholeSong && (rowTrial || !options.preserveRealtimePlayback || options.dryClipRender ||
                      options.bypassMasterProcessing || options.bypassGroupProcessing || options.restrictToAudibleClipIds ||
                      options.timelineStartSeconds != 0.0 || options.analysisDurationSeconds != 0.0 ||
                      options.analysisWithProjectHistory || options.clipSnapshotJson.isEmpty() ||
                      options.format != "wav" || options.wavBitDepth != 16 || options.wavDithering ||
                      options.sampleRate != 48000.0 || options.renderBudgetMs <= 0 ||
                      !std::isfinite(options.isolatedMasterGainUi) ||
                      (options.isolatedMasterGainUi != -1.0 && (options.isolatedMasterGainUi < 0.0 || options.isolatedMasterGainUi > 3.0)) ||
                      isTransportPlaying() || isRecording()))
        return {};
    if (!std::isfinite(options.analysisDurationSeconds) || options.analysisDurationSeconds < 0.0 ||
        options.analysisDurationSeconds > 30.0 || (analysis && !options.preserveRealtimePlayback))
        return {};
    if (options.analysisWithProjectHistory && (!isolated || !analysis ||
            !std::isfinite(options.timelineStartSeconds) ||
            options.timelineStartSeconds + options.analysisDurationSeconds >
                (options.renderBudgetMs > 0 ? 57.0 : 26.0)))
        return {};
    if (rowTrial && (!options.preserveRealtimePlayback || options.bypassMasterProcessing ||
                     options.bypassGroupProcessing || options.dryClipRender ||
                     !analysis || (!options.analysisWithProjectHistory && options.timelineStartSeconds != 0.0) ||
                     !std::isfinite(options.isolatedRowGainUi) || options.isolatedRowGainUi < 0.0 ||
                     options.isolatedRowGainUi > 3.0 || isTransportPlaying() || isRecording()))
        return {};
    if (!isolated)
        scanPluginsIfNeeded();
    if (!analysis)
    {
        exportInProgressAtomic.store(true, std::memory_order_relaxed);
        exportProgressAtomic.store(0.0, std::memory_order_relaxed);
    }

    struct ExportProgressGuard
    {
        ExportProgressGuard(std::atomic<bool> &activeRef, bool shouldReset) : active(activeRef), reset(shouldReset) {}
        ~ExportProgressGuard()
        {
            if (reset)
                active.store(false, std::memory_order_relaxed);
        }
        std::atomic<bool> &active;
        bool reset;
    } exportProgressGuard(exportInProgressAtomic, !analysis);

    const bool hadLiveCallback =
        !options.preserveRealtimePlayback && metronomeCallback != nullptr;
    if (hadLiveCallback)
        deviceManager.removeAudioCallback(metronomeCallback.get());

    struct LiveCallbackRestoreGuard
    {
        JuceEngine &engine;
        bool shouldRestore = false;

        ~LiveCallbackRestoreGuard()
        {
            if (shouldRestore && engine.metronomeCallback != nullptr)
                engine.attachAudioCallbackIfAllowed(engine.metronomeCallback.get());
        }
    } liveCallbackRestoreGuard{*this, hadLiveCallback};
    liveCallbackRestoreGuard.shouldRestore = hadLiveCallback;

    constexpr int offlineRenderBlockSize = 512;
    const double previousFxSeconds = mixroom::fx::getGlobalTransportSeconds();
    const bool previousFxPlaying = mixroom::fx::getGlobalTransportPlaying();
    const double previousTempoBpm = mixroom::fx::getGlobalTempoBpm();
    const auto copyAutomationLane = [](const auto &lane)
    {
        ExportEffectAutomationLane snapshotLane;
        snapshotLane.effectIndex = lane.effectIndex;
        snapshotLane.paramId = lane.paramId;
        snapshotLane.minValue = lane.minValue;
        snapshotLane.maxValue = lane.maxValue;
        snapshotLane.points = lane.points;
        snapshotLane.lastAppliedNormalized = std::numeric_limits<float>::quiet_NaN();
        return snapshotLane;
    };

    ExportProjectSnapshot snapshot;
    std::unordered_map<int, std::vector<ExportEffectAutomationLane>>
        midiAutomationByClipId;
    std::vector<ExportClipSnapshot> exportClipSnapshotsFromDart;
    {
        GraphMutationScope renderLock(deviceManager.getAudioCallbackLock(), graphRenderMutex);

        snapshot.tempoBpm = mixroom::fx::getGlobalTempoBpm();
        snapshot.masterGainUi = masterGainUi;
        snapshot.masterPanUi = masterPanUi;
        snapshot.masterMuted = masterMuted;
        if (!isolated)
            compactMasterFxChain();
        snapshot.masterGainAutomationPoints = masterGainAutomationPoints;
        snapshot.masterPanAutomationPoints = masterPanAutomationPoints;
        snapshot.masterEffectAutomationLanes.clear();
        snapshot.masterEffectAutomationLanes.reserve(masterEffectAutomationLanes.size());
        for (const auto &lane : masterEffectAutomationLanes)
            snapshot.masterEffectAutomationLanes.push_back(copyAutomationLane(lane));
        for (const auto &lane : midiClipPluginAutomationLanes)
            midiAutomationByClipId[lane.effectIndex].push_back(
                copyAutomationLane(lane));
        if (masterEffectChain != nullptr)
        {
            for (int i = 0; i < masterEffectChain->size(); ++i)
            {
                const auto nodeId = masterEffectChain->getReference(i);
                auto node = graph.getNodeForId(nodeId);
                if (node == nullptr)
                {
                    if (isolated)
                        return {};
                    continue;
                }

                const auto pluginId =
                    (i >= 0 && i < masterEffectIds.size())
                        ? masterEffectIds[i]
                        : (node->getProcessor() != nullptr ? node->getProcessor()->getName() : juce::String{});
                if (isolated && !isBuiltInEffectIdentifier(pluginId))
                    return {};
                snapshot.masterEffects.push_back(captureEffectSnapshot(pluginId, node));
            }
        }

        snapshot.rows.reserve(rows.size());
        for (int rowIndex = 0; rowIndex < (int)rows.size(); ++rowIndex)
        {
            if (!isolated)
                compactRowFxChain(rowIndex);
            const auto &rowState = rows[(size_t)rowIndex];

            ExportRowSnapshot rowSnapshot;
            rowSnapshot.rowId = rowState.rowId;
            rowSnapshot.gainUi = rowState.gainUi;
            rowSnapshot.panUi = rowState.panUi;
            rowSnapshot.muted = rowState.muted;
            rowSnapshot.automationPoints = rowState.automationPoints;
            rowSnapshot.gainAutomationPoints = rowState.gainAutomationPoints;
            rowSnapshot.panAutomationPoints = rowState.panAutomationPoints;
            rowSnapshot.effectAutomationLanes.clear();
            rowSnapshot.effectAutomationLanes.reserve(rowState.effectAutomationLanes.size());
            for (const auto &lane : rowState.effectAutomationLanes)
                rowSnapshot.effectAutomationLanes.push_back(copyAutomationLane(lane));

            for (int fxIndex = 0; fxIndex < rowState.fxChain.size(); ++fxIndex)
            {
                const auto nodeId = rowState.fxChain.getReference(fxIndex);
                auto node = graph.getNodeForId(nodeId);
                if (node == nullptr)
                {
                    if (isolated)
                        return {};
                    continue;
                }

                const auto pluginId =
                    (fxIndex >= 0 && fxIndex < rowState.fxIds.size())
                        ? rowState.fxIds[fxIndex]
                        : (node->getProcessor() != nullptr ? node->getProcessor()->getName() : juce::String{});
                if (isolated && !isBuiltInEffectIdentifier(pluginId))
                    return {};
                rowSnapshot.effects.push_back(captureEffectSnapshot(pluginId, node));
            }

            snapshot.rows.push_back(std::move(rowSnapshot));
        }

        snapshot.groups.reserve(trackGroups.size());
        for (auto &groupState : trackGroups)
        {
            if (!isolated)
                compactTrackGroupFxChain(groupState);

            ExportGroupSnapshot groupSnapshot;
            groupSnapshot.id = groupState.id;
            groupSnapshot.rowIds = groupState.rowIds;
            groupSnapshot.gainUi = groupState.gainUi;
            groupSnapshot.panUi = groupState.panUi;
            groupSnapshot.muted = groupState.muted;

            for (int fxIndex = 0; fxIndex < groupState.fxChain.size(); ++fxIndex)
            {
                const auto nodeId = groupState.fxChain.getReference(fxIndex);
                auto node = graph.getNodeForId(nodeId);
                if (node == nullptr)
                {
                    if (isolated)
                        return {};
                    continue;
                }

                const auto pluginId =
                    (fxIndex >= 0 && fxIndex < groupState.fxIds.size())
                        ? groupState.fxIds[fxIndex]
                        : (node->getProcessor() != nullptr ? node->getProcessor()->getName() : juce::String{});
                if (isolated && !isBuiltInEffectIdentifier(pluginId))
                    return {};
                groupSnapshot.effects.push_back(captureEffectSnapshot(pluginId, node));
            }

            snapshot.groups.push_back(std::move(groupSnapshot));
        }

        snapshot.clips.reserve(clips.size());
        for (auto &clip : clips)
        {
            if (!clip.alive)
                continue;

            if (isolated && ((clip.isMidi && !isBuiltInMidiInstrumentIdentifier(clip.midiInstrumentId)) ||
                             (!clip.isMidi && !juce::File(clip.sourceFilePath).existsAsFile())))
                return {};
            if (!isolated && clip.isMidi && liveProcessorForClip(clip) != nullptr)
                captureHostedMidiProcessorState(liveProcessorForClip(clip), clip.midiPluginState);

            ExportClipSnapshot clipSnapshot;
            clipSnapshot.alive = clip.alive;
            clipSnapshot.isMidi = clip.isMidi;
            clipSnapshot.muted = clip.muted;
            clipSnapshot.clipId = clip.clipId;
            clipSnapshot.rowId = clip.rowId;
            clipSnapshot.startSec = clip.startSec;
            clipSnapshot.lengthSec = clip.lengthSec;
            clipSnapshot.inFileOffsetSec = clip.inFileOffsetSec;
            clipSnapshot.pitchSemitones = clip.pitchSemitones;
            clipSnapshot.reversed = clip.reversed;
            clipSnapshot.tempoRatio = clip.tempoRatio;
            clipSnapshot.preservePitch = clip.preservePitch;
            clipSnapshot.gainUi = clip.gainUi;
            clipSnapshot.extraGainLinear = clip.extraGainLinear;
            clipSnapshot.panNormalized = clip.panNormalized;
            clipSnapshot.fadeInSec = clip.fadeInSec;
            clipSnapshot.fadeOutSec = clip.fadeOutSec;
            clipSnapshot.fadeCurve = clip.fadeCurve;
            clipSnapshot.sourceFilePath = clip.sourceFilePath;
            clipSnapshot.preparedMidiAudio = clip.preparedMidiAudio;
            clipSnapshot.generalMidi = clip.generalMidi;
            clipSnapshot.midiInstrumentId = clip.midiInstrumentId;
            clipSnapshot.midiInstrumentName = clip.midiInstrumentName;
            clipSnapshot.midiNotes = clip.midiNotes;
            clipSnapshot.midiParams = clip.midiParams;
            clipSnapshot.midiSourceTempoBpm = clip.midiSourceTempoBpm;
            clipSnapshot.midiPluginState = clip.midiPluginState;
            clipSnapshot.midiPluginAutomationLanes =
                midiAutomationByClipId[clip.clipId];
            snapshot.clips.push_back(std::move(clipSnapshot));
        }
    }

    if (wholeSong)
    {
        if (!snapshot.masterGainAutomationPoints.empty())
            return {};
        if (options.isolatedMasterGainUi >= 0.0)
            snapshot.masterGainUi = static_cast<float>(options.isolatedMasterGainUi);
    }
    if (rowTrial)
    {
        auto row = std::find_if(snapshot.rows.begin(), snapshot.rows.end(), [&](const auto &item)
                                { return item.rowId == options.isolatedRowGainId; });
        if (row == snapshot.rows.end())
            return {};
        row->gainUi = static_cast<float>(options.isolatedRowGainUi);
    }

    juce::String clipSnapshotError;
    if (!parseExportClipSnapshotJson(
            options.clipSnapshotJson,
            exportClipSnapshotsFromDart,
            clipSnapshotError))
    {
        if (clipSnapshotError.isNotEmpty())
            juceLogToFlutter(clipSnapshotError.toRawUTF8());
        return {};
    }
    if (!mergeExportClipSnapshotsIntoProject(
            snapshot.clips,
            std::move(exportClipSnapshotsFromDart),
            clipSnapshotError))
    {
        if (clipSnapshotError.isNotEmpty())
            juceLogToFlutter(clipSnapshotError.toRawUTF8());
        return {};
    }
    for (auto &clip : snapshot.clips)
        clip.midiPluginAutomationLanes =
            midiAutomationByClipId[clip.clipId];

    if (options.restrictToAudibleClipIds)
    {
        for (auto &clip : snapshot.clips)
            clip.muted = clip.muted || !options.audibleClipIds.contains(clip.clipId);
    }

    if (options.timelineStartSeconds > 0.0 && !options.analysisWithProjectHistory)
    {
        for (auto &clip : snapshot.clips)
            clip.startSec -= options.timelineStartSeconds;
    }

    if (options.dryClipRender)
        applyDryClipRenderOptions(snapshot);
    else
    {
        if (options.bypassGroupProcessing)
            snapshot.groups.clear();
        if (options.bypassMasterProcessing)
            applyBypassMasterProcessingOptions(snapshot);
    }

    const auto contentDuration = getSnapshotEndTimeSeconds(snapshot);
    if (wholeSong && (!std::isfinite(contentDuration) || contentDuration <= 0.0 || contentDuration > 120.001))
        return {};
    mixroom::fx::ScopedOfflineTransport transport(analysis);
    mixroom::fx::setGlobalTempoBpm(snapshot.tempoBpm);
    const auto result = renderOfflineSnapshotToFile(
        snapshot,
        outFile,
        options,
        offlineRenderBlockSize,
        contentDuration,
        formatManager,
        pluginFormatManager,
        pluginList,
        [this, analysis](double progress)
        {
            if (!analysis)
                exportProgressAtomic.store(juce::jlimit(0.0, 1.0, progress), std::memory_order_relaxed);
        });

    mixroom::fx::setGlobalTempoBpm(previousTempoBpm);
    mixroom::fx::setGlobalTransportSeconds(previousFxSeconds);
    mixroom::fx::setGlobalTransportPlaying(previousFxPlaying);
    if (!analysis)
        exportProgressAtomic.store(result.isNotEmpty() ? 1.0 : 0.0, std::memory_order_relaxed);
    return result;
}

// (Your exportTrack implementation – unchanged)
juce::String JuceEngine::exportTrack(int trackIndex, const juce::File &outFile)
{
    return exportTrack(trackIndex, outFile, ExportOptions{});
}

juce::String JuceEngine::exportTrack(int trackIndex,
                                     const juce::File &outFile,
                                     const ExportOptions &rawOptions)
{
    const auto options = sanitiseExportOptions(rawOptions);
    exportInProgressAtomic.store(true, std::memory_order_relaxed);
    exportProgressAtomic.store(0.0, std::memory_order_relaxed);

    struct ExportProgressGuard
    {
        explicit ExportProgressGuard(std::atomic<bool> &activeRef) : active(activeRef) {}
        ~ExportProgressGuard()
        {
            active.store(false, std::memory_order_relaxed);
        }
        std::atomic<bool> &active;
    } exportProgressGuard(exportInProgressAtomic);

    const bool hadLiveCallback = (metronomeCallback != nullptr);
    if (hadLiveCallback)
        deviceManager.removeAudioCallback(metronomeCallback.get());

    struct LiveCallbackRestoreGuard
    {
        JuceEngine &engine;
        bool shouldRestore = false;

        ~LiveCallbackRestoreGuard()
        {
            if (shouldRestore && engine.metronomeCallback != nullptr)
                engine.attachAudioCallbackIfAllowed(engine.metronomeCallback.get());
        }
    } liveCallbackRestoreGuard{*this, hadLiveCallback};
    liveCallbackRestoreGuard.shouldRestore = hadLiveCallback;

    constexpr int offlineRenderBlockSize = 512;
    const double previousFxSeconds = mixroom::fx::getGlobalTransportSeconds();
    const bool previousFxPlaying = mixroom::fx::getGlobalTransportPlaying();
    const double previousTempoBpm = mixroom::fx::getGlobalTempoBpm();
    const auto copyAutomationLane = [](const auto &lane)
    {
        ExportEffectAutomationLane snapshotLane;
        snapshotLane.effectIndex = lane.effectIndex;
        snapshotLane.paramId = lane.paramId;
        snapshotLane.minValue = lane.minValue;
        snapshotLane.maxValue = lane.maxValue;
        snapshotLane.points = lane.points;
        snapshotLane.lastAppliedNormalized = std::numeric_limits<float>::quiet_NaN();
        return snapshotLane;
    };

    ExportProjectSnapshot snapshot;
    double targetLengthSeconds = 0.0;
    bool foundTargetClip = false;
    {
        GraphMutationScope renderLock(deviceManager.getAudioCallbackLock(), graphRenderMutex);

        snapshot.tempoBpm = mixroom::fx::getGlobalTempoBpm();
        snapshot.masterGainUi = masterGainUi;
        snapshot.masterPanUi = masterPanUi;
        snapshot.masterMuted = masterMuted;
        compactMasterFxChain();
        snapshot.masterGainAutomationPoints = masterGainAutomationPoints;
        snapshot.masterPanAutomationPoints = masterPanAutomationPoints;
        snapshot.masterEffectAutomationLanes.clear();
        snapshot.masterEffectAutomationLanes.reserve(masterEffectAutomationLanes.size());
        for (const auto &lane : masterEffectAutomationLanes)
            snapshot.masterEffectAutomationLanes.push_back(copyAutomationLane(lane));
        if (masterEffectChain != nullptr)
        {
            for (int i = 0; i < masterEffectChain->size(); ++i)
            {
                const auto nodeId = masterEffectChain->getReference(i);
                auto node = graph.getNodeForId(nodeId);
                if (node == nullptr)
                    continue;

                const auto pluginId =
                    (i >= 0 && i < masterEffectIds.size())
                        ? masterEffectIds[i]
                        : (node->getProcessor() != nullptr ? node->getProcessor()->getName() : juce::String{});
                snapshot.masterEffects.push_back(captureEffectSnapshot(pluginId, node));
            }
        }

        snapshot.rows.reserve(rows.size());
        for (int rowIndex = 0; rowIndex < (int)rows.size(); ++rowIndex)
        {
            compactRowFxChain(rowIndex);
            const auto &rowState = rows[(size_t)rowIndex];

            ExportRowSnapshot rowSnapshot;
            rowSnapshot.rowId = rowState.rowId;
            rowSnapshot.gainUi = rowState.gainUi;
            rowSnapshot.panUi = rowState.panUi;
            rowSnapshot.muted = rowState.muted;
            rowSnapshot.automationPoints = rowState.automationPoints;
            rowSnapshot.gainAutomationPoints = rowState.gainAutomationPoints;
            rowSnapshot.panAutomationPoints = rowState.panAutomationPoints;
            rowSnapshot.effectAutomationLanes.clear();
            rowSnapshot.effectAutomationLanes.reserve(rowState.effectAutomationLanes.size());
            for (const auto &lane : rowState.effectAutomationLanes)
                rowSnapshot.effectAutomationLanes.push_back(copyAutomationLane(lane));

            for (int fxIndex = 0; fxIndex < rowState.fxChain.size(); ++fxIndex)
            {
                const auto nodeId = rowState.fxChain.getReference(fxIndex);
                auto node = graph.getNodeForId(nodeId);
                if (node == nullptr)
                    continue;

                const auto pluginId =
                    (fxIndex >= 0 && fxIndex < rowState.fxIds.size())
                        ? rowState.fxIds[fxIndex]
                        : (node->getProcessor() != nullptr ? node->getProcessor()->getName() : juce::String{});
                rowSnapshot.effects.push_back(captureEffectSnapshot(pluginId, node));
            }

            snapshot.rows.push_back(std::move(rowSnapshot));
        }

        snapshot.groups.reserve(trackGroups.size());
        for (auto &groupState : trackGroups)
        {
            compactTrackGroupFxChain(groupState);

            ExportGroupSnapshot groupSnapshot;
            groupSnapshot.id = groupState.id;
            groupSnapshot.rowIds = groupState.rowIds;
            groupSnapshot.gainUi = groupState.gainUi;
            groupSnapshot.panUi = groupState.panUi;
            groupSnapshot.muted = groupState.muted;

            for (int fxIndex = 0; fxIndex < groupState.fxChain.size(); ++fxIndex)
            {
                const auto nodeId = groupState.fxChain.getReference(fxIndex);
                auto node = graph.getNodeForId(nodeId);
                if (node == nullptr)
                    continue;

                const auto pluginId =
                    (fxIndex >= 0 && fxIndex < groupState.fxIds.size())
                        ? groupState.fxIds[fxIndex]
                        : (node->getProcessor() != nullptr ? node->getProcessor()->getName() : juce::String{});
                groupSnapshot.effects.push_back(captureEffectSnapshot(pluginId, node));
            }

            snapshot.groups.push_back(std::move(groupSnapshot));
        }

        snapshot.clips.reserve(clips.size());
        for (auto &clip : clips)
        {
            if (!clip.alive)
                continue;

            if (clip.isMidi && liveProcessorForClip(clip) != nullptr)
                captureHostedMidiProcessorState(liveProcessorForClip(clip), clip.midiPluginState);

            ExportClipSnapshot clipSnapshot;
            clipSnapshot.alive = clip.alive;
            clipSnapshot.isMidi = clip.isMidi;
            clipSnapshot.muted = (clip.clipId == trackIndex) ? clip.muted : true;
            clipSnapshot.clipId = clip.clipId;
            clipSnapshot.rowId = clip.rowId;
            clipSnapshot.startSec = (clip.clipId == trackIndex) ? 0.0 : clip.startSec;
            clipSnapshot.lengthSec = clip.lengthSec;
            clipSnapshot.inFileOffsetSec = clip.inFileOffsetSec;
            clipSnapshot.pitchSemitones = clip.pitchSemitones;
            clipSnapshot.reversed = clip.reversed;
            clipSnapshot.tempoRatio = clip.tempoRatio;
            clipSnapshot.preservePitch = clip.preservePitch;
            clipSnapshot.gainUi = clip.gainUi;
            clipSnapshot.extraGainLinear = clip.extraGainLinear;
            clipSnapshot.panNormalized = clip.panNormalized;
            clipSnapshot.fadeInSec = clip.fadeInSec;
            clipSnapshot.fadeOutSec = clip.fadeOutSec;
            clipSnapshot.fadeCurve = clip.fadeCurve;
            clipSnapshot.sourceFilePath = clip.sourceFilePath;
            clipSnapshot.preparedMidiAudio = clip.preparedMidiAudio;
            clipSnapshot.generalMidi = clip.generalMidi;
            clipSnapshot.midiInstrumentId = clip.midiInstrumentId;
            clipSnapshot.midiInstrumentName = clip.midiInstrumentName;
            clipSnapshot.midiNotes = clip.midiNotes;
            clipSnapshot.midiParams = clip.midiParams;
            clipSnapshot.midiSourceTempoBpm = clip.midiSourceTempoBpm;
            clipSnapshot.midiPluginState = clip.midiPluginState;

            if (clip.clipId == trackIndex)
            {
                for (const auto &lane : midiClipPluginAutomationLanes)
                    if (lane.effectIndex == clip.clipId)
                        clipSnapshot.midiPluginAutomationLanes.push_back(
                            copyAutomationLane(lane));
                targetLengthSeconds = clip.lengthSec;
                foundTargetClip = true;
            }

            snapshot.clips.push_back(std::move(clipSnapshot));
        }
    }

    if (!foundTargetClip)
        return {};

    mixroom::fx::setGlobalTempoBpm(snapshot.tempoBpm);
    const auto result = renderOfflineSnapshotToFile(
        snapshot,
        outFile,
        options,
        offlineRenderBlockSize,
        targetLengthSeconds,
        formatManager,
        pluginFormatManager,
        pluginList,
        [this](double progress)
        {
            exportProgressAtomic.store(
                juce::jlimit(0.0, 1.0, progress),
                std::memory_order_relaxed);
        });

    mixroom::fx::setGlobalTempoBpm(previousTempoBpm);
    mixroom::fx::setGlobalTransportSeconds(previousFxSeconds);
    mixroom::fx::setGlobalTransportPlaying(previousFxPlaying);
    exportProgressAtomic.store(
        result.isNotEmpty() ? 1.0 : 0.0,
        std::memory_order_relaxed);
    return result;
}

// ============================================================
// Transport
// ============================================================
bool JuceEngine::play()
{
    {
        GraphMutationScope renderLock(deviceManager.getAudioCallbackLock(), graphRenderMutex);
        ensureMasterOutputRouting();
    }

    auto *dev = deviceManager.getCurrentAudioDevice();
    const bool missingOutputRoute =
        (dev == nullptr) || (dev->getActiveOutputChannels().countNumberOfSetBits() <= 0);
    if (isV2PlaybackSession())
    {
        const int activeInputChannels =
            dev != nullptr ? dev->getActiveInputChannels().countNumberOfSetBits() : 0;
        const int desiredInputChannels =
            desiredInputOpenChannels.load(std::memory_order_relaxed);
        const bool verifiedPreparedInputShape =
            desiredInputChannels > 0 &&
            activeInputChannels == desiredInputChannels;
        const bool verifiedOwnedInputActive =
            verifiedPreparedInputShape &&
            (wavCapture.isActive() || hasRetainedRecordingInput() || shouldRouteLiveInputToGraphV2());
        const bool invalidV2Route = v2PlaybackCallbackDetached ||
            missingOutputRoute ||
            (activeInputChannels != 0 && !verifiedOwnedInputActive);
        if (invalidV2Route)
        {
            pause();
            juceLogToFlutter("V2 play blocked while output route is unavailable");
            return false;
        }
    }
    else if (missingOutputRoute)
    {
        if (applyPreferredAudioDeviceSetup(0, true, "play-recover-output"))
            logCurrentAudioDeviceState("play:recovered-output-route");
        else
        {
            juceLogToFlutter("play: output route still invalid after recover attempt");
            requestAudioDeviceRefreshAsync("play-recover-output");
            return false;
        }
    }

    isPlayingAtomic.store(true, std::memory_order_relaxed);
    mixroom::fx::setGlobalTransportPlaying(true);

    if (metronomeCallback)
        metronomeCallback->setIsPlaying(true);
    return true;
}

void JuceEngine::pause()
{
    isPlayingAtomic.store(false, std::memory_order_relaxed);
    mixroom::fx::setGlobalTransportPlaying(false);
    requestLiveMidiPanicForAll(LiveMidiPanicMode::full);

    if (metronomeCallback)
        metronomeCallback->setIsPlaying(false);
}

void JuceEngine::seek(int trackIndex, double positionSeconds)
{
    if (!clips.empty() && trackIndex >= 0 && trackIndex < (int)clips.size())
    {
        const auto &c = clips[(size_t)trackIndex];
        if (c.alive)
        {
            // Backward-compat for legacy per-clip seek calls:
            // convert clip-local playhead to global transport.
            const double clipLocal = juce::jmax(0.0, positionSeconds - c.inFileOffsetSec);
            setTransportSeconds(c.startSec + clipLocal);
            return;
        }
    }

    setTransportSeconds(positionSeconds);
}

void JuceEngine::setTransportSeconds(double t)
{
    const double clamped = juce::jmax(0.0, t);
    transportSec.store(clamped, std::memory_order_relaxed);
    mixroom::fx::setGlobalTransportSeconds(clamped);

    if (metronomeCallback)
        metronomeCallback->setTransportMs(clamped * 1000.0);
}

double JuceEngine::getTransportSeconds() const
{
    return transportSec.load(std::memory_order_relaxed);
}

// ============================================================
// Clip bypass
// ============================================================
void JuceEngine::bypassTrack(int trackIndex, bool shouldBypass)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || trackIndex < 0 || trackIndex >= (int)clips.size())
        return;

    auto &c = clips[(size_t)trackIndex];
    if (!c.alive || liveProcessorForClip(c) == nullptr)
        return;

    c.muted = shouldBypass;
    if (auto *p = timelineProcessorForClip(c))
        p->setMuted(shouldBypass);
}

// ============================================================
// Plugin bypass helpers (clip-level)
// ============================================================
void JuceEngine::bypassPlugin(int trackIndex, int effectIndex, bool shouldBypass)
{
    juce::ignoreUnused(trackIndex, effectIndex, shouldBypass);
    juceLogToFlutter("Clip-level FX disabled (bypassPlugin ignored)");
}

bool JuceEngine::getPluginBypassState(int trackIndex, int effectIndex)
{
    juce::ignoreUnused(trackIndex, effectIndex);
    return false;
}

// ============================================================
// Plugin discovery
// ============================================================
void JuceEngine::scanPluginsIfNeeded()
{
    if (pluginsScanned)
        return;

    pluginScanFailures.clear();

#if JUCE_MAC && !JUCE_IOS
    // Desktop discovery is cache-first. Loading a project, opening the manager,
    // or exporting must never turn into an implicit validation of every AU/VST3
    // installed on the machine. The explicit rescan path below owns that work.
    restoreCachedPluginList();
    pluginsScanned = true;
    return;
#else
    performPluginScan();
#endif
}

bool JuceEngine::restoreCachedPluginList()
{
    const auto cacheFile = hostedPluginListCacheFile();
    if (!cacheFile.existsAsFile())
        return false;

    auto xml = juce::XmlDocument::parse(cacheFile);
    if (xml == nullptr || !xml->hasTagName("KNOWNPLUGINS"))
    {
        juceLogToFlutter("Ignoring invalid desktop plugin cache");
        return false;
    }

    pluginList.recreateFromXml(*xml);
    const auto restoredCount = pluginList.getTypes().size();
    const auto hadPluginEntries = xml->getChildByName("PLUGIN") != nullptr;
    if (restoredCount == 0 && hadPluginEntries)
    {
        juceLogToFlutter("Ignoring unreadable desktop plugin cache");
        return false;
    }

    juceLogToFlutter(
        ("Restored " + juce::String(restoredCount) +
         " plugins from desktop cache")
            .toRawUTF8());
    if (xml->getIntAttribute("mixroomCacheVersion", 0) != kPluginCacheVersion)
        persistPluginListCache();
    return true;
}

void JuceEngine::persistPluginListCache() const
{
#if JUCE_MAC && !JUCE_IOS
    const auto cacheFile = hostedPluginListCacheFile();
    const auto cacheDirectory = cacheFile.getParentDirectory();
    if (!cacheDirectory.createDirectory() && !cacheDirectory.isDirectory())
    {
        juceLogToFlutter("Unable to create desktop plugin cache directory");
        return;
    }

    auto xml = pluginList.createXml();
    if (xml == nullptr)
        return;

    xml->setAttribute("mixroomCacheVersion", kPluginCacheVersion);
    const auto temporaryFile = cacheDirectory.getNonexistentChildFile(
        "known-plugins-v1", ".tmp", false);
    if (!xml->writeTo(temporaryFile) || !temporaryFile.replaceFileIn(cacheFile))
    {
        temporaryFile.deleteFile();
        juceLogToFlutter("Unable to persist desktop plugin cache");
    }
#endif
}

void JuceEngine::performPluginScan(bool reuseUnchangedPlugins)
{
    pluginsScanned = true;
    pluginScanFailures.clear();

#if JUCE_MAC && !JUCE_IOS
    int scannedCandidateCount = 0;
#endif

    auto appBundleRoot = juce::File::getSpecialLocation(juce::File::hostApplicationPath).getParentDirectory();

    for (int i = 0; i < pluginFormatManager.getNumFormats(); ++i)
    {
        auto *format = pluginFormatManager.getFormat(i);
        if (format == nullptr)
            continue;

        FileSearchPath searchPath;

        const auto formatName = format->getName();
        if (formatName == "AudioUnit")
        {
            juceLogToFlutter("Scanning AUv3 (AudioUnitPluginFormat) from registry");
            searchPath = FileSearchPath(); // required for AUv3
        }
        else
        {
#if JUCE_MAC
            if (formatName == "VST3")
            {
                searchPath = FileSearchPath();
                searchPath.add(juce::File("/Library/Audio/Plug-Ins/VST3"), -1);
                searchPath.add(
                    juce::File::getSpecialLocation(juce::File::userHomeDirectory)
                        .getChildFile("Library/Audio/Plug-Ins/VST3"),
                    -1);
                for (const auto &extraPath : additionalPluginSearchPaths)
                {
                    const auto trimmed = extraPath.trim();
                    if (trimmed.isEmpty())
                        continue;
                    searchPath.add(juce::File(trimmed), -1);
                }
                juceLogToFlutter("Scanning VST3 from macOS default plug-in paths");
            }
            else
            {
                juceLogToFlutter(
                    ("Scanning format " + formatName + " from " +
                     appBundleRoot.getFullPathName())
                        .toRawUTF8());
                searchPath = FileSearchPath(appBundleRoot.getFullPathName());
            }
#elif JUCE_WINDOWS
            if (formatName == "VST3")
            {
                searchPath = FileSearchPath();
                const auto commonProgramFiles = juce::SystemStats::getEnvironmentVariable(
                    "CommonProgramFiles", {});
                const auto commonProgramFilesX86 = juce::SystemStats::getEnvironmentVariable(
                    "CommonProgramFiles(x86)", {});
                const auto localAppData = juce::SystemStats::getEnvironmentVariable(
                    "LOCALAPPDATA", {});

                if (commonProgramFiles.isNotEmpty())
                    searchPath.add(juce::File(commonProgramFiles).getChildFile("VST3"), -1);
                if (commonProgramFilesX86.isNotEmpty())
                    searchPath.add(juce::File(commonProgramFilesX86).getChildFile("VST3"), -1);
                if (localAppData.isNotEmpty())
                {
                    searchPath.add(
                        juce::File(localAppData)
                            .getChildFile("Programs")
                            .getChildFile("Common")
                            .getChildFile("VST3"),
                        -1);
                }
                for (const auto &extraPath : additionalPluginSearchPaths)
                {
                    const auto trimmed = extraPath.trim();
                    if (trimmed.isEmpty())
                        continue;
                    searchPath.add(juce::File(trimmed), -1);
                }
                juceLogToFlutter("Scanning VST3 from Windows default plug-in paths");
            }
            else
            {
                juceLogToFlutter(
                    ("Scanning format " + formatName + " from " +
                     appBundleRoot.getFullPathName())
                        .toRawUTF8());
                searchPath = FileSearchPath(appBundleRoot.getFullPathName());
            }
#else
            juceLogToFlutter(("Scanning format " + formatName + " from " + appBundleRoot.getFullPathName()).toRawUTF8());
            searchPath = FileSearchPath(appBundleRoot.getFullPathName());
#endif
        }

#if JUCE_MAC && !JUCE_IOS
        auto candidates = format->searchPathsForPlugins(searchPath, true, false);
        if (formatName == "VST3")
            candidates = filterMacVST3CandidatesForCurrentArchitecture(
                candidates, pluginScanFailures);

        candidates.removeDuplicates(false);
        juce::StringArray candidatesToValidate;
        for (const auto &candidate : candidates)
            if (!reuseUnchangedPlugins || !pluginList.isListingUpToDate(candidate, *format))
                candidatesToValidate.add(candidate);

        PluginScanProcessQueue scans(
            juce::File::getSpecialLocation(juce::File::currentExecutableFile).getFullPathName(),
            formatName, candidatesToValidate, pluginScanCancellationRequested);

        for (const auto &candidate : candidates)
        {
            if (pluginScanCancellationRequested.load(std::memory_order_relaxed))
                break;

            auto sendProgress = [&](const juce::String &phase,
                                    const juce::PluginDescription *description)
            {
                auto *payload = new juce::DynamicObject();
                payload->setProperty("event", "pluginScanProgress");
                payload->setProperty("phase", phase);
                auto displayName = description != nullptr
                                       ? description->name.trim()
                                       : juce::String();
                if (displayName.isEmpty())
                {
                    for (const auto &known : pluginList.getTypes())
                    {
                        if (known.fileOrIdentifier == candidate)
                        {
                            displayName = known.name.trim();
                            break;
                        }
                    }
                }
                if (displayName.isEmpty())
                    displayName = juce::File(candidate).getFileNameWithoutExtension();
                if (formatName == "AudioUnit" &&
                    (displayName.isEmpty() || displayName.containsChar(',')))
                    displayName = "Discovering Audio Unit";
                if (displayName.isEmpty())
                    displayName = candidate;
                payload->setProperty("currentPlugin", displayName);
                payload->setProperty("scannedCount", scannedCandidateCount);
                const auto readableFormat = formatName == "AudioUnit"
                                                ? juce::String("AU")
                                                : formatName;
                payload->setProperty("format", readableFormat);
                if (description != nullptr)
                {
                    auto *plugin = new juce::DynamicObject();
                    plugin->setProperty("id", description->fileOrIdentifier);
                    plugin->setProperty("name", description->name);
                    plugin->setProperty("format", description->pluginFormatName);
                    plugin->setProperty("manufacturer", description->manufacturerName);
                    plugin->setProperty("category", description->category);
                    plugin->setProperty("isInstrument", description->isInstrument);
                    payload->setProperty("plugin", juce::var(plugin));
                }
                const auto json = juce::JSON::toString(juce::var(payload), true);
                mixroomPluginScanProgress(json.toRawUTF8());
            };

            sendProgress("scanning", nullptr);

            if (!candidatesToValidate.contains(candidate))
            {
                ++scannedCandidateCount;
                for (const auto &known : pluginList.getTypes())
                    if (known.fileOrIdentifier == candidate)
                        sendProgress("scanned", &known);
                continue;
            }

            juceLogToFlutter(
                ("Validating plugin in isolated process: " + candidate).toRawUTF8());
            juce::Array<juce::PluginDescription> descriptions;
            juce::String failure;
            auto scan = scans.next();
            if (scan == nullptr)
                break;
            jassert(scan->candidate == candidate);
            const auto succeeded = readPluginScanResult(*scan, descriptions, failure);

            if (pluginScanCancellationRequested.load(std::memory_order_relaxed))
                break;

            const auto previousTypes = pluginList.getTypes();
            for (const auto &type : previousTypes)
                if (type.fileOrIdentifier == candidate)
                    pluginList.removeType(type);

            if (succeeded)
            {
                pluginList.removeFromBlacklist(candidate);
                ++scannedCandidateCount;
                for (const auto &description : descriptions)
                {
                    pluginList.addType(description);
                    sendProgress("scanned", &description);
                }
                if (descriptions.isEmpty())
                {
                    sendProgress("scanned", nullptr);
                }
            }
            else
            {
                pluginList.addToBlacklist(candidate);
                pluginScanFailures.add(failure);
                juceLogToFlutter(failure.toRawUTF8());
                ++scannedCandidateCount;
                sendProgress("failed", nullptr);
            }

        }

#else
        PluginDirectoryScanner scanner(pluginList, *format, searchPath, true, File());
        String err;
        while (scanner.scanNextFile(reuseUnchangedPlugins, err))
        {
            if (err.isNotEmpty())
            {
                pluginScanFailures.add(err);
                err.clear();
            }
        }
#endif
    }

    const auto scanCancelled =
        pluginScanCancellationRequested.load(std::memory_order_relaxed);
    if (scanCancelled)
    {
#if JUCE_MAC && !JUCE_IOS
        if (!restoreCachedPluginList())
            pluginList.clear();
#endif
        return;
    }

    if (reuseUnchangedPlugins)
    {
        const auto cachedTypes = pluginList.getTypes();
        for (const auto &type : cachedTypes)
        {
            for (int i = 0; i < pluginFormatManager.getNumFormats(); ++i)
            {
                auto *format = pluginFormatManager.getFormat(i);
                if (format != nullptr && format->getName() == type.pluginFormatName)
                {
                    if (!format->doesPluginStillExist(type))
                        pluginList.removeType(type);
                    break;
                }
            }
        }
    }

    for (const auto &type : pluginList.getTypes())
        juceLogToFlutter(("Discovered plugin: " + type.name).toRawUTF8());

    persistPluginListCache();
}

#if JUCE_MAC && !JUCE_IOS
extern "C" int MixroomPluginScanChildMain(const char *formatNameRaw,
                                           const char *pluginIdentifierRaw,
                                           const char *outputPathRaw)
{
    if (formatNameRaw == nullptr ||
        pluginIdentifierRaw == nullptr ||
        outputPathRaw == nullptr)
        return 64;

    try
    {
        juce::ScopedJuceInitialiser_GUI juceInitialiser;
        juce::AudioPluginFormatManager formatManager;
        formatManager.addDefaultFormats();

        const juce::String formatName = juce::String::fromUTF8(formatNameRaw);
        juce::AudioPluginFormat *selectedFormat = nullptr;
        for (int i = 0; i < formatManager.getNumFormats(); ++i)
        {
            auto *format = formatManager.getFormat(i);
            if (format != nullptr && format->getName() == formatName)
            {
                selectedFormat = format;
                break;
            }
        }
        if (selectedFormat == nullptr)
            return 65;

        juce::KnownPluginList isolatedList;
        juce::OwnedArray<juce::PluginDescription> descriptions;
        isolatedList.scanAndAddFile(
            juce::String::fromUTF8(pluginIdentifierRaw),
            false,
            descriptions,
            *selectedFormat);
        if (descriptions.isEmpty())
            return 66;

        auto xml = isolatedList.createXml();
        if (xml == nullptr ||
            !xml->writeTo(juce::File(juce::String::fromUTF8(outputPathRaw))))
            return 73;
        return 0;
    }
    catch (...)
    {
        return 70;
    }
}
#endif

void JuceEngine::setAdditionalPluginSearchPaths(const juce::StringArray &paths)
{
    juce::StringArray normalized;
    for (const auto &path : paths)
    {
        const auto trimmed = path.trim();
        if (trimmed.isEmpty())
            continue;
        normalized.addIfNotAlreadyThere(trimmed);
    }
    if (normalized == additionalPluginSearchPaths)
        return;

    additionalPluginSearchPaths = normalized;
#if !(JUCE_MAC && !JUCE_IOS)
    pluginList.clear();
    pluginScanFailures.clear();
    pluginsScanned = false;
#endif
}

juce::Array<juce::PluginDescription> JuceEngine::getKnownPlugins()
{
    juceLogToFlutter("JuceEngine::getKnownPlugins()");
    scanPluginsIfNeeded();

    auto types = pluginList.getTypes();
    juceLogToFlutter((" found " + juce::String(types.size()) + " plugins").toRawUTF8());
    for (auto &pd : types)
        juceLogToFlutter(("     " + pd.name).toRawUTF8());

    return types;
}

juce::Array<juce::PluginDescription> JuceEngine::rescanPlugins(const juce::StringArray &paths)
{
    pluginScanCancellationRequested.store(false, std::memory_order_relaxed);
    setAdditionalPluginSearchPaths(paths);
#if JUCE_MAC && !JUCE_IOS
    if (!pluginsScanned)
        restoreCachedPluginList();
    pluginScanFailures.clear();
    performPluginScan(true);
#else
    pluginList.clear();
    pluginScanFailures.clear();
    pluginsScanned = false;
    performPluginScan();
#endif
    return pluginList.getTypes();
}

void JuceEngine::cancelPluginScan()
{
    pluginScanCancellationRequested.store(true, std::memory_order_relaxed);
}

juce::NamedValueSet JuceEngine::getEngineDiagnostics()
{
    juce::NamedValueSet out;
    const auto *device = deviceManager.getCurrentAudioDevice();
    const auto sampleRate =
        getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed));
    const auto bufferSize = getKnownDeviceBufferSize(deviceManager, 512);

    out.set("deviceOpen", device != nullptr);
    bool audioCallbackAttached =
        engineInitialized && metronomeCallback != nullptr &&
        (!isV2PlaybackSession() || !v2PlaybackCallbackDetached);
#if JUCE_IOS
    audioCallbackAttached = audioCallbackAttached ||
        (engineInitialized && iosBluetoothDuplexProbeCallbackAttached &&
         iosBluetoothDuplexProbeCallback != nullptr &&
         iosBluetoothDuplexProbeCallback->hasCompletedValidCallback());
#endif
    out.set("audioCallbackAttached", audioCallbackAttached);
#if JUCE_IOS
    out.set(
        "duplexProbeCallbackCount",
        juce::var((juce::int64)(iosBluetoothDuplexProbeCallback != nullptr
            ? iosBluetoothDuplexProbeCallback->getCallbackCount()
            : 0)));
    out.set(
        "bluetoothDuplexProjectCallbackReady",
        isBluetoothDuplexProjectCallbackReadyV2());
    out.set(
        "bluetoothDuplexProjectCallbackCount",
        juce::var((juce::int64)(metronomeCallback != nullptr
            ? metronomeCallback->getFirstValidCallbackCount()
            : 0)));
#endif
    out.set("sampleRate", sampleRate);
    out.set("bufferSize", bufferSize);
    out.set("projectGraphSampleRate", graphSampleRateAtomic.load(std::memory_order_relaxed));
    out.set("projectGraphBufferFrames", graphBufferFramesAtomic.load(std::memory_order_relaxed));
#if JUCE_MAC && !JUCE_IOS
    out.set("outputCallbackProofSampleRate",
            metronomeCallback != nullptr
                ? metronomeCallback->getFirstValidCallbackSampleRate()
                : 0.0);
    out.set("outputCallbackProofFrames",
            metronomeCallback != nullptr
                ? metronomeCallback->getFirstValidCallbackFrames()
                : 0);
#endif
    out.set("cpuUsage", deviceManager.getCpuUsage());
    out.set("pluginsScanned", pluginsScanned);
    out.set("knownPluginCount", pluginList.getTypes().size());
    out.set("pluginScanFailureCount", pluginScanFailures.size());
    juce::Array<juce::var> pluginFailureValues;
    pluginFailureValues.ensureStorageAllocated(pluginScanFailures.size());
    for (const auto &failure : pluginScanFailures)
        pluginFailureValues.add(failure);
    out.set("pluginScanFailures", juce::var(pluginFailureValues));
    out.set("rowCount", (int)rows.size());
    out.set("clipCount", (int)clips.size());
    const auto snapshotBuilds = routedSnapshotBuildCount.load(std::memory_order_relaxed);
    const auto snapshotTotalMicros =
        routedSnapshotBuildTotalMicros.load(std::memory_order_relaxed);
    out.set("routedSnapshotBuildCount", juce::var((juce::int64)snapshotBuilds));
    out.set("routedSnapshotBuildFailureCount", juce::var((juce::int64)
        routedSnapshotBuildFailureCount.load(std::memory_order_relaxed)));
    out.set("routedSnapshotBuildAverageMs",
            snapshotBuilds > 0
                ? (double)snapshotTotalMicros / (double)snapshotBuilds / 1000.0
                : 0.0);
    out.set("routedSnapshotBuildMaxMs",
            (double)routedSnapshotBuildMaxMicros.load(std::memory_order_relaxed) /
                1000.0);
    const auto configuredInputName = isV2PlaybackSession()
        ? deviceManager.getAudioDeviceSetup().inputDeviceName
        : getCurrentInputDeviceName();
    out.set("inputDeviceName", configuredInputName);
    out.set("outputDeviceName", getCurrentOutputDeviceName());
    out.set("inputChannelCount",
            device != nullptr ? device->getActiveInputChannels().countNumberOfSetBits() : 0);
    out.set("outputChannelCount",
            device != nullptr ? device->getActiveOutputChannels().countNumberOfSetBits() : 0);

    const auto ticksPerSecond = realtimeTicksPerSecond.load(std::memory_order_relaxed);
    const auto callbackCount = realtimeCallbackCount.load(std::memory_order_relaxed);
    const auto totalTicks = realtimeCallbackTotalTicks.load(std::memory_order_relaxed);
    const auto lastTicks = realtimeCallbackLastTicks.load(std::memory_order_relaxed);
    const auto maxTicks = realtimeCallbackMaxTicks.load(std::memory_order_relaxed);
    const auto overBudgetCount = realtimeCallbackOverBudgetCount.load(std::memory_order_relaxed);
    const auto maxSamples = realtimeCallbackMaxSamples.load(std::memory_order_relaxed);
    const auto immediateRebuilds = graphRebuildImmediateCount.load(std::memory_order_relaxed);
    const auto deferredRebuilds = graphRebuildDeferredCount.load(std::memory_order_relaxed);
    const auto batchRebuilds = graphRebuildBatchCommitCount.load(std::memory_order_relaxed);
    const auto projectLoadRebuilds = graphRebuildProjectLoadCommitCount.load(std::memory_order_relaxed);
    const auto committedRebuilds =
        immediateRebuilds + batchRebuilds + projectLoadRebuilds;

    out.set("realtimeCallbackCount", juce::var((juce::int64)callbackCount));
    out.set("realtimeCallbackLastMs", ticksToMilliseconds(lastTicks, ticksPerSecond));
    out.set("realtimeCallbackMaxMs", ticksToMilliseconds(maxTicks, ticksPerSecond));
    out.set("realtimeCallbackAvgMs",
            callbackCount > 0
                ? ticksToMilliseconds((std::int64_t)(totalTicks / callbackCount), ticksPerSecond)
                : 0.0);
    out.set("realtimeCallbackOverBudgetCount", juce::var((juce::int64)overBudgetCount));
    out.set("realtimeCallbackMaxSamples", maxSamples);
    if (realtimeCallbackProfile.isEnabled())
    {
        juce::Array<juce::var> buckets;
        for (const auto& count : realtimeCallbackProfile.buckets)
            buckets.add((juce::int64)count.load(std::memory_order_relaxed));
        out.set("callbackProfileBuckets", juce::var(buckets));
        out.set("callbackProfileBucketWidthMs", RealtimeCallbackProfile::bucketWidthMs);
        out.set("callbackProfileLongestMs", ticksToMilliseconds(
            realtimeCallbackProfile.longestTicks.load(std::memory_order_acquire), ticksPerSecond));
        out.set("callbackProfileLongestGraphMs", ticksToMilliseconds(
            realtimeCallbackProfile.longestGraphTicks.load(std::memory_order_relaxed), ticksPerSecond));
        out.set("callbackProfileLongestDeadlineMs", ticksToMilliseconds(
            realtimeCallbackProfile.longestDeadlineTicks.load(std::memory_order_relaxed), ticksPerSecond));
        out.set("callbackProfileInvalidShape", (juce::int64)
            realtimeCallbackProfile.invalidShapeCount.load(std::memory_order_relaxed));
        out.set("callbackProfileLateStarts", (juce::int64)
            realtimeCallbackProfile.gapCount.load(std::memory_order_relaxed));
        out.set("callbackProfileDeviceXruns", device != nullptr ? device->getXRunCount() : -1);
    }
    out.set("realtimeGraphRebuildCommittedCount", juce::var((juce::int64)committedRebuilds));
    out.set("realtimeGraphRebuildImmediateCount", juce::var((juce::int64)immediateRebuilds));
    out.set("realtimeGraphRebuildDeferredCount", juce::var((juce::int64)deferredRebuilds));
    out.set("realtimeGraphRebuildBatchCommitCount", juce::var((juce::int64)batchRebuilds));
    out.set("realtimeGraphRebuildProjectLoadCommitCount", juce::var((juce::int64)projectLoadRebuilds));
    out.set("realtimeCallbackBudgetMs",
            sampleRate > 0.0 && bufferSize > 0
                ? (1000.0 * (double)bufferSize) / sampleRate
                : 0.0);
    return out;
}

juce::NamedValueSet JuceEngine::runTimelineRendererStressTest(int clipCount,
                                                              int blockCount,
                                                              int blockSize,
                                                              double sampleRate)
{
    juce::NamedValueSet out;

    clipCount = juce::jlimit(1, 16384, clipCount);
    blockCount = juce::jlimit(1, 20000, blockCount);
    blockSize = juce::jlimit(64, kMixroomRealtimeScratchMaxSamples, blockSize);
    sampleRate = juce::jlimit(8000.0, 192000.0, sampleRate);

    const double renderSeconds = ((double)blockCount * (double)blockSize) / sampleRate;
    const double assetSeconds = juce::jlimit(2.0, 30.0, renderSeconds + 1.0);
    const int assetSamples = juce::jmax(blockSize, (int)std::ceil(assetSeconds * sampleRate));

    auto decodedAsset = std::make_shared<DecodedClipAudioAsset>();
    decodedAsset->sampleRate = sampleRate;
    decodedAsset->audio.setSize(2, assetSamples, false, false, true);

    constexpr double twoPi = 6.283185307179586476925286766559;
    for (int ch = 0; ch < 2; ++ch)
    {
        float *samples = decodedAsset->audio.getWritePointer(ch);
        const double panOffset = ch == 0 ? 0.0 : 0.37;
        for (int i = 0; i < assetSamples; ++i)
        {
            const double t = (double)i / sampleRate;
            samples[i] =
                (float)(0.18 * std::sin(twoPi * (110.0 + panOffset) * t) +
                        0.08 * std::sin(twoPi * (220.5 + panOffset) * t) +
                        0.03 * std::sin(twoPi * (441.0 + panOffset) * t));
        }
    }

    std::atomic<double> stressTransport{0.0};
    std::atomic<double> stressSampleRate{sampleRate};
    std::atomic<bool> stressPlaying{true};

    std::vector<std::unique_ptr<TimelineClipProcessor>> processors;
    processors.reserve((size_t)clipCount);
    std::vector<int> rowAssignments;
    rowAssignments.reserve((size_t)clipCount);

    const int rowCount = juce::jmax(1, clipCount / 8);
    const int pitchClipCount = clipCount >= 32 ? juce::jmax(1, clipCount / 32) : 0;
    const double clipLengthSec = renderSeconds + 0.75;

    for (int i = 0; i < clipCount; ++i)
    {
        auto processor = std::make_unique<TimelineClipProcessor>(
            decodedAsset,
            juce::File(),
            &stressTransport,
            &stressSampleRate,
            &stressPlaying);

        const double startSec = -0.25 + (double)(i % 8) * 0.01;
        const double offsetSec = (double)(i % 17) * 0.005;
        processor->setTimeline(startSec, clipLengthSec, offsetSec);
        processor->setPanNormalized(((float)(i % 9) - 4.0f) / 8.0f);
        processor->setGainUi(SimpleGainProcessor::kUiUnity);
        if (pitchClipCount > 0 && i < pitchClipCount)
            processor->setPitchSemitones((i % 2 == 0) ? -1.0f : 1.0f);
        if ((i % 23) == 0)
            processor->setFades(0.005, 0.005, 0);
        processor->prepareToPlay(sampleRate, blockSize);

        rowAssignments.push_back(i % rowCount);
        processors.push_back(std::move(processor));
    }

    std::vector<std::unique_ptr<juce::AudioBuffer<float>>> rowBuffers;
    rowBuffers.reserve((size_t)rowCount);
    for (int row = 0; row < rowCount; ++row)
        rowBuffers.push_back(std::make_unique<juce::AudioBuffer<float>>(2, blockSize));

    juce::AudioBuffer<float> clipScratch(2, blockSize);
    juce::AudioBuffer<float> masterBuffer(2, blockSize);
    juce::MidiBuffer midi;

    const auto ticksPerSecond =
        (std::int64_t)juce::Time::getHighResolutionTicksPerSecond();
    const double budgetMs = (1000.0 * (double)blockSize) / sampleRate;
    std::int64_t totalBlockTicks = 0;
    std::int64_t maxBlockTicks = 0;
    std::int64_t totalEditTicks = 0;
    std::int64_t maxEditTicks = 0;
    int overBudgetBlocks = 0;
    int editCount = 0;
    double checksum = 0.0;

    for (int block = 0; block < blockCount; ++block)
    {
        if ((block % 64) == 0)
        {
            const auto editStartTicks = juce::Time::getHighResolutionTicks();
            const int clipIndex = (block / 64) % clipCount;
            const double startSec = -0.25 + (double)((block / 64) % 8) * 0.01;
            processors[(size_t)clipIndex]->setTimeline(
                startSec,
                clipLengthSec,
                (double)(clipIndex % 17) * 0.005);
            processors[(size_t)clipIndex]->setPanNormalized(
                ((float)((clipIndex + block) % 9) - 4.0f) / 8.0f);
            const auto elapsedEditTicks =
                (std::int64_t)(juce::Time::getHighResolutionTicks() - editStartTicks);
            totalEditTicks += elapsedEditTicks;
            maxEditTicks = juce::jmax(maxEditTicks, elapsedEditTicks);
            ++editCount;
        }

        stressTransport.store(((double)block * (double)blockSize) / sampleRate,
                              std::memory_order_relaxed);

        const auto blockStartTicks = juce::Time::getHighResolutionTicks();
        for (auto &rowBuffer : rowBuffers)
            rowBuffer->clear();

        for (int i = 0; i < clipCount; ++i)
        {
            clipScratch.clear();
            midi.clear();
            processors[(size_t)i]->processBlock(clipScratch, midi);
            auto &rowBuffer = *rowBuffers[(size_t)rowAssignments[(size_t)i]];
            for (int ch = 0; ch < 2; ++ch)
                rowBuffer.addFrom(ch, 0, clipScratch, ch, 0, blockSize);
        }

        masterBuffer.clear();
        for (auto &rowBuffer : rowBuffers)
        {
            for (int ch = 0; ch < 2; ++ch)
                masterBuffer.addFrom(ch, 0, *rowBuffer, ch, 0, blockSize);
        }

        checksum += (double)masterBuffer.getSample(0, block % blockSize);
        checksum += (double)masterBuffer.getSample(1, (block * 7) % blockSize);

        const auto elapsedBlockTicks =
            (std::int64_t)(juce::Time::getHighResolutionTicks() - blockStartTicks);
        totalBlockTicks += elapsedBlockTicks;
        maxBlockTicks = juce::jmax(maxBlockTicks, elapsedBlockTicks);
        if (ticksToMilliseconds(elapsedBlockTicks, ticksPerSecond) > budgetMs)
            ++overBudgetBlocks;
    }

    const double totalBlockMs = ticksToMilliseconds(totalBlockTicks, ticksPerSecond);
    const double avgBlockMs =
        blockCount > 0 ? ticksToMilliseconds(totalBlockTicks / blockCount, ticksPerSecond) : 0.0;
    const double maxBlockMs = ticksToMilliseconds(maxBlockTicks, ticksPerSecond);
    const double avgEditMs =
        editCount > 0 ? ticksToMilliseconds(totalEditTicks / editCount, ticksPerSecond) : 0.0;
    const double maxEditMs = ticksToMilliseconds(maxEditTicks, ticksPerSecond);

    out.set("stressClipCount", clipCount);
    out.set("stressRowCount", rowCount);
    out.set("stressPitchClipCount", pitchClipCount);
    out.set("stressBlockCount", blockCount);
    out.set("stressBlockSize", blockSize);
    out.set("stressSampleRate", sampleRate);
    out.set("stressRenderedSeconds", renderSeconds);
    out.set("stressTotalBlockMs", totalBlockMs);
    out.set("stressAvgBlockMs", avgBlockMs);
    out.set("stressMaxBlockMs", maxBlockMs);
    out.set("stressCallbackBudgetMs", budgetMs);
    out.set("stressOverBudgetBlocks", overBudgetBlocks);
    out.set("stressEditCount", editCount);
    out.set("stressAvgEditMs", avgEditMs);
    out.set("stressMaxEditMs", maxEditMs);
    out.set("stressChecksum", checksum);
    out.set("stressRealtimeSafe", overBudgetBlocks == 0 && maxBlockMs <= budgetMs);

    return out;
}

// ============================================================
// Video audio lane (kept as you had; minor safety only)
// ============================================================
void JuceEngine::loadVideoAudio(const juce::File &file)
{
    auto decodedAsset = prepareClipAudioAsset(file);
    if (!loadVideoAudioWithPreparedAudioAsset(file, std::move(decodedAsset)))
        juceLogToFlutter("loadVideoAudio failed");
}

bool JuceEngine::loadVideoAudioWithPreparedAudioAsset(
    const juce::File &file,
    std::shared_ptr<DecodedClipAudioAsset> decodedAsset)
{
    if (decodedAsset == nullptr || decodedAsset->audio.getNumSamples() <= 0)
    {
        juceLogToFlutter("loadVideoAudio: decoded asset null");
        return false;
    }

    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    try
    {
        juceLogToFlutter("loadVideoAudio()");

        if (hasVideoAudio)
        {
            juce::Array<AudioProcessorGraph::Connection> toRemove;
            for (auto &c : graph.getConnections())
            {
                if (videoAudioNode && (c.source.nodeID == videoAudioNode->nodeID ||
                                       c.destination.nodeID == videoAudioNode->nodeID))
                    toRemove.add(c);
            }
            for (auto &c : toRemove)
                graph.removeConnection(c, kBatchGraphUpdate);

            if (videoGainProc)
            {
                for (auto *n : graph.getNodes())
                {
                    if (n && n->getProcessor() == videoGainProc)
                    {
                        graph.removeNode(n->nodeID, kBatchGraphUpdate);
                        break;
                    }
                }
            }

            if (videoAudioNode)
                graph.removeNode(videoAudioNode->nodeID, kBatchGraphUpdate);

            videoAudioNode = nullptr;
            videoGainProc = nullptr;
            hasVideoAudio = false;
        }

        auto player = std::make_unique<FilePlayerProcessor>(std::move(decodedAsset), file);
        auto node = graph.addNode(std::move(player), std::nullopt, kBatchGraphUpdate);
        if (node == nullptr)
        {
            juceLogToFlutter("loadVideoAudio: graph add node failed");
            return false;
        }
        videoAudioNode = node;

        // Gain node for video
        auto gainProc = std::make_unique<SimpleGainProcessor>();
        videoGainProc = gainProc.get();
        auto gainNode = graph.addNode(std::move(gainProc), std::nullopt, kBatchGraphUpdate);

        if (videoGainProc)
        {
            // videoGainProc->prepareToPlay(...) is handled by graph.prepareToPlay().
            videoGainProc->gain->setValueNotifyingHost(kGainUiUnity / kGainUiMax);
        }

        int numOutputChannels = node->getProcessor()->getTotalNumOutputChannels();

        if (gainNode != nullptr && outputNode != nullptr)
        {
            for (int ch = 0; ch < jmin(2, numOutputChannels); ++ch)
            {
                graph.addConnection({{videoAudioNode->nodeID, ch}, {gainNode->nodeID, ch}}, kBatchGraphUpdate);
                graph.addConnection({{gainNode->nodeID, ch}, {outputNode->nodeID, ch}}, kBatchGraphUpdate);
            }
        }

        videoAudioNode->setBypassed(true);
        hasVideoAudio = true;
        commitGraphMutationLocked(true);
        juceLogToFlutter("loadVideoAudio done");
        return true;
    }
    catch (const std::exception &e)
    {
        juceLogToFlutter("std::exception in loadVideoAudio:");
        juceLogToFlutter(e.what());
    }
    catch (...)
    {
        juceLogToFlutter("Unknown C++ exception in loadVideoAudio");
    }

    return false;
}

void JuceEngine::unloadVideoAudio()
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (!hasVideoAudio)
        return;

    juceLogToFlutter("unloadVideoAudio()");
    juce::Array<AudioProcessorGraph::Connection> toRemove;
    for (auto &c : graph.getConnections())
    {
        if (videoAudioNode && (c.source.nodeID == videoAudioNode->nodeID ||
                               c.destination.nodeID == videoAudioNode->nodeID))
            toRemove.add(c);
    }
    for (auto &c : toRemove)
        graph.removeConnection(c, kBatchGraphUpdate);

    if (videoGainProc)
    {
        for (auto *n : graph.getNodes())
        {
            if (n && n->getProcessor() == videoGainProc)
            {
                graph.removeNode(n->nodeID, kBatchGraphUpdate);
                break;
            }
        }
    }

    if (videoAudioNode)
        graph.removeNode(videoAudioNode->nodeID, kBatchGraphUpdate);

    videoAudioNode = nullptr;
    videoGainProc = nullptr;
    hasVideoAudio = false;
    commitGraphMutationLocked(true);
}

void JuceEngine::setVideoAudioGain(float gain)
{
    if (videoGainProc)
        videoGainProc->gain->setValueNotifyingHost(
            juce::jlimit(kGainUiMin, kGainUiMax, gain) / kGainUiMax);
}

void JuceEngine::seekVideoAudio(double seconds)
{
    if (videoAudioNode)
        if (auto *fp = dynamic_cast<FilePlayerProcessor *>(videoAudioNode->getProcessor()))
            fp->setPosition(seconds);
}

// ============================================================
// Debug printing
// ============================================================
void JuceEngine::debugPrintGraph(const juce::String &title)
{
    juceLogToFlutter("──────────────────────────────────────────────");
    juceLogToFlutter(("JUCE GRAPH DUMP: " + title).toRawUTF8());
    juceLogToFlutter("──────────────────────────────────────────────");

    juceLogToFlutter("Nodes:");
    for (auto *node : graph.getNodes())
    {
        if (node == nullptr)
            continue;

        juce::String id = juce::String((int)node->nodeID.uid);
        juce::String name = node->getProcessor() ? node->getProcessor()->getName() : "null";

        juceLogToFlutter(("-NodeID " + id + "  :  " + name).toRawUTF8());
    }

    juceLogToFlutter("----------------------------------------------");
    juceLogToFlutter("Connections:");

    for (const auto &c : graph.getConnections())
    {
        juce::String srcId = juce::String((int)c.source.nodeID.uid);
        juce::String dstId = juce::String((int)c.destination.nodeID.uid);
        juce::String srcCh = juce::String(c.source.channelIndex);
        juce::String dstCh = juce::String(c.destination.channelIndex);

        juceLogToFlutter(("-" + srcId + ":" + srcCh + "  →  " + dstId + ":" + dstCh).toRawUTF8());
    }

    juceLogToFlutter("──────────────────────────────────────────────");
}

void JuceEngine::debugPrintGraphStructure()
{
    juceLogToFlutter("──────────── JUCE GRAPH STRUCTURE (semantic) ────────────");

    for (const auto &c : clips)
    {
        if (!c.alive)
            continue;

        const int row = getRowIndexById(c.rowId);

        juce::String line;
        line << "audio clip #" << juce::String(c.clipId);

        const int clipFxCount = c.fxChain.size();

        if (clipFxCount > 0)
            line << " -> clip fx(" << juce::String(clipFxCount) << ")";

        line << " -> row #" << juce::String(row);

        int rowFxCount = 0;
        if (row >= 0 && row < (int)rows.size())
            rowFxCount = rows[(size_t)row].fxChain.size();

        if (rowFxCount > 0)
            line << " -> row " << juce::String(row) << " fx(" << juce::String(rowFxCount) << ")";

        if (busGraphInitialised && row >= 0 && row < (int)rows.size())
        {
            if (rows[(size_t)row].automationProc != nullptr)
                line << " -> row " << juce::String(row) << " automation";

            if (rows[(size_t)row].gainProc != nullptr)
                line << " -> row " << juce::String(row) << " gain";

            if (rows[(size_t)row].panProc != nullptr)
                line << " -> row " << juce::String(row) << " pan";
        }

        int masterFxCount = (masterEffectChain != nullptr) ? masterEffectChain->size() : 0;
        if (masterFxCount > 0)
            line << " -> master fx(" << juce::String(masterFxCount) << ")";

        if (masterGainProcessor != nullptr)
            line << " -> master gain";

        if (masterPanProcessor != nullptr)
            line << " -> master pan";

        line << " -> output";

        juceLogToFlutter(line.toRawUTF8());
    }

    juceLogToFlutter("────────────────────────────────────────────────────────");
}

// ============================================================
// Row bus FX chain rewiring
// ============================================================
void JuceEngine::rewireTrackBusFxChain(
    int row,
    juce::AudioProcessorGraph::UpdateKind updateKind,
    bool callerHoldsGraphLock)
{
    if (!busGraphInitialised)
        return;

    if (row < 0 || row >= (int)rows.size())
        return;

    compactRowFxChain(row);

    auto *inputNode = rows[(size_t)row].inputNode.get();
    auto *postNode = rows[(size_t)row].postNode.get();
    auto &chain = rows[(size_t)row].fxChain;

    if (!inputNode || !postNode)
        return;

    const auto inputNodeId = inputNode->nodeID;
    const auto postNodeId = postNode->nodeID;
    juce::Array<AudioProcessorGraph::NodeID> localNodes;
    localNodes.add(inputNodeId);
    localNodes.add(postNodeId);
    for (auto nodeID : chain)
        localNodes.addIfNotAlreadyThere(nodeID);
    clearStereoConnectionsBetweenNodes(graph, localNodes, updateKind);

    auto prevNodeId = inputNodeId;

    for (int i = 0; i < chain.size(); ++i)
    {
        auto nodeID = chain.getReference(i);
        if (graph.getNodeForId(nodeID) != nullptr)
        {
            connectStereo(graph, prevNodeId, nodeID, updateKind);
            prevNodeId = nodeID;
        }
    }

    connectStereo(graph, prevNodeId, postNodeId, updateKind);

    if (callerHoldsGraphLock)
        armOutputSafetyForCurrentRouteLocked();
    else
        armOutputSafetyForCurrentRoute();
}

void JuceEngine::compactTrackGroupFxChain(TrackGroupState &group)
{
    juce::Array<juce::AudioProcessorGraph::NodeID> compactedChain;
    juce::StringArray compactedIds;
    compactedChain.ensureStorageAllocated(group.fxChain.size());
    compactedIds.ensureStorageAllocated(group.fxIds.size());

    for (int i = 0; i < group.fxChain.size(); ++i)
    {
        const auto id = group.fxChain.getReference(i);
        if (graph.getNodeForId(id) == nullptr)
            continue;
        compactedChain.add(id);
        if (i >= 0 && i < group.fxIds.size())
            compactedIds.add(group.fxIds[i]);
    }

    group.fxChain.swapWith(compactedChain);
    group.fxIds.swapWith(compactedIds);
    while (group.fxIds.size() > group.fxChain.size())
        group.fxIds.removeRange(group.fxIds.size() - 1, 1);
}

void JuceEngine::rewireTrackGroupFxChain(
    const juce::String &groupId,
    juce::AudioProcessorGraph::UpdateKind updateKind,
    bool callerHoldsGraphLock)
{
    auto *group = trackGroupForId(groupId);
    if (group == nullptr || group->inputNode == nullptr ||
        group->gainNode == nullptr || group->panNode == nullptr ||
        group->meterTapNode == nullptr || masterInputNode == nullptr)
        return;

    compactTrackGroupFxChain(*group);

    juce::Array<AudioProcessorGraph::NodeID> localNodes;
    localNodes.add(group->inputNode->nodeID);
    localNodes.add(group->gainNode->nodeID);
    localNodes.add(group->panNode->nodeID);
    localNodes.add(group->meterTapNode->nodeID);
    localNodes.add(masterInputNode->nodeID);
    for (auto fx : group->fxChain)
        localNodes.addIfNotAlreadyThere(fx);
    clearStereoConnectionsBetweenNodes(graph, localNodes, updateKind);

    auto prevNodeId = group->inputNode->nodeID;
    for (auto fx : group->fxChain)
    {
        if (graph.getNodeForId(fx) == nullptr)
            continue;
        connectStereo(graph, prevNodeId, fx, updateKind);
        prevNodeId = fx;
    }

    connectStereo(graph, prevNodeId, group->gainNode->nodeID, updateKind);
    connectStereo(graph, group->gainNode->nodeID, group->panNode->nodeID, updateKind);
    connectStereo(graph, group->panNode->nodeID, group->meterTapNode->nodeID, updateKind);
    connectStereo(graph, group->meterTapNode->nodeID, masterInputNode->nodeID, updateKind);
    if (callerHoldsGraphLock)
        armOutputSafetyForCurrentRouteLocked();
    else
        armOutputSafetyForCurrentRoute();
}

void JuceEngine::reconnectAllRowOutputsToBuses(
    juce::AudioProcessorGraph::UpdateKind updateKind)
{
    if (masterInputNode == nullptr)
        return;

    juce::Array<AudioProcessorGraph::NodeID> destinations;
    destinations.add(masterInputNode->nodeID);
    for (auto &group : trackGroups)
    {
        if (group.inputNode != nullptr)
            destinations.addIfNotAlreadyThere(group.inputNode->nodeID);
    }

    for (auto &row : rows)
    {
        if (row.postNode == nullptr)
            continue;

        for (auto destination : destinations)
            disconnectStereo(graph, row.postNode->nodeID, destination, updateKind);

        if (auto *group = trackGroupForMemberRowId(row.rowId);
            group != nullptr && group->inputNode != nullptr)
        {
            connectStereo(graph, row.postNode->nodeID, group->inputNode->nodeID, updateKind);
        }
        else
        {
            connectStereo(graph, row.postNode->nodeID, masterInputNode->nodeID, updateKind);
        }
    }
}

// ============================================================
// Track-row FX / parameters
// ============================================================
void JuceEngine::compactRowFxChain(int row)
{
    if (row < 0 || row >= (int)rows.size())
        return;

    auto &r = rows[(size_t)row];
    juce::Array<AudioProcessorGraph::NodeID> compactedChain;
    juce::StringArray compactedIds;
    compactedChain.ensureStorageAllocated(r.fxChain.size());
    compactedIds.ensureStorageAllocated(r.fxIds.size());

    for (int i = 0; i < r.fxChain.size(); ++i)
    {
        const auto id = r.fxChain.getReference(i);
        if (graph.getNodeForId(id) == nullptr)
            continue;

        bool alreadySeen = false;
        for (auto existing : compactedChain)
        {
            if (existing == id)
            {
                alreadySeen = true;
                break;
            }
        }
        if (alreadySeen)
            continue;

        compactedChain.add(id);
        if (i >= 0 && i < r.fxIds.size())
            compactedIds.add(r.fxIds[i]);
    }

    r.fxChain.swapWith(compactedChain);
    r.fxIds.swapWith(compactedIds);

    while (r.fxIds.size() > r.fxChain.size())
        r.fxIds.removeRange(r.fxIds.size() - 1, 1);
}

juce::Array<juce::AudioProcessorGraph::NodeID> *JuceEngine::effectChainForRowApi(int rowIndex, bool forceIndividualRow)
{
    if (rowIndex < 0 || rowIndex >= (int)rows.size())
        return nullptr;
    if (!forceIndividualRow)
        if (auto *group = trackGroupForLeadRowIndex(rowIndex))
            return &group->fxChain;
    return &rows[(size_t)rowIndex].fxChain;
}

juce::StringArray *JuceEngine::effectIdsForRowApi(int rowIndex, bool forceIndividualRow)
{
    if (rowIndex < 0 || rowIndex >= (int)rows.size())
        return nullptr;
    if (!forceIndividualRow)
        if (auto *group = trackGroupForLeadRowIndex(rowIndex))
            return &group->fxIds;
    return &rows[(size_t)rowIndex].fxIds;
}

void JuceEngine::compactMasterFxChain()
{
    if (!masterEffectChain)
        return;

    juce::Array<juce::AudioProcessorGraph::NodeID> compactedChain;
    juce::StringArray compactedIds;
    compactedChain.ensureStorageAllocated(masterEffectChain->size());
    compactedIds.ensureStorageAllocated(masterEffectIds.size());

    for (int i = 0; i < masterEffectChain->size(); ++i)
    {
        const auto id = masterEffectChain->getReference(i);
        if (graph.getNodeForId(id) == nullptr)
            continue;

        bool alreadySeen = false;
        for (auto existing : compactedChain)
        {
            if (existing == id)
            {
                alreadySeen = true;
                break;
            }
        }
        if (alreadySeen)
            continue;

        compactedChain.add(id);
        if (i >= 0 && i < masterEffectIds.size())
            compactedIds.add(masterEffectIds[i]);
    }

    masterEffectChain->swapWith(compactedChain);
    masterEffectIds.swapWith(compactedIds);

    while (masterEffectIds.size() > masterEffectChain->size())
        masterEffectIds.removeRange(masterEffectIds.size() - 1, 1);
}

void JuceEngine::ensureMasterOutputRouting()
{
    if (!busGraphInitialised)
        ensureBusGraphInitialised();

    if (!masterInputNode || !masterGainNode || !masterPanNode || !outputNode)
    {
        rebuildBusesAndRewireClips();
        return;
    }

    compactMasterFxChain();

    auto *entryNode =
        (masterEffectChain != nullptr && masterEffectChain->size() > 0)
            ? graph.getNodeForId(masterEffectChain->getReference(0))
            : masterGainNode.get();

    if (entryNode == nullptr)
    {
        rebuildBusesAndRewireClips();
        return;
    }

    // getConnections() returns a vector by value. Take one snapshot instead of
    // copying and scanning the complete graph for every row and channel.
    std::array<std::unordered_set<juce::uint64>, 2> stereoConnections;
    const auto connections = graph.getConnections();
    for (auto &channelConnections : stereoConnections)
        channelConnections.reserve(connections.size());
    for (const auto &connection : connections)
    {
        const int sourceChannel = connection.source.channelIndex;
        if (sourceChannel == connection.destination.channelIndex &&
            juce::isPositiveAndBelow(sourceChannel, (int)stereoConnections.size()))
        {
            const auto key = (static_cast<juce::uint64>(connection.source.nodeID.uid) << 32) |
                             static_cast<juce::uint64>(connection.destination.nodeID.uid);
            stereoConnections[(size_t)sourceChannel].insert(key);
        }
    }
    const auto isStereoConnectionPresent = [&stereoConnections](
                                                juce::AudioProcessorGraph::NodeID src,
                                                juce::AudioProcessorGraph::NodeID dst,
                                                int channel)
    {
        if (!juce::isPositiveAndBelow(channel, (int)stereoConnections.size()))
            return false;
        const auto key = (static_cast<juce::uint64>(src.uid) << 32) |
                         static_cast<juce::uint64>(dst.uid);
        return stereoConnections[(size_t)channel].find(key) !=
               stereoConnections[(size_t)channel].end();
    };

    bool needsRepair = false;

    for (int ch = 0; ch < 2; ++ch)
    {
        if (!isStereoConnectionPresent(masterInputNode->nodeID, entryNode->nodeID, ch) ||
            !isStereoConnectionPresent(masterGainNode->nodeID, masterPanNode->nodeID, ch) ||
            !isStereoConnectionPresent(masterPanNode->nodeID, outputNode->nodeID, ch))
        {
            needsRepair = true;
            break;
        }
    }

    if (!needsRepair)
    {
        for (auto &row : rows)
        {
            if (row.postNode == nullptr)
                continue;

            for (int ch = 0; ch < 2; ++ch)
            {
                auto *group = trackGroupForMemberRowId(row.rowId);
                const auto destination =
                    (group != nullptr && group->inputNode != nullptr)
                        ? group->inputNode->nodeID
                        : masterInputNode->nodeID;
                if (!isStereoConnectionPresent(row.postNode->nodeID, destination, ch))
                {
                    needsRepair = true;
                    break;
                }
            }

            if (needsRepair)
                break;
        }
    }

    if (!needsRepair)
        return;

    rewireMasterFxChain(kBatchGraphUpdate, true);
    commitGraphMutationLocked();
}

namespace
{
bool isPluginIdentifierAbsolutePath(const juce::String &value)
{
    const auto trimmed = value.trim();
    return trimmed.isNotEmpty() && juce::File::isAbsolutePath(trimmed);
}

bool resolveKnownPluginDescription(const juce::KnownPluginList &list,
                                   const juce::String &idOrName,
                                   juce::PluginDescription &outDesc)
{
    const bool requestedIsFile = isPluginIdentifierAbsolutePath(idOrName);
    const auto types = list.getTypes();
    for (const auto &pd : types)
    {
        if (pd.fileOrIdentifier == idOrName)
        {
            outDesc = pd;
            return true;
        }
        if (requestedIsFile &&
            isPluginIdentifierAbsolutePath(pd.fileOrIdentifier))
        {
            const juce::File knownFile(pd.fileOrIdentifier);
            const juce::File requestedFile(idOrName);
            if (knownFile.exists() && requestedFile.exists() &&
                knownFile == requestedFile)
            {
                outDesc = pd;
                return true;
            }
        }
    }

    for (const auto &pd : types)
    {
        if (pd.name == idOrName)
        {
            outDesc = pd;
            return true;
        }
    }
    return false;
}

bool resolvePluginDescriptionFromFile(
    juce::AudioPluginFormatManager &formatManager,
    const juce::String &fileOrIdentifier,
    juce::PluginDescription &outDesc,
    bool requireInstrument,
    bool requireEffect)
{
    const auto requested = fileOrIdentifier.trim();
    if (requested.isEmpty())
        return false;
    if (!isPluginIdentifierAbsolutePath(requested))
        return false;

    const juce::File pluginFile(requested);
    if (!pluginFile.exists())
        return false;

    for (int i = 0; i < formatManager.getNumFormats(); ++i)
    {
        auto *format = formatManager.getFormat(i);
        if (format == nullptr ||
            !format->fileMightContainThisPluginType(requested))
        {
            continue;
        }

        juce::OwnedArray<juce::PluginDescription> descriptions;
        format->findAllTypesForFile(descriptions, requested);
        for (auto *description : descriptions)
        {
            if (description == nullptr)
                continue;
            if (requireInstrument && !description->isInstrument)
                continue;
            if (requireEffect && description->isInstrument)
                continue;
            outDesc = *description;
            return true;
        }
    }
    return false;
}
} // namespace

bool JuceEngine::insertTrackEffect(int trackRow, const juce::String &pluginPath, bool forceIndividualRow)
{
    const auto requestedId = pluginPath.trim();
    std::unique_ptr<AudioProcessor> prebuiltBuiltInPlugin;
    std::unique_ptr<juce::AudioPluginInstance> prebuiltExternalPlugin;
    const bool isBuiltInMixroomPlugin = mixroomPlugins.contains(requestedId);

    if (requestedId.isEmpty())
    {
        juceLogToFlutter("insertTrackEffect: empty plugin identifier");
        return false;
    }

    if (isBuiltInMixroomPlugin)
    {
        juceLogToFlutter(("insertTrackEffect prebuild built-in start row=" +
                          juce::String(trackRow) + " path=" + requestedId)
                             .toRawUTF8());
        juce::String error;
        prebuiltBuiltInPlugin =
            createEffectProcessorFromIdentifier(
                pluginFormatManager,
                pluginList,
                requestedId,
                getKnownDeviceSampleRate(deviceManager, 44100.0),
                getKnownDeviceBufferSize(deviceManager, 512),
                error);
        if (prebuiltBuiltInPlugin == nullptr)
        {
            juceLogToFlutter(("insertTrackEffect built-in prebuild failed row=" +
                              juce::String(trackRow) + " path=" + requestedId +
                              " error=" + error)
                                 .toRawUTF8());
            return false;
        }
        juceLogToFlutter(("insertTrackEffect prebuild built-in done row=" +
                          juce::String(trackRow) + " path=" + requestedId)
                             .toRawUTF8());
    }
    else
    {
        if (isHostedPluginIdentifierQuarantined(requestedId))
        {
            juceLogToFlutter(("insertTrackEffect skipped quarantined plugin '" +
                              requestedId + "'")
                                 .toRawUTF8());
            return false;
        }
        // Project restore already has the exact VST/AU identifier. Avoid a
        // global scan here: an unrelated unhealthy plug-in must not prevent
        // this project from opening. Direct identifiers resolve below;
        // unknown legacy IDs fail safely instead of scanning the machine.

        juce::PluginDescription desc;
        const bool resolved = resolveKnownPluginDescription(pluginList, requestedId, desc);
        const bool resolvedFromFile =
            !resolved &&
            resolvePluginDescriptionFromFile(
                pluginFormatManager,
                requestedId,
                desc,
                false,
                true);
        if (!resolved && !resolvedFromFile)
        {
            desc.fileOrIdentifier = requestedId;
#if JUCE_MAC || JUCE_WINDOWS
            if (requestedId.toLowerCase().endsWith(".vst3"))
                desc.pluginFormatName = "VST3";
#endif
#if JUCE_MAC
            if (requestedId.toLowerCase().startsWith("audiounit"))
                desc.pluginFormatName = "AudioUnit";
#endif
#if JUCE_IOS
            // AU identifiers usually use "AudioUnit:..." and should resolve through AU format.
            desc.pluginFormatName = "AudioUnit";
#endif
        }

        const auto sr = getKnownDeviceSampleRate(deviceManager, 44100.0);
        const auto bs = getKnownDeviceBufferSize(deviceManager, 512);

        juce::String error;
        HostedPluginLoadAttemptScope loadAttempt(
            requestedId,
            "Row effect plugin instance load");
        try
        {
            prebuiltExternalPlugin =
                pluginFormatManager.createPluginInstance(desc, sr, bs, error);
        }
        catch (const std::exception &e)
        {
            error = "exception: " + juce::String(e.what());
        }
        catch (...)
        {
            error = "unknown exception";
        }

        if (prebuiltExternalPlugin == nullptr)
        {
            juceLogToFlutter(("insertTrackEffect failed for '" + requestedId + "': " + error).toRawUTF8());
            return false;
        }
    }

    juceLogToFlutter(("insertTrackEffect start row=" + juce::String(trackRow) +
                      " path=" + requestedId)
                         .toRawUTF8());
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    juceLogToFlutter(("insertTrackEffect locked row=" + juce::String(trackRow) +
                      " path=" + requestedId)
                         .toRawUTF8());

    // juceLogToFlutter("Hello from JuceEngine::insertTrackEffect");

    if (trackRow < 0 || trackRow >= (int)rows.size())
        return false;
    ensureRowBusNodesAttached(trackRow, kBatchGraphUpdate, true);
    juceLogToFlutter(("insertTrackEffect ensured row bus row=" + juce::String(trackRow) +
                      " path=" + requestedId)
                         .toRawUTF8());
    auto *groupState = forceIndividualRow ? nullptr : trackGroupForLeadRowIndex(trackRow);
    if (groupState != nullptr)
        ensureTrackGroupBusNodesAttached(*groupState, kBatchGraphUpdate, true);
    else
        compactRowFxChain(trackRow);
    juceLogToFlutter(("insertTrackEffect prepared chain row=" + juce::String(trackRow) +
                      " path=" + requestedId)
                         .toRawUTF8());
    auto &rowState = rows[(size_t)trackRow];
    auto &chain = groupState != nullptr ? groupState->fxChain : rowState.fxChain;
    auto &fxIds = groupState != nullptr ? groupState->fxIds : rowState.fxIds;

    // Built-in Mixroom
    if (isBuiltInMixroomPlugin)
    {
        std::unique_ptr<AudioProcessor> plugin = std::move(prebuiltBuiltInPlugin);

        juceLogToFlutter(("insertTrackEffect built-in processor created row=" +
                          juce::String(trackRow) + " path=" + requestedId)
                             .toRawUTF8());
        auto node = graph.addNode(std::move(plugin), std::nullopt, kBatchGraphUpdate);
        juceLogToFlutter(("insertTrackEffect graph.addNode returned row=" +
                          juce::String(trackRow) + " path=" + requestedId)
                             .toRawUTF8());
        if (node == nullptr)
        {
            juceLogToFlutter("insertTrackEffect: graph.addNode failed for built-in");
            return false;
        }
        chain.add(node->nodeID);
        fxIds.add(requestedId);

        if (graphMutationBatchDepth > 0)
        {
            if (groupState != nullptr)
                markGraphMutationBatchTrackGroupFxDirtyLocked(groupState->id);
            else
                markGraphMutationBatchRowFxDirtyLocked(trackRow);
        }
        else if (groupState != nullptr)
            rewireTrackGroupFxChain(groupState->id, kBatchGraphUpdate, true);
        else
            rewireTrackBusFxChain(trackRow, kBatchGraphUpdate, true);
        juceLogToFlutter(("insertTrackEffect rewire done row=" +
                          juce::String(trackRow) + " path=" + requestedId)
                             .toRawUTF8());
        commitGraphMutationLocked();
        juceLogToFlutter(("insertTrackEffect graph rebuild done row=" +
                          juce::String(trackRow) + " path=" + requestedId)
                             .toRawUTF8());
        return true;
    }

    auto pluginNode = graph.addNode(std::move(prebuiltExternalPlugin), std::nullopt, kBatchGraphUpdate);
    if (pluginNode == nullptr)
    {
        juceLogToFlutter(("insertTrackEffect: graph.addNode failed for '" + requestedId + "'").toRawUTF8());
        return false;
    }

    chain.add(pluginNode->nodeID);
    fxIds.add(requestedId);
    if (graphMutationBatchDepth > 0)
    {
        if (groupState != nullptr)
            markGraphMutationBatchTrackGroupFxDirtyLocked(groupState->id);
        else
            markGraphMutationBatchRowFxDirtyLocked(trackRow);
    }
    else if (groupState != nullptr)
        rewireTrackGroupFxChain(groupState->id, kBatchGraphUpdate, true);
    else
        rewireTrackBusFxChain(trackRow, kBatchGraphUpdate, true);
    commitGraphMutationLocked();

    return true;
}

void JuceEngine::removeTrackEffect(int trackRow, int effectIndex, bool forceIndividualRow)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    // juceLogToFlutter("Hello from JuceEngine::removeTrackEffect");

    if (trackRow < 0 || trackRow >= (int)rows.size())
        return;

    auto *groupState = forceIndividualRow ? nullptr : trackGroupForLeadRowIndex(trackRow);
    if (groupState != nullptr)
        compactTrackGroupFxChain(*groupState);
    else
        compactRowFxChain(trackRow);
    auto &chain = groupState != nullptr ? groupState->fxChain : rows[(size_t)trackRow].fxChain;
    if (effectIndex < 0 || effectIndex >= chain.size())
        return;

    const auto nodeID = chain.getReference(effectIndex);

    chain.removeRange(effectIndex, 1);
    auto &fxIds = groupState != nullptr ? groupState->fxIds : rows[(size_t)trackRow].fxIds;
    if (effectIndex >= 0 && effectIndex < fxIds.size())
        fxIds.removeRange(effectIndex, 1);

    if (groupState == nullptr)
    {
        auto &automationLanes = rows[(size_t)trackRow].effectAutomationLanes;
        automationLanes.erase(
            std::remove_if(
                automationLanes.begin(),
                automationLanes.end(),
                [effectIndex](const RowState::TrackEffectAutomationLane &lane)
                { return lane.effectIndex == effectIndex; }),
            automationLanes.end());
        for (auto &lane : automationLanes)
        {
            if (lane.effectIndex > effectIndex)
                lane.effectIndex -= 1;
            lane.lastAppliedNormalized = std::numeric_limits<float>::quiet_NaN();
        }
        publishAutomationSnapshotLocked();
    }

    if (graphMutationBatchDepth > 0)
    {
        if (groupState != nullptr)
            markGraphMutationBatchTrackGroupFxDirtyLocked(groupState->id);
        else
            markGraphMutationBatchRowFxDirtyLocked(trackRow);
    }
    else if (groupState != nullptr)
        rewireTrackGroupFxChain(groupState->id, kBatchGraphUpdate, true);
    else
        rewireTrackBusFxChain(trackRow, kBatchGraphUpdate, true);

    juce::Array<AudioProcessorGraph::Connection> nodeConnections;
    for (const auto &connection : graph.getConnections())
    {
        if (connection.source.nodeID == nodeID ||
            connection.destination.nodeID == nodeID)
            nodeConnections.addIfNotAlreadyThere(connection);
    }
    for (const auto &connection : nodeConnections)
        graph.removeConnection(connection, kBatchGraphUpdate);
    closePluginEditorWindowForNode(nodeID);
    if (graph.getNodeForId(nodeID) != nullptr)
        graph.removeNode(nodeID, kBatchGraphUpdate);
    commitGraphMutationLocked();
}

void JuceEngine::reorderTrackEffects(int trackRow, int fromIndex, int toIndex, bool forceIndividualRow)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    // juceLogToFlutter("Hello from JuceEngine::reorderTrackEffects");

    if (trackRow < 0 || trackRow >= (int)rows.size())
        return;

    auto *groupState = forceIndividualRow ? nullptr : trackGroupForLeadRowIndex(trackRow);
    if (groupState != nullptr)
        compactTrackGroupFxChain(*groupState);
    else
        compactRowFxChain(trackRow);
    auto &chain = groupState != nullptr ? groupState->fxChain : rows[(size_t)trackRow].fxChain;

    if (fromIndex < 0 || fromIndex >= chain.size())
        return;
    if (toIndex < 0 || toIndex > chain.size())
        return;
    if (fromIndex == toIndex)
        return;

    auto nodeID = chain.getReference(fromIndex);
    juce::String fxId;
    auto &fxIds = groupState != nullptr ? groupState->fxIds : rows[(size_t)trackRow].fxIds;
    if (fromIndex >= 0 && fromIndex < fxIds.size())
        fxId = fxIds[fromIndex];

    chain.removeRange(fromIndex, 1);
    toIndex = juce::jlimit(0, chain.size(), toIndex);
    chain.insert(toIndex, nodeID);
    const int finalToIndex = toIndex;
    if (fromIndex >= 0 && fromIndex < fxIds.size())
    {
        fxIds.remove(fromIndex);
        const int idToIndex = juce::jlimit(0, fxIds.size(), finalToIndex);
        fxIds.insert(idToIndex, fxId);
    }

    if (groupState == nullptr)
    {
        auto &automationLanes = rows[(size_t)trackRow].effectAutomationLanes;
        for (auto &lane : automationLanes)
        {
            const int idx = lane.effectIndex;
            if (idx == fromIndex)
            {
                lane.effectIndex = finalToIndex;
            }
            else if (fromIndex < finalToIndex)
            {
                if (idx > fromIndex && idx <= finalToIndex)
                    lane.effectIndex = idx - 1;
            }
            else if (fromIndex > finalToIndex)
            {
                if (idx >= finalToIndex && idx < fromIndex)
                    lane.effectIndex = idx + 1;
            }
            lane.lastAppliedNormalized = std::numeric_limits<float>::quiet_NaN();
        }
        publishAutomationSnapshotLocked();
    }

    if (graphMutationBatchDepth > 0)
    {
        if (groupState != nullptr)
            markGraphMutationBatchTrackGroupFxDirtyLocked(groupState->id);
        else
            markGraphMutationBatchRowFxDirtyLocked(trackRow);
    }
    else if (groupState != nullptr)
        rewireTrackGroupFxChain(groupState->id, kBatchGraphUpdate, true);
    else
        rewireTrackBusFxChain(trackRow, kBatchGraphUpdate, true);
    commitGraphMutationLocked();
}

juce::StringArray JuceEngine::getTrackEffectsForRow(int trackRow, bool forceIndividualRow)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    juce::StringArray names;

    if (trackRow < 0 || trackRow >= (int)rows.size())
        return names;

    auto *chainPtr = effectChainForRowApi(trackRow, forceIndividualRow);
    if (chainPtr == nullptr)
        return names;
    auto &chain = *chainPtr;

    for (auto &nodeID : chain)
    {
        if (auto node = graph.getNodeForId(nodeID))
        {
            if (auto *processor = node->getProcessor())
                names.add(processor->getName());
        }
    }

    return names;
}

juce::StringArray JuceEngine::getTrackEffectIdsForRow(int trackRow, bool forceIndividualRow, bool modelIdentity)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    juce::StringArray ids;

    if (trackRow < 0 || trackRow >= (int)rows.size())
        return ids;

    auto *chainPtr = effectChainForRowApi(trackRow, forceIndividualRow);
    auto *idsPtr = effectIdsForRowApi(trackRow, forceIndividualRow);
    if (chainPtr == nullptr || idsPtr == nullptr)
        return ids;
    auto &chain = *chainPtr;
    auto &fxIds = *idsPtr;
    if (modelIdentity)
    {
        for (auto nodeId : chain)
        {
            auto node = graph.getNodeForId(nodeId);
            ids.add(cachedProducerPluginIdentity(node));
        }
        return ids;
    }
    if (fxIds.size() == chain.size())
        return fxIds;

    // Legacy fallback for previously-created rows without explicit IDs.
    for (auto &nodeID : chain)
    {
        if (auto node = graph.getNodeForId(nodeID))
            if (auto *processor = node->getProcessor())
                ids.add(processor->getName());
    }

    return ids;
}

juce::StringArray JuceEngine::getTrackEffectInstanceIdsForRow(int trackRow, bool forceIndividualRow)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    juce::StringArray ids;

    if (trackRow < 0 || trackRow >= (int)rows.size())
        return ids;

    auto *chainPtr = effectChainForRowApi(trackRow, forceIndividualRow);
    if (chainPtr == nullptr)
        return ids;
    auto &chain = *chainPtr;

    for (auto &nodeID : chain)
        ids.add(juce::String((juce::int64)nodeID.uid));

    return ids;
}

juce::String JuceEngine::getTrackEffectStateBase64(int trackRow, int effectIndex, bool forceIndividualRow)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (trackRow < 0 || trackRow >= (int)rows.size())
        return {};

    if (!forceIndividualRow)
    {
        if (auto *group = trackGroupForLeadRowIndex(trackRow))
            compactTrackGroupFxChain(*group);
        else
            compactRowFxChain(trackRow);
    }
    else
    {
        compactRowFxChain(trackRow);
    }
    auto *chainPtr = effectChainForRowApi(trackRow, forceIndividualRow);
    if (chainPtr == nullptr)
        return {};
    auto &chain = *chainPtr;
    if (effectIndex < 0 || effectIndex >= chain.size())
        return {};

    auto node = graph.getNodeForId(chain.getReference(effectIndex));
    if (node == nullptr || node->getProcessor() == nullptr)
        return {};

    juce::MemoryBlock state;
    node->getProcessor()->getStateInformation(state);
    if (state.isEmpty())
        return {};
    return state.toBase64Encoding();
}

bool JuceEngine::setTrackEffectStateBase64(int trackRow,
                                           int effectIndex,
                                           const juce::String &stateBase64,
                                           bool forceIndividualRow)
{
    const auto trimmed = stateBase64.trim();
    if (trimmed.isEmpty())
        return true;

    juce::MemoryBlock state;
    if (!state.fromBase64Encoding(trimmed))
        return false;

    bool hostedPlugin = false;
    juce::String pluginId;
    juce::uint32 targetNodeUid = 0;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (trackRow < 0 || trackRow >= (int)rows.size())
            return false;

        if (!forceIndividualRow)
            if (auto *group = trackGroupForLeadRowIndex(trackRow))
                compactTrackGroupFxChain(*group);
            else
                compactRowFxChain(trackRow);
        else
            compactRowFxChain(trackRow);
        auto *chainPtr = effectChainForRowApi(trackRow, forceIndividualRow);
        if (chainPtr == nullptr)
            return false;
        auto &chain = *chainPtr;
        if (effectIndex < 0 || effectIndex >= chain.size())
            return false;

        const auto nodeID = chain.getReference(effectIndex);
        auto node = graph.getNodeForId(nodeID);
        if (node == nullptr || node->getProcessor() == nullptr)
            return false;

        auto *processor = node->getProcessor();
        hostedPlugin =
            dynamic_cast<juce::AudioPluginInstance *>(processor) != nullptr;
        auto *idsPtr = effectIdsForRowApi(trackRow, forceIndividualRow);
        pluginId =
            (idsPtr != nullptr && effectIndex >= 0 && effectIndex < idsPtr->size())
                ? idsPtr->getReference(effectIndex)
                : juce::String();
        targetNodeUid = nodeID.uid;
    }

    if (hostedPlugin && isHostedPluginIdentifierQuarantined(pluginId))
        return false;

    std::unique_ptr<HostedPluginLoadAttemptScope> stateAttempt;
    if (hostedPlugin && pluginId.trim().isNotEmpty())
    {
        stateAttempt = std::make_unique<HostedPluginLoadAttemptScope>(
            pluginId,
            "Row effect plugin state restore");
    }

    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (trackRow < 0 || trackRow >= (int)rows.size())
            return false;

        if (!forceIndividualRow)
            if (auto *group = trackGroupForLeadRowIndex(trackRow))
                compactTrackGroupFxChain(*group);
            else
                compactRowFxChain(trackRow);
        else
            compactRowFxChain(trackRow);
        auto *chainPtr = effectChainForRowApi(trackRow, forceIndividualRow);
        if (chainPtr == nullptr)
            return false;
        auto &chain = *chainPtr;
        if (effectIndex < 0 || effectIndex >= chain.size())
            return false;

        const auto nodeID = chain.getReference(effectIndex);
        if (nodeID.uid != targetNodeUid)
            return false;
        auto node = graph.getNodeForId(nodeID);
        if (node == nullptr || node->getProcessor() == nullptr)
            return false;

        node->getProcessor()->setStateInformation(state.getData(),
                                                  (int)state.getSize());
    }
    return true;
}

namespace
{
#if JUCE_MAC
class ScopedHostedPluginWindowCapture final
{
public:
    ScopedHostedPluginWindowCapture(HostedPluginEditorMetadata metadata,
                                    void *ownerHandleIn)
        : ownerHandle(ownerHandleIn),
          active(mixroomBeginHostedPluginWindowCapture(
              static_cast<int>(metadata.scope),
              metadata.row,
              metadata.effectIndex,
              metadata.clipId,
              ownerHandle))
    {
    }

    ~ScopedHostedPluginWindowCapture()
    {
        if (!active || transferred)
            return;
        if (!creationEnded)
            mixroomEndHostedPluginWindowCapture(ownerHandle);
        mixroomCloseHostedPluginNativeWindowsForOwner(ownerHandle);
        mixroomReleaseHostedPluginWindowCapture(ownerHandle);
    }

    bool wasAcquired() const noexcept
    {
        return active;
    }

    bool wasCancelled() const
    {
        return active &&
               mixroomHostedPluginWindowCaptureWasCancelled(ownerHandle);
    }

    bool endCreation()
    {
        if (!active || creationEnded)
            return false;
        creationEnded = true;
        return !mixroomEndHostedPluginWindowCapture(ownerHandle);
    }

    void transferToEditorWindow() noexcept
    {
        jassert(active && creationEnded);
        transferred = active && creationEnded;
    }

private:
    void *ownerHandle = nullptr;
    bool active = false;
    bool creationEnded = false;
    bool transferred = false;
};
#endif
} // namespace

bool JuceEngine::openPluginEditorWindowForNode(
    juce::AudioProcessorGraph::Node::Ptr node,
    const juce::String &titlePrefix,
    HostedPluginEditorMetadata metadata,
    bool showInitially)
{
#if JUCE_MAC
    if (node == nullptr)
        return false;

    if (node->getProcessor() == nullptr)
        return false;

    const std::string key =
        juce::String((juce::int64)node->nodeID.uid).toStdString();
    HostedPluginEditorTarget target;
    target.node = std::move(node);
    return openPluginEditorWindowForTarget(
        key,
        std::move(target),
        titlePrefix,
        metadata,
        showInitially);
#else
    juce::ignoreUnused(node, titlePrefix, metadata, showInitially);
    return false;
#endif
}

bool JuceEngine::openPluginEditorWindowForTarget(
    const std::string &key,
    HostedPluginEditorTarget target,
    const juce::String &titlePrefix,
    HostedPluginEditorMetadata metadata,
    bool showInitially)
{
#if JUCE_MAC
    jassert(juce::MessageManager::getInstance()->isThisTheMessageThread());
    if (auto found = hostedPluginEditorWindows.find(key);
        found != hostedPluginEditorWindows.end() && found->second != nullptr)
    {
        if (showInitially)
            found->second->presentFromHost();
        return true;
    }

    auto *processor = target.getProcessor();
    if (processor == nullptr)
        return false;
    target.session = std::make_shared<HostedPluginEditorSession>();
    void *ownerHandle = target.getOwnerHandle();
    ScopedHostedPluginWindowCapture capture(metadata, ownerHandle);
    if (!capture.wasAcquired())
        return false;

    auto *editorProcessor = processor;
    auto *editorOwnerProcessor = processor;
    if (auto *hostedMidi =
            dynamic_cast<ExternalMidiPluginClipProcessor *>(processor))
    {
        if (auto *inner = hostedMidi->getHostedInstrumentProcessor())
            editorProcessor = inner;
        editorOwnerProcessor = processor;
    }
    const bool editorAvailable =
        editorProcessor != nullptr &&
        editorOwnerProcessor != nullptr &&
        editorOwnerProcessor->hasEditor();
    if (!editorAvailable || capture.wasCancelled())
        return false;

    std::unique_ptr<juce::AudioProcessorEditor> editor(
        editorOwnerProcessor->createEditor());
    if (editor == nullptr || !capture.endCreation())
        return false;

    const juce::String title =
        titlePrefix.isNotEmpty()
            ? (titlePrefix + ": " + editorProcessor->getName())
            : editorProcessor->getName();
    hostedPluginEditorWindows[key] = std::make_unique<HostedPluginEditorWindow>(
        title,
        editor.release(),
        editorProcessor,
        std::move(target),
        metadata,
        showInitially,
        [this, key]()
        {
            auto found = hostedPluginEditorWindows.find(key);
            if (found != hostedPluginEditorWindows.end())
                hostedPluginEditorWindows.erase(found);
        });
    capture.transferToEditorWindow();
    return true;
#else
    juce::ignoreUnused(key, target, titlePrefix, metadata, showInitially);
    return false;
#endif
}

void JuceEngine::closePluginEditorWindowForNode(
    juce::AudioProcessorGraph::NodeID nodeID)
{
#if JUCE_MAC
    const std::string key = juce::String((juce::int64)nodeID.uid).toStdString();
    closePluginEditorWindowForKey(key);
#else
    juce::ignoreUnused(nodeID);
#endif
}

void JuceEngine::closePluginEditorWindowForKey(const std::string &key)
{
#if JUCE_MAC
    // Graph mutation callers may hold graphRenderMutex. Always cross an async
    // message-thread boundary before invoking AppKit or third-party editor UI.
    juce::MessageManager::callAsync(
        [this, key]() mutable
        {
            auto found = hostedPluginEditorWindows.find(key);
            if (found == hostedPluginEditorWindows.end() ||
                found->second == nullptr)
                return;
            found->second->requestDestroyFromHost();
        });
#else
    juce::ignoreUnused(key);
#endif
}

std::string JuceEngine::pluginEditorWindowKeyForClip(int clipId)
{
    return "clip:" + std::to_string(clipId);
}

void JuceEngine::closeHostedPluginEditorWindowsForRow(const RowState &row)
{
#if JUCE_MAC
    closePluginEditorWindowForKey(pluginEditorWindowKeyForRowVoice(row.rowId));
    for (auto nodeID : row.fxChain)
        closePluginEditorWindowForNode(nodeID);
#else
    juce::ignoreUnused(row);
#endif
}

void JuceEngine::closeAllHostedPluginEditorWindows()
{
#if JUCE_MAC
    auto destroyWindows = [this]()
    {
        for (auto &entry : hostedPluginEditorWindows)
        {
            if (entry.second != nullptr)
                entry.second->prepareForImmediateDestruction();
        }
        // Destroy editor components while their retained targets and graph
        // processors are still alive. This runs before shutdown takes the
        // graph lock and clears the graph.
        hostedPluginEditorWindows.clear();
    };

    if (auto *messageManager = juce::MessageManager::getInstance())
    {
        if (messageManager->isThisTheMessageThread())
            destroyWindows();
        else
            messageManager->callSync(destroyWindows);
    }
    else
    {
        for (auto &entry : hostedPluginEditorWindows)
        {
            if (entry.second != nullptr)
                entry.second->prepareForImmediateDestruction();
        }
        hostedPluginEditorWindows.clear();
    }
#endif
}

#if MIXROOM_ENABLE_TEST_HOOKS && JUCE_MAC
namespace
{
class RowInstrumentProbe final : public juce::AudioPluginInstance
{
public:
    RowInstrumentProbe() : AudioPluginInstance(BusesProperties()
        .withOutput("Output", juce::AudioChannelSet::stereo(), true)) {}
    int prepareCount = 0;
    int renderCount = 0;
    int releaseCount = 0;
    int stateValue = 0;
    int stateSetCount = 0;
    int noteOnCount = 0;
    int noteOffCount = 0;
    void fillInPluginDescription(juce::PluginDescription &) const override {}
    const juce::String getName() const override { return "Row probe"; }
    void prepareToPlay(double, int) override { ++prepareCount; }
    void releaseResources() override { ++releaseCount; }
    void processBlock(juce::AudioBuffer<float> &buffer, juce::MidiBuffer &midi) override
    {
        ++renderCount;
        for (const auto event : midi)
        {
            if (event.getMessage().isNoteOn()) ++noteOnCount;
            if (event.getMessage().isNoteOff()) ++noteOffCount;
        }
        for (int ch = 0; ch < buffer.getNumChannels(); ++ch)
            juce::FloatVectorOperations::fill(buffer.getWritePointer(ch), 1.0f, buffer.getNumSamples());
    }
    bool acceptsMidi() const override { return true; }
    bool producesMidi() const override { return false; }
    double getTailLengthSeconds() const override { return 0.0; }
    int getNumPrograms() override { return 1; }
    int getCurrentProgram() override { return 0; }
    void setCurrentProgram(int) override {}
    const juce::String getProgramName(int) override { return {}; }
    void changeProgramName(int, const juce::String &) override {}
    bool hasEditor() const override { return false; }
    juce::AudioProcessorEditor *createEditor() override { return nullptr; }
    void getStateInformation(juce::MemoryBlock &state) override
    { state.replaceWith(&stateValue, sizeof(stateValue)); }
    void setStateInformation(const void *data, int size) override
    {
        if (size == sizeof(stateValue))
        {
            ++stateSetCount;
            std::memcpy(&stateValue, data, sizeof(stateValue));
        }
    }
};
}

extern "C" unsigned int mixroomRunRowHostedInstrumentRegressionProbe()
{
    unsigned int result = 0;
    std::atomic<double> time{0.0}, sampleRate{48000.0};
    std::atomic<bool> playing{true};
    auto plugin = std::make_unique<RowInstrumentProbe>();
    auto *probe = plugin.get();
    auto first = std::make_unique<ExternalMidiPluginClipProcessor>(
        std::move(plugin), "probe", "Probe", &time, &sampleRate, &playing);
    ExternalMidiPluginClipProcessor second(nullptr, "probe", "Probe", &time, &sampleRate, &playing);
    second.shareHostedInstrumentFrom(*first);
    first->prepareToPlay(48000.0, 512);
    second.prepareToPlay(48000.0, 512);
    if (probe->prepareCount == 1 && first->getHostedInstrumentProcessor() == second.getHostedInstrumentProcessor())
        result |= 1u;
    const int preset = 42;
    second.setStateInformation(&preset, sizeof(preset));
    first->setStateInformation(&preset, sizeof(preset));
    juce::MemoryBlock state;
    first->getStateInformation(state);
    if (probe->stateSetCount == 1 && state.getSize() == sizeof(preset) &&
        std::memcmp(state.getData(), &preset, sizeof(preset)) == 0)
        result |= 2u;
    TimelineMidiNote note;
    note.pitch = 60; note.startBeat = 0.0; note.lengthBeats = 0.001; note.velocity = 0.8;
    juce::Array<TimelineMidiNote> notes; notes.add(note);
    first->setMidiData(notes, "probe", "Probe", {}, 120.0);
    first->setTimeline(0.0, 0.02, 0.0);
    first->setGainUi(SimpleGainProcessor::kUiMin);
    note.pitch = 64; notes.set(0, note);
    second.setMidiData(notes, "probe", "Probe", {}, 120.0);
    second.setTimeline(0.03, 0.02, 0.0);
    juce::AudioBuffer<float> audio(2, 512);
    juce::MidiBuffer midi;
    midi.ensureSize(65536);
    first->collectMidiEvents(midi, 512);
    second.collectMidiEvents(midi, 512);
    second.renderHostedInstrument(audio, midi);
    if (probe->renderCount == 1 && probe->noteOnCount == 1) result |= 4u;
    const bool quietClipAttenuated = audio.getMagnitude(0, audio.getNumSamples()) == 0.0f;
    first->detachMidiEvents();
    first->releaseResources();
    time.store(0.03);
    midi.clear();
    second.collectMidiEvents(midi, 512);
    second.renderHostedInstrument(audio, midi);
    if (probe->releaseCount == 0 && probe->renderCount == 2 && probe->noteOnCount == 2 &&
        probe->noteOffCount > 0 && probe->stateValue == preset)
        result |= 8u;
    if (quietClipAttenuated && std::abs(audio.getSample(0, 0) - 1.0f) < 0.000001f)
        result |= 32u;
    first.reset();
    // A muted region emits only its own note-offs, never channel-wide panic.
    second.setMuted(true);
    midi.clear();
    second.collectMidiEvents(midi, 512);
    bool channelPanic = false;
    for (const auto event : midi)
        channelPanic = channelPanic || event.getMessage().isAllNotesOff() || event.getMessage().isAllSoundOff();
    if (!channelPanic) result |= 16u;
    second.renderHostedInstrument(audio, midi);
    // Exercise the actual offline MIDI graph, not only the live collector.
    // A gain/pan boundary inside one block must preserve sample timing.
    second.setMuted(false);
    time.store(0.0);
    juce::AudioProcessorGraph offlineGraph;
    offlineGraph.setPlayConfigDetails(0, 2, 48000.0, 512);
    auto quietSource = std::make_unique<ExternalMidiPluginClipProcessor>(
        nullptr, "probe", "Probe", &time, &sampleRate, &playing);
    quietSource->shareHostedInstrumentFrom(second);
    quietSource->setTimeline(0.0, 0.004, 0.0);
    quietSource->setGainUi(SimpleGainProcessor::kUiMin);
    quietSource->setRenderMode(ExternalMidiPluginClipProcessor::RenderMode::midiSource);
    auto loudSource = std::make_unique<ExternalMidiPluginClipProcessor>(
        nullptr, "probe", "Probe", &time, &sampleRate, &playing);
    loudSource->shareHostedInstrumentFrom(second);
    loudSource->setTimeline(0.004, 0.02, 0.0);
    loudSource->setPanNormalized(1.0f);
    loudSource->setRenderMode(ExternalMidiPluginClipProcessor::RenderMode::midiSource);
    auto renderer = std::make_unique<ExternalMidiPluginClipProcessor>(
        nullptr, "probe", "Probe", &time, &sampleRate, &playing);
    renderer->shareHostedInstrumentFrom(second);
    renderer->setRenderMode(ExternalMidiPluginClipProcessor::RenderMode::midiInstrument);
    const auto quietNode = offlineGraph.addNode(std::move(quietSource));
    const auto loudNode = offlineGraph.addNode(std::move(loudSource));
    const auto renderNode = offlineGraph.addNode(std::move(renderer));
    const auto outputNode = offlineGraph.addNode(std::make_unique<
        juce::AudioProcessorGraph::AudioGraphIOProcessor>(
            juce::AudioProcessorGraph::AudioGraphIOProcessor::audioOutputNode));
    for (auto node : {quietNode, loudNode})
        offlineGraph.addConnection({
            {node->nodeID, juce::AudioProcessorGraph::midiChannelIndex},
            {renderNode->nodeID, juce::AudioProcessorGraph::midiChannelIndex}});
    for (int ch = 0; ch < 2; ++ch)
        offlineGraph.addConnection({{renderNode->nodeID, ch}, {outputNode->nodeID, ch}});
    offlineGraph.prepareToPlay(48000.0, 512);
    midi.clear();
    offlineGraph.processBlock(audio, midi);
    if (audio.getMagnitude(0, 192) == 0.0f &&
        std::abs(audio.getSample(1, 192) - 1.0f) < 0.000001f)
        result |= 64u;
    const bool panApplied = audio.getSample(0, 192) == 0.0f;
    time.store(0.1);
    midi.clear();
    offlineGraph.processBlock(audio, midi);
    if (panApplied && audio.getSample(0, 0) == 0.0f &&
        std::abs(audio.getSample(1, 0) - 1.0f) < 0.000001f)
        result |= 128u;
    return result;
}
#endif

#if MIXROOM_ENABLE_TEST_HOOKS && JUCE_MAC
namespace
{
struct HostedPluginEditorLifetimeProbeState
{
    bool editorDestroyed = false;
    bool processorDestroyed = false;
    bool editorObservedLiveProcessor = false;
};

class HostedPluginEditorLifetimeProbeProcessor;

class HostedPluginEditorLifetimeProbeEditor final
    : public juce::AudioProcessorEditor
{
public:
    HostedPluginEditorLifetimeProbeEditor(
        HostedPluginEditorLifetimeProbeProcessor &processor,
        std::shared_ptr<HostedPluginEditorLifetimeProbeState> stateIn);

    ~HostedPluginEditorLifetimeProbeEditor() override
    {
        state->editorObservedLiveProcessor = !state->processorDestroyed;
        state->editorDestroyed = true;
    }

private:
    std::shared_ptr<HostedPluginEditorLifetimeProbeState> state;
};

class HostedPluginEditorLifetimeProbeProcessor final
    : public SimpleGainProcessor
{
public:
    explicit HostedPluginEditorLifetimeProbeProcessor(
        std::shared_ptr<HostedPluginEditorLifetimeProbeState> stateIn)
        : state(std::move(stateIn))
    {
    }

    ~HostedPluginEditorLifetimeProbeProcessor() override
    {
        state->processorDestroyed = true;
    }

    bool hasEditor() const override { return true; }
    juce::AudioProcessorEditor *createEditor() override
    {
        return new HostedPluginEditorLifetimeProbeEditor(*this, state);
    }

private:
    std::shared_ptr<HostedPluginEditorLifetimeProbeState> state;
};

HostedPluginEditorLifetimeProbeEditor::HostedPluginEditorLifetimeProbeEditor(
    HostedPluginEditorLifetimeProbeProcessor &processor,
    std::shared_ptr<HostedPluginEditorLifetimeProbeState> stateIn)
    : juce::AudioProcessorEditor(processor),
      state(std::move(stateIn))
{
    setSize(320, 200);
}

std::unique_ptr<HostedPluginEditorWindow> makeLifetimeProbeWindow(
    const std::shared_ptr<HostedPluginEditorLifetimeProbeProcessor> &processor,
    std::function<void()> onClose)
{
    HostedPluginEditorTarget target;
    target.sharedProcessor = processor;
    target.session = std::make_shared<HostedPluginEditorSession>();
    HostedPluginEditorMetadata metadata;
    metadata.scope = HostedPluginEditorScopeKind::trackEffect;
    return std::make_unique<HostedPluginEditorWindow>(
        "PRO-76 lifetime probe",
        processor->createEditor(),
        processor.get(),
        std::move(target),
        metadata,
        false,
        std::move(onClose));
}
} // namespace

extern "C" unsigned int mixroomRunHostedPluginEditorLifetimeRegressionProbe()
{
    jassert(juce::MessageManager::getInstance()->isThisTheMessageThread());
    unsigned int result = 0;

    auto delayedState =
        std::make_shared<HostedPluginEditorLifetimeProbeState>();
    auto delayedProcessor =
        std::make_shared<HostedPluginEditorLifetimeProbeProcessor>(
            delayedState);
    std::unique_ptr<HostedPluginEditorWindow> delayedWindow;
    delayedWindow = makeLifetimeProbeWindow(
        delayedProcessor,
        [&delayedWindow]() { delayedWindow.reset(); });
    delayedWindow->requestDestroyFromHost();
    delayedProcessor.reset();
    if (!delayedState->editorDestroyed &&
        !delayedState->processorDestroyed) {
        result |= 1u << 0;
    }
    juce::MessageManager::getInstance()->runDispatchLoopUntil(1000);
    if (delayedWindow == nullptr && delayedState->editorDestroyed &&
        delayedState->editorObservedLiveProcessor &&
        delayedState->processorDestroyed) {
        result |= 1u << 1;
    }

    auto reopenState =
        std::make_shared<HostedPluginEditorLifetimeProbeState>();
    auto reopenProcessor =
        std::make_shared<HostedPluginEditorLifetimeProbeProcessor>(reopenState);
    std::unique_ptr<HostedPluginEditorWindow> reopenWindow;
    reopenWindow = makeLifetimeProbeWindow(
        reopenProcessor,
        [&reopenWindow]() { reopenWindow.reset(); });
    reopenWindow->requestDestroyFromHost();
    reopenWindow->presentFromHost();
    reopenProcessor.reset();
    juce::MessageManager::getInstance()->runDispatchLoopUntil(500);
    if (reopenWindow != nullptr && !reopenState->editorDestroyed &&
        !reopenState->processorDestroyed) {
        result |= 1u << 2;
    }

    reopenWindow->prepareForImmediateDestruction();
    reopenWindow.reset();
    if (reopenState->editorDestroyed &&
        reopenState->editorObservedLiveProcessor &&
        reopenState->processorDestroyed) {
        result |= 1u << 3;
    }

    HostedPluginEditorMetadata captureMetadata;
    captureMetadata.scope = HostedPluginEditorScopeKind::trackEffect;
    static int exceptionOwnerToken = 0;
    bool caughtProbeException = false;
    try
    {
        ScopedHostedPluginWindowCapture capture(
            captureMetadata, &exceptionOwnerToken);
        if (capture.wasAcquired())
            throw 1;
    }
    catch (int)
    {
        caughtProbeException = true;
    }

    bool reacquiredAfterException = false;
    {
        ScopedHostedPluginWindowCapture capture(
            captureMetadata, &exceptionOwnerToken);
        reacquiredAfterException = capture.wasAcquired();
        if (reacquiredAfterException)
            capture.endCreation();
    }
    if (caughtProbeException && reacquiredAfterException)
        result |= 1u << 4;

    return result;
}
#endif

void JuceEngine::requestHostedPluginEditorCloseForOwner(void *ownerHandle)
{
#if JUCE_MAC
    if (ownerHandle == nullptr)
        return;

    juce::MessageManager::callAsync(
        [this, ownerHandle]()
        {
            for (auto it = hostedPluginEditorWindows.begin();
                 it != hostedPluginEditorWindows.end();
                 ++it)
            {
                if (it->second == nullptr ||
                    it->second->getOwnerHandle() != ownerHandle)
                    continue;

                juce::Component::SafePointer<HostedPluginEditorWindow> safeWindow(
                    it->second.get());
                if (safeWindow != nullptr)
                    safeWindow->requestCloseFromHost();
                return;
            }
        });
#else
    juce::ignoreUnused(ownerHandle);
#endif
}

void JuceEngine::setHostedPluginEditorDetachedForOwner(void *ownerHandle,
                                                       bool detached)
{
#if JUCE_MAC
    if (ownerHandle == nullptr)
        return;

    juce::MessageManager::callAsync(
        [this, ownerHandle, detached]()
        {
            for (auto &entry : hostedPluginEditorWindows)
            {
                if (entry.second == nullptr ||
                    entry.second->getOwnerHandle() != ownerHandle)
                    continue;

                juce::Component::SafePointer<HostedPluginEditorWindow> safeWindow(
                    entry.second.get());
                if (safeWindow != nullptr)
                    safeWindow->setDetached(detached);
                return;
            }
        });
#else
    juce::ignoreUnused(ownerHandle, detached);
#endif
}

bool JuceEngine::showHostedPluginAutomationContextMenu(
    const HostedPluginEditorMetadata &metadata,
    int contentX,
    int contentY)
{
#if JUCE_MAC
    for (auto &entry : hostedPluginEditorWindows)
    {
        auto *window = entry.second.get();
        if (window == nullptr || !window->matchesMetadata(metadata))
            continue;
        return window->showAutomationContextMenuAtContentPoint(
            {contentX, contentY});
    }
    return false;
#else
    juce::ignoreUnused(metadata, contentX, contentY);
    return false;
#endif
}

void JuceEngine::requestHostedPluginAutomationForOwner(void *ownerHandle)
{
#if JUCE_MAC
    if (ownerHandle == nullptr)
        return;

    juce::MessageManager::callAsync(
        [this, ownerHandle]()
        {
            for (auto &entry : hostedPluginEditorWindows)
            {
        if (entry.second == nullptr ||
            entry.second->getOwnerHandle() != ownerHandle)
                    continue;

                juce::Component::SafePointer<HostedPluginEditorWindow> safeWindow(
                    entry.second.get());
                if (safeWindow != nullptr)
                    safeWindow->requestAutomationForLastTouchedParameter();
                return;
            }
        });
#else
    juce::ignoreUnused(ownerHandle);
#endif
}

bool JuceEngine::openTrackPluginEditor(int trackRow, int effectIndex)
{
    juce::AudioProcessorGraph::Node::Ptr pluginNode;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (trackRow < 0 || trackRow >= (int)rows.size())
            return false;

        if (auto *group = trackGroupForLeadRowIndex(trackRow))
            compactTrackGroupFxChain(*group);
        else
            compactRowFxChain(trackRow);
        auto *chainPtr = effectChainForRowApi(trackRow);
        if (chainPtr == nullptr)
            return false;
        auto &chain = *chainPtr;
        if (effectIndex < 0 || effectIndex >= chain.size())
            return false;
        pluginNode = graph.getNodeForId(chain.getReference(effectIndex));
        if (pluginNode == nullptr || pluginNode->getProcessor() == nullptr)
            return false;
    }

    HostedPluginEditorMetadata metadata;
    metadata.scope = HostedPluginEditorScopeKind::trackEffect;
    metadata.row = trackRow;
    metadata.effectIndex = effectIndex;
    // The retained node owns the processor after graphRenderMutex is released.
    return openPluginEditorWindowForNode(
        std::move(pluginNode),
        "Track FX",
        metadata);
}

void JuceEngine::setTrackEffectParameter(int trackRow,
                                         int effectIndex,
                                         const juce::String &paramName,
                                         const juce::var &newValue,
                                         bool forceIndividualRow)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    // juceLogToFlutter("JuceEngine::setTrackEffectParameter");

    if (trackRow < 0 || trackRow >= (int)rows.size())
        return;

    auto *chainPtr = effectChainForRowApi(trackRow, forceIndividualRow);
    if (chainPtr == nullptr)
        return;
    auto &chain = *chainPtr;
    if (effectIndex < 0 || effectIndex >= chain.size())
        return;

    auto nodeID = chain.getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return;

    auto *processor = node->getProcessor();
    if (!processor)
        return;

    for (auto *p : processor->getParameters())
    {
        bool matchesParam = (p->getName(128) == paramName);
        if (!matchesParam)
            if (auto *withID = dynamic_cast<juce::AudioProcessorParameterWithID *>(p))
                matchesParam = (withID->paramID == paramName);

        if (!matchesParam)
            continue;

        float normalized = 0.0f;

        // --- NUMBER / BOOL / CHOICE handling (same as setEffectParameter) ---

        if (newValue.isBool())
        {
            normalized = (bool)newValue ? 1.0f : 0.0f;
        }
        else if (newValue.isDouble() || newValue.isInt())
        {
            normalized = (float)newValue;
        }
        else
        {
            // Choice text lookup
            juce::String str = newValue.toString();
            int steps = p->getNumSteps();
            for (int i = 0; i < steps; ++i)
            {
                float n = (steps > 1) ? (float)i / (steps - 1) : 0.0f;
                if (p->getText(n, 128) == str)
                {
                    normalized = n;
                    break;
                }
            }
        }

        // --- RANGE / TYPE-SPECIFIC handling ---
        if (auto *withID = dynamic_cast<juce::AudioProcessorParameterWithID *>(p))
        {
            if (auto *fp = dynamic_cast<juce::AudioParameterFloat *>(p))
            {
                const auto &range = fp->range;
                float clamped = juce::jlimit(range.start, range.end, normalized);
                float norm01 = range.convertTo0to1(clamped);
                fp->setValueNotifyingHost(norm01);
            }
            else
            {
                withID->setValueNotifyingHost(normalized);
            }
        }
        else
        {
            p->setValueNotifyingHost(normalized);
        }

        return;
    }
}

void JuceEngine::bypassRowEffect(int trackRow, int effectIndex, bool shouldBypass, bool forceIndividualRow)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (trackRow < 0 || trackRow >= (int)rows.size())
        return;

    if (!forceIndividualRow)
        if (auto *group = trackGroupForLeadRowIndex(trackRow))
            compactTrackGroupFxChain(*group);
        else
            compactRowFxChain(trackRow);
    else
        compactRowFxChain(trackRow);
    auto *chainPtr = effectChainForRowApi(trackRow, forceIndividualRow);
    if (chainPtr == nullptr)
        return;
    auto &chain = *chainPtr;
    if (effectIndex < 0 || effectIndex >= chain.size())
        return;

    auto nodeID = chain.getReference(effectIndex);
    if (auto node = graph.getNodeForId(nodeID))
        node->setBypassed(shouldBypass);
}

bool JuceEngine::getRowEffectBypassState(int trackRow, int effectIndex, bool forceIndividualRow)
{
    if (trackRow < 0 || trackRow >= (int)rows.size())
        return false;

    auto *chainPtr = effectChainForRowApi(trackRow, forceIndividualRow);
    if (chainPtr == nullptr)
        return false;
    auto &chain = *chainPtr;
    if (effectIndex < 0 || effectIndex >= chain.size())
        return false;

    auto nodeID = chain.getReference(effectIndex);
    if (auto node = graph.getNodeForId(nodeID))
        return node->isBypassed();

    return false;
}

void JuceEngine::setTrackAutomationPoints(int trackRow,
                                          const std::vector<AutomationPoint> &points)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (trackRow < 0 || trackRow >= (int)rows.size())
        return;

    auto safePoints = points;
    sanitiseAutomationPoints(safePoints, 1.0f);
    rows[(size_t)trackRow].automationPoints = safePoints;
    if (rows[(size_t)trackRow].automationProc != nullptr)
        rows[(size_t)trackRow].automationProc->setAutomationPoints(safePoints);
}

void JuceEngine::setTrackEffectAutomationPoints(
    int trackRow,
    int effectIndex,
    const juce::String &paramId,
    float minValue,
    float maxValue,
    const std::vector<AutomationPoint> &points)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (trackRow < 0 || trackRow >= (int)rows.size())
        return;
    if (effectIndex < 0)
        return;

    auto trimmedParamId = paramId.trim();
    if (trimmedParamId.isEmpty())
        return;

    auto &lanes = rows[(size_t)trackRow].effectAutomationLanes;
    std::vector<AutomationPoint> safePoints = points;
    sanitiseAutomationPoints(safePoints, 1.0f);

    auto laneIt = std::find_if(
        lanes.begin(),
        lanes.end(),
        [&](const RowState::TrackEffectAutomationLane &lane)
        {
            return lane.effectIndex == effectIndex && lane.paramId == trimmedParamId;
        });

    if (safePoints.empty())
    {
        if (laneIt != lanes.end())
            lanes.erase(laneIt);
        publishAutomationSnapshotLocked();
        return;
    }

    const float safeMin = std::isfinite(minValue) ? minValue : 0.0f;
    const float safeMax = std::isfinite(maxValue) ? maxValue : 1.0f;
    const float rangeMin = juce::jmin(safeMin, safeMax);
    const float rangeMax = juce::jmax(safeMin, safeMax);

    if (laneIt == lanes.end())
    {
        RowState::TrackEffectAutomationLane lane;
        lane.effectIndex = effectIndex;
        lane.paramId = trimmedParamId;
        lane.minValue = rangeMin;
        lane.maxValue = rangeMax;
        lane.points = std::move(safePoints);
        lane.lastAppliedNormalized = std::numeric_limits<float>::quiet_NaN();
        lanes.push_back(std::move(lane));
        publishAutomationSnapshotLocked();
        return;
    }

    laneIt->minValue = rangeMin;
    laneIt->maxValue = rangeMax;
    laneIt->points = std::move(safePoints);
    laneIt->lastAppliedNormalized = std::numeric_limits<float>::quiet_NaN();
    publishAutomationSnapshotLocked();
}

void JuceEngine::clearTrackEffectAutomationForRow(int trackRow)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (trackRow < 0 || trackRow >= (int)rows.size())
        return;
    rows[(size_t)trackRow].effectAutomationLanes.clear();
    publishAutomationSnapshotLocked();
}

void JuceEngine::setRowGainAutomationPoints(
    int row,
    const std::vector<AutomationPoint> &points)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (row < 0 || row >= (int)rows.size())
        return;

    auto safePoints = points;
    sanitiseAutomationPoints(safePoints, 1.0f);
    rows[(size_t)row].gainAutomationPoints = std::move(safePoints);
    rows[(size_t)row].lastAppliedGainAutomationNormalized = std::numeric_limits<float>::quiet_NaN();
    publishAutomationSnapshotLocked();
}

void JuceEngine::setRowPanAutomationPoints(
    int row,
    const std::vector<AutomationPoint> &points)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (row < 0 || row >= (int)rows.size())
        return;

    auto safePoints = points;
    sanitiseAutomationPoints(safePoints, 1.0f);
    rows[(size_t)row].panAutomationPoints = std::move(safePoints);
    rows[(size_t)row].lastAppliedPanAutomationNormalized = std::numeric_limits<float>::quiet_NaN();
    publishAutomationSnapshotLocked();
}

void JuceEngine::setMasterEffectAutomationPoints(
    int effectIndex,
    const juce::String &paramId,
    float minValue,
    float maxValue,
    const std::vector<AutomationPoint> &points)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (effectIndex < 0)
        return;

    auto trimmedParamId = paramId.trim();
    if (trimmedParamId.isEmpty())
        return;

    auto laneIt = std::find_if(
        masterEffectAutomationLanes.begin(),
        masterEffectAutomationLanes.end(),
        [&](const RowState::TrackEffectAutomationLane &lane)
        {
            return lane.effectIndex == effectIndex && lane.paramId == trimmedParamId;
        });

    auto safePoints = points;
    sanitiseAutomationPoints(safePoints, 1.0f);

    if (safePoints.empty())
    {
        if (laneIt != masterEffectAutomationLanes.end())
            masterEffectAutomationLanes.erase(laneIt);
        publishAutomationSnapshotLocked();
        return;
    }

    const float safeMin = std::isfinite(minValue) ? minValue : 0.0f;
    const float safeMax = std::isfinite(maxValue) ? maxValue : 1.0f;
    const float rangeMin = juce::jmin(safeMin, safeMax);
    const float rangeMax = juce::jmax(safeMin, safeMax);

    if (laneIt == masterEffectAutomationLanes.end())
    {
        RowState::TrackEffectAutomationLane lane;
        lane.effectIndex = effectIndex;
        lane.paramId = trimmedParamId;
        lane.minValue = rangeMin;
        lane.maxValue = rangeMax;
        lane.points = std::move(safePoints);
        lane.lastAppliedNormalized = std::numeric_limits<float>::quiet_NaN();
        masterEffectAutomationLanes.push_back(std::move(lane));
        publishAutomationSnapshotLocked();
        return;
    }

    laneIt->minValue = rangeMin;
    laneIt->maxValue = rangeMax;
    laneIt->points = std::move(safePoints);
    laneIt->lastAppliedNormalized = std::numeric_limits<float>::quiet_NaN();
    publishAutomationSnapshotLocked();
}

void JuceEngine::clearMasterEffectAutomation()
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    masterEffectAutomationLanes.clear();
    publishAutomationSnapshotLocked();
}

void JuceEngine::setMasterGainAutomationPoints(
    const std::vector<AutomationPoint> &points)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    auto safePoints = points;
    sanitiseAutomationPoints(safePoints, 1.0f);
    masterGainAutomationPoints = std::move(safePoints);
    lastAppliedMasterGainAutomationNormalized = std::numeric_limits<float>::quiet_NaN();
    publishAutomationSnapshotLocked();
}

void JuceEngine::setMasterPanAutomationPoints(
    const std::vector<AutomationPoint> &points)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    auto safePoints = points;
    sanitiseAutomationPoints(safePoints, 1.0f);
    masterPanAutomationPoints = std::move(safePoints);
    lastAppliedMasterPanAutomationNormalized = std::numeric_limits<float>::quiet_NaN();
    publishAutomationSnapshotLocked();
}

void JuceEngine::applyTrackEffectAutomationAtCurrentBlockStart()
{
    applyTrackEffectAutomationAtTimeSeconds(
        blockTransportStartSec.load(std::memory_order_relaxed));
}

void JuceEngine::setAutomationTransport(double timeSeconds)
{
    setTransportSeconds(timeSeconds);
}

std::shared_ptr<JuceEngine::AutomationLatchState>
JuceEngine::rowAutomationLatchesLocked(int rowId)
{
    auto &entry = rowAutomationLatches[rowId];
    if (entry == nullptr)
        entry = std::make_shared<AutomationLatchState>();
    return entry;
}

std::shared_ptr<JuceEngine::AutomationLaneLatch>
JuceEngine::automationLaneLatchLocked(const std::string &key)
{
    auto &entry = automationLaneLatches[key];
    if (entry == nullptr)
        entry = std::make_shared<AutomationLaneLatch>();
    return entry;
}

std::string JuceEngine::automationLaneKeyForRow(
    int rowId,
    int effectIndex,
    const juce::String &paramId)
{
    return "row:" + std::to_string(rowId) + ":" +
           std::to_string(effectIndex) + ":" + paramId.toStdString();
}

std::string JuceEngine::automationLaneKeyForMaster(
    int effectIndex,
    const juce::String &paramId)
{
    return "master:" + std::to_string(effectIndex) + ":" +
           paramId.toStdString();
}

bool JuceEngine::automationParameterMatches(
    juce::AudioProcessorParameter &parameter,
    const juce::String &paramId)
{
    if (parameter.getName(128) == paramId)
        return true;

    if (auto *withID = dynamic_cast<juce::AudioProcessorParameterWithID *>(&parameter))
        return withID->paramID == paramId;

    return false;
}

JuceEngine::AutomationParameterTarget
JuceEngine::resolveTrackAutomationParameterTargetLocked(
    int rowIndex,
    int effectIndex,
    const juce::String &paramId)
{
    AutomationParameterTarget target;
    if (rowIndex < 0 || rowIndex >= (int)rows.size())
        return target;

    auto *chainPtr = effectChainForRowApi(rowIndex);
    if (chainPtr == nullptr)
        return target;

    auto &chain = *chainPtr;
    if (effectIndex < 0 || effectIndex >= chain.size())
        return target;

    auto node = graph.getNodeForId(chain.getReference(effectIndex));
    if (node == nullptr || node->getProcessor() == nullptr)
        return target;

    for (auto *parameter : node->getProcessor()->getParameters())
    {
        if (parameter == nullptr || !automationParameterMatches(*parameter, paramId))
            continue;

        target.node = node;
        target.parameter = parameter;
        const juce::String rawParameterId =
            dynamic_cast<juce::AudioProcessorParameterWithID *>(parameter) != nullptr
                ? dynamic_cast<juce::AudioProcessorParameterWithID *>(parameter)->paramID
                : paramId;
        target.realtimeRawValue =
            mixroom::fx::rawParameterValueForBuiltInEffect(
                *node->getProcessor(),
                rawParameterId);
        if (auto *floatParameter = dynamic_cast<juce::AudioParameterFloat *>(parameter))
        {
            target.usesFloatRange = true;
            target.floatRange = floatParameter->range;
            if (target.realtimeRawValue != nullptr)
                target.realtimeWriteKind =
                    AutomationParameterTarget::RealtimeWriteKind::floatActual;
        }
        else if (dynamic_cast<juce::AudioParameterBool *>(parameter) != nullptr)
        {
            if (target.realtimeRawValue != nullptr)
                target.realtimeWriteKind =
                    AutomationParameterTarget::RealtimeWriteKind::boolNormalized;
        }
        else if (auto *choiceParameter = dynamic_cast<juce::AudioParameterChoice *>(parameter))
        {
            if (target.realtimeRawValue != nullptr)
            {
                target.realtimeWriteKind =
                    AutomationParameterTarget::RealtimeWriteKind::choiceNormalized;
                target.realtimeChoiceMaxIndex =
                    juce::jmax(0, choiceParameter->choices.size() - 1);
            }
        }
        else if (target.realtimeRawValue != nullptr)
        {
            target.realtimeWriteKind =
                AutomationParameterTarget::RealtimeWriteKind::normalized;
        }
        return target;
    }

    return target;
}

JuceEngine::AutomationParameterTarget
JuceEngine::resolveMasterAutomationParameterTargetLocked(
    int effectIndex,
    const juce::String &paramId)
{
    AutomationParameterTarget target;
    if (masterEffectChain == nullptr)
        return target;

    if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
        return target;

    auto node = graph.getNodeForId(masterEffectChain->getReference(effectIndex));
    if (node == nullptr || node->getProcessor() == nullptr)
        return target;

    for (auto *parameter : node->getProcessor()->getParameters())
    {
        if (parameter == nullptr || !automationParameterMatches(*parameter, paramId))
            continue;

        target.node = node;
        target.parameter = parameter;
        const juce::String rawParameterId =
            dynamic_cast<juce::AudioProcessorParameterWithID *>(parameter) != nullptr
                ? dynamic_cast<juce::AudioProcessorParameterWithID *>(parameter)->paramID
                : paramId;
        target.realtimeRawValue =
            mixroom::fx::rawParameterValueForBuiltInEffect(
                *node->getProcessor(),
                rawParameterId);
        if (auto *floatParameter = dynamic_cast<juce::AudioParameterFloat *>(parameter))
        {
            target.usesFloatRange = true;
            target.floatRange = floatParameter->range;
            if (target.realtimeRawValue != nullptr)
                target.realtimeWriteKind =
                    AutomationParameterTarget::RealtimeWriteKind::floatActual;
        }
        else if (dynamic_cast<juce::AudioParameterBool *>(parameter) != nullptr)
        {
            if (target.realtimeRawValue != nullptr)
                target.realtimeWriteKind =
                    AutomationParameterTarget::RealtimeWriteKind::boolNormalized;
        }
        else if (auto *choiceParameter = dynamic_cast<juce::AudioParameterChoice *>(parameter))
        {
            if (target.realtimeRawValue != nullptr)
            {
                target.realtimeWriteKind =
                    AutomationParameterTarget::RealtimeWriteKind::choiceNormalized;
                target.realtimeChoiceMaxIndex =
                    juce::jmax(0, choiceParameter->choices.size() - 1);
            }
        }
        else if (target.realtimeRawValue != nullptr)
        {
            target.realtimeWriteKind =
                AutomationParameterTarget::RealtimeWriteKind::normalized;
        }
        return target;
    }

    return target;
}

JuceEngine::AutomationParameterTarget
JuceEngine::resolveMidiClipAutomationParameterTargetLocked(
    int clipId,
    const juce::String &paramId)
{
    AutomationParameterTarget target;
    if (clips.empty() || clipId < 0 || clipId >= (int)clips.size())
        return target;
    const auto &clip = clips[(size_t)clipId];
    auto processor = liveProcessorSharedForClip(clip);
    auto *hosted = processor != nullptr
                       ? dynamic_cast<ExternalMidiPluginClipProcessor *>(processor.get())
                       : nullptr;
    auto *instrument = hosted != nullptr
                           ? hosted->getHostedInstrumentProcessor()
                           : nullptr;
    if (!clip.alive || !clip.isMidi || instrument == nullptr)
        return target;

    for (auto *parameter : instrument->getParameters())
    {
        if (parameter == nullptr ||
            !automationParameterMatches(*parameter, paramId))
            continue;
        target.processorOwner = std::move(processor);
        target.parameter = parameter;
        return target;
    }
    return target;
}

void JuceEngine::applyAutomationParameterTarget(
    const AutomationParameterTarget &target,
    float value)
{
    if (!target.isValid())
        return;

    if (target.realtimeRawValue != nullptr)
    {
        float rawValue = juce::jlimit(0.0f, 1.0f, value);
        switch (target.realtimeWriteKind)
        {
            case AutomationParameterTarget::RealtimeWriteKind::floatActual:
                rawValue = target.usesFloatRange
                               ? juce::jlimit(target.floatRange.start,
                                              target.floatRange.end,
                                              value)
                               : value;
                break;
            case AutomationParameterTarget::RealtimeWriteKind::boolNormalized:
                rawValue = value >= 0.5f ? 1.0f : 0.0f;
                break;
            case AutomationParameterTarget::RealtimeWriteKind::choiceNormalized:
                rawValue = (float)juce::jlimit(
                    0,
                    juce::jmax(0, target.realtimeChoiceMaxIndex),
                    juce::roundToInt(juce::jlimit(0.0f, 1.0f, value) *
                                     (float)juce::jmax(0, target.realtimeChoiceMaxIndex)));
                break;
            case AutomationParameterTarget::RealtimeWriteKind::normalized:
            case AutomationParameterTarget::RealtimeWriteKind::none:
                rawValue = juce::jlimit(0.0f, 1.0f, value);
                break;
        }
        target.realtimeRawValue->store(rawValue, std::memory_order_relaxed);
        return;
    }

    if (target.usesFloatRange)
    {
        const float clamped =
            juce::jlimit(target.floatRange.start, target.floatRange.end, value);
        target.parameter->setValue(target.floatRange.convertTo0to1(clamped));
        return;
    }

    target.parameter->setValue(juce::jlimit(0.0f, 1.0f, value));
}

void JuceEngine::publishAutomationSnapshotLocked()
{
    if (projectClipLoadDepth > 0)
    {
        projectClipLoadAutomationSnapshotDirty = true;
        return;
    }

    auto next = std::make_shared<AutomationSnapshot>();
    next->rows.reserve(rows.size());

    std::unordered_set<std::string> activeLaneKeys;
    std::unordered_set<int> activeRowIds;

    for (int rowIndex = 0; rowIndex < (int)rows.size(); ++rowIndex)
    {
        const auto &rowState = rows[(size_t)rowIndex];
        activeRowIds.insert(rowState.rowId);

        RowAutomationSnapshot rowSnapshot;
        rowSnapshot.rowIndex = rowIndex;
        rowSnapshot.rowId = rowState.rowId;
        rowSnapshot.gainAutomationPoints = rowState.gainAutomationPoints;
        rowSnapshot.panAutomationPoints = rowState.panAutomationPoints;
        rowSnapshot.muted = rowState.muted;
        if (rowState.gainProc != nullptr && rowState.gainAutomationPoints.empty())
            rowState.gainProc->clearAutomationGainOverride();
        if (rowState.panProc != nullptr && rowState.panAutomationPoints.empty())
            rowState.panProc->clearAutomationPanOverride();
        if (rowState.postNode != nullptr && rowState.gainProc != nullptr && rowState.gainProc->gain != nullptr)
        {
            rowSnapshot.gainTarget.node = rowState.postNode;
            rowSnapshot.gainTarget.embeddedProcessor = rowState.gainProc;
            rowSnapshot.gainTarget.parameter =
                static_cast<juce::AudioProcessorParameter *>(rowState.gainProc->gain);
        }
        if (rowState.postNode != nullptr && rowState.panProc != nullptr && rowState.panProc->pan != nullptr)
        {
            rowSnapshot.panTarget.node = rowState.postNode;
            rowSnapshot.panTarget.embeddedProcessor = rowState.panProc;
            rowSnapshot.panTarget.parameter =
                static_cast<juce::AudioProcessorParameter *>(rowState.panProc->pan);
        }
        rowSnapshot.latches = rowAutomationLatchesLocked(rowState.rowId);
        if (rowSnapshot.latches != nullptr)
            rowSnapshot.latches->reset();

        rowSnapshot.effectAutomationLanes.reserve(rowState.effectAutomationLanes.size());
        for (const auto &lane : rowState.effectAutomationLanes)
        {
            AutomationEffectLaneSnapshot laneSnapshot;
            laneSnapshot.effectIndex = lane.effectIndex;
            laneSnapshot.paramId = lane.paramId;
            laneSnapshot.minValue = lane.minValue;
            laneSnapshot.maxValue = lane.maxValue;
            laneSnapshot.points = lane.points;
            laneSnapshot.target = resolveTrackAutomationParameterTargetLocked(
                rowIndex,
                lane.effectIndex,
                lane.paramId);

            const auto key = automationLaneKeyForRow(rowState.rowId, lane.effectIndex, lane.paramId);
            activeLaneKeys.insert(key);
            laneSnapshot.latch = automationLaneLatchLocked(key);
            if (laneSnapshot.latch != nullptr)
                laneSnapshot.latch->reset();

            rowSnapshot.effectAutomationLanes.push_back(std::move(laneSnapshot));
        }

        next->rows.push_back(std::move(rowSnapshot));
    }

    next->masterGainAutomationPoints = masterGainAutomationPoints;
    next->masterPanAutomationPoints = masterPanAutomationPoints;
    next->masterMuted = masterMuted;
    if (masterGainProcessor != nullptr && masterGainAutomationPoints.empty())
        masterGainProcessor->clearAutomationGainOverride();
    if (masterPanProcessor != nullptr && masterPanAutomationPoints.empty())
        masterPanProcessor->clearAutomationPanOverride();
    if (masterGainNode != nullptr && masterGainProcessor != nullptr && masterGainProcessor->gain != nullptr)
    {
        next->masterGainTarget.node = masterGainNode;
        next->masterGainTarget.parameter =
            static_cast<juce::AudioProcessorParameter *>(masterGainProcessor->gain);
    }
    if (masterPanNode != nullptr && masterPanProcessor != nullptr && masterPanProcessor->pan != nullptr)
    {
        next->masterPanTarget.node = masterPanNode;
        next->masterPanTarget.parameter =
            static_cast<juce::AudioProcessorParameter *>(masterPanProcessor->pan);
    }
    next->masterLatches = masterAutomationLatches;
    if (next->masterLatches != nullptr)
        next->masterLatches->reset();

    next->masterEffectAutomationLanes.reserve(masterEffectAutomationLanes.size());
    for (const auto &lane : masterEffectAutomationLanes)
    {
        AutomationEffectLaneSnapshot laneSnapshot;
        laneSnapshot.effectIndex = lane.effectIndex;
        laneSnapshot.paramId = lane.paramId;
        laneSnapshot.minValue = lane.minValue;
        laneSnapshot.maxValue = lane.maxValue;
        laneSnapshot.points = lane.points;
        laneSnapshot.target = resolveMasterAutomationParameterTargetLocked(
            lane.effectIndex,
            lane.paramId);

        const auto key = automationLaneKeyForMaster(lane.effectIndex, lane.paramId);
        activeLaneKeys.insert(key);
        laneSnapshot.latch = automationLaneLatchLocked(key);
        if (laneSnapshot.latch != nullptr)
            laneSnapshot.latch->reset();

        next->masterEffectAutomationLanes.push_back(std::move(laneSnapshot));
    }

    next->midiClipPluginAutomationLanes.reserve(
        midiClipPluginAutomationLanes.size());
    for (const auto &lane : midiClipPluginAutomationLanes)
    {
        AutomationEffectLaneSnapshot laneSnapshot;
        laneSnapshot.effectIndex = lane.effectIndex;
        laneSnapshot.paramId = lane.paramId;
        laneSnapshot.minValue = 0.0f;
        laneSnapshot.maxValue = 1.0f;
        laneSnapshot.points = lane.points;
        laneSnapshot.target = resolveMidiClipAutomationParameterTargetLocked(
            lane.effectIndex,
            lane.paramId);
        const auto key = std::string("midi:") +
                         std::to_string(lane.effectIndex) + ":" +
                         lane.paramId.toStdString();
        activeLaneKeys.insert(key);
        laneSnapshot.latch = automationLaneLatchLocked(key);
        if (laneSnapshot.latch != nullptr)
            laneSnapshot.latch->reset();
        next->midiClipPluginAutomationLanes.push_back(
            std::move(laneSnapshot));
    }

    for (auto it = rowAutomationLatches.begin(); it != rowAutomationLatches.end();)
    {
        if (activeRowIds.find(it->first) == activeRowIds.end())
            it = rowAutomationLatches.erase(it);
        else
            ++it;
    }

    for (auto it = automationLaneLatches.begin(); it != automationLaneLatches.end();)
    {
        if (activeLaneKeys.find(it->first) == activeLaneKeys.end())
            it = automationLaneLatches.erase(it);
        else
            ++it;
    }

    if (automationSnapshot != nullptr)
    {
        retiredAutomationSnapshots.push_back(
            {std::move(automationSnapshot),
             routedAudioRenderGeneration.load(std::memory_order_acquire)});
    }

    automationSnapshot = std::shared_ptr<const AutomationSnapshot>(std::move(next));
    automationSnapshotRaw.store(automationSnapshot.get(), std::memory_order_release);
    drainRetiredAutomationSnapshotsLocked();
    scheduleRetiredResourceCleanupLocked();
}

void JuceEngine::drainRetiredAutomationSnapshotsLocked()
{
    constexpr uint64_t kRetireAfterRenderGenerations = 16;
    const uint64_t currentGeneration =
        routedAudioRenderGeneration.load(std::memory_order_acquire);

    for (auto it = retiredAutomationSnapshots.begin();
         it != retiredAutomationSnapshots.end();)
    {
        const bool renderGraceElapsed =
            currentGeneration >= it->retiredAtRenderGeneration &&
            (currentGeneration - it->retiredAtRenderGeneration) >=
                kRetireAfterRenderGenerations;
        if (!renderGraceElapsed)
        {
            ++it;
            continue;
        }

        it = retiredAutomationSnapshots.erase(it);
    }
}

void JuceEngine::applyTrackEffectAutomationAtTimeSeconds(double timeSeconds)
{
    constexpr float kAutomationEpsilon = 1.0e-4f;
    const auto *snapshot = automationSnapshotRaw.load(std::memory_order_acquire);
    if (snapshot == nullptr)
        return;

    const double timeMs = juce::jmax(0.0, timeSeconds) * 1000.0;

    for (const auto &rowAutomation : snapshot->rows)
    {
        if (!rowAutomation.gainAutomationPoints.empty())
        {
            const float normalized = juce::jlimit(
                0.0f,
                1.0f,
                (float)evaluateAutomationValueAtMs(rowAutomation.gainAutomationPoints, timeMs, 0.0));
            const float lastApplied = rowAutomation.latches != nullptr
                                          ? rowAutomation.latches->lastAppliedGainNormalized.load(std::memory_order_relaxed)
                                          : std::numeric_limits<float>::quiet_NaN();
            if (!std::isfinite(lastApplied) ||
                std::abs(normalized - lastApplied) > kAutomationEpsilon)
            {
                const float gain = kGainUiMin + (kGainUiMax - kGainUiMin) * normalized;
                if (rowAutomation.gainTarget.node != nullptr)
                {
                    auto *targetProcessor =
                        rowAutomation.gainTarget.embeddedProcessor != nullptr
                            ? rowAutomation.gainTarget.embeddedProcessor
                            : rowAutomation.gainTarget.node->getProcessor();
                    if (auto *gainProc = dynamic_cast<SimpleGainProcessor *>(targetProcessor))
                    {
                        gainProc->setAutomationGainUiRealtime(gain);
                        gainProc->setMuted(rowAutomation.muted);
                    }
                    else
                    {
                        applyAutomationParameterTarget(rowAutomation.gainTarget, gain);
                    }
                }
                if (rowAutomation.latches != nullptr)
                    rowAutomation.latches->lastAppliedGainNormalized.store(normalized, std::memory_order_relaxed);
            }
        }

        if (!rowAutomation.panAutomationPoints.empty())
        {
            const float pan = juce::jlimit(
                0.0f,
                1.0f,
                (float)evaluateAutomationValueAtMs(rowAutomation.panAutomationPoints, timeMs, 0.5));
            const float lastApplied = rowAutomation.latches != nullptr
                                          ? rowAutomation.latches->lastAppliedPanNormalized.load(std::memory_order_relaxed)
                                          : std::numeric_limits<float>::quiet_NaN();
            if (!std::isfinite(lastApplied) ||
                std::abs(pan - lastApplied) > kAutomationEpsilon)
            {
                if (rowAutomation.panTarget.node != nullptr)
                {
                    auto *targetProcessor =
                        rowAutomation.panTarget.embeddedProcessor != nullptr
                            ? rowAutomation.panTarget.embeddedProcessor
                            : rowAutomation.panTarget.node->getProcessor();
                    if (auto *panProc = dynamic_cast<StereoPanProcessor *>(targetProcessor))
                    {
                        panProc->setAutomationPanNormalizedRealtime(pan);
                    }
                    else
                    {
                        applyAutomationParameterTarget(
                            rowAutomation.panTarget,
                            juce::jmap(pan, -1.0f, 1.0f));
                    }
                }
                if (rowAutomation.latches != nullptr)
                    rowAutomation.latches->lastAppliedPanNormalized.store(pan, std::memory_order_relaxed);
            }
        }

        if (rowAutomation.effectAutomationLanes.empty())
            continue;

        for (const auto &lane : rowAutomation.effectAutomationLanes)
        {
            if (!lane.target.isValid())
                continue;
            if (lane.paramId.trim().isEmpty())
                continue;
            if (lane.points.empty())
                continue;

            const float normalized = juce::jlimit(
                0.0f,
                1.0f,
                (float)evaluateAutomationValueAtMs(lane.points, timeMs, 0.0));
            const float lastApplied = lane.latch != nullptr
                                          ? lane.latch->lastAppliedNormalized.load(std::memory_order_relaxed)
                                          : std::numeric_limits<float>::quiet_NaN();
            if (std::isfinite(lastApplied) &&
                std::abs(normalized - lastApplied) <= kAutomationEpsilon)
                continue;

            const float value = lane.minValue + (lane.maxValue - lane.minValue) * normalized;
            applyAutomationParameterTarget(lane.target, value);
            if (lane.latch != nullptr)
                lane.latch->lastAppliedNormalized.store(normalized, std::memory_order_relaxed);
        }
    }

    if (!snapshot->masterGainAutomationPoints.empty())
    {
        const float normalized = juce::jlimit(
            0.0f,
            1.0f,
            (float)evaluateAutomationValueAtMs(snapshot->masterGainAutomationPoints, timeMs, 0.0));
        const float lastApplied = snapshot->masterLatches != nullptr
                                      ? snapshot->masterLatches->lastAppliedGainNormalized.load(std::memory_order_relaxed)
                                      : std::numeric_limits<float>::quiet_NaN();
        if (!std::isfinite(lastApplied) ||
            std::abs(normalized - lastApplied) > kAutomationEpsilon)
        {
            const float gain = kGainUiMin + (kGainUiMax - kGainUiMin) * normalized;
            if (snapshot->masterGainTarget.node != nullptr)
            {
                if (auto *gainProc = dynamic_cast<SimpleGainProcessor *>(
                        snapshot->masterGainTarget.node->getProcessor()))
                {
                    gainProc->setAutomationGainUiRealtime(gain);
                    gainProc->setMuted(snapshot->masterMuted);
                }
                else
                {
                    applyAutomationParameterTarget(snapshot->masterGainTarget, gain);
                }
            }
            if (snapshot->masterLatches != nullptr)
                snapshot->masterLatches->lastAppliedGainNormalized.store(normalized, std::memory_order_relaxed);
        }
    }

    if (!snapshot->masterPanAutomationPoints.empty())
    {
        const float pan = juce::jlimit(
            0.0f,
            1.0f,
            (float)evaluateAutomationValueAtMs(snapshot->masterPanAutomationPoints, timeMs, 0.5));
        const float lastApplied = snapshot->masterLatches != nullptr
                                      ? snapshot->masterLatches->lastAppliedPanNormalized.load(std::memory_order_relaxed)
                                      : std::numeric_limits<float>::quiet_NaN();
        if (!std::isfinite(lastApplied) ||
            std::abs(pan - lastApplied) > kAutomationEpsilon)
        {
            if (snapshot->masterPanTarget.node != nullptr)
            {
                if (auto *panProc = dynamic_cast<StereoPanProcessor *>(
                        snapshot->masterPanTarget.node->getProcessor()))
                {
                    panProc->setAutomationPanNormalizedRealtime(pan);
                }
                else
                {
                    applyAutomationParameterTarget(
                        snapshot->masterPanTarget,
                        juce::jmap(pan, -1.0f, 1.0f));
                }
            }
            if (snapshot->masterLatches != nullptr)
                snapshot->masterLatches->lastAppliedPanNormalized.store(pan, std::memory_order_relaxed);
        }
    }

    for (const auto &lane : snapshot->masterEffectAutomationLanes)
    {
        if (!lane.target.isValid())
            continue;
        if (lane.paramId.trim().isEmpty())
            continue;
        if (lane.points.empty())
            continue;

        const float normalized = juce::jlimit(
            0.0f,
            1.0f,
            (float)evaluateAutomationValueAtMs(lane.points, timeMs, 0.0));
        const float lastApplied = lane.latch != nullptr
                                      ? lane.latch->lastAppliedNormalized.load(std::memory_order_relaxed)
                                      : std::numeric_limits<float>::quiet_NaN();
        if (std::isfinite(lastApplied) &&
            std::abs(normalized - lastApplied) <= kAutomationEpsilon)
            continue;
        const float value = lane.minValue + (lane.maxValue - lane.minValue) * normalized;
        applyAutomationParameterTarget(lane.target, value);
        if (lane.latch != nullptr)
            lane.latch->lastAppliedNormalized.store(normalized, std::memory_order_relaxed);
    }

    for (const auto &lane : snapshot->midiClipPluginAutomationLanes)
    {
        if (!lane.target.isValid() || lane.points.empty())
            continue;
        const float normalized = juce::jlimit(
            0.0f,
            1.0f,
            (float)evaluateAutomationValueAtMs(lane.points, timeMs, 0.0));
        const float lastApplied = lane.latch != nullptr
                                      ? lane.latch->lastAppliedNormalized.load(
                                            std::memory_order_relaxed)
                                      : std::numeric_limits<float>::quiet_NaN();
        if (std::isfinite(lastApplied) &&
            std::abs(normalized - lastApplied) <= kAutomationEpsilon)
            continue;
        applyAutomationParameterTarget(lane.target, normalized);
        if (lane.latch != nullptr)
            lane.latch->lastAppliedNormalized.store(normalized,
                                                     std::memory_order_relaxed);
    }
}

void JuceEngine::resetTrackEffectAutomationLatches()
{
    for (int row = 0; row < (int)rows.size(); ++row)
        resetTrackEffectAutomationLatchesForRow(row);
    for (auto &lane : masterEffectAutomationLanes)
        lane.lastAppliedNormalized = std::numeric_limits<float>::quiet_NaN();
    lastAppliedMasterGainAutomationNormalized = std::numeric_limits<float>::quiet_NaN();
    lastAppliedMasterPanAutomationNormalized = std::numeric_limits<float>::quiet_NaN();
    if (masterAutomationLatches != nullptr)
        masterAutomationLatches->reset();
    for (auto &entry : automationLaneLatches)
        if (entry.second != nullptr)
            entry.second->reset();
}

void JuceEngine::resetTrackEffectAutomationLatchesForRow(int row)
{
    if (row < 0 || row >= (int)rows.size())
        return;

    auto &lanes = rows[(size_t)row].effectAutomationLanes;
    for (auto &lane : lanes)
        lane.lastAppliedNormalized = std::numeric_limits<float>::quiet_NaN();
    rows[(size_t)row].lastAppliedGainAutomationNormalized = std::numeric_limits<float>::quiet_NaN();
    rows[(size_t)row].lastAppliedPanAutomationNormalized = std::numeric_limits<float>::quiet_NaN();
    const auto latchIt = rowAutomationLatches.find(rows[(size_t)row].rowId);
    if (latchIt != rowAutomationLatches.end() && latchIt->second != nullptr)
        latchIt->second->reset();
}

void JuceEngine::addClipToRowIndex(int rowId, int clipId)
{
    rowIdToClipIds[rowId].addIfNotAlreadyThere(clipId);
    if (clipId >= 0 && clipId < (int)clips.size())
        addClipToRoutedSchedule(clips[(size_t)clipId]);
}

void JuceEngine::removeClipFromRowIndex(int rowId, int clipId)
{
    removeClipFromRoutedSchedule(rowId, clipId);

    const auto it = rowIdToClipIds.find(rowId);
    if (it == rowIdToClipIds.end())
        return;

    it->second.removeAllInstancesOf(clipId);
    if (it->second.isEmpty())
        rowIdToClipIds.erase(it);
}

long long JuceEngine::routedClipBucketForTime(double timeSec) const noexcept
{
    const double safeTime = std::isfinite(timeSec) ? juce::jmax(0.0, timeSec) : 0.0;
    return (long long)std::floor(safeTime / kMixroomRoutedClipBucketSeconds);
}

double JuceEngine::routedClipScheduleEndSec(const ClipState &clip) const noexcept
{
    const double safeStart =
        std::isfinite(clip.startSec) ? juce::jmax(0.0, clip.startSec) : 0.0;
    const double safeLength =
        std::isfinite(clip.lengthSec) ? juce::jmax(0.0, clip.lengthSec) : 0.0;
    double endSec = safeStart + safeLength;
    if (clip.isMidi)
        endSec += kMixroomRoutedMidiTailSeconds;
    return juce::jmax(safeStart, endSec);
}

bool JuceEngine::routedClipMayRenderBlock(const RoutedClipRenderItem &item,
                                          double blockStartSec,
                                          double blockEndSec) const noexcept
{
    if (item.processor == nullptr || item.clipId < 0)
        return false;

    if (item.isMidi &&
        liveMidiInputTargetClip.load(std::memory_order_relaxed) == item.clipId)
    {
        return true;
    }

    return blockEndSec > item.startSec && blockStartSec < item.endSec;
}

void JuceEngine::clearRoutedClipSchedules()
{
    rowRoutedClipSchedules.clear();
    dirtyRoutedClipScheduleRows.clear();
    routedClipItemsById.clear();
    requestRoutedClipSchedulePublishLocked();
}

void JuceEngine::beginRoutedClipScheduleMutationLocked() noexcept
{
    ++routedClipScheduleMutationDepth;
}

bool JuceEngine::endRoutedClipScheduleMutationLocked()
{
    if (routedClipScheduleMutationDepth <= 0)
        return true;

    --routedClipScheduleMutationDepth;
    if (routedClipScheduleMutationDepth > 0)
        return true;

    if (!routedClipSchedulePublishPending || projectClipLoadDepth > 0)
        return true;

    routedClipSchedulePublishPending = false;
    return publishRoutedClipSchedulesLocked();
}

void JuceEngine::requestRoutedClipSchedulePublishLocked()
{
    if (routedClipScheduleMutationDepth > 0 || projectClipLoadDepth > 0)
    {
        routedClipSchedulePublishPending = true;
        return;
    }

    publishRoutedClipSchedulesLocked();
}

bool JuceEngine::publishRoutedClipSchedulesLocked()
{
    const auto snapshotBuildStarted = juce::Time::getHighResolutionTicks();
    const auto recordSnapshotBuild = [this, snapshotBuildStarted](bool failed) noexcept
    {
        const auto elapsedMicros = (std::int64_t)std::llround(
            juce::Time::highResolutionTicksToSeconds(
                juce::Time::getHighResolutionTicks() - snapshotBuildStarted) *
            1000000.0);
        routedSnapshotBuildCount.fetch_add(1, std::memory_order_relaxed);
        routedSnapshotBuildTotalMicros.fetch_add(elapsedMicros, std::memory_order_relaxed);
        auto priorMax = routedSnapshotBuildMaxMicros.load(std::memory_order_relaxed);
        while (elapsedMicros > priorMax &&
               !routedSnapshotBuildMaxMicros.compare_exchange_weak(
                   priorMax, elapsedMicros, std::memory_order_relaxed))
        {
        }
        if (failed)
            routedSnapshotBuildFailureCount.fetch_add(1, std::memory_order_relaxed);
    };
    const auto previousSnapshot = rowRoutedClipScheduleSnapshot;
    try
    {
    auto nextSnapshot = std::make_shared<RoutedClipSchedules>();
    nextSnapshot->reserve(rowRoutedClipSchedules.size());
    for (const auto &rowEntry : rowRoutedClipSchedules)
    {
        const bool rowDirty =
            previousSnapshot == nullptr ||
            dirtyRoutedClipScheduleRows.find(rowEntry.first) != dirtyRoutedClipScheduleRows.end();
        if (!rowDirty)
        {
            const auto previousRow = previousSnapshot->find(rowEntry.first);
            if (previousRow != previousSnapshot->end() &&
                previousRow->second != nullptr)
            {
                nextSnapshot->emplace(rowEntry.first, previousRow->second);
                continue;
            }
        }

        RowRoutedClipSchedule publishedRow;
        publishedRow.bucketItems.reserve(rowEntry.second.bucketItems.size());

        for (const auto &bucketEntry : rowEntry.second.bucketItems)
        {
            RoutedClipBucketItems bucket;
            bucket.bucket = bucketEntry.first;
            bucket.items = bucketEntry.second;
            publishedRow.bucketItems.push_back(std::move(bucket));
        }

        std::sort(
            publishedRow.bucketItems.begin(),
            publishedRow.bucketItems.end(),
            [](const RoutedClipBucketItems &a,
               const RoutedClipBucketItems &b) noexcept
            {
                return a.bucket < b.bucket;
            });

        for (const auto &clipEntry : rowEntry.second.clipItemsById)
        {
            const int clipId = clipEntry.first;
            if (clipId < 0)
                continue;
            publishedRow.clipItemsById.push_back(clipEntry.second);
        }
        std::sort(
            publishedRow.clipItemsById.begin(), publishedRow.clipItemsById.end(),
            [](const RoutedClipRenderItem &a, const RoutedClipRenderItem &b) noexcept
            {
                return a.clipId < b.clipId;
            });
        publishedRow.prepareRenderWorkspace();

        nextSnapshot->emplace(
            rowEntry.first,
            std::make_shared<const RowRoutedClipSchedule>(std::move(publishedRow)));
    }

    auto nextItemSnapshot = std::make_shared<RoutedClipItemsSnapshot>();
    for (const auto &clipEntry : routedClipItemsById)
    {
        const int clipId = clipEntry.first;
        if (clipId < 0)
            continue;
        nextItemSnapshot->itemsById.push_back(clipEntry.second);
    }
    std::sort(
        nextItemSnapshot->itemsById.begin(), nextItemSnapshot->itemsById.end(),
        [](const RoutedClipRenderItem &a, const RoutedClipRenderItem &b) noexcept
        {
            return a.clipId < b.clipId;
        });
    std::shared_ptr<const RoutedClipItemsSnapshot> publishedItemSnapshot =
        std::move(nextItemSnapshot);
    const auto *nextItemSnapshotRaw = publishedItemSnapshot.get();

    // Publication below must be allocation-free. If either retirement vector
    // needs to grow, do it while the old snapshots are still authoritative so
    // an allocation failure cannot leave a partially published snapshot pair.
    auto previousItemSnapshot = std::atomic_load_explicit(
        &routedClipItemSnapshot,
        std::memory_order_acquire);
    if (previousSnapshot != nullptr)
        retiredRoutedClipScheduleSnapshots.reserve(
            retiredRoutedClipScheduleSnapshots.size() + 1);
    if (previousItemSnapshot != nullptr)
        retiredRoutedClipItemSnapshots.reserve(
            retiredRoutedClipItemSnapshots.size() + 1);

    if (previousSnapshot != nullptr)
    {
        retiredRoutedClipScheduleSnapshots.push_back({
            previousSnapshot,
            routedAudioRenderGeneration.load(std::memory_order_acquire)});
    }
    rowRoutedClipScheduleSnapshot =
        std::shared_ptr<const RoutedClipSchedules>(std::move(nextSnapshot));
    dirtyRoutedClipScheduleRows.clear();
    previousItemSnapshot = std::atomic_exchange_explicit(
        &routedClipItemSnapshot,
        std::move(publishedItemSnapshot),
        std::memory_order_acq_rel);
    routedClipItemSnapshotRaw.store(
        nextItemSnapshotRaw,
        std::memory_order_release);
    if (previousItemSnapshot != nullptr)
    {
        retiredRoutedClipItemSnapshots.push_back({
            std::move(previousItemSnapshot),
            routedAudioRenderGeneration.load(std::memory_order_acquire)});
    }
    refreshRowRoutedSchedulePointersLocked();
    drainRetiredRoutedClipScheduleSnapshotsLocked();
    scheduleRetiredResourceCleanupLocked();
    recordSnapshotBuild(false);
    return true;
    }
    catch (const std::bad_alloc &)
    {
        recordSnapshotBuild(true);
        routedClipSchedulePublishPending = true;
        juceLogToFlutter(
            "Routed clip snapshot allocation failed; keeping previous playback state.");
        return false;
    }
    catch (...)
    {
        recordSnapshotBuild(true);
        routedClipSchedulePublishPending = true;
        juceLogToFlutter(
            "Routed clip snapshot publication failed; keeping previous playback state.");
        return false;
    }
}

void JuceEngine::refreshRowRoutedSchedulePointersLocked()
{
    const auto *snapshot = rowRoutedClipScheduleSnapshot.get();
    for (auto &row : rows)
    {
        const void *schedule = nullptr;
        if (snapshot != nullptr)
        {
            if (const auto it = snapshot->find(row.rowId);
                it != snapshot->end() &&
                it->second != nullptr)
            {
                schedule = it->second.get();
            }
        }

        if (row.inputProc != nullptr)
            row.inputProc->setRoutedClipSchedule(schedule);
    }
}

void JuceEngine::drainRetiredRoutedClipScheduleSnapshotsLocked()
{
    constexpr uint64_t kRetireAfterRenderGenerations = 16;
    const auto currentGeneration =
        routedAudioRenderGeneration.load(std::memory_order_acquire);

    for (auto it = retiredRoutedClipScheduleSnapshots.begin();
         it != retiredRoutedClipScheduleSnapshots.end();)
    {
        const bool renderGraceElapsed =
            currentGeneration >= it->retiredAtRenderGeneration &&
            (currentGeneration - it->retiredAtRenderGeneration) >=
                kRetireAfterRenderGenerations;
        if (!renderGraceElapsed)
        {
            ++it;
            continue;
        }

        it = retiredRoutedClipScheduleSnapshots.erase(it);
    }

    for (auto it = retiredRoutedClipItemSnapshots.begin();
         it != retiredRoutedClipItemSnapshots.end();)
    {
        const bool renderGraceElapsed =
            currentGeneration >= it->retiredAtRenderGeneration &&
            (currentGeneration - it->retiredAtRenderGeneration) >=
                kRetireAfterRenderGenerations;
        if (!renderGraceElapsed)
        {
            ++it;
            continue;
        }

        it = retiredRoutedClipItemSnapshots.erase(it);
    }
}

void JuceEngine::addClipToRoutedSchedule(const ClipState &clip)
{
    auto processor = liveProcessorSharedForClip(clip);
    if (!clip.alive || processor == nullptr || clip.clipId < 0)
        return;

    const double startSec =
        std::isfinite(clip.startSec) ? juce::jmax(0.0, clip.startSec) : 0.0;
    const double endSec = routedClipScheduleEndSec(clip);
    if (endSec <= startSec)
        return;

    auto &schedule = rowRoutedClipSchedules[clip.rowId];
    dirtyRoutedClipScheduleRows.insert(clip.rowId);
    RoutedClipRenderItem item;
    item.clipId = clip.clipId;
    item.rowId = clip.rowId;
    item.isMidi = clip.isMidi;
    item.startSec = startSec;
    item.endSec = endSec;
    item.processor = std::move(processor);
    schedule.clipItemsById[clip.clipId] = item;
    routedClipItemsById[clip.clipId] = item;

    const long long firstBucket = routedClipBucketForTime(startSec);
    const long long lastBucket =
        routedClipBucketForTime(juce::jmax(startSec, endSec - 1.0e-9));

    for (long long bucket = firstBucket; bucket <= lastBucket; ++bucket)
    {
        auto &bucketItems = schedule.bucketItems[bucket];
        const auto existing = std::find_if(
            bucketItems.begin(),
            bucketItems.end(),
            [clipId = clip.clipId](const RoutedClipRenderItem &candidate)
            {
                return candidate.clipId == clipId;
            });
        if (existing == bucketItems.end())
        {
            bucketItems.push_back(item);
        }
    }

    requestRoutedClipSchedulePublishLocked();
}

void JuceEngine::removeClipFromRoutedSchedule(int rowId, int clipId)
{
    int resolvedRowId = rowId;
    RoutedClipRenderItem indexedItem;
    bool hasIndexedItem = false;
    if (const auto globalIt = routedClipItemsById.find(clipId);
        globalIt != routedClipItemsById.end())
    {
        indexedItem = globalIt->second;
        hasIndexedItem = true;
        resolvedRowId = globalIt->second.rowId;
    }
    routedClipItemsById.erase(clipId);
    dirtyRoutedClipScheduleRows.insert(resolvedRowId);

    auto rowIt = rowRoutedClipSchedules.find(resolvedRowId);
    if (rowIt == rowRoutedClipSchedules.end())
    {
        requestRoutedClipSchedulePublishLocked();
        return;
    }

    if (const auto clipIt = rowIt->second.clipItemsById.find(clipId);
        clipIt != rowIt->second.clipItemsById.end())
    {
        indexedItem = clipIt->second;
        hasIndexedItem = true;
        rowIt->second.clipItemsById.erase(clipIt);
    }

    auto &buckets = rowIt->second.bucketItems;
    if (hasIndexedItem && indexedItem.endSec > indexedItem.startSec)
    {
        const long long firstBucket =
            routedClipBucketForTime(juce::jmax(0.0, indexedItem.startSec));
        const long long lastBucket =
            routedClipBucketForTime(
                juce::jmax(indexedItem.startSec,
                           indexedItem.endSec - 1.0e-9));

        for (long long bucket = firstBucket; bucket <= lastBucket; ++bucket)
        {
            auto bucketIt = buckets.find(bucket);
            if (bucketIt == buckets.end())
                continue;

            auto &items = bucketIt->second;
            items.erase(
                std::remove_if(
                    items.begin(),
                    items.end(),
                    [clipId](const RoutedClipRenderItem &item)
                    {
                        return item.clipId == clipId;
                    }),
                items.end());
            if (items.empty())
                buckets.erase(bucketIt);
        }
    }
    else
    {
        for (auto bucketIt = buckets.begin(); bucketIt != buckets.end();)
        {
            auto &items = bucketIt->second;
            items.erase(
                std::remove_if(
                    items.begin(),
                    items.end(),
                    [clipId](const RoutedClipRenderItem &item)
                    {
                        return item.clipId == clipId;
                    }),
                items.end());
            if (items.empty())
                bucketIt = buckets.erase(bucketIt);
            else
                ++bucketIt;
        }
    }

    if (buckets.empty() && rowIt->second.clipItemsById.empty())
        rowRoutedClipSchedules.erase(rowIt);

    requestRoutedClipSchedulePublishLocked();
}

std::shared_ptr<juce::AudioProcessor> JuceEngine::liveProcessorSharedForClip(
    const ClipState &clip) const noexcept
{
    return std::atomic_load_explicit(
        &clip.playerProcessor,
        std::memory_order_acquire);
}

juce::AudioProcessor *JuceEngine::liveProcessorForClip(ClipState &clip) noexcept
{
    if (auto processor = liveProcessorSharedForClip(clip))
        return processor.get();
    return clip.playerNode != nullptr ? clip.playerNode->getProcessor() : nullptr;
}

const juce::AudioProcessor *JuceEngine::liveProcessorForClip(const ClipState &clip) const noexcept
{
    if (auto processor = liveProcessorSharedForClip(clip))
        return processor.get();
    return clip.playerNode != nullptr ? clip.playerNode->getProcessor() : nullptr;
}

TimelineClipProcessorBase *JuceEngine::timelineProcessorForClip(ClipState &clip) noexcept
{
    return asTimelineProcessor(liveProcessorForClip(clip));
}

void JuceEngine::prepareLiveClipProcessor(juce::AudioProcessor &processor)
{
    const double sampleRate =
        getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed));
    const int blockSize = getKnownDeviceBufferSize(deviceManager, 512);
    processor.setPlayConfigDetails(0, 2, sampleRate, blockSize);
    processor.prepareToPlay(sampleRate, blockSize);
}

void JuceEngine::releaseLiveClipProcessor(juce::AudioProcessor &processor)
{
    processor.releaseResources();
}

void JuceEngine::retireLiveClipProcessorLocked(std::shared_ptr<juce::AudioProcessor> processor)
{
    if (processor == nullptr)
        return;

    if (auto *hosted = dynamic_cast<ExternalMidiPluginClipProcessor *>(processor.get()))
        hosted->detachMidiEvents();
    retiredLiveClipProcessors.push_back({
        std::move(processor),
        routedAudioRenderGeneration.load(std::memory_order_acquire)});
    scheduleRetiredResourceCleanupLocked();
}

void JuceEngine::scheduleRetiredResourceCleanupLocked()
{
    if (!isTimerRunning())
        startTimer(250);
}

void JuceEngine::timerCallback()
{
    // Timer callbacks run on the message thread. Keep deallocation away from
    // realtime audio and preserve every snapshot/processor render grace.
    // Cleanup can wait for the next tick. Route setup and worker operations
    // may hold this mutex, so never make the message thread wait for them.
    const std::unique_lock<std::recursive_mutex> renderLock(
        graphRenderMutex, std::try_to_lock);
    if (!renderLock.owns_lock())
        return;
    drainRetiredAutomationSnapshotsLocked();
    drainRetiredLiveClipProcessorsLocked();
    if (retiredAutomationSnapshots.empty() &&
        retiredRoutedClipScheduleSnapshots.empty() &&
        retiredRoutedClipItemSnapshots.empty() &&
        retiredLiveRowVoiceSnapshots.empty() &&
        retiredLiveClipProcessors.empty())
        stopTimer();
}

void JuceEngine::drainRetiredLiveClipProcessorsLocked()
{
    drainRetiredRoutedClipScheduleSnapshotsLocked();
    drainRetiredLiveRowVoiceSnapshotsLocked();

    constexpr uint64_t kRetireAfterRenderGenerations = 8;
    const auto currentGeneration =
        routedAudioRenderGeneration.load(std::memory_order_acquire);

    for (auto it = retiredLiveClipProcessors.begin();
         it != retiredLiveClipProcessors.end();)
    {
        const bool renderGraceElapsed =
            currentGeneration >= it->retiredAtRenderGeneration &&
            (currentGeneration - it->retiredAtRenderGeneration) >=
                kRetireAfterRenderGenerations;
        if (!renderGraceElapsed || it->processor.use_count() > 1)
        {
            ++it;
            continue;
        }

        releaseLiveClipProcessor(*it->processor);
        it = retiredLiveClipProcessors.erase(it);
    }
}

void JuceEngine::prepareLiveClipProcessorsForCurrentDevice()
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    for (auto &clip : clips)
    {
        if (clip.alive)
        {
            if (auto processor = liveProcessorSharedForClip(clip))
                prepareLiveClipProcessor(*processor);
        }
    }

    for (auto &row : rows)
    {
        if (row.liveInstrumentProcessor != nullptr)
            prepareLiveClipProcessor(*row.liveInstrumentProcessor);
    }
}

void JuceEngine::processRoutedClipsForRow(int rowId,
                                          const void *rowSchedule,
                                          juce::AudioBuffer<float> &buffer,
                                          juce::MidiBuffer &midi,
                                          juce::AudioBuffer<float> &scratchBuffer,
                                          juce::MidiBuffer &scratchMidi)
{
    const int numSamples = buffer.getNumSamples();
    if (numSamples <= 0)
        return;

    if (numSamples > scratchBuffer.getNumSamples())
    {
        jassertfalse;
        return;
    }

    const double sr = hostSampleRateAtomic.load(std::memory_order_relaxed);
    if (sr <= 0.0)
        return;

    const double blockStart = blockTransportStartSec.load(std::memory_order_relaxed);
    const double blockEnd = blockStart + ((double)numSamples / sr);

    const auto *schedule =
        static_cast<const RowRoutedClipSchedule *>(rowSchedule);
    if (schedule == nullptr)
    {
        mixLiveRowVoiceIntoBuffer(rowId, buffer, scratchBuffer, scratchMidi);
        return;
    }

    auto &activeClipItems = schedule->activeClipScratch;
    auto &activeClipVisitEpoch = schedule->activeClipVisitEpoch;
    auto &renderEpoch = schedule->renderEpoch;
    ++renderEpoch;
    if (renderEpoch == 0)
    {
        std::fill(activeClipVisitEpoch.begin(), activeClipVisitEpoch.end(), 0);
        renderEpoch = 1;
    }
    int activeClipCount = 0;
    auto addActiveClipIfNeeded =
        [this,
         schedule,
         blockStart,
         blockEnd,
         &activeClipItems,
         &activeClipVisitEpoch,
         renderEpoch,
         &activeClipCount](
            const RoutedClipRenderItem &item) noexcept
    {
        const int clipId = item.clipId;
        if (clipId < 0)
            return;

        if (!routedClipMayRenderBlock(item, blockStart, blockEnd))
            return;

        const int ordinal = schedule->clipOrdinal(clipId);
        if (ordinal < 0)
            return;
        const auto index = static_cast<size_t>(ordinal);
        if (activeClipVisitEpoch[index] == renderEpoch)
            return;
        activeClipVisitEpoch[index] = renderEpoch;

        if ((size_t)activeClipCount < activeClipItems.size())
            activeClipItems[(size_t)activeClipCount++] = &item;
    };

    const long long firstBucket = routedClipBucketForTime(blockStart);
    const long long lastBucket =
        routedClipBucketForTime(juce::jmax(blockStart, blockEnd - 1.0e-9));
    const auto bucketBegin = std::lower_bound(
        schedule->bucketItems.begin(),
        schedule->bucketItems.end(),
        firstBucket,
        [](const RoutedClipBucketItems &bucket,
           long long targetBucket) noexcept
        {
            return bucket.bucket < targetBucket;
        });

    for (auto bucketIt = bucketBegin;
         bucketIt != schedule->bucketItems.end() && bucketIt->bucket <= lastBucket;
         ++bucketIt)
    {
        for (const auto &item : bucketIt->items)
            addActiveClipIfNeeded(item);
    }

    const int liveMidiClipId =
        liveMidiInputTargetClip.load(std::memory_order_relaxed);
    if (const auto *item = schedule->findClip(liveMidiClipId))
        addActiveClipIfNeeded(*item);

    ExternalMidiPluginClipProcessor *rowInstrument = nullptr;
    midi.clear();
    // Hosted schedulers run through region boundaries even when no region is active,
    // so note-offs and plugin release tails survive gaps between clips.
    for (const auto &item : schedule->clipItemsById)
    {
        auto *hosted = dynamic_cast<ExternalMidiPluginClipProcessor *>(item.processor.get());
        if (hosted == nullptr) continue;
        if (rowInstrument == nullptr) rowInstrument = hosted;
        hosted->collectMidiEvents(midi, numSamples);
    }
    const auto *rowVoice = liveRowVoiceSnapshotRaw.load(std::memory_order_acquire);
    auto *hostedVoice = rowVoice != nullptr && rowVoice->rowId == rowId ?
        dynamic_cast<ExternalMidiPluginClipProcessor *>(rowVoice->processor.get()) : nullptr;
    if (hostedVoice != nullptr)
    {
        if (rowInstrument == nullptr) rowInstrument = hostedVoice;
        hostedVoice->collectMidiEvents(midi, numSamples);
    }
    if (rowInstrument != nullptr)
    {
        scratchBuffer.clear();
        rowInstrument->renderHostedInstrument(scratchBuffer, midi);
        for (int ch = 0; ch < juce::jmin(buffer.getNumChannels(), scratchBuffer.getNumChannels()); ++ch)
            buffer.addFrom(ch, 0, scratchBuffer, ch, 0, numSamples);
    }

    for (int activeIndex = 0; activeIndex < activeClipCount; ++activeIndex)
    {
        const auto *item = activeClipItems[(size_t)activeIndex];
        if (item == nullptr)
            continue;

        auto *processor = item->processor.get();
        if (processor == nullptr || dynamic_cast<ExternalMidiPluginClipProcessor *>(processor) != nullptr)
            continue;

        scratchBuffer.clear();
        scratchMidi.clear();
        processor->processBlock(scratchBuffer, scratchMidi);

        const int channelsToMix =
            juce::jmin(buffer.getNumChannels(), scratchBuffer.getNumChannels());
        for (int ch = 0; ch < channelsToMix; ++ch)
            buffer.addFrom(ch, 0, scratchBuffer, ch, 0, numSamples);
    }

    if (hostedVoice == nullptr)
        mixLiveRowVoiceIntoBuffer(rowId, buffer, scratchBuffer, scratchMidi);
}

// ============================================================
// Row-level gain / mute / pan
// ============================================================
void JuceEngine::setRowGain(int row, float gain)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    if (row < 0 || row >= (int)rows.size())
        return;

    rows[(size_t)row].gainUi = juce::jlimit(kGainUiMin, kGainUiMax, gain);
    if (rows[(size_t)row].gainProc != nullptr)
        rows[(size_t)row].gainProc->gain->setValueNotifyingHost(
            rows[(size_t)row].gainUi / kGainUiMax);
    publishAutomationSnapshotLocked();
}

void JuceEngine::muteRow(int row, bool mute)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    if (row < 0 || row >= (int)rows.size())
        return;

    rows[(size_t)row].muted = mute;
    if (rows[(size_t)row].gainProc != nullptr)
        rows[(size_t)row].gainProc->setMuted(mute);
    publishAutomationSnapshotLocked();
}

bool JuceEngine::isRowMuted(int row)
{
    if (row < 0 || row >= (int)rows.size())
        return false;

    if (rows[(size_t)row].gainProc != nullptr)
        return rows[(size_t)row].gainProc->isMuted();

    return rows[(size_t)row].muted;
}

void JuceEngine::setRowPan(int row, float pan)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    if (row < 0 || row >= (int)rows.size())
        return;

    rows[(size_t)row].panUi = pan;
    if (rows[(size_t)row].panProc != nullptr)
        rows[(size_t)row].panProc->pan->setValueNotifyingHost(panUIToNormalized(pan));
    publishAutomationSnapshotLocked();
}

void JuceEngine::configureTrackGroups(const juce::Array<juce::NamedValueSet> &groups)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    juce::StringArray seenIds;
    for (const auto &entry : groups)
    {
        const auto groupId = entry["id"].toString().trim();
        if (groupId.isEmpty())
            continue;

        auto *group = trackGroupForId(groupId);
        if (group == nullptr)
        {
            TrackGroupState next;
            next.id = groupId;
            trackGroups.push_back(std::move(next));
            group = &trackGroups.back();
        }

        seenIds.addIfNotAlreadyThere(groupId);
        group->rowIds.clear();
        if (auto *array = entry["rowIds"].getArray())
        {
            for (const auto &value : *array)
            {
                const int rowId = (int)value;
                if (rowId >= 0)
                    group->rowIds.addIfNotAlreadyThere(rowId);
            }
        }
        group->gainUi = juce::jlimit(kGainUiMin, kGainUiMax, (float)entry["gain"]);
        group->panUi = juce::jlimit(0.0f, 1.0f, (float)entry["pan"]);
        group->muted = (bool)entry["muted"];
        group->soloed = (bool)entry["soloed"];

        if (busGraphInitialised)
        {
            ensureTrackGroupBusNodesAttached(*group, kBatchGraphUpdate, true);
            if (group->gainProc != nullptr)
            {
                group->gainProc->gain->setValueNotifyingHost(group->gainUi / kGainUiMax);
                group->gainProc->setMuted(group->muted);
            }
            if (group->panProc != nullptr)
                group->panProc->pan->setValueNotifyingHost(panUIToNormalized(group->panUi));
        }
    }

    for (auto it = trackGroups.begin(); it != trackGroups.end();)
    {
        if (seenIds.contains(it->id))
        {
            ++it;
            continue;
        }

        for (auto fx : it->fxChain)
            if (graph.getNodeForId(fx) != nullptr)
                graph.removeNode(fx, kBatchGraphUpdate);
        if (it->inputNode)
            graph.removeNode(it->inputNode->nodeID, kBatchGraphUpdate);
        if (it->gainNode)
            graph.removeNode(it->gainNode->nodeID, kBatchGraphUpdate);
        if (it->panNode)
            graph.removeNode(it->panNode->nodeID, kBatchGraphUpdate);
        if (it->meterTapNode)
            graph.removeNode(it->meterTapNode->nodeID, kBatchGraphUpdate);
        it = trackGroups.erase(it);
    }

    reconnectAllRowOutputsToBuses(kBatchGraphUpdate);
    retargetRowMeterTapPointers();
    publishMeterReadoutSnapshotLocked();
    commitGraphMutationLocked();
}

void JuceEngine::assignRowToGroup(int row, const juce::String &groupId)
{
    if (row < 0 || row >= (int)rows.size())
        return;
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    const int rowId = rows[(size_t)row].rowId;
    for (auto &group : trackGroups)
        group.rowIds.removeAllInstancesOf(rowId);
    if (auto *group = trackGroupForId(groupId))
        group->rowIds.addIfNotAlreadyThere(rowId);
    reconnectAllRowOutputsToBuses(kBatchGraphUpdate);
    publishMeterReadoutSnapshotLocked();
    commitGraphMutationLocked();
}

void JuceEngine::setTrackGroupMixState(const juce::String &groupId,
                                       float gain,
                                       float pan,
                                       bool muted,
                                       bool soloed)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    auto *group = trackGroupForId(groupId);
    if (group == nullptr)
        return;
    group->gainUi = juce::jlimit(kGainUiMin, kGainUiMax, gain);
    group->panUi = juce::jlimit(0.0f, 1.0f, pan);
    group->muted = muted;
    group->soloed = soloed;
    ensureTrackGroupBusNodesAttached(*group, kBatchGraphUpdate, true);
    if (group->gainProc != nullptr)
    {
        group->gainProc->gain->setValueNotifyingHost(group->gainUi / kGainUiMax);
        group->gainProc->setMuted(group->muted);
    }
    if (group->panProc != nullptr)
        group->panProc->pan->setValueNotifyingHost(panUIToNormalized(group->panUi));
}

// ============================================================
// Master bus FX
// ============================================================
bool JuceEngine::insertMasterEffect(const juce::String &pluginPath)
{
    const auto requestedId = pluginPath.trim();
    std::unique_ptr<AudioProcessor> prebuiltBuiltInPlugin;
    std::unique_ptr<juce::AudioPluginInstance> prebuiltExternalPlugin;
    const bool isBuiltInMixroomPlugin = mixroomPlugins.contains(requestedId);

    if (requestedId.isEmpty())
    {
        juceLogToFlutter("insertMasterEffect: empty plugin identifier");
        return false;
    }

    if (isBuiltInMixroomPlugin)
    {
        juce::String error;
        prebuiltBuiltInPlugin =
            createEffectProcessorFromIdentifier(
                pluginFormatManager,
                pluginList,
                requestedId,
                getKnownDeviceSampleRate(deviceManager, 44100.0),
                getKnownDeviceBufferSize(deviceManager, 512),
                error);
        if (prebuiltBuiltInPlugin == nullptr)
        {
            juceLogToFlutter(("insertMasterEffect built-in prebuild failed path=" +
                              requestedId + " error=" + error)
                                 .toRawUTF8());
            return false;
        }
    }
    else
    {
        if (isHostedPluginIdentifierQuarantined(requestedId))
        {
            juceLogToFlutter(("insertMasterEffect skipped quarantined plugin '" +
                              requestedId + "'")
                                 .toRawUTF8());
            return false;
        }
        // Same project-open rule as row effects. Direct identifiers resolve
        // below; unknown legacy IDs fail safely instead of scanning the
        // machine during a project open.

        juce::PluginDescription desc;
        const bool resolved = resolveKnownPluginDescription(pluginList, requestedId, desc);
        const bool resolvedFromFile =
            !resolved &&
            resolvePluginDescriptionFromFile(
                pluginFormatManager,
                requestedId,
                desc,
                false,
                true);
        if (!resolved && !resolvedFromFile)
        {
            desc.fileOrIdentifier = requestedId;
#if JUCE_MAC || JUCE_WINDOWS
            if (requestedId.toLowerCase().endsWith(".vst3"))
                desc.pluginFormatName = "VST3";
#endif
#if JUCE_MAC
            if (requestedId.toLowerCase().startsWith("audiounit"))
                desc.pluginFormatName = "AudioUnit";
#endif
#if JUCE_IOS
            desc.pluginFormatName = "AudioUnit";
#endif
        }

        const auto sr = getKnownDeviceSampleRate(deviceManager, 44100.0);
        const auto bs = getKnownDeviceBufferSize(deviceManager, 512);

        juce::String error;
        HostedPluginLoadAttemptScope loadAttempt(
            requestedId,
            "Master effect plugin instance load");
        try
        {
            prebuiltExternalPlugin =
                pluginFormatManager.createPluginInstance(desc, sr, bs, error);
        }
        catch (const std::exception &e)
        {
            error = "exception: " + juce::String(e.what());
        }
        catch (...)
        {
            error = "unknown exception";
        }

        if (prebuiltExternalPlugin == nullptr)
        {
            juceLogToFlutter(("insertMasterEffect failed for '" + requestedId + "': " + error).toRawUTF8());
            return false;
        }
    }

    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (!masterEffectChain)
        masterEffectChain = new juce::Array<AudioProcessorGraph::NodeID>();
    compactMasterFxChain();

    auto node = isBuiltInMixroomPlugin
                    ? graph.addNode(std::move(prebuiltBuiltInPlugin), std::nullopt, kBatchGraphUpdate)
                    : graph.addNode(std::move(prebuiltExternalPlugin), std::nullopt, kBatchGraphUpdate);
    if (node == nullptr)
    {
        juceLogToFlutter(("insertMasterEffect: graph.addNode failed for '" + requestedId + "'").toRawUTF8());
        return false;
    }

    masterEffectChain->add(node->nodeID);
    masterEffectIds.add(requestedId);
    if (graphMutationBatchDepth > 0)
        markGraphMutationBatchMasterFxDirtyLocked();
    else
        rewireMasterFxChain(kBatchGraphUpdate, true);
    commitGraphMutationLocked();
    return true;
}

void JuceEngine::removeMasterEffect(int effectIndex)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (!masterEffectChain)
        return;
    compactMasterFxChain();

    if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
        return;

    const auto nodeID = masterEffectChain->getReference(effectIndex);

    masterEffectChain->removeRange(effectIndex, 1);
    if (effectIndex >= 0 && effectIndex < masterEffectIds.size())
        masterEffectIds.removeRange(effectIndex, 1);

    masterEffectAutomationLanes.erase(
        std::remove_if(
            masterEffectAutomationLanes.begin(),
            masterEffectAutomationLanes.end(),
            [effectIndex](const RowState::TrackEffectAutomationLane &lane)
            { return lane.effectIndex == effectIndex; }),
        masterEffectAutomationLanes.end());
    for (auto &lane : masterEffectAutomationLanes)
    {
        if (lane.effectIndex > effectIndex)
            lane.effectIndex -= 1;
        lane.lastAppliedNormalized = std::numeric_limits<float>::quiet_NaN();
    }
    publishAutomationSnapshotLocked();

    if (graphMutationBatchDepth > 0)
        markGraphMutationBatchMasterFxDirtyLocked();
    else
        rewireMasterFxChain(kBatchGraphUpdate, true);

    juce::Array<AudioProcessorGraph::Connection> nodeConnections;
    for (const auto &connection : graph.getConnections())
    {
        if (connection.source.nodeID == nodeID ||
            connection.destination.nodeID == nodeID)
            nodeConnections.addIfNotAlreadyThere(connection);
    }
    for (const auto &connection : nodeConnections)
        graph.removeConnection(connection, kBatchGraphUpdate);
    closePluginEditorWindowForNode(nodeID);
    if (graph.getNodeForId(nodeID) != nullptr)
        graph.removeNode(nodeID, kBatchGraphUpdate);
    commitGraphMutationLocked();
}

void JuceEngine::reorderMasterEffects(int fromIndex, int toIndex)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (!masterEffectChain)
        return;
    compactMasterFxChain();

    if (fromIndex < 0 || fromIndex >= masterEffectChain->size())
        return;
    if (toIndex < 0 || toIndex > masterEffectChain->size())
        return;
    if (fromIndex == toIndex)
        return;

    auto id = masterEffectChain->getReference(fromIndex);
    juce::String fxId;
    if (fromIndex >= 0 && fromIndex < masterEffectIds.size())
        fxId = masterEffectIds[fromIndex];

    masterEffectChain->removeRange(fromIndex, 1);
    toIndex = juce::jlimit(0, masterEffectChain->size(), toIndex);
    masterEffectChain->insert(toIndex, id);
    if (fromIndex >= 0 && fromIndex < masterEffectIds.size())
    {
        masterEffectIds.remove(fromIndex);
        toIndex = juce::jlimit(0, masterEffectIds.size(), toIndex);
        masterEffectIds.insert(toIndex, fxId);
    }

    const int finalToIndex = toIndex;
    for (auto &lane : masterEffectAutomationLanes)
    {
        const int idx = lane.effectIndex;
        if (idx == fromIndex)
        {
            lane.effectIndex = finalToIndex;
        }
        else if (fromIndex < finalToIndex)
        {
            if (idx > fromIndex && idx <= finalToIndex)
                lane.effectIndex = idx - 1;
        }
        else if (fromIndex > finalToIndex)
        {
            if (idx >= finalToIndex && idx < fromIndex)
                lane.effectIndex = idx + 1;
        }
        lane.lastAppliedNormalized = std::numeric_limits<float>::quiet_NaN();
    }
    publishAutomationSnapshotLocked();

    if (graphMutationBatchDepth > 0)
        markGraphMutationBatchMasterFxDirtyLocked();
    else
        rewireMasterFxChain(kBatchGraphUpdate, true);
    commitGraphMutationLocked();
}

juce::StringArray JuceEngine::getMasterEffects()
{
    juce::StringArray out;

    if (!masterEffectChain)
        return out;

    for (auto &id : *masterEffectChain)
    {
        if (auto node = graph.getNodeForId(id))
        {
            if (auto *p = node->getProcessor())
                out.add(p->getName());
        }
    }

    return out;
}

juce::StringArray JuceEngine::getMasterEffectInstanceIds()
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    juce::StringArray ids;
    if (masterEffectChain != nullptr)
        for (auto &nodeID : *masterEffectChain)
            ids.add(juce::String((juce::int64)nodeID.uid));
    return ids;
}

juce::StringArray JuceEngine::getMasterEffectIds(bool modelIdentity)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    if (modelIdentity)
    {
        juce::StringArray ids;
        if (masterEffectChain != nullptr)
            for (auto nodeId : *masterEffectChain)
            {
                auto node = graph.getNodeForId(nodeId);
                ids.add(cachedProducerPluginIdentity(node));
            }
        return ids;
    }
    if (masterEffectIds.size() == 0 && masterEffectChain != nullptr && masterEffectChain->size() > 0)
    {
        juce::StringArray ids;
        for (auto &id : *masterEffectChain)
        {
            if (auto node = graph.getNodeForId(id))
                if (auto *p = node->getProcessor())
                    ids.add(p->getName());
        }
        return ids;
    }

    return masterEffectIds;
}

juce::String JuceEngine::getMasterEffectStateBase64(int effectIndex)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (!masterEffectChain)
        return {};
    compactMasterFxChain();
    if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
        return {};

    auto node = graph.getNodeForId(masterEffectChain->getReference(effectIndex));
    if (node == nullptr || node->getProcessor() == nullptr)
        return {};

    juce::MemoryBlock state;
    node->getProcessor()->getStateInformation(state);
    if (state.isEmpty())
        return {};
    return state.toBase64Encoding();
}

bool JuceEngine::setMasterEffectStateBase64(int effectIndex,
                                            const juce::String &stateBase64)
{
    const auto trimmed = stateBase64.trim();
    if (trimmed.isEmpty())
        return true;

    juce::MemoryBlock state;
    if (!state.fromBase64Encoding(trimmed))
        return false;

    bool hostedPlugin = false;
    juce::String pluginId;
    juce::uint32 targetNodeUid = 0;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (!masterEffectChain)
            return false;
        compactMasterFxChain();
        if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
            return false;

        const auto nodeID = masterEffectChain->getReference(effectIndex);
        auto node = graph.getNodeForId(nodeID);
        if (node == nullptr || node->getProcessor() == nullptr)
            return false;

        auto *processor = node->getProcessor();
        hostedPlugin =
            dynamic_cast<juce::AudioPluginInstance *>(processor) != nullptr;
        pluginId =
            (effectIndex >= 0 && effectIndex < masterEffectIds.size())
                ? masterEffectIds[effectIndex]
                : juce::String();
        targetNodeUid = nodeID.uid;
    }

    if (hostedPlugin && isHostedPluginIdentifierQuarantined(pluginId))
        return false;

    std::unique_ptr<HostedPluginLoadAttemptScope> stateAttempt;
    if (hostedPlugin && pluginId.trim().isNotEmpty())
    {
        stateAttempt = std::make_unique<HostedPluginLoadAttemptScope>(
            pluginId,
            "Master effect plugin state restore");
    }

    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (!masterEffectChain)
            return false;
        compactMasterFxChain();
        if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
            return false;

        const auto nodeID = masterEffectChain->getReference(effectIndex);
        if (nodeID.uid != targetNodeUid)
            return false;
        auto node = graph.getNodeForId(nodeID);
        if (node == nullptr || node->getProcessor() == nullptr)
            return false;

        node->getProcessor()->setStateInformation(state.getData(),
                                                  (int)state.getSize());
    }
    return true;
}

bool JuceEngine::openMasterPluginEditor(int effectIndex)
{
    juce::AudioProcessorGraph::Node::Ptr pluginNode;
    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if (!masterEffectChain)
            return false;
        if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
            return false;
        pluginNode = graph.getNodeForId(
            masterEffectChain->getReference(effectIndex));
        if (pluginNode == nullptr || pluginNode->getProcessor() == nullptr)
            return false;
    }

    HostedPluginEditorMetadata metadata;
    metadata.scope = HostedPluginEditorScopeKind::masterEffect;
    metadata.effectIndex = effectIndex;
    // The retained node owns the processor after graphRenderMutex is released.
    return openPluginEditorWindowForNode(
        std::move(pluginNode),
        "Master FX",
        metadata);
}

void JuceEngine::setMasterEffectParameter(int effectIndex,
                                          const juce::String &paramName,
                                          const juce::var &newValue)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (!masterEffectChain)
        return;

    if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
        return;

    auto nodeID = masterEffectChain->getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return;

    auto *processor = node->getProcessor();
    if (!processor)
        return;

    for (auto *p : processor->getParameters())
    {
        bool matchesParam = (p->getName(128) == paramName);
        if (!matchesParam)
            if (auto *withID = dynamic_cast<juce::AudioProcessorParameterWithID *>(p))
                matchesParam = (withID->paramID == paramName);

        if (!matchesParam)
            continue;

        float normalized = 0.0f;

        // --- NUMBER / BOOL / CHOICE handling ---
        if (newValue.isBool())
        {
            normalized = (bool)newValue ? 1.0f : 0.0f;
        }
        else if (newValue.isDouble() || newValue.isInt())
        {
            normalized = (float)newValue;
        }
        else
        {
            juce::String str = newValue.toString();
            int steps = p->getNumSteps();
            for (int i = 0; i < steps; ++i)
            {
                float n = (steps > 1) ? (float)i / (steps - 1) : 0.0f;
                if (p->getText(n, 128) == str)
                {
                    normalized = n;
                    break;
                }
            }
        }

        // --- RANGE AWARENESS ---
        if (auto *withID = dynamic_cast<juce::AudioProcessorParameterWithID *>(p))
        {
            if (auto *fp = dynamic_cast<juce::AudioParameterFloat *>(p))
            {
                const auto &range = fp->range;
                float clamped = juce::jlimit(range.start, range.end, normalized);
                float norm01 = range.convertTo0to1(clamped);
                fp->setValueNotifyingHost(norm01);
            }
            else
            {
                withID->setValueNotifyingHost(normalized);
            }
        }
        else
        {
            p->setValueNotifyingHost(normalized);
        }

        return;
    }
}

void JuceEngine::bypassMasterEffect(int effectIndex, bool bypass)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (!masterEffectChain)
        return;
    compactMasterFxChain();

    if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
        return;

    auto nodeID = masterEffectChain->getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (node)
        node->setBypassed(bypass);
}

bool JuceEngine::getMasterEffectBypassState(int effectIndex)
{
    if (!masterEffectChain)
        return false;

    if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
        return false;

    auto nodeID = masterEffectChain->getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    return node ? node->isBypassed() : false;
}

void JuceEngine::setMasterGain(float gain)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    masterGainUi = juce::jlimit(kGainUiMin, kGainUiMax, gain);
    if (masterGainProcessor)
        masterGainProcessor->gain->setValueNotifyingHost(
            masterGainUi / kGainUiMax);
    publishAutomationSnapshotLocked();
}

void JuceEngine::muteMaster(bool mute)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    masterMuted = mute;
    if (masterGainProcessor)
        masterGainProcessor->setMuted(mute);
    publishAutomationSnapshotLocked();
}

void JuceEngine::setMasterPan(float pan)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    masterPanUi = juce::jlimit(0.0f, 1.0f, pan);
    if (masterPanProcessor)
        masterPanProcessor->pan->setValueNotifyingHost(
            panUIToNormalized(masterPanUi));
    publishAutomationSnapshotLocked();
}

// ============================================================
// Master FX Chain Rewire
// ============================================================
void JuceEngine::rewireMasterFxChain(
    juce::AudioProcessorGraph::UpdateKind updateKind,
    bool callerHoldsGraphLock)
{
    if (!masterInputNode || !masterGainNode || !masterPanNode || !outputNode)
        return;
    if (!masterEffectChain)
        masterEffectChain = new juce::Array<AudioProcessorGraph::NodeID>();

    compactMasterFxChain();

    juce::Array<AudioProcessorGraph::NodeID> localNodes;
    localNodes.add(masterInputNode->nodeID);
    localNodes.add(masterGainNode->nodeID);
    localNodes.add(masterPanNode->nodeID);
    localNodes.add(outputNode->nodeID);
    for (auto fx : *masterEffectChain)
        localNodes.addIfNotAlreadyThere(fx);
    clearStereoConnectionsBetweenNodes(graph, localNodes, updateKind);

    auto prevNodeId = masterInputNode->nodeID;
    for (auto fx : *masterEffectChain)
    {
        if (graph.getNodeForId(fx) == nullptr)
            continue;
        connectStereo(graph, prevNodeId, fx, updateKind);
        prevNodeId = fx;
    }

    connectStereo(graph, prevNodeId, masterGainNode->nodeID, updateKind);
    connectStereo(graph, masterGainNode->nodeID, masterPanNode->nodeID, updateKind);
    connectStereo(graph, masterPanNode->nodeID, outputNode->nodeID, updateKind);

    if (callerHoldsGraphLock)
        armOutputSafetyForCurrentRouteLocked();
    else
        armOutputSafetyForCurrentRoute();
}

int JuceEngine::getTrackIndexForClip(int clipIdx) const
{
    if (clips.empty() || clipIdx < 0 || clipIdx >= (int)clips.size())
        return 0;

    const auto &c = clips[(size_t)clipIdx];
    if (!c.alive)
        return 0;

    const int idx = getRowIndexById(c.rowId);
    return juce::jmax(0, idx);
}

void JuceEngine::setClipGain(int clipIndex, float gain)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || clipIndex < 0 || clipIndex >= (int)clips.size())
        return;

    auto &c = clips[(size_t)clipIndex];
    if (!c.alive || liveProcessorForClip(c) == nullptr)
        return;

    c.gainUi = juce::jlimit(kGainUiMin, kGainUiMax, gain);

    if (auto *p = timelineProcessorForClip(c))
        p->setGainUi(c.gainUi);
}

void JuceEngine::setClipExtraGainLinear(int clipIndex, float gainLinear)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || clipIndex < 0 || clipIndex >= (int)clips.size())
        return;

    auto &c = clips[(size_t)clipIndex];
    if (!c.alive || liveProcessorForClip(c) == nullptr)
        return;

    c.extraGainLinear = juce::jlimit(0.0f, 64.0f, gainLinear);

    if (auto *p = timelineProcessorForClip(c))
        p->setExtraGainLinear(c.extraGainLinear);
}

void JuceEngine::muteClip(int clipIndex, bool shouldMute)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || clipIndex < 0 || clipIndex >= (int)clips.size())
        return;

    auto &c = clips[(size_t)clipIndex];
    if (!c.alive || liveProcessorForClip(c) == nullptr)
        return;

    c.muted = shouldMute;

    if (auto *p = timelineProcessorForClip(c))
        p->setMuted(shouldMute);
}

void JuceEngine::setClipPan(int clipIndex, float pan)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || clipIndex < 0 || clipIndex >= (int)clips.size())
        return;

    auto &c = clips[(size_t)clipIndex];
    if (!c.alive || liveProcessorForClip(c) == nullptr)
        return;

    c.panNormalized = panUIToNormalized(pan);

    if (auto *p = timelineProcessorForClip(c))
        p->setPanNormalized(c.panNormalized);
}

void JuceEngine::setClipPitch(int clipIndex, float semitones)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || clipIndex < 0 || clipIndex >= (int)clips.size())
        return;

    auto &c = clips[(size_t)clipIndex];
    if (!c.alive || liveProcessorForClip(c) == nullptr)
        return;

    c.pitchSemitones = juce::jlimit(-24.0f, 24.0f, semitones);

    if (auto *p = timelineProcessorForClip(c))
        p->setPitchSemitones(c.pitchSemitones);
}

void JuceEngine::setClipReversed(int clipIndex, bool shouldReverse)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || clipIndex < 0 || clipIndex >= (int)clips.size())
        return;

    auto &c = clips[(size_t)clipIndex];
    if (!c.alive || liveProcessorForClip(c) == nullptr)
        return;

    c.reversed = shouldReverse;

    if (auto *p = timelineProcessorForClip(c))
        p->setReversed(c.reversed);
}

void JuceEngine::setClipStretchOptions(int clipIndex, double tempoRatio, bool preservePitch)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (clips.empty() || clipIndex < 0 || clipIndex >= (int)clips.size())
        return;

    auto &c = clips[(size_t)clipIndex];
    if (!c.alive || liveProcessorForClip(c) == nullptr)
        return;

    c.tempoRatio = juce::jlimit(0.05, 20.0, tempoRatio);
    c.preservePitch = preservePitch;

    if (auto *p = timelineProcessorForClip(c))
        p->setStretchOptions(c.tempoRatio, c.preservePitch);
}

juce::Array<juce::NamedValueSet> JuceEngine::getTrackPluginParameterInfo(int row, int effectIndex, bool forceIndividualRow)
{
    // juceLogToFlutter("Hello from JuceEngine::getTrackPluginParameterInfo");
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    juce::Array<juce::NamedValueSet> results;

    if (row < 0 || row >= (int)rows.size())
        return results;

    auto *chainPtr = effectChainForRowApi(row, forceIndividualRow);
    if (chainPtr == nullptr)
        return results;
    auto &chain = *chainPtr;
    if (effectIndex < 0 || effectIndex >= chain.size())
        return results;

    auto nodeID = chain.getReference(effectIndex);
    auto *node = graph.getNodeForId(nodeID);
    if (node == nullptr)
        return results;

    if (auto *processor = node->getProcessor())
    {
        for (auto *p : processor->getParameters())
        {
            const float currentNormalized =
                mixroom::fx::normalizedParameterValueForUi(*processor, *p);
            juce::NamedValueSet e;
            if (auto *withID = dynamic_cast<juce::AudioProcessorParameterWithID *>(p))
                e.set("id", withID->paramID);
            else
                e.set("id", p->getName(128));
            e.set("name", p->getName(128));
            e.set("unit", p->getLabel());
            e.set("displayMin", p->getText(0.0f, 128));
            e.set("displayMid", p->getText(0.5f, 128));
            e.set("displayMax", p->getText(1.0f, 128));
            e.set("displayDefault", p->getText(p->getDefaultValue(), 128));
            e.set("displayValue", p->getText(currentNormalized, 128));
            e.set("defaultNormalized", p->getDefaultValue());
            e.set("valueNormalized", currentNormalized);

            if (auto *fp = dynamic_cast<juce::AudioParameterFloat *>(p))
            {
                e.set("type", "float");
                e.set("min", fp->range.start);
                e.set("max", fp->range.end);
                e.set("interval", fp->range.interval);
                e.set("default",
                      fp->range.convertFrom0to1(p->getDefaultValue()));
                e.set("value", fp->range.convertFrom0to1(currentNormalized));
            }
            else if (dynamic_cast<juce::AudioParameterBool *>(p) != nullptr)
            {
                e.set("type", "bool");
                e.set("default", p->getDefaultValue() >= 0.5f);
                e.set("value", currentNormalized >= 0.5f);
            }
            else if (auto *cp = dynamic_cast<juce::AudioParameterChoice *>(p))
            {
                e.set("type", "choice");
                const int maxIndex = juce::jmax(0, cp->choices.size() - 1);
                const int defaultIndex = juce::jlimit(
                    0,
                    maxIndex,
                    juce::roundToInt(p->getDefaultValue() * (float)maxIndex));
                e.set("default",
                      cp->choices.isEmpty() ? juce::String()
                                            : cp->choices[defaultIndex]);
                for (int j = 0; j < cp->choices.size(); ++j)
                    e.set("choice_" + juce::String(j), cp->choices[j]);
                e.set("value", p->getText(currentNormalized, 128));
            }
            else
            {
                const bool isChoice = p->isDiscrete();
                const int steps = p->getNumSteps();
                const float curNorm = currentNormalized;
                const float defNorm = p->getDefaultValue();

                if (isChoice)
                {
                    e.set("type", "choice");
                    for (int j = 0; j < steps; ++j)
                    {
                        float norm = steps > 1 ? (float)j / (steps - 1) : 0.0f;
                        e.set("choice_" + juce::String(j), p->getText(norm, 128));
                    }
                    e.set("default", p->getText(defNorm, 128));
                    e.set("value", p->getText(curNorm, 128));
                }
                else
                {
                    e.set("type", "float");
                    e.set("min", 0.0f);
                    e.set("max", 1.0f);
                    e.set("default", defNorm);
                    e.set("value", curNorm);
                }
            }

            results.add(e);
        }
    }

    return results;
}

juce::Array<juce::NamedValueSet> JuceEngine::getMasterPluginParameterInfo(int effectIndex)
{
    // juceLogToFlutter("Hello from JuceEngine::getMasterPluginParameterInfo");
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    juce::Array<juce::NamedValueSet> results;

    if (masterEffectChain == nullptr)
        return results;

    if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
        return results;

    auto nodeID = masterEffectChain->getReference(effectIndex);
    auto *node = graph.getNodeForId(nodeID);
    if (node == nullptr)
        return results;

    if (auto *processor = node->getProcessor())
    {
        for (auto *p : processor->getParameters())
        {
            const float currentNormalized =
                mixroom::fx::normalizedParameterValueForUi(*processor, *p);
            juce::NamedValueSet e;
            if (auto *withID = dynamic_cast<juce::AudioProcessorParameterWithID *>(p))
                e.set("id", withID->paramID);
            else
                e.set("id", p->getName(128));
            e.set("name", p->getName(128));
            e.set("unit", p->getLabel());
            e.set("displayMin", p->getText(0.0f, 128));
            e.set("displayMid", p->getText(0.5f, 128));
            e.set("displayMax", p->getText(1.0f, 128));
            e.set("displayDefault", p->getText(p->getDefaultValue(), 128));
            e.set("displayValue", p->getText(currentNormalized, 128));
            e.set("defaultNormalized", p->getDefaultValue());
            e.set("valueNormalized", currentNormalized);

            if (auto *fp = dynamic_cast<juce::AudioParameterFloat *>(p))
            {
                e.set("type", "float");
                e.set("min", fp->range.start);
                e.set("max", fp->range.end);
                e.set("interval", fp->range.interval);
                e.set("default",
                      fp->range.convertFrom0to1(p->getDefaultValue()));
                e.set("value", fp->range.convertFrom0to1(currentNormalized));
            }
            else if (dynamic_cast<juce::AudioParameterBool *>(p) != nullptr)
            {
                e.set("type", "bool");
                e.set("default", p->getDefaultValue() >= 0.5f);
                e.set("value", currentNormalized >= 0.5f);
            }
            else if (auto *cp = dynamic_cast<juce::AudioParameterChoice *>(p))
            {
                e.set("type", "choice");
                const int maxIndex = juce::jmax(0, cp->choices.size() - 1);
                const int defaultIndex = juce::jlimit(
                    0,
                    maxIndex,
                    juce::roundToInt(p->getDefaultValue() * (float)maxIndex));
                e.set("default",
                      cp->choices.isEmpty() ? juce::String()
                                            : cp->choices[defaultIndex]);
                for (int j = 0; j < cp->choices.size(); ++j)
                    e.set("choice_" + juce::String(j), cp->choices[j]);
                e.set("value", p->getText(currentNormalized, 128));
            }
            else
            {
                const bool isChoice = p->isDiscrete();
                const int steps = p->getNumSteps();
                const float curNorm = currentNormalized;
                const float defNorm = p->getDefaultValue();

                if (isChoice)
                {
                    e.set("type", "choice");
                    for (int j = 0; j < steps; ++j)
                    {
                        float norm = steps > 1 ? (float)j / (steps - 1) : 0.0f;
                        e.set("choice_" + juce::String(j), p->getText(norm, 128));
                    }
                    e.set("default", p->getText(defNorm, 128));
                    e.set("value", p->getText(curNorm, 128));
                }
                else
                {
                    e.set("type", "float");
                    e.set("min", 0.0f);
                    e.set("max", 1.0f);
                    e.set("default", defNorm);
                    e.set("value", curNorm);
                }
            }

            results.add(e);
        }
    }

    return results;
}

void JuceEngine::setMetronomeEnabled(bool e)
{
    if (metronomeCallback)
        metronomeCallback->setEnabled(e);
}

void JuceEngine::setMetronomeVolume(float v)
{
    if (metronomeCallback)
        metronomeCallback->setVolume(v);
}

void JuceEngine::setMetronomeBpm(double bpm)
{
    mixroom::fx::setGlobalTempoBpm(bpm);
    if (metronomeCallback)
        metronomeCallback->setBpm(bpm);
}

void JuceEngine::setMetronomeTimeSignature(int numerator, int denominator)
{
    if (metronomeCallback)
        metronomeCallback->setTimeSignature(numerator, denominator);
}

void JuceEngine::setMetronomeTransportMs(double ms)
{
    if (metronomeCallback)
        metronomeCallback->setTransportMs(ms);
}

namespace
{
constexpr double kPromptAnalysisSampleRate = 16000.0;
constexpr int kPromptStatsWindowSamples = 12000;
constexpr int kPromptStatsWindowCount = 6;
constexpr int kPromptStatsMaxSamples = kPromptStatsWindowSamples * kPromptStatsWindowCount;

struct PromptShortTermRmsStats
{
    double mean = 0.0;
    double p95 = 0.0;
    double std = 0.0;
    double transientDensity = 0.0;
};

struct PromptLufsStats
{
    double integratedLufs = -120.0;
    double shortMeanLufs = -120.0;
    double shortP95Lufs = -120.0;
    double lra = 0.0;
};

double clamp01(double value)
{
    return juce::jlimit(0.0, 1.0, value);
}

double percentileSorted(const std::vector<double> &sorted, double q)
{
    if (sorted.empty())
        return 0.0;
    if (sorted.size() == 1)
        return sorted.front();

    const double qq = juce::jlimit(0.0, 1.0, q);
    const double pos = qq * (double)(sorted.size() - 1);
    const int lo = (int)std::floor(pos);
    const int hi = (int)std::ceil(pos);
    if (lo == hi)
        return sorted[(size_t)lo];

    const double t = pos - (double)lo;
    return sorted[(size_t)lo] * (1.0 - t) + sorted[(size_t)hi] * t;
}

double linearToDb(double linear)
{
    return 20.0 * std::log10(std::max(linear, 1.0e-9));
}

double goertzelMag(const std::vector<float> &x, double fs, double freq)
{
    const double w = 2.0 * juce::MathConstants<double>::pi * (freq / fs);
    const double cosw = std::cos(w);
    const double sinw = std::sin(w);
    const double coeff = 2.0 * cosw;

    double s0 = 0.0;
    double s1 = 0.0;
    double s2 = 0.0;
    for (const float sample : x)
    {
        s0 = (double)sample + coeff * s1 - s2;
        s2 = s1;
        s1 = s0;
    }

    const double real = s1 - s2 * cosw;
    const double imag = s2 * sinw;
    return std::sqrt(real * real + imag * imag);
}

PromptShortTermRmsStats windowedRmsStats(const std::vector<float> &x, int frameSize, int hop)
{
    PromptShortTermRmsStats out;
    if (x.empty() || frameSize <= 0 || hop <= 0)
        return out;

    std::vector<double> frames;
    for (int start = 0; start < (int)x.size(); start += hop)
    {
        const int end = juce::jmin(start + frameSize, (int)x.size());
        if (end <= start)
            break;

        double sumSq = 0.0;
        for (int i = start; i < end; ++i)
        {
            const double v = (double)x[(size_t)i];
            sumSq += v * v;
        }

        frames.push_back(juce::jlimit(0.0, 1.0, std::sqrt(sumSq / (double)(end - start))));
        if (end == (int)x.size())
            break;
    }

    if (frames.empty())
        return out;

    const double mean = std::accumulate(frames.begin(), frames.end(), 0.0) / (double)frames.size();
    double varAcc = 0.0;
    for (const double v : frames)
    {
        const double d = v - mean;
        varAcc += d * d;
    }

    std::vector<double> sorted = frames;
    std::sort(sorted.begin(), sorted.end());

    int transientCount = 0;
    for (size_t i = 1; i < frames.size(); ++i)
    {
        if ((frames[i] - frames[i - 1]) > 0.06)
            transientCount++;
    }

    out.mean = juce::jlimit(0.0, 1.0, mean);
    out.p95 = juce::jlimit(0.0, 1.0, percentileSorted(sorted, 0.95));
    out.std = juce::jlimit(0.0, 1.0, std::sqrt(varAcc / (double)frames.size()));
    out.transientDensity = juce::jlimit(0.0, 1.0, (double)transientCount / (double)juce::jmax(1, (int)frames.size() - 1));
    return out;
}

PromptLufsStats lufsStats16k(const std::vector<float> &x)
{
    PromptLufsStats out;
    if (x.empty())
        return out;

    std::vector<double> kw((size_t)x.size(), 0.0);
    kw[0] = (double)x[0];
    for (size_t i = 1; i < x.size(); ++i)
        kw[i] = (double)x[i] - (0.97 * (double)x[i - 1]);

    double sumSq = 0.0;
    for (const double v : kw)
        sumSq += v * v;

    const double meanSq = sumSq / (double)juce::jmax(1, (int)kw.size());
    out.integratedLufs = juce::jlimit(-120.0, 0.0, -0.691 + 10.0 * std::log10(std::max(meanSq, 1.0e-12)));

    constexpr int frame = 6400;
    constexpr int hop = 3200;
    std::vector<double> shortLufs;
    for (int s = 0; s < (int)kw.size(); s += hop)
    {
        const int e = juce::jmin(s + frame, (int)kw.size());
        if (e <= s)
            break;

        double ss = 0.0;
        for (int i = s; i < e; ++i)
        {
            const double v = kw[(size_t)i];
            ss += v * v;
        }

        const double ms = ss / (double)(e - s);
        shortLufs.push_back(juce::jlimit(-120.0, 0.0, -0.691 + 10.0 * std::log10(std::max(ms, 1.0e-12))));
        if (e == (int)kw.size())
            break;
    }

    if (shortLufs.empty())
    {
        out.shortMeanLufs = out.integratedLufs;
        out.shortP95Lufs = out.integratedLufs;
        out.lra = 0.0;
        return out;
    }

    std::vector<double> sorted = shortLufs;
    std::sort(sorted.begin(), sorted.end());
    const double mean = std::accumulate(shortLufs.begin(), shortLufs.end(), 0.0) / (double)shortLufs.size();
    const double p95 = percentileSorted(sorted, 0.95);
    const double p10 = percentileSorted(sorted, 0.10);
    out.shortMeanLufs = juce::jlimit(-120.0, 0.0, mean);
    out.shortP95Lufs = juce::jlimit(-120.0, 0.0, p95);
    out.lra = juce::jlimit(0.0, 40.0, p95 - p10);
    return out;
}

double spectralFlatness(const std::vector<float> &x)
{
    if (x.empty())
        return 0.0;

    double logAcc = 0.0;
    double linAcc = 0.0;
    for (const float sample : x)
    {
        const double p = (double)sample * (double)sample + 1.0e-12;
        logAcc += std::log(p);
        linAcc += p;
    }

    const double gm = std::exp(logAcc / (double)x.size());
    const double am = linAcc / (double)x.size();
    return clamp01(gm / std::max(am, 1.0e-12));
}

double spectralRolloffHz(const std::vector<float> &x, double fs, double ratio)
{
    if (x.empty())
        return 0.0;

    const int n = (int)x.size();
    const int bins = juce::jmax(1, n / 2);
    std::vector<double> mags((size_t)bins, 0.0);
    double total = 0.0;

    for (int k = 0; k < bins; ++k)
    {
        const double freq = ((double)k / (double)n) * fs;
        const double mag = goertzelMag(x, fs, freq);
        mags[(size_t)k] = mag;
        total += mag;
    }

    if (total <= 1.0e-12)
        return 0.0;

    const double target = juce::jlimit(0.0, 1.0, ratio) * total;
    double acc = 0.0;
    for (int k = 0; k < bins; ++k)
    {
        acc += mags[(size_t)k];
        if (acc >= target)
            return ((double)k / (double)n) * fs;
    }

    return fs * 0.5;
}

double spectralSlope(const std::vector<float> &x, double fs)
{
    if (x.empty())
        return 0.0;

    const int n = (int)x.size();
    const int bins = juce::jmax(1, n / 2);
    double sumF = 0.0;
    double sumM = 0.0;
    double sumFF = 0.0;
    double sumFM = 0.0;
    int used = 0;

    for (int k = 1; k < bins; ++k)
    {
        const double freq = ((double)k / (double)n) * fs;
        if (freq <= 20.0)
            continue;

        const double mag = linearToDb(goertzelMag(x, fs, freq) / (double)juce::jmax(1, n));
        sumF += freq;
        sumM += mag;
        sumFF += freq * freq;
        sumFM += freq * mag;
        used++;
    }

    const double denom = (double)used * sumFF - sumF * sumF;
    if (used <= 1 || std::abs(denom) < 1.0e-9)
        return 0.0;

    return (double)used * sumFM - sumF * sumM;
}

double spectralBandwidthHz(const std::vector<float> &x, double fs)
{
    if (x.empty())
        return 0.0;

    const int n = (int)x.size();
    const int bins = juce::jmax(1, n / 2);
    double magSum = 0.0;
    double centroid = 0.0;

    for (int k = 0; k < bins; ++k)
    {
        const double freq = ((double)k / (double)n) * fs;
        const double mag = goertzelMag(x, fs, freq);
        magSum += mag;
        centroid += freq * mag;
    }

    if (magSum <= 1.0e-12)
        return 0.0;

    centroid /= magSum;
    double varAcc = 0.0;
    for (int k = 0; k < bins; ++k)
    {
        const double freq = ((double)k / (double)n) * fs;
        const double mag = goertzelMag(x, fs, freq);
        const double d = freq - centroid;
        varAcc += mag * d * d;
    }

    return std::sqrt(varAcc / magSum);
}

double spectralFlatness(const std::vector<std::pair<double, double>> &mags)
{
    if (mags.empty())
        return 0.0;

    double logSum = 0.0;
    double arith = 0.0;
    for (const auto &[_, mag] : mags)
    {
        const double safe = std::max(mag, 1.0e-12);
        logSum += std::log(safe);
        arith += safe;
    }

    const double geo = std::exp(logSum / (double)mags.size());
    const double arithMean = arith / (double)mags.size();
    return juce::jlimit(0.0, 1.0, geo / std::max(arithMean, 1.0e-12));
}

double spectralRolloffHz(const std::vector<std::pair<double, double>> &mags, double pct)
{
    if (mags.empty())
        return 0.0;

    double total = 0.0;
    for (const auto &[_, mag] : mags)
        total += mag;
    if (total <= 1.0e-12)
        return 0.0;

    const double target = total * juce::jlimit(0.0, 1.0, pct);
    double acc = 0.0;
    for (const auto &[freq, mag] : mags)
    {
        acc += mag;
        if (acc >= target)
            return freq;
    }
    return mags.back().first;
}

double spectralSlope(const std::vector<std::pair<double, double>> &mags)
{
    if (mags.size() < 2)
        return 0.0;

    std::vector<double> xs;
    std::vector<double> ys;
    xs.reserve(mags.size());
    ys.reserve(mags.size());
    for (const auto &[freq, mag] : mags)
    {
        xs.push_back(std::log(std::max(freq, 1.0)));
        ys.push_back(std::log(std::max(mag, 1.0e-12)));
    }

    const double mx = std::accumulate(xs.begin(), xs.end(), 0.0) / (double)xs.size();
    const double my = std::accumulate(ys.begin(), ys.end(), 0.0) / (double)ys.size();
    double num = 0.0;
    double den = 0.0;
    for (size_t i = 0; i < xs.size(); ++i)
    {
        const double dx = xs[i] - mx;
        num += dx * (ys[i] - my);
        den += dx * dx;
    }
    if (den <= 1.0e-12)
        return 0.0;

    return num / den;
}

double spectralBandwidthHz(const std::vector<std::pair<double, double>> &mags, double centroidHz)
{
    if (mags.empty())
        return 0.0;

    double total = 0.0;
    double num = 0.0;
    for (const auto &[freq, mag] : mags)
    {
        total += mag;
        const double d = freq - centroidHz;
        num += mag * d * d;
    }
    if (total <= 1.0e-12)
        return 0.0;

    return std::sqrt(num / total);
}

double onsetRateHz(const std::vector<float> &x, double sampleRate)
{
    if (x.size() < 1024 || sampleRate <= 0.0)
        return 0.0;

    constexpr int frame = 512;
    constexpr int hop = 256;
    std::vector<double> frameRms;
    for (int s = 0; s + frame <= (int)x.size(); s += hop)
    {
        double sumSq = 0.0;
        for (int i = s; i < s + frame; ++i)
        {
            const double v = (double)x[(size_t)i];
            sumSq += v * v;
        }
        frameRms.push_back(std::sqrt(sumSq / (double)frame));
    }

    if (frameRms.size() < 2)
        return 0.0;

    int onsets = 0;
    for (size_t i = 1; i < frameRms.size(); ++i)
    {
        const double delta = frameRms[i] - frameRms[i - 1];
        if (delta > 0.06 && frameRms[i] > 0.02)
            onsets++;
    }

    const double durationSec = (double)x.size() / sampleRate;
    if (durationSec <= 1.0e-6)
        return 0.0;
    return onsets / durationSec;
}

double spectralFluxProxy(const std::vector<float> &x, double fs)
{
    if (x.size() < 1024)
        return 0.0;

    constexpr double freqs[] = {100.0, 250.0, 500.0, 1000.0, 3000.0, 6000.0};
    constexpr int frame = 512;
    constexpr int hop = 256;
    std::vector<double> prev;
    double fluxAcc = 0.0;
    int count = 0;

    for (int s = 0; s + frame <= (int)x.size(); s += hop)
    {
        std::vector<float> chunk(x.begin() + s, x.begin() + s + frame);
        std::vector<double> cur;
        cur.reserve(std::size(freqs));
        for (const double f : freqs)
            cur.push_back(goertzelMag(chunk, fs, f));

        if (!prev.empty())
        {
            double ss = 0.0;
            for (size_t i = 0; i < cur.size(); ++i)
            {
                const double d = cur[i] - prev[i];
                if (d > 0.0)
                    ss += d * d;
            }
            fluxAcc += std::sqrt(ss / (double)cur.size());
            count++;
        }
        prev = cur;
    }

    if (count == 0)
        return 0.0;
    return juce::jlimit(0.0, 1.0, fluxAcc / (double)count / 2.5);
}

std::vector<double> keyChroma16k(const std::vector<float> &x, double fs)
{
    constexpr int chromaBins = 12;
    constexpr int minMidi = 36; // C2
    constexpr int maxMidi = 84; // C6
    std::vector<double> chroma((size_t)chromaBins, 0.0);
    if (x.size() < 2048 || fs <= 0.0)
        return chroma;

    double sumSq = 0.0;
    for (const float sample : x)
        sumSq += (double)sample * (double)sample;
    const double rms = std::sqrt(sumSq / (double)juce::jmax(1, (int)x.size()));
    if (rms < 0.003)
        return chroma;

    for (int midi = minMidi; midi <= maxMidi; ++midi)
    {
        const double freq = 440.0 * std::pow(2.0, ((double)midi - 69.0) / 12.0);
        if (freq <= 45.0 || freq >= fs * 0.45)
            continue;
        const double mag = goertzelMag(x, fs, freq);
        chroma[(size_t)(midi % chromaBins)] += (mag * mag) / std::sqrt(freq);
    }

    const double floor = *std::min_element(chroma.begin(), chroma.end());
    for (double &value : chroma)
        value = std::max(0.0, value - floor * 0.75);

    const double peak = *std::max_element(chroma.begin(), chroma.end());
    if (peak <= 1.0e-12)
        return std::vector<double>((size_t)chromaBins, 0.0);

    double sum = 0.0;
    for (double &value : chroma)
    {
        value = std::sqrt(value / peak);
        sum += value;
    }
    if (sum <= 1.0e-12)
        return std::vector<double>((size_t)chromaBins, 0.0);

    for (double &value : chroma)
        value = juce::jlimit(0.0, 1.0, value / sum);
    return chroma;
}

double onsetRateHz(const std::vector<float> &x, double fs, int frameSize, int hop)
{
    if (x.empty() || frameSize <= 0 || hop <= 0)
        return 0.0;

    std::vector<double> env;
    for (int start = 0; start < (int)x.size(); start += hop)
    {
        const int end = juce::jmin(start + frameSize, (int)x.size());
        if (end <= start)
            break;

        double sumSq = 0.0;
        for (int i = start; i < end; ++i)
        {
            const double v = (double)x[(size_t)i];
            sumSq += v * v;
        }

        env.push_back(std::sqrt(sumSq / (double)(end - start)));
        if (end == (int)x.size())
            break;
    }

    if (env.size() <= 1)
        return 0.0;

    int onsets = 0;
    for (size_t i = 1; i < env.size(); ++i)
    {
        if ((env[i] - env[i - 1]) > 0.05)
            onsets++;
    }

    const double durationSec = (double)x.size() / fs;
    if (durationSec <= 1.0e-6)
        return 0.0;

    return (double)onsets / durationSec;
}

double spectralFluxProxy(const std::vector<float> &x, int frameSize, int hop)
{
    if (x.empty() || frameSize <= 0 || hop <= 0)
        return 0.0;

    std::vector<double> prev;
    std::vector<double> fluxes;

    for (int start = 0; start < (int)x.size(); start += hop)
    {
        const int end = juce::jmin(start + frameSize, (int)x.size());
        if (end <= start)
            break;

        std::vector<double> frame((size_t)(end - start), 0.0);
        for (int i = start; i < end; ++i)
            frame[(size_t)(i - start)] = std::abs((double)x[(size_t)i]);

        if (!prev.empty())
        {
            const int n = juce::jmin((int)prev.size(), (int)frame.size());
            double flux = 0.0;
            for (int i = 0; i < n; ++i)
                flux += std::max(0.0, frame[(size_t)i] - prev[(size_t)i]);
            fluxes.push_back(flux / (double)juce::jmax(1, n));
        }

        prev = std::move(frame);
        if (end == (int)x.size())
            break;
    }

    if (fluxes.empty())
        return 0.0;

    return std::accumulate(fluxes.begin(), fluxes.end(), 0.0) / (double)fluxes.size();
}

int estimateOutputSamples(juce::AudioFormatReader &reader, int totalInputSamples)
{
    if (totalInputSamples <= 0)
        return 0;

    if (reader.sampleRate == kPromptAnalysisSampleRate)
        return totalInputSamples;

    const double speedRatio = reader.sampleRate / kPromptAnalysisSampleRate;
    return juce::jmax(0, (int)std::ceil((double)totalInputSamples / speedRatio));
}

std::pair<int, int> promptAnalysisOutputRange(
    int totalOutputSamples,
    double trimStartMs,
    double trimEndMs)
{
    if (totalOutputSamples <= 0)
        return {0, 0};

    const int startSample = juce::jlimit(
        0,
        totalOutputSamples,
        (int)std::floor(juce::jmax(0.0, trimStartMs) * (kPromptAnalysisSampleRate / 1000.0)));
    int endSample = totalOutputSamples;
    if (trimEndMs > trimStartMs)
    {
        endSample = juce::jlimit(
            startSample,
            totalOutputSamples,
            (int)std::ceil(juce::jmax(trimStartMs, trimEndMs) * (kPromptAnalysisSampleRate / 1000.0)));
    }

    if (endSample <= startSample)
        endSample = totalOutputSamples;

    return {startSample, endSample};
}

std::vector<float> decodeMono16kWindow(juce::AudioFormatReader &reader, int totalInputSamples, int outputStartSample, int outputSamples)
{
    if (outputSamples <= 0 || totalInputSamples <= 0)
        return {};

    if (reader.sampleRate == kPromptAnalysisSampleRate)
    {
        const int safeStart = juce::jlimit(0, juce::jmax(0, totalInputSamples - 1), outputStartSample);
        const int available = juce::jmax(0, totalInputSamples - safeStart);
        const int samplesToRead = juce::jmin(outputSamples, available);
        if (samplesToRead <= 0)
            return {};

        juce::AudioBuffer<float> mono(1, samplesToRead);
        reader.read(&mono, 0, samplesToRead, safeStart, true, false);
        std::vector<float> out((size_t)outputSamples, 0.0f);
        if (samplesToRead > 0)
            std::memcpy(out.data(), mono.getReadPointer(0), (size_t)samplesToRead * sizeof(float));
        return out;
    }

    const double speedRatio = reader.sampleRate / kPromptAnalysisSampleRate;
    const int inputStart = juce::jlimit(0, juce::jmax(0, totalInputSamples - 1), (int)std::floor((double)outputStartSample * speedRatio));
    const int inputSamplesToRead = juce::jmin(totalInputSamples - inputStart,
                                              juce::jmax((int)std::ceil((double)outputSamples * speedRatio) + 8, 1));
    if (inputSamplesToRead <= 0)
        return {};

    juce::AudioBuffer<float> mono(1, inputSamplesToRead);
    reader.read(&mono, 0, inputSamplesToRead, inputStart, true, false);

    juce::LagrangeInterpolator resampler;
    resampler.reset();

    std::vector<float> out((size_t)outputSamples, 0.0f);
    resampler.process(speedRatio,
                      mono.getReadPointer(0),
                      out.data(),
                      outputSamples,
                      mono.getNumSamples(),
                      0);
    return out;
}

juce::NamedValueSet analyzePromptStatsFromMono(const std::vector<float> &pcm, const juce::NamedValueSet &stereoStats)
{
    juce::NamedValueSet out;
    auto putDefaults = [&]()
    {
        out.set("centroid_hz", 0.0);
        out.set("zcr", 0.0);
        out.set("hf_rms", 0.0);
        out.set("st_rms_mean", 0.0);
        out.set("st_rms_p95", 0.0);
        out.set("st_rms_std", 0.0);
        out.set("transient_density", 0.0);
        out.set("true_peak_dbfs", -120.0);
        out.set("integrated_lufs_est", -120.0);
        out.set("short_lufs_mean", -120.0);
        out.set("short_lufs_p95", -120.0);
        out.set("lra_est", 0.0);
        out.set("clip_ratio", 0.0);
        out.set("spectral_flatness", 0.0);
        out.set("spectral_rolloff_hz", 0.0);
        out.set("spectral_slope", 0.0);
        out.set("spectral_flux", 0.0);
        out.set("spectral_bandwidth_hz", 0.0);
        out.set("silence_ratio", 0.0);
        out.set("activity_ratio", 0.0);
        out.set("onset_rate_hz", 0.0);
        out.set("noise_floor_dbfs", -120.0);
        out.set("phase_corr", 1.0);
        out.set("side_ratio", 0.0);
        out.set("stereo_imbalance", 0.0);
        out.set("low", 0.0);
        out.set("lowmid", 0.0);
        out.set("mid", 0.0);
        out.set("high", 0.0);
        out.set("sibilance", 0.0);
        out.set("bassiness", 0.0);
        for (int i = 0; i < 12; ++i)
            out.set(juce::String("key_pc_") + juce::String(i), 0.0);
    };

    if (pcm.empty())
    {
        putDefaults();
        return out;
    }

    const int n = juce::jmin((int)pcm.size(), kPromptStatsMaxSamples);
    std::vector<float> x(pcm.begin(), pcm.begin() + n);

    double sumSq = 0.0;
    for (const float v : x)
        sumSq += (double)v * (double)v;
    const double baseRms = juce::jlimit(0.0, 1.0, std::sqrt(sumSq / (double)juce::jmax(1, n)));

    int zc = 0;
    for (int i = 1; i < n; ++i)
    {
        const float a = x[(size_t)(i - 1)];
        const float b = x[(size_t)i];
        if ((a >= 0.0f && b < 0.0f) || (a < 0.0f && b >= 0.0f))
            zc++;
    }
    const double zcr = juce::jlimit(0.0, 1.0, (double)zc / (double)juce::jmax(1, n - 1));

    double hfSumSq = 0.0;
    for (int i = 1; i < n; ++i)
    {
        const double hp = (double)x[(size_t)i] - (double)x[(size_t)(i - 1)];
        hfSumSq += hp * hp;
    }
    const double hfRaw = std::sqrt(hfSumSq / (double)juce::jmax(1, n - 1));
    const double hfRms = juce::jlimit(0.0, 1.0, hfRaw / (baseRms + 1.0e-9));

    const auto st = windowedRmsStats(x, 512, 256);
    const auto lufs = lufsStats16k(x);

    std::vector<std::pair<double, double>> mags;
    mags.reserve(7);
    mags.emplace_back(100.0, goertzelMag(x, kPromptAnalysisSampleRate, 100.0));
    mags.emplace_back(250.0, goertzelMag(x, kPromptAnalysisSampleRate, 250.0));
    mags.emplace_back(500.0, goertzelMag(x, kPromptAnalysisSampleRate, 500.0));
    mags.emplace_back(1000.0, goertzelMag(x, kPromptAnalysisSampleRate, 1000.0));
    mags.emplace_back(3000.0, goertzelMag(x, kPromptAnalysisSampleRate, 3000.0));
    mags.emplace_back(6000.0, goertzelMag(x, kPromptAnalysisSampleRate, 6000.0));
    mags.emplace_back(7500.0, goertzelMag(x, kPromptAnalysisSampleRate, 7500.0));

    const double low = mags[0].second + mags[1].second;
    const double lowmid = mags[2].second;
    const double mid = mags[3].second + mags[4].second;
    const double high = mags[5].second + mags[6].second;

    double centroidNum = 0.0;
    double centroidDen = 1.0e-9;
    for (const auto &[freq, mag] : mags)
    {
        centroidNum += freq * mag;
        centroidDen += mag;
    }
    const double centroidHz = juce::jlimit(0.0, 8000.0, centroidNum / centroidDen);

    const double sibilance = juce::jlimit(0.0, 5.0, high / (mid + lowmid + low + 1.0e-9));
    const double bassiness = juce::jlimit(0.0, 5.0, low / (mid + high + 1.0e-9));

    double truePeak = 0.0;
    int clipCount = 0;
    int silenceCount = 0;
    std::vector<double> absValues;
    absValues.reserve((size_t)n);
    for (const float sample : x)
    {
        const double absV = std::abs((double)sample);
        truePeak = std::max(truePeak, absV);
        if (absV >= 0.995)
            clipCount++;
        if (absV < 0.01)
            silenceCount++;
        absValues.push_back(absV);
    }
    std::sort(absValues.begin(), absValues.end());

    const double clipRatio = juce::jlimit(0.0, 1.0, (double)clipCount / (double)juce::jmax(1, n));
    const double silenceRatio = juce::jlimit(0.0, 1.0, (double)silenceCount / (double)juce::jmax(1, n));
    const double activityRatio = juce::jlimit(0.0, 1.0, 1.0 - silenceRatio);
    const double noiseFloorDbfs = juce::jlimit(-120.0, 0.0, linearToDb(percentileSorted(absValues, 0.10)));

    out.set("centroid_hz", centroidHz);
    out.set("zcr", zcr);
    out.set("hf_rms", hfRms);
    out.set("st_rms_mean", st.mean);
    out.set("st_rms_p95", st.p95);
    out.set("st_rms_std", st.std);
    out.set("transient_density", st.transientDensity);
    out.set("true_peak_dbfs", juce::jlimit(-120.0, 0.0, linearToDb(truePeak)));
    out.set("integrated_lufs_est", lufs.integratedLufs);
    out.set("short_lufs_mean", lufs.shortMeanLufs);
    out.set("short_lufs_p95", lufs.shortP95Lufs);
    out.set("lra_est", lufs.lra);
    out.set("clip_ratio", clipRatio);
    out.set("spectral_flatness", spectralFlatness(mags));
    out.set("spectral_rolloff_hz", juce::jlimit(0.0, 8000.0, spectralRolloffHz(mags, 0.85)));
    out.set("spectral_slope", juce::jlimit(-2.0, 2.0, spectralSlope(mags)));
    out.set("spectral_flux", spectralFluxProxy(x, kPromptAnalysisSampleRate));
    out.set("spectral_bandwidth_hz", juce::jlimit(0.0, 8000.0, spectralBandwidthHz(mags, centroidHz)));
    out.set("silence_ratio", silenceRatio);
    out.set("activity_ratio", activityRatio);
    out.set("onset_rate_hz", juce::jlimit(0.0, 20.0, onsetRateHz(x, kPromptAnalysisSampleRate)));
    out.set("noise_floor_dbfs", noiseFloorDbfs);
    out.set("phase_corr", juce::jlimit(-1.0, 1.0, (double)stereoStats.getWithDefault("phase_corr", 1.0)));
    out.set("side_ratio", juce::jlimit(0.0, 2.0, (double)stereoStats.getWithDefault("side_ratio", 0.0)));
    out.set("stereo_imbalance", juce::jlimit(0.0, 1.0, (double)stereoStats.getWithDefault("stereo_imbalance", 0.0)));
    out.set("low", low);
    out.set("lowmid", lowmid);
    out.set("mid", mid);
    out.set("high", high);
    out.set("sibilance", sibilance);
    out.set("bassiness", bassiness);
    const auto keyChroma = keyChroma16k(x, kPromptAnalysisSampleRate);
    for (int i = 0; i < (int)keyChroma.size(); ++i)
        out.set(juce::String("key_pc_") + juce::String(i), keyChroma[(size_t)i]);
    return out;
}
} // namespace

std::vector<float> JuceEngine::decodeAudioMono16k(const juce::File &file, int maxOutputSamples)
{
    std::unique_ptr<juce::AudioFormatReader> reader(formatManager.createReaderFor(file));
    if (!reader)
        return {};

    const int64 totalSamples64 = reader->lengthInSamples;
    const int totalSamples = (int)totalSamples64;
    if (totalSamples <= 0)
        return {};

    int inputSamplesToRead = totalSamples;
    if (maxOutputSamples > 0 && reader->sampleRate > 0.0)
    {
        const double speedRatio = reader->sampleRate / 16000.0;
        inputSamplesToRead = juce::jmin(totalSamples, juce::jmax(1, (int)std::ceil((double)maxOutputSamples * speedRatio)));
    }
    if (inputSamplesToRead <= 0)
        return {};

    juce::AudioBuffer<float> mono(1, inputSamplesToRead);
    reader->read(&mono, 0, inputSamplesToRead, 0, true, false);

    if (reader->sampleRate != 16000.0)
    {
        juce::LagrangeInterpolator resampler;
        resampler.reset();

        const double speedRatio = reader->sampleRate / 16000.0; // input per output
        int outSamples = (int)std::ceil(inputSamplesToRead / speedRatio);
        if (maxOutputSamples > 0)
            outSamples = juce::jmin(outSamples, maxOutputSamples);
        if (outSamples <= 0)
            return {};

        juce::AudioBuffer<float> resampled(1, outSamples);
        resampled.clear();

        // Use the overload that knows how many input samples are available
        // so it will feed zeroes instead of reading past the end.
        resampler.process(
            speedRatio,
            mono.getReadPointer(0),
            resampled.getWritePointer(0),
            outSamples,
            mono.getNumSamples(),
            0 // wrapAround = 0 => feed zeroes if it needs more
        );

        mono = std::move(resampled); // keep full outSamples output
    }
    else if (maxOutputSamples > 0 && mono.getNumSamples() > maxOutputSamples)
    {
        juce::AudioBuffer<float> trimmed(1, maxOutputSamples);
        trimmed.copyFrom(0, 0, mono, 0, 0, maxOutputSamples);
        mono = std::move(trimmed);
    }

    std::vector<float> out(mono.getNumSamples());
    std::memcpy(out.data(), mono.getReadPointer(0), out.size() * sizeof(float));
    return out;
}

std::vector<std::vector<float>> JuceEngine::sampleAudioMono16kWindows(
    const juce::File &file,
    int windowOutputSamples,
    int windowCount,
    double trimStartMs,
    double trimEndMs)
{
    std::vector<std::vector<float>> windows;
    if (windowOutputSamples <= 0 || windowCount <= 0)
        return windows;

    std::unique_ptr<juce::AudioFormatReader> reader(formatManager.createReaderFor(file));
    if (!reader)
        return windows;

    const int64 totalSamples64 = reader->lengthInSamples;
    const int totalSamples = (int)totalSamples64;
    if (totalSamples <= 0)
        return windows;

    const int totalOutputSamples = estimateOutputSamples(*reader, totalSamples);
    if (totalOutputSamples <= 0)
        return windows;

    const auto region =
        promptAnalysisOutputRange(totalOutputSamples, trimStartMs, trimEndMs);
    const int regionStartSample = region.first;
    const int regionEndSample = region.second;
    const int regionOutputSamples = juce::jmax(0, regionEndSample - regionStartSample);
    if (regionOutputSamples <= 0)
        return windows;

    if (regionOutputSamples <= windowOutputSamples)
    {
        windows.push_back(
            decodeMono16kWindow(*reader, totalSamples, regionStartSample, windowOutputSamples));
        return windows;
    }

    windows.reserve((size_t)windowCount);
    for (int i = 0; i < windowCount; ++i)
    {
        const double t = windowCount <= 1 ? 0.5 : (double)i / (double)(windowCount - 1);
        const int maxOffset = juce::jmax(0, regionOutputSamples - windowOutputSamples);
        const int offset =
            regionStartSample +
            juce::jlimit(0, maxOffset, (int)std::round(t * (double)maxOffset));
        windows.push_back(decodeMono16kWindow(*reader, totalSamples, offset, windowOutputSamples));
    }

    return windows;
}

juce::NamedValueSet JuceEngine::analyzeAudioPrompt16k(
    const juce::File &file,
    double trimStartMs,
    double trimEndMs)
{
    std::vector<float> mono;
    const auto windows = sampleAudioMono16kWindows(
        file,
        kPromptStatsWindowSamples,
        kPromptStatsWindowCount,
        trimStartMs,
        trimEndMs);
    for (const auto &window : windows)
    {
        mono.insert(mono.end(), window.begin(), window.end());
    }
    const auto stereo = analyzeAudioStereo16k(file);
    return analyzePromptStatsFromMono(mono, stereo);
}

juce::NamedValueSet JuceEngine::analyzeAudioStereo16k(const juce::File &file)
{
    juce::NamedValueSet out;
    out.set("phase_corr", 1.0);
    out.set("side_ratio", 0.0);
    out.set("stereo_imbalance", 0.0);

    std::unique_ptr<juce::AudioFormatReader> reader(formatManager.createReaderFor(file));
    if (!reader)
        return out;

    const int64 totalSamples = reader->lengthInSamples;
    if (totalSamples <= 0)
        return out;

    const int readChannels = reader->numChannels >= 2 ? 2 : 1;
    constexpr int kAnalysisChunkSamples = 32768;
    juce::AudioBuffer<float> inBuffer(readChannels, kAnalysisChunkSamples);

    double sumL2 = 0.0;
    double sumR2 = 0.0;
    double sumLR = 0.0;
    double sumMid2 = 0.0;
    double sumSide2 = 0.0;
    int64 samplesAnalyzed = 0;

    for (int64 position = 0; position < totalSamples; position += kAnalysisChunkSamples)
    {
        const int64 remainingSamples = totalSamples - position;
        const int samplesThisChunk = (int)(remainingSamples < (int64)kAnalysisChunkSamples
            ? remainingSamples
            : (int64)kAnalysisChunkSamples);
        if (samplesThisChunk <= 0)
            break;

        if (inBuffer.getNumSamples() != samplesThisChunk)
            inBuffer.setSize(readChannels, samplesThisChunk, false, false, true);
        inBuffer.clear();

        reader->read(&inBuffer, 0, samplesThisChunk, position, true, readChannels >= 2);

        const float *left = inBuffer.getReadPointer(0);
        const float *right = readChannels >= 2 ? inBuffer.getReadPointer(1) : left;
        for (int i = 0; i < samplesThisChunk; ++i)
        {
            const double l = (double)left[i];
            const double r = (double)right[i];
            sumL2 += l * l;
            sumR2 += r * r;
            sumLR += l * r;

            const double mid = 0.5 * (l + r);
            const double side = 0.5 * (l - r);
            sumMid2 += mid * mid;
            sumSide2 += side * side;
        }
        samplesAnalyzed += samplesThisChunk;
    }

    if (samplesAnalyzed <= 0)
        return out;

    const double phaseCorr =
        sumLR / std::sqrt((sumL2 * sumR2) + 1.0e-12);
    const double rmsL = std::sqrt(sumL2 / (double)samplesAnalyzed);
    const double rmsR = std::sqrt(sumR2 / (double)samplesAnalyzed);
    const double midRms = std::sqrt(sumMid2 / (double)samplesAnalyzed);
    const double sideRms = std::sqrt(sumSide2 / (double)samplesAnalyzed);
    const double sideRatio = sideRms / (midRms + 1.0e-9);
    const double stereoImbalance = std::abs(rmsL - rmsR) / (rmsL + rmsR + 1.0e-9);

    out.set("phase_corr", juce::jlimit(-1.0, 1.0, phaseCorr));
    out.set("side_ratio", juce::jlimit(0.0, 2.0, sideRatio));
    out.set("stereo_imbalance", juce::jlimit(0.0, 1.0, stereoImbalance));
    return out;
}

juce::StringArray JuceEngine::getAvailableInputDevices()
{
    juce::StringArray names;

    auto &types = deviceManager.getAvailableDeviceTypes();

    for (auto *t : types)
    {
        if (t == nullptr)
            continue;
        t->scanForDevices();
        names.addArray(t->getDeviceNames(true));
    }

    names.removeDuplicates(true);
    names.removeEmptyStrings();
    return names;
}

juce::StringArray JuceEngine::getAvailableOutputDevices()
{
    juce::StringArray names;

    auto &types = deviceManager.getAvailableDeviceTypes();

    for (auto *t : types)
    {
        if (t == nullptr)
            continue;
        t->scanForDevices();
        names.addArray(t->getDeviceNames(false));
    }

    names.removeDuplicates(true);
    names.removeEmptyStrings();
    return names;
}

bool JuceEngine::selectInputDevice(const juce::String &name)
{
    if (isV2PlaybackSession())
        return false;
    const auto availableInputs = getAvailableInputDevices();
    if (name.isNotEmpty() && !availableInputs.contains(name))
    {
        juceLogToFlutter(("selectInputDevice ignored non-input device: " + name).toRawUTF8());
        return false;
    }

#if JUCE_MAC && !JUCE_IOS
    if (isBluetoothInputDeviceName(name))
    {
        juceLogToFlutter(("selectInputDevice blocked Bluetooth input on macOS: " + name).toRawUTF8());
        return false;
    }
#endif

    const auto previousPreferredInputDeviceName = preferredInputDeviceName;
    auto setup = deviceManager.getAudioDeviceSetup();
    preferredInputDeviceName = name;
    setup.inputDeviceName = name;

    const bool detachLiveCallback = metronomeCallback != nullptr;
    if (detachLiveCallback)
        deviceManager.removeAudioCallback(metronomeCallback.get());

    ignoredDeviceChangeCallbacks.fetch_add(1, std::memory_order_acq_rel);
    juce::String error = deviceManager.setAudioDeviceSetup(setup, true);
    if (!error.isEmpty())
    {
        if (detachLiveCallback)
            attachAudioCallbackIfAllowed(metronomeCallback.get());
        ignoredDeviceChangeCallbacks.fetch_sub(1, std::memory_order_acq_rel);
        preferredInputDeviceName = previousPreferredInputDeviceName;
        juceLogToFlutter(("selectInputDevice failed: " + error).toRawUTF8());
        return false;
    }

    if (detachLiveCallback)
        attachAudioCallbackIfAllowed(metronomeCallback.get());

    const double sr =
        getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed));
    if (sr > 1000.0)
        hostSampleRateAtomic.store(sr, std::memory_order_relaxed);

    return applyPreferredAudioDeviceSetup(
        desiredInputOpenChannels.load(std::memory_order_relaxed),
        true,
        "selectInputDevice");
}

bool JuceEngine::selectOutputDevice(const juce::String &name)
{
    if (isV2PlaybackSession())
        return false;
    const auto availableOutputs = getAvailableOutputDevices();
    if (name.isNotEmpty() && !availableOutputs.contains(name))
    {
        juceLogToFlutter(("selectOutputDevice ignored non-output device: " + name).toRawUTF8());
        return false;
    }

    auto setup = deviceManager.getAudioDeviceSetup();
    setup.outputDeviceName = name;

    const bool detachLiveCallback = metronomeCallback != nullptr;
    if (detachLiveCallback)
        deviceManager.removeAudioCallback(metronomeCallback.get());

    ignoredDeviceChangeCallbacks.fetch_add(1, std::memory_order_acq_rel);
    juce::String error = deviceManager.setAudioDeviceSetup(setup, true);
    if (!error.isEmpty())
    {
        if (detachLiveCallback)
            attachAudioCallbackIfAllowed(metronomeCallback.get());
        ignoredDeviceChangeCallbacks.fetch_sub(1, std::memory_order_acq_rel);
        juceLogToFlutter(("selectOutputDevice failed: " + error).toRawUTF8());
        return false;
    }

    if (detachLiveCallback)
        attachAudioCallbackIfAllowed(metronomeCallback.get());

    const double sr =
        getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed));
    if (sr > 1000.0)
        hostSampleRateAtomic.store(sr, std::memory_order_relaxed);

    return applyPreferredAudioDeviceSetup(
        desiredInputOpenChannels.load(std::memory_order_relaxed),
        true,
        "selectOutputDevice");
}

bool JuceEngine::isBluetoothInputDeviceName(const juce::String &name) const
{
#if JUCE_MAC && !JUCE_IOS
    if (name.trim().isEmpty())
        return false;

    for (const auto &info : getMacAudioInputDeviceInfos())
    {
        if (macInputDeviceInfoMatchesName(info, name))
            return macInputDeviceInfoIsBluetooth(info);
    }
    return macInputDeviceNameLooksBluetooth(name);
#else
    juce::ignoreUnused(name);
    return false;
#endif
}

juce::String JuceEngine::getCurrentInputDeviceName() const
{
    const auto setup = deviceManager.getAudioDeviceSetup();
    if (setup.inputDeviceName.isNotEmpty())
        return setup.inputDeviceName;
    if (preferredInputDeviceName.isNotEmpty())
        return preferredInputDeviceName;
    if (auto *dev = deviceManager.getCurrentAudioDevice())
        return dev->getName();
    return {};
}

juce::String JuceEngine::getCurrentOutputDeviceName() const
{
    const auto setup = deviceManager.getAudioDeviceSetup();
    if (setup.outputDeviceName.isNotEmpty())
        return setup.outputDeviceName;
    if (auto *dev = deviceManager.getCurrentAudioDevice())
        return dev->getName();
    return {};
}

int JuceEngine::getNumInputChannels() const
{
    if (auto *dev = deviceManager.getCurrentAudioDevice())
    {
        const int namedInputs = dev->getInputChannelNames().size();
        if (namedInputs > 0)
            return namedInputs;
        return dev->getActiveInputChannels().countNumberOfSetBits();
    }
    return 0;
}

void JuceEngine::setLiveInputMonitoringEnabled(bool enabled)
{
    if (isV2PlaybackSession())
    {
        liveInputMonitoringActiveV2.store(false, std::memory_order_release);
        liveInputMonitoringEnabled = false;
        return;
    }
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    if (liveInputMonitoringEnabled == enabled)
        return;

    constexpr auto batchUpdate = juce::AudioProcessorGraph::UpdateKind::none;
    liveInputMonitoringEnabled = enabled;
    syncLiveInputMonitorRoutingLocked(batchUpdate);
    commitGraphMutationLocked(false);
}

bool JuceEngine::isLiveInputMonitoringEnabled() const noexcept
{
    return liveInputMonitoringEnabled;
}

bool JuceEngine::setLiveInputMonitorTargetV2(int row,
                                             int channelStart,
                                             int channelCount)
{
#if JUCE_IOS
    liveInputMonitoringActiveV2.store(false, std::memory_order_release);
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    auto *device = deviceManager.getCurrentAudioDevice();
    const int activeInputs = device == nullptr
        ? 0
        : device->getActiveInputChannels().countNumberOfSetBits();
    if (!isV2PlaybackSession() || !validateRecordingRouteV2() ||
        row < 0 || row >= (int)rows.size() || channelStart < 0 ||
        (channelCount != 1 && channelCount != 2) ||
        channelStart + channelCount > activeInputs)
        return false;

    liveMonitorTargetRow = row;
    liveMonitorChannelStart = channelStart;
    liveMonitorChannelCount = channelCount;
    liveInputMonitoringEnabled = true;
    constexpr auto batchUpdate = juce::AudioProcessorGraph::UpdateKind::none;
    syncLiveInputMonitorRoutingLocked(batchUpdate);
    if (liveMonitorConnections.size() != channelCount)
    {
        liveInputMonitoringEnabled = false;
        liveMonitorChannelCount = 0;
        syncLiveInputMonitorRoutingLocked(batchUpdate);
        commitGraphMutationLocked(false);
        return false;
    }
    commitGraphMutationLocked(false);
    liveInputMonitoringActiveV2.store(true, std::memory_order_release);
    return true;
#else
    juce::ignoreUnused(row, channelStart, channelCount);
    return false;
#endif
}

juce::NamedValueSet JuceEngine::getLiveInputMonitoringFactsV2()
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    const bool connectionsValid = liveMonitorConnections.size() == liveMonitorChannelCount &&
        std::all_of(liveMonitorConnections.begin(), liveMonitorConnections.end(),
                    [this](const auto &connection) { return graph.isConnected(connection); });
    const bool active = shouldRouteLiveInputToGraphV2() && liveInputMonitoringEnabled &&
        liveMonitorTargetRow >= 0 && liveMonitorTargetRow < (int)rows.size() &&
        liveMonitorChannelStart >= 0 && (liveMonitorChannelCount == 1 || liveMonitorChannelCount == 2) &&
        validateRecordingRouteV2() && connectionsValid;
    juce::NamedValueSet facts;
    facts.set("active", active);
    facts.set("targetRow", liveMonitorTargetRow);
    facts.set("channelStart", liveMonitorChannelStart);
    facts.set("channelCount", liveMonitorChannelCount);
    facts.set("connectionCount", liveMonitorConnections.size());
    facts.set("connectionsValid", connectionsValid);
    facts.set("streamGeneration", (juce::int64)inputMonitorStreamGenerationV2.load(std::memory_order_acquire));
    return facts;
}

void JuceEngine::discardRecordingForMonitoringV2()
{
    wavCapture.stop(true);
}

void JuceEngine::disableLiveInputMonitoringV2()
{
#if JUCE_IOS
    liveInputMonitoringActiveV2.store(false, std::memory_order_release);
    if (!isV2PlaybackSession())
        return;
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    liveInputMonitoringEnabled = false;
    liveMonitorChannelCount = 0;
    constexpr auto batchUpdate = juce::AudioProcessorGraph::UpdateKind::none;
    syncLiveInputMonitorRoutingLocked(batchUpdate);
    commitGraphMutationLocked(false);
#endif
}

bool JuceEngine::shouldRouteLiveInputToGraphV2() const noexcept
{
#if JUCE_IOS
    return isV2PlaybackSession() &&
        liveInputMonitoringActiveV2.load(std::memory_order_acquire);
#else
    return false;
#endif
}

void JuceEngine::clearLiveInputMonitorConnectionsLocked(
    juce::AudioProcessorGraph::UpdateKind updateKind)
{
    for (auto &connection : liveMonitorConnections)
        graph.removeConnection(connection, updateKind);
    liveMonitorConnections.clear();
}

void JuceEngine::syncLiveInputMonitorRoutingLocked(
    juce::AudioProcessorGraph::UpdateKind updateKind)
{
    clearLiveInputMonitorConnectionsLocked(updateKind);

    if (!liveInputMonitoringEnabled || !inputNode || rows.empty())
    {
        armOutputSafetyForCurrentRouteLocked();
        return;
    }

    const int row = juce::jlimit(0, (int)rows.size() - 1, liveMonitorTargetRow);
    ensureRowBusNodesAttached(row, updateKind, true);
    auto rowInput = rows[(size_t)row].inputNode;
    if (!rowInput)
    {
        armOutputSafetyForCurrentRouteLocked();
        return;
    }

    const int start = juce::jmax(0, liveMonitorChannelStart);
    const int chCount = juce::jlimit(0, 2, liveMonitorChannelCount);
    for (int ch = 0; ch < chCount; ++ch)
    {
        juce::AudioProcessorGraph::Connection connection{
            {inputNode->nodeID, start + ch},
            {rowInput->nodeID, ch},
        };
        if (graph.addConnection(connection, updateKind))
            liveMonitorConnections.add(connection);
    }

    armOutputSafetyForCurrentRouteLocked();
}

void JuceEngine::routeLiveInputToRow(int row, int channelCount, int channelStart)
{
#if JUCE_IOS
    if (isV2PlaybackSession())
    {
        // V2 recording captures directly in the device callback and never
        // monitors input through the graph. Avoid scheduling a graph change
        // while the iOS lifecycle executor is replacing the duplex device.
        liveMonitorTargetRow = row;
        liveMonitorChannelCount = channelCount;
        liveMonitorChannelStart = channelStart;
        return;
    }
#endif

    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    liveMonitorTargetRow = row;
    liveMonitorChannelCount = channelCount;
    liveMonitorChannelStart = channelStart;
    constexpr auto batchUpdate = juce::AudioProcessorGraph::UpdateKind::none;
    syncLiveInputMonitorRoutingLocked(batchUpdate);
    commitGraphMutationLocked(false);
}

bool JuceEngine::startRecordingToWav(const juce::File &file,
                                     int channelStart,
                                     int channelCount,
                                     bool prepareOnly)
{
    if (wavCapture.isActive() || wavCapture.isPrepared())
        return false;

    const bool v2Recording = isV2PlaybackSession();
    if (prepareOnly)
    {
        if (channelStart < 0 || (channelCount != 1 && channelCount != 2) ||
            channelStart + channelCount != desiredInputOpenChannels.load(std::memory_order_relaxed))
            return false;
    }
    else
#if (JUCE_MAC && !JUCE_IOS) || JUCE_IOS
    if (v2Recording)
    {
        const int requiredInputs = channelStart + channelCount;
#if JUCE_IOS
        if (channelStart != 0 || channelCount != 1)
            return false;
#endif
        if (!validateRecordingRouteV2() || channelStart < 0 ||
            (channelCount != 1 && channelCount != 2) ||
            requiredInputs != desiredInputOpenChannels.load(std::memory_order_relaxed))
            return false;
    }
    else
#endif
    {
        if (v2Recording || prepareOnly)
            return false;

        const int requiredInputs = juce::jlimit(
            1,
            32,
            juce::jmax(channelStart + channelCount, 1));
        if (!applyPreferredAudioDeviceSetup(requiredInputs, false, "startRecording"))
        {
            if (!applyPreferredAudioDeviceSetup(requiredInputs, true, "startRecording-reopen"))
                return false;
        }
    }

    auto *dev = deviceManager.getCurrentAudioDevice();
    if (!dev)
        return false;

    const int outputs = dev->getActiveOutputChannels().countNumberOfSetBits();
    if (outputs <= 0)
        return false;

    int numInputs = dev->getActiveInputChannels().countNumberOfSetBits();
    if (numInputs <= 0)
    {
        if (v2Recording || prepareOnly)
            return false;
        const int desiredInputs =
            juce::jlimit(1, 32, juce::jmax(channelStart + channelCount, 1));
        if (!applyPreferredAudioDeviceSetup(desiredInputs, true, "recordStart-arm-inputs"))
        {
            return false;
        }
        dev = deviceManager.getCurrentAudioDevice();
        if (!dev)
            return false;
        numInputs = dev->getActiveInputChannels().countNumberOfSetBits();
    }
    if (numInputs <= 0)
        return false;

    if (v2Recording || prepareOnly)
    {
        if (channelStart < 0 || channelCount <= 0 ||
            channelStart + channelCount > numInputs)
            return false;
    }
    else
    {
        channelStart = juce::jlimit(0, numInputs - 1, channelStart);
        const int maxCount = juce::jmax(1, numInputs - channelStart);
        channelCount = juce::jlimit(1, juce::jmin(2, maxCount), channelCount);
    }

    const double acceptedSampleRate = getKnownDeviceSampleRate(
        deviceManager,
        hostSampleRateAtomic.load(std::memory_order_relaxed));
    independentInputCaptureMode.store(false, std::memory_order_release);
    const double latencyMs = recordingRoundTripLatencyMs(
        dev->getInputLatencyInSamples(), dev->getOutputLatencyInSamples(), acceptedSampleRate);
    recordingLatencyMs.store(latencyMs, std::memory_order_relaxed);
    const bool capturePrepared = prepareOnly
        ? wavCapture.prepare(file, acceptedSampleRate, channelCount, channelStart, latencyMs)
        : wavCapture.start(file, acceptedSampleRate, channelCount, channelStart, latencyMs);
    if (!capturePrepared)
        return false;

    if (!prepareOnly && (!v2Recording || !liveInputMonitoringEnabled))
        routeLiveInputToRow(/*row=*/0, channelCount, channelStart);
    logCurrentAudioDeviceState("recording-started");
    return true;
}

#if JUCE_MAC && !JUCE_IOS
bool JuceEngine::startIndependentInputRecordingToWav(
    const juce::File &file,
    double inputSampleRate,
    int channelCount,
    int inputChannelStart,
    unsigned int inputDeviceID,
    unsigned int outputDeviceID,
    bool prepareOnly,
    int inputBufferFrames)
{
    if (wavCapture.isActive() || wavCapture.isPrepared() || !engineInitialized ||
        !isV2PlaybackSession() || inputSampleRate <= 1000.0 || inputChannelStart < 0 ||
        (channelCount != 1 && channelCount != 2))
        return false;

    independentPreparedCapture.store(false, std::memory_order_release);
    auto *device = deviceManager.getCurrentAudioDevice();
    if (device == nullptr || v2PlaybackCallbackDetached ||
        metronomeCallback == nullptr ||
        device->getActiveInputChannels().countNumberOfSetBits() != 0 ||
        device->getActiveOutputChannels().countNumberOfSetBits() <= 0 ||
        device->getCurrentSampleRate() <= 1000.0 ||
        device->getCurrentBufferSizeSamples() <= 0)
        return false;

    preparedRecordingState.bindEndpoints(juce::String(inputDeviceID), juce::String(outputDeviceID));
    independentCaptureBufferFrames.store(inputBufferFrames > 0 ? inputBufferFrames : device->getCurrentBufferSizeSamples(), std::memory_order_relaxed);
    const double outputSampleRate = device->getCurrentSampleRate();
    juce::BigInteger inputChannels;
    inputChannels.setRange(inputChannelStart, channelCount, true);
    const auto outputChannels = device->getActiveOutputChannels();
    const double inputHardwareMs = coreAudioRecordingLatencyMs(inputDeviceID, true, inputSampleRate, false, inputChannels);
    const double outputHardwareMs = coreAudioRecordingLatencyMs(outputDeviceID, false, outputSampleRate, false, outputChannels);
    const double latencyMs = coreAudioRecordingLatencyMs(inputDeviceID, true, inputSampleRate, true, inputChannels) +
                             coreAudioRecordingLatencyMs(outputDeviceID, false, outputSampleRate, true, outputChannels);
    independentCaptureClockGeneration.store(recordingTimelineClock.generation(), std::memory_order_relaxed);
    independentHardwareLatencyMs.store(inputHardwareMs + outputHardwareMs, std::memory_order_relaxed);
    recordingLatencyMs.store(latencyMs, std::memory_order_relaxed);
    independentInputCaptureMode.store(true, std::memory_order_release);
    const bool capturePrepared = prepareOnly
        ? wavCapture.prepare(file, inputSampleRate, channelCount, 0, latencyMs)
        : wavCapture.start(file, inputSampleRate, channelCount, 0, latencyMs);
    if (!capturePrepared)
    {
        independentInputCaptureMode.store(false, std::memory_order_release);
        return false;
    }

    logCurrentAudioDeviceState("independent-input-recording-started");
    return true;
}

void JuceEngine::captureIndependentInput(const float *const *inputs,
                                         int numChannels,
                                         int numSamples,
                                         std::uint64_t hostTimeNs) noexcept
{
    if (!independentInputCaptureMode.load(std::memory_order_acquire))
        return;
    if (!wavCapture.isActive() ||
        !canCaptureRecordingBlock(isTransportPlaying(), wavCapture.getAcceptedSamples(), wavCapture.isPreparedTake()))
        return;
    double timelineMs = std::numeric_limits<double>::quiet_NaN();
    if (wavCapture.getAcceptedSamples() == 0)
    {
        const double timestampPosition = recordingTimelineClock.positionAt(
            hostTimeNs, independentCaptureClockGeneration.load(std::memory_order_relaxed));
        // The legacy cold route waits for its playing output clock. Prepared
        // capture retains its first block and fills in the timestamp below.
        if (!std::isfinite(timestampPosition) && !independentPreparedCapture.load(std::memory_order_acquire))
            return;
        timelineMs = timestampPosition - independentHardwareLatencyMs.load(std::memory_order_relaxed);
    }
    if (independentPreparedCapture.load(std::memory_order_acquire))
    {
        if (wavCapture.getAcceptedSamples() == 0)
            independentFirstInputHostTimeNs.store(hostTimeNs, std::memory_order_relaxed);
        const auto firstHostTime = independentFirstInputHostTimeNs.load(std::memory_order_relaxed);
        const double firstPosition = recordingTimelineClock.positionAt(firstHostTime,
            independentCaptureClockGeneration.load(std::memory_order_relaxed));
        if (std::isfinite(firstPosition))
            wavCapture.setFirstSampleTimelineMs(firstPosition - independentHardwareLatencyMs.load(std::memory_order_relaxed));
    }
    wavCapture.capture(inputs, inputs != nullptr ? numChannels : 0, numSamples, 0, timelineMs);
}

juce::NamedValueSet JuceEngine::getIndependentInputCaptureFacts() const
{
    juce::NamedValueSet facts;
    facts.set("active", wavCapture.isActive());
    facts.set("attemptedSamples", (juce::int64)wavCapture.getAttemptedSamples());
    facts.set("acceptedSamples", (juce::int64)wavCapture.getAcceptedSamples());
    facts.set("droppedSamples", (juce::int64)wavCapture.getDroppedSamples());
    facts.set("invalidBlockCount", (juce::int64)wavCapture.getInvalidBlockCount());
    facts.set("actualSampleRate", wavCapture.getActualSampleRate());
    facts.set("channelCount", wavCapture.getCaptureChannelCount());
    facts.set("source", independentInputCaptureMode.load(
        std::memory_order_acquire) ? "independentInput" : "deviceInput");
    return facts;
}

bool JuceEngine::prepareMacIndependentInputMonitoringV2(
    int row,
    int channelCount,
    double inputSampleRate,
    double outputSampleRate,
    int inputBlockFrames,
    int outputBlockFrames)
{
    auto *device = deviceManager.getCurrentAudioDevice();
    if (!engineInitialized || !isV2PlaybackSession() ||
        v2PlaybackCallbackDetached || metronomeCallback == nullptr ||
        macIndependentMonitorBuffer.isActive() ||
        row < 0 || row >= (int)rows.size() ||
        (channelCount != 1 && channelCount != 2) ||
        inputSampleRate <= 1000.0 || outputSampleRate <= 1000.0 ||
        std::abs(inputSampleRate - outputSampleRate) >= 1.0 ||
        inputBlockFrames <= 0 ||
        inputBlockFrames > MacIndependentMonitorBuffer::maxBlockFrames ||
        outputBlockFrames <= 0 ||
        outputBlockFrames > MacIndependentMonitorBuffer::maxBlockFrames ||
        device == nullptr ||
        device->getActiveInputChannels().countNumberOfSetBits() != 0 ||
        device->getActiveOutputChannels().countNumberOfSetBits() <= 0 ||
        std::abs(device->getCurrentSampleRate() - outputSampleRate) >= 1.0 ||
        device->getCurrentBufferSizeSamples() != outputBlockFrames ||
        metronomeCallback->getFirstValidCallbackCount() == 0 ||
        std::abs(metronomeCallback->getFirstValidCallbackSampleRate() -
                 outputSampleRate) >= 1.0 ||
        metronomeCallback->getFirstValidCallbackFrames() != outputBlockFrames)
        return false;

    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    if (macIndependentMonitorSourceNode != nullptr ||
        !macIndependentMonitorBuffer.configure(
            row,
            channelCount,
            inputSampleRate,
            outputSampleRate,
            inputBlockFrames,
            outputBlockFrames))
        return false;

    constexpr auto batchUpdate = juce::AudioProcessorGraph::UpdateKind::none;
    ensureRowBusNodesAttached(row, batchUpdate, true);
    auto rowInput = rows[(size_t)row].inputNode;
    if (rowInput == nullptr)
    {
        commitGraphMutationLocked(false);
        return false;
    }

    auto source = std::make_unique<MacIndependentMonitorSourceProcessor>(
        macIndependentMonitorBuffer);
    auto sourceNode = graph.addNode(std::move(source), std::nullopt, batchUpdate);
    if (sourceNode == nullptr)
    {
        commitGraphMutationLocked(false);
        return false;
    }

    juce::Array<juce::AudioProcessorGraph::Connection> connections;
    for (int channel = 0; channel < channelCount; ++channel)
    {
        const juce::AudioProcessorGraph::Connection connection{
            {sourceNode->nodeID, channel},
            {rowInput->nodeID, channel},
        };
        if (graph.addConnection(connection, batchUpdate))
            connections.add(connection);
    }
    if (connections.size() != channelCount)
    {
        for (const auto &connection : connections)
            graph.removeConnection(connection, batchUpdate);
        graph.removeNode(sourceNode->nodeID, batchUpdate);
        commitGraphMutationLocked(false);
        return false;
    }

    macIndependentMonitorSourceNode = sourceNode;
    macIndependentMonitorConnections = std::move(connections);
    commitGraphMutationLocked(false);
    macIndependentMonitorBuffer.activate();
    return true;
}

bool JuceEngine::publishMacIndependentInputMonitoringV2(
    const float *const *inputs,
    int numChannels,
    int numSamples) noexcept
{
    return macIndependentMonitorBuffer.push(inputs, numChannels, numSamples);
}

void JuceEngine::disableMacIndependentInputMonitoringV2()
{
    macIndependentMonitorBuffer.disableAndClear();
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    if (macIndependentMonitorSourceNode == nullptr &&
        macIndependentMonitorConnections.isEmpty())
        return;
    constexpr auto batchUpdate = juce::AudioProcessorGraph::UpdateKind::none;
    for (const auto &connection : macIndependentMonitorConnections)
        graph.removeConnection(connection, batchUpdate);
    macIndependentMonitorConnections.clear();
    if (macIndependentMonitorSourceNode != nullptr)
    {
        graph.removeNode(macIndependentMonitorSourceNode->nodeID, batchUpdate);
        macIndependentMonitorSourceNode = nullptr;
    }
    commitGraphMutationLocked(false);
}

juce::NamedValueSet
JuceEngine::getMacIndependentInputMonitoringFactsV2() const
{
    return macIndependentMonitorBuffer.getFacts();
}
#endif

RealtimeWavCapture::StopResult JuceEngine::stopRecording()
{
    auto captureResult = wavCapture.stop();
#if JUCE_MAC && !JUCE_IOS
    if (independentPreparedCapture.exchange(false, std::memory_order_acq_rel) &&
        captureResult.success && !std::isfinite(captureResult.timelineStartMs))
    {
        captureResult.success = false;
        captureResult.diagnosticCode = "actual_state_unavailable";
    }
#endif
    completeRecordingStop();
    return captureResult;
}

void JuceEngine::completeRecordingStop()
{
    independentInputCaptureMode.store(false, std::memory_order_release);

#if JUCE_MAC && !JUCE_IOS
    if (!isV2PlaybackSession())
#endif
        routeLiveInputToRow(/*row=*/0, /*channelCount=*/0, /*channelStart=*/0);
#if JUCE_IOS
    logCurrentAudioDeviceState("recording-stopped");
#else
    if (!isV2PlaybackSession() && !hasRetainedRecordingInput())
        applyPreferredAudioDeviceSetup(/*desiredInputChannels=*/0,
                                       /*forceReopen=*/true,
                                       "stopRecording-restorePlayback");
    logCurrentAudioDeviceState("recording-stopped");
#endif
}

RealtimeWavCapture::StopResult JuceEngine::finalizeRecordingCaptureV2()
{
    return wavCapture.stop();
}

void JuceEngine::discardRecordingCapture()
{
    wavCapture.stop(true);
    independentInputCaptureMode.store(false, std::memory_order_release);
#if JUCE_MAC && !JUCE_IOS
    independentPreparedCapture.store(false, std::memory_order_release);
#endif
#if JUCE_MAC && !JUCE_IOS
    if (!isV2PlaybackSession())
#endif
        routeLiveInputToRow(/*row=*/0, /*channelCount=*/0, /*channelStart=*/0);
}

bool JuceEngine::isRecording() const
{
    return wavCapture.isActive();
}

void JuceEngine::captureInput(const float *const *input, int numInputChannels, int numSamples)
{
    if (independentInputCaptureMode.load(std::memory_order_acquire))
        return;
    if (!wavCapture.isActive() ||
        !canCaptureRecordingBlock(isTransportPlaying(), wavCapture.getAcceptedSamples(), wavCapture.isPreparedTake()))
        return;
    wavCapture.capture(input, numInputChannels, numSamples, -1,
                       getTransportSeconds() * 1000.0 -
                           recordingLatencyMs.load(std::memory_order_relaxed));
}

double JuceEngine::getRecordingPeak() const
{
    return wavCapture.consumePeak();
}

void JuceEngine::captureOutput(float *const *output,
                               int numOutputChannels,
                               int numSamples)
{
    std::array<const float *, 2> channels{{nullptr, nullptr}};
    const int availableChannels = juce::jlimit(0, 2, numOutputChannels);
    for (int channel = 0; channel < availableChannels; ++channel)
        channels[(size_t)channel] = output != nullptr ? output[channel] : nullptr;
    wavCapture.capture(channels.data(),
                       availableChannels,
                       numSamples,
                       0);
}

void JuceEngine::setMasterMeterEnabled(bool enabled)
{
    masterMeterEnabled.store(enabled, std::memory_order_relaxed);
}

void JuceEngine::armOutputSafetyFadeIn(double sampleRate) noexcept
{
    outputSafetyLastSample = {0.0f, 0.0f};
    outputSafetyMuteSamplesRemaining = 0;
    outputSafetyFadeSamplesTotal = juce::jlimit(
        64,
        9600,
        (int)std::lround(juce::jmax(8000.0, sampleRate) * 0.05));
    outputSafetyFadeSamplesRemaining = outputSafetyFadeSamplesTotal;
}

void JuceEngine::applyOutputSafetyGuard(float *const *output,
                                        int numOutputChannels,
                                        int numSamples) noexcept
{
    if (output == nullptr || numOutputChannels <= 0 || numSamples <= 0)
        return;

    const int controlRequest =
        outputSafetyControlRequest.exchange(0, std::memory_order_acq_rel);
    if (controlRequest == kOutputSafetyRequestFadeIn)
    {
        outputSafetyLastSample = {0.0f, 0.0f};
        outputSafetyMuteSamplesRemaining = 0;
        outputSafetyFadeSamplesTotal = juce::jlimit(
            64,
            9600,
            outputSafetyRequestedFadeSamples.load(std::memory_order_acquire));
        outputSafetyFadeSamplesRemaining = outputSafetyFadeSamplesTotal;
    }
    else if (controlRequest == kOutputSafetyRequestClear)
    {
        outputSafetyLastSample = {0.0f, 0.0f};
        outputSafetyMuteSamplesRemaining = 0;
        outputSafetyFadeSamplesTotal = 0;
        outputSafetyFadeSamplesRemaining = 0;
    }

    constexpr float kSafetyCeiling = 0.92f;
    constexpr float kEmergencyAbs = 4.0f;
    const double currentRate =
        juce::jmax(8000.0, hostSampleRateAtomic.load(std::memory_order_relaxed));
    const int emergencyMuteSamples = juce::jlimit(
        256,
        48000,
        (int)std::lround(currentRate * 0.25));

    for (int sample = 0; sample < numSamples; ++sample)
    {
        bool emergencyMute = false;
        float peak = 0.0f;

        for (int ch = 0; ch < numOutputChannels; ++ch)
        {
            auto *channelData = output[ch];
            if (channelData == nullptr)
                continue;

            const float value = channelData[sample];
            if (!std::isfinite(value) || std::abs(value) > kEmergencyAbs)
            {
                emergencyMute = true;
                break;
            }

            peak = juce::jmax(peak, std::abs(value));
        }

        if (emergencyMute)
            outputSafetyMuteSamplesRemaining =
                juce::jmax(outputSafetyMuteSamplesRemaining, emergencyMuteSamples);

        if (outputSafetyMuteSamplesRemaining > 0)
        {
            for (int ch = 0; ch < numOutputChannels; ++ch)
                if (auto *channelData = output[ch])
                    channelData[sample] = 0.0f;

            --outputSafetyMuteSamplesRemaining;
            if (outputSafetyMuteSamplesRemaining == 0)
                outputSafetyFadeSamplesRemaining = outputSafetyFadeSamplesTotal;
            outputSafetyLastSample = {0.0f, 0.0f};
            continue;
        }

        const float frameGain =
            peak > kSafetyCeiling ? (kSafetyCeiling / peak) : 1.0f;
        const float fadeGain =
            outputSafetyFadeSamplesRemaining > 0 && outputSafetyFadeSamplesTotal > 0
                ? 1.0f - ((float)outputSafetyFadeSamplesRemaining /
                          (float)outputSafetyFadeSamplesTotal)
                : 1.0f;

        for (int ch = 0; ch < numOutputChannels; ++ch)
        {
            auto *channelData = output[ch];
            if (channelData == nullptr)
                continue;

            float value = channelData[sample] * frameGain * fadeGain;
            if (!std::isfinite(value))
            {
                value = 0.0f;
                outputSafetyMuteSamplesRemaining =
                    juce::jmax(outputSafetyMuteSamplesRemaining, emergencyMuteSamples);
            }

            value = juce::jlimit(-kSafetyCeiling, kSafetyCeiling, value);
            channelData[sample] = value;

            if (ch < (int)outputSafetyLastSample.size())
                outputSafetyLastSample[(size_t)ch] = value;
        }

        if (outputSafetyFadeSamplesRemaining > 0)
            --outputSafetyFadeSamplesRemaining;
    }
}

// returns {peakL, peakR, rmsL, rmsR}
const std::array<float, 4> JuceEngine::getMasterMeterValues()
{
    return {
        masterMeter.peakL.load(std::memory_order_relaxed),
        masterMeter.peakR.load(std::memory_order_relaxed),
        masterMeter.rmsL.load(std::memory_order_relaxed),
        masterMeter.rmsR.load(std::memory_order_relaxed),
    };
}

void JuceEngine::pushMasterWaveformSamples(const float *const *out,
                                           int numOutCh,
                                           int numSamples) noexcept
{
    if (numOutCh <= 0 || out == nullptr || out[0] == nullptr || numSamples <= 0)
        return;

    const float *outL = out[0];
    const float *outR = (numOutCh > 1 && out[1] != nullptr) ? out[1] : outL;
    int writePos = masterWaveformWritePos.load(std::memory_order_relaxed);

    for (int i = 0; i < numSamples; ++i)
    {
        const float left = std::isfinite(outL[i]) ? outL[i] : 0.0f;
        const float right = std::isfinite(outR[i]) ? outR[i] : 0.0f;
        masterWaveformRingL[(size_t)writePos] = juce::jlimit(-1.0f, 1.0f, left);
        masterWaveformRingR[(size_t)writePos] = juce::jlimit(-1.0f, 1.0f, right);
        writePos = (writePos + 1) % kMasterWaveformRingSize;
    }

    masterWaveformWritePos.store(writePos, std::memory_order_release);
}

void JuceEngine::updateMasterMeterFromOutput(const float *const *out,
                                             int numOutCh,
                                             int numSamples) noexcept
{
    if (numOutCh <= 0 || out == nullptr || out[0] == nullptr)
        return;
    if (numSamples <= 0)
        return;

    pushMasterWaveformSamples(out, numOutCh, numSamples);

    if (!masterMeterEnabled.load(std::memory_order_relaxed))
        return;

    const float *outL = out[0];
    const float *outR = (numOutCh > 1 && out[1] != nullptr) ? out[1] : outL;

    float peakL = 0.0f, peakR = 0.0f;
    double sumSqL = 0.0, sumSqR = 0.0;

    for (int i = 0; i < numSamples; ++i)
    {
        const float l = outL[i];
        const float r = outR[i];

        const float al = std::abs(l);
        const float ar = std::abs(r);

        if (al > peakL)
            peakL = al;
        if (ar > peakR)
            peakR = ar;

        // clip latch (0 dBFS ≈ 1.0f)
        if (al >= 0.999f || ar >= 0.999f)
            masterClipLatched.store(true, std::memory_order_relaxed);

        sumSqL += (double)l * (double)l;
        sumSqR += (double)r * (double)r;
    }

    const float rmsL = (float)std::sqrt(sumSqL / (double)numSamples);
    const float rmsR = (float)std::sqrt(sumSqR / (double)numSamples);

    // light smoothing (UI jitter reduction)
    constexpr float alpha = 0.25f;
    auto smooth = [alpha](float prev, float next)
    { return prev + alpha * (next - prev); };

    const float prevPeakL = masterMeter.peakL.load(std::memory_order_relaxed);
    const float prevPeakR = masterMeter.peakR.load(std::memory_order_relaxed);
    const float prevRmsL = masterMeter.rmsL.load(std::memory_order_relaxed);
    const float prevRmsR = masterMeter.rmsR.load(std::memory_order_relaxed);

    masterMeter.peakL.store(smooth(prevPeakL, peakL), std::memory_order_relaxed);
    masterMeter.peakR.store(smooth(prevPeakR, peakR), std::memory_order_relaxed);
    masterMeter.rmsL.store(smooth(prevRmsL, rmsL), std::memory_order_relaxed);
    masterMeter.rmsR.store(smooth(prevRmsR, rmsR), std::memory_order_relaxed);
}

bool JuceEngine::getMasterClipLatched() const noexcept
{
    return masterClipLatched.load(std::memory_order_relaxed);
}

void JuceEngine::clearMasterClipLatched() noexcept
{
    masterClipLatched.store(false, std::memory_order_relaxed);
}

void JuceEngine::setRowMetersEnabled(bool enabled)
{
    rowMetersEnabled.store(enabled, std::memory_order_relaxed);
}

const std::array<float, 4> JuceEngine::getRowMeterValues(int rowIndex)
{
    const auto snapshot = std::atomic_load_explicit(&meterReadoutSnapshot, std::memory_order_acquire);
    if (snapshot == nullptr || rowIndex < 0 || rowIndex >= (int)snapshot->rowMeters.size())
        return {0, 0, 0, 0};

    const auto meter = snapshot->rowMeters[(size_t)rowIndex];
    if (meter == nullptr)
        return {0, 0, 0, 0};

    return {
        meter->peakL.load(std::memory_order_relaxed),
        meter->peakR.load(std::memory_order_relaxed),
        meter->rmsL.load(std::memory_order_relaxed),
        meter->rmsR.load(std::memory_order_relaxed),
    };
}

std::vector<float> JuceEngine::getAllMeterValues() const
{
    const auto snapshot = std::atomic_load_explicit(&meterReadoutSnapshot, std::memory_order_acquire);
    constexpr int stride = 5;
    const int rowCount = snapshot != nullptr ? (int)snapshot->rowMeters.size() : 0;
    const int total = stride * (1 + rowCount);

    std::vector<float> out;
    out.resize(total);

    // ---- MASTER ----
    const float mPeakL = masterMeter.peakL.load(std::memory_order_relaxed);
    const float mPeakR = masterMeter.peakR.load(std::memory_order_relaxed);
    const float mRmsL = masterMeter.rmsL.load(std::memory_order_relaxed);
    const float mRmsR = masterMeter.rmsR.load(std::memory_order_relaxed);
    const bool mClip = masterClipLatched.load(std::memory_order_relaxed);

    out[0] = mPeakL;
    out[1] = mPeakR;
    out[2] = mRmsL;
    out[3] = mRmsR;
    out[4] = mClip ? 1.0f : 0.0f;

    // ---- ROWS ----
    for (int row = 0; row < rowCount; ++row)
    {
        const int base = stride * (1 + row);

        const auto meter = snapshot->rowMeters[(size_t)row];
        if (meter != nullptr)
        {
            out[base + 0] = meter->peakL.load(std::memory_order_relaxed);
            out[base + 1] = meter->peakR.load(std::memory_order_relaxed);
            out[base + 2] = meter->rmsL.load(std::memory_order_relaxed);
            out[base + 3] = meter->rmsR.load(std::memory_order_relaxed);
        }

        // If you don’t have row clip yet, set 0 for now
        out[base + 4] = 0.0f;
        // If you DO have it:
        // out[base + 4] = rowMeters[row].clip.load(std::memory_order_relaxed) ? 1.0f : 0.0f;
    }

    return out;
}

std::vector<float> JuceEngine::getRecentMasterWaveform(int sampleCount) const
{
    const int count = juce::jlimit(64, kMasterWaveformRingSize, sampleCount);
    std::vector<float> out((size_t)count, 0.0f);

    const int writePos = masterWaveformWritePos.load(std::memory_order_acquire);
    int readPos = writePos - count;
    while (readPos < 0)
        readPos += kMasterWaveformRingSize;

    for (int i = 0; i < count; ++i)
    {
        out[(size_t)i] = 0.5f * (masterWaveformRingL[(size_t)readPos] +
                                 masterWaveformRingR[(size_t)readPos]);
        readPos = (readPos + 1) % kMasterWaveformRingSize;
    }

    return out;
}

std::vector<float> JuceEngine::getRecentMasterStereoWaveform(int sampleCount) const
{
    const int count = juce::jlimit(64, kMasterWaveformRingSize, sampleCount);
    std::vector<float> out((size_t)(count * 2), 0.0f);

    const int writePos = masterWaveformWritePos.load(std::memory_order_acquire);
    int readPos = writePos - count;
    while (readPos < 0)
        readPos += kMasterWaveformRingSize;

    for (int i = 0; i < count; ++i)
    {
        out[(size_t)(i * 2)] = masterWaveformRingL[(size_t)readPos];
        out[(size_t)(i * 2 + 1)] = masterWaveformRingR[(size_t)readPos];
        readPos = (readPos + 1) % kMasterWaveformRingSize;
    }

    return out;
}

const std::array<float, 5> JuceEngine::getClipCompressorMeter(int clipIndex, int effectIndex)
{
    juce::ignoreUnused(clipIndex, effectIndex);
    return {0, 0, 0, 0, 0};
}

const std::array<float, 5> JuceEngine::getRowCompressorMeter(int row, int effectIndex)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (row < 0 || row >= (int)rows.size())
        return {0, 0, 0, 0, 0};

    auto *chainPtr = effectChainForRowApi(row);
    if (chainPtr == nullptr)
        return {0, 0, 0, 0, 0};
    auto &chain = *chainPtr;
    if (effectIndex < 0 || effectIndex >= chain.size())
        return {0, 0, 0, 0, 0};

    auto nodeID = chain.getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return {0, 0, 0, 0, 0};

    auto *processor = node->getProcessor();
    if (auto *comp = dynamic_cast<CompressorAudioProcessor *>(processor))
        return comp->getMeterStrip();
    if (auto *limiter = dynamic_cast<LimiterAudioProcessor *>(processor))
        return limiter->getMeterStrip();
    if (auto *clipper = dynamic_cast<ClipperAudioProcessor *>(processor))
        return clipper->getMeterStrip();

    return {0, 0, 0, 0, 0};
}

const std::array<float, 5> JuceEngine::getMasterCompressorMeter(int effectIndex)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    if (!masterEffectChain)
        return {0, 0, 0, 0, 0};

    if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
        return {0, 0, 0, 0, 0};

    auto nodeID = masterEffectChain->getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return {0, 0, 0, 0, 0};

    auto *processor = node->getProcessor();
    if (auto *comp = dynamic_cast<CompressorAudioProcessor *>(processor))
        return comp->getMeterStrip();
    if (auto *limiter = dynamic_cast<LimiterAudioProcessor *>(processor))
        return limiter->getMeterStrip();
    if (auto *clipper = dynamic_cast<ClipperAudioProcessor *>(processor))
        return clipper->getMeterStrip();

    return {0, 0, 0, 0, 0};
}

double JuceEngine::getHostSampleRate() const
{
    const double sr =
        getKnownDeviceSampleRate(deviceManager, hostSampleRateAtomic.load(std::memory_order_relaxed));
    return sr > 1000.0 ? sr : 44100.0;
}

std::vector<float> JuceEngine::getRowEqWaveform(int row, int effectIndex, int sampleCount)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    const int count = juce::jlimit(16, 1024, sampleCount);

    if (row < 0 || row >= (int)rows.size())
        return std::vector<float>((size_t)count, 0.0f);

    auto *chainPtr = effectChainForRowApi(row);
    if (chainPtr == nullptr)
        return std::vector<float>((size_t)count, 0.0f);
    auto &chain = *chainPtr;
    if (effectIndex < 0 || effectIndex >= chain.size())
        return std::vector<float>((size_t)count, 0.0f);

    auto nodeID = chain.getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return std::vector<float>((size_t)count, 0.0f);

    if (auto *eq = dynamic_cast<EQAudioProcessor *>(node->getProcessor()))
        return eq->getRecentWaveform(count);
    if (auto *eq3 = dynamic_cast<EQ3AudioProcessor *>(node->getProcessor()))
        return eq3->getRecentWaveform(count);
    if (auto *degrade = dynamic_cast<DegradeAudioProcessor *>(node->getProcessor()))
        return degrade->getRecentWaveform(count);

    return std::vector<float>((size_t)count, 0.0f);
}

std::vector<float> JuceEngine::getMasterEqWaveform(int effectIndex, int sampleCount)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    const int count = juce::jlimit(16, 1024, sampleCount);

    if (!masterEffectChain)
        return std::vector<float>((size_t)count, 0.0f);

    if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
        return std::vector<float>((size_t)count, 0.0f);

    auto nodeID = masterEffectChain->getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return std::vector<float>((size_t)count, 0.0f);

    if (auto *eq = dynamic_cast<EQAudioProcessor *>(node->getProcessor()))
        return eq->getRecentWaveform(count);
    if (auto *eq3 = dynamic_cast<EQ3AudioProcessor *>(node->getProcessor()))
        return eq3->getRecentWaveform(count);
    if (auto *degrade = dynamic_cast<DegradeAudioProcessor *>(node->getProcessor()))
        return degrade->getRecentWaveform(count);

    return std::vector<float>((size_t)count, 0.0f);
}

std::vector<float> JuceEngine::getRowStereoScope(int row, int effectIndex, int pointCount)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    const int count = juce::jlimit(32, 1024, pointCount);

    if (row < 0 || row >= (int)rows.size())
        return std::vector<float>((size_t)(count * 2), 0.0f);

    auto *chainPtr = effectChainForRowApi(row);
    if (chainPtr == nullptr)
        return std::vector<float>((size_t)(count * 2), 0.0f);
    auto &chain = *chainPtr;
    if (effectIndex < 0 || effectIndex >= chain.size())
        return std::vector<float>((size_t)(count * 2), 0.0f);

    auto nodeID = chain.getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return std::vector<float>((size_t)(count * 2), 0.0f);

    if (auto *stereoPro = dynamic_cast<StereoProAudioProcessor *>(node->getProcessor()))
        return stereoPro->getRecentScope(count);

    return std::vector<float>((size_t)(count * 2), 0.0f);
}

std::vector<float> JuceEngine::getMasterStereoScope(int effectIndex, int pointCount)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    const int count = juce::jlimit(32, 1024, pointCount);

    if (!masterEffectChain)
        return std::vector<float>((size_t)(count * 2), 0.0f);

    if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
        return std::vector<float>((size_t)(count * 2), 0.0f);

    auto nodeID = masterEffectChain->getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return std::vector<float>((size_t)(count * 2), 0.0f);

    if (auto *stereoPro = dynamic_cast<StereoProAudioProcessor *>(node->getProcessor()))
        return stereoPro->getRecentScope(count);

    return std::vector<float>((size_t)(count * 2), 0.0f);
}

std::vector<float> JuceEngine::getRowShaperPreview(int row, int effectIndex, int pointCount)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    const int count = juce::jlimit(32, 512, pointCount);

    if (row < 0 || row >= (int)rows.size())
        return std::vector<float>((size_t)(count + 1), 1.0f);

    auto *chainPtr = effectChainForRowApi(row);
    if (chainPtr == nullptr)
        return std::vector<float>((size_t)(count + 1), 1.0f);
    auto &chain = *chainPtr;
    if (effectIndex < 0 || effectIndex >= chain.size())
        return std::vector<float>((size_t)(count + 1), 1.0f);

    auto nodeID = chain.getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return std::vector<float>((size_t)(count + 1), 1.0f);

    if (auto *volumeShaper = dynamic_cast<VolumeShaperAudioProcessor *>(node->getProcessor()))
        return volumeShaper->getPreviewCurve(count);
    if (auto *timeShaper = dynamic_cast<TimeShaperAudioProcessor *>(node->getProcessor()))
        return timeShaper->getPreviewCurve(count);

    return std::vector<float>((size_t)(count + 1), 1.0f);
}

std::vector<float> JuceEngine::getMasterShaperPreview(int effectIndex, int pointCount)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    const int count = juce::jlimit(32, 512, pointCount);

    if (!masterEffectChain)
        return std::vector<float>((size_t)(count + 1), 1.0f);

    if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
        return std::vector<float>((size_t)(count + 1), 1.0f);

    auto nodeID = masterEffectChain->getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return std::vector<float>((size_t)(count + 1), 1.0f);

    if (auto *volumeShaper = dynamic_cast<VolumeShaperAudioProcessor *>(node->getProcessor()))
        return volumeShaper->getPreviewCurve(count);
    if (auto *timeShaper = dynamic_cast<TimeShaperAudioProcessor *>(node->getProcessor()))
        return timeShaper->getPreviewCurve(count);

    return std::vector<float>((size_t)(count + 1), 1.0f);
}

std::vector<float> JuceEngine::getRowDynamicSoftenerFrame(int row, int effectIndex)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    const size_t fallbackSize = (size_t)(DynamicSoftenerModule::kBandCount * 3);

    if (row < 0 || row >= (int)rows.size())
        return std::vector<float>(fallbackSize, 0.0f);

    auto *chainPtr = effectChainForRowApi(row);
    if (chainPtr == nullptr)
        return std::vector<float>(fallbackSize, 0.0f);
    auto &chain = *chainPtr;
    if (effectIndex < 0 || effectIndex >= chain.size())
        return std::vector<float>(fallbackSize, 0.0f);

    auto nodeID = chain.getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return std::vector<float>(fallbackSize, 0.0f);

    if (auto *softener = dynamic_cast<DynamicSoftenerAudioProcessor *>(node->getProcessor()))
        return softener->getVisualFrame();

    return std::vector<float>(fallbackSize, 0.0f);
}

std::vector<float> JuceEngine::getMasterDynamicSoftenerFrame(int effectIndex)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    const size_t fallbackSize = (size_t)(DynamicSoftenerModule::kBandCount * 3);

    if (!masterEffectChain)
        return std::vector<float>(fallbackSize, 0.0f);

    if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
        return std::vector<float>(fallbackSize, 0.0f);

    auto nodeID = masterEffectChain->getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return std::vector<float>(fallbackSize, 0.0f);

    if (auto *softener = dynamic_cast<DynamicSoftenerAudioProcessor *>(node->getProcessor()))
        return softener->getVisualFrame();

    return std::vector<float>(fallbackSize, 0.0f);
}

std::vector<float> JuceEngine::getRowTransientShaperVisual(int row, int effectIndex, int pointCount)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    const int count = juce::jlimit(32, 512, pointCount);
    const size_t fallbackSize = (size_t)(count * TransientShaperModule::kVisualStride);

    if (row < 0 || row >= (int)rows.size())
        return std::vector<float>(fallbackSize, 0.0f);

    auto *chainPtr = effectChainForRowApi(row);
    if (chainPtr == nullptr)
        return std::vector<float>(fallbackSize, 0.0f);
    auto &chain = *chainPtr;
    if (effectIndex < 0 || effectIndex >= chain.size())
        return std::vector<float>(fallbackSize, 0.0f);

    auto nodeID = chain.getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return std::vector<float>(fallbackSize, 0.0f);

    if (auto *transientShaper = dynamic_cast<TransientShaperAudioProcessor *>(node->getProcessor()))
        return transientShaper->getRecentVisual(count);

    return std::vector<float>(fallbackSize, 0.0f);
}

std::vector<float> JuceEngine::getMasterTransientShaperVisual(int effectIndex, int pointCount)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    const int count = juce::jlimit(32, 512, pointCount);
    const size_t fallbackSize = (size_t)(count * TransientShaperModule::kVisualStride);

    if (!masterEffectChain)
        return std::vector<float>(fallbackSize, 0.0f);

    if (effectIndex < 0 || effectIndex >= masterEffectChain->size())
        return std::vector<float>(fallbackSize, 0.0f);

    auto nodeID = masterEffectChain->getReference(effectIndex);
    auto node = graph.getNodeForId(nodeID);
    if (!node)
        return std::vector<float>(fallbackSize, 0.0f);

    if (auto *transientShaper = dynamic_cast<TransientShaperAudioProcessor *>(node->getProcessor()))
        return transientShaper->getRecentVisual(count);

    return std::vector<float>(fallbackSize, 0.0f);
}

int JuceEngine::allocateRowId(int preferredRowId)
{
    if (preferredRowId != -1)
    {
        if (preferredRowId <= 0)
            return -1;
        if (getRowIndexById(preferredRowId) >= 0)
            return -1;

        int next = nextRowId.load();
        while (next <= preferredRowId &&
               !nextRowId.compare_exchange_weak(next, preferredRowId + 1))
        {
        }
        return preferredRowId;
    }
    return nextRowId.fetch_add(1);
}

bool JuceEngine::prepareRowStorageForInsertionLocked() noexcept
{
    if (rows.size() == rows.max_size())
        return false;

    try
    {
        // Ensure retargeting after a vector move cannot itself allocate.
        for (auto &row : rows)
            if (row.meter == nullptr)
                row.meter = std::make_shared<StereoMeterState>();
        for (auto &group : trackGroups)
            if (group.meter == nullptr)
                group.meter = std::make_shared<StereoMeterState>();

        if (rows.size() == rows.capacity())
        {
            const auto required = rows.size() + 1;
            const auto growth = std::max<std::size_t>(rows.capacity() / 2, 1);
            const auto available = rows.max_size() - rows.capacity();
            const auto target = available < growth
                                    ? rows.max_size()
                                    : rows.capacity() + growth;
            rows.reserve(std::max<std::size_t>(
                required,
                std::max<std::size_t>(kInitialRowReserve, target)));
            // RowState moves leave native processors pointing at the old
            // vector addresses. Retarget immediately after any reallocation.
            retargetRowMeterTapPointers();
        }
        rowIdToIndex.reserve(rows.size() + 1);
        return true;
    }
    catch (...)
    {
        // Existing RowState objects may already have moved even though no new
        // row was admitted. All meter objects were prepared before reserve.
        retargetRowMeterTapPointers();
        return false;
    }
}

void JuceEngine::rebuildRowIdIndexCacheBestEffortLocked() noexcept
{
    rowIdToIndex.clear();
    try
    {
        rowIdToIndex.reserve(rows.size());
        for (int i = 0; i < (int)rows.size(); ++i)
            rowIdToIndex.emplace(rows[(size_t)i].rowId, i);
    }
    catch (...)
    {
        // An empty cache is safe because getRowIndexById has a linear fallback.
        // A partially rebuilt cache is not safe after insertion changed indices.
        rowIdToIndex.clear();
    }
}

int JuceEngine::addRow(const juce::String &name, int iconId, int preferredRowId)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    const auto priorRowCount = rows.size();
    const auto previousAutomationSnapshot = automationSnapshot;
    const auto previousMeterSnapshot = meterReadoutSnapshot;
    RowState r;
    const int newRowId = allocateRowId(preferredRowId);
    if (newRowId < 0)
        return -1;
    r.rowId = newRowId;
    r.name = name.isNotEmpty() ? name : "Row";
    r.iconId = iconId;

    if (!prepareRowStorageForInsertionLocked())
        return -1;

    try
    {
        rows.push_back(std::move(r));
        rebuildRowIdIndexCache();
        publishAutomationSnapshotLocked();

        if (engineInitialized)
        {
            ensureRowBusNodesAttached((int)rows.size() - 1, kBatchGraphUpdate, true);
            retargetRowMeterTapPointers();
            commitGraphMutationLocked();
        }
        return newRowId;
    }
    catch (...)
    {
        if (rows.size() > priorRowCount && rows.back().rowId == newRowId)
        {
            auto failed = std::move(rows.back());
            for (auto id : failed.fxChain)
                graph.removeNode(id, kBatchGraphUpdate);
            if (failed.inputNode) graph.removeNode(failed.inputNode->nodeID, kBatchGraphUpdate);
            if (failed.postNode) graph.removeNode(failed.postNode->nodeID, kBatchGraphUpdate);
            rows.pop_back();
        }
        rebuildRowIdIndexCacheBestEffortLocked();
        automationSnapshot = previousAutomationSnapshot;
        automationSnapshotRaw.store(automationSnapshot.get(), std::memory_order_release);
        std::atomic_store_explicit(
            &meterReadoutSnapshot,
            previousMeterSnapshot,
            std::memory_order_release);
        retargetRowMeterTapPointers();
        if (engineInitialized)
            commitGraphMutationLocked();
        return -1;
    }
}

bool JuceEngine::renameRow(int rowId, const juce::String &newName)
{
    for (auto &r : rows)
    {
        if (r.rowId == rowId)
        {
            r.name = newName;
            return true;
        }
    }
    return false;
}

int JuceEngine::insertRowAbove(int referenceRowId, const juce::String &name, int iconId, int preferredRowId)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    const auto previousAutomationSnapshot = automationSnapshot;
    const auto previousMeterSnapshot = meterReadoutSnapshot;

    const int refIdx = getRowIndexById(referenceRowId);
    const int insertIdx = juce::jlimit(0, (int)rows.size(), refIdx);

    RowState r;
    const int newRowId = allocateRowId(preferredRowId);
    if (newRowId < 0)
        return -1;
    r.rowId = newRowId;
    r.name = name.isNotEmpty() ? name : "Row";
    r.iconId = iconId;

    if (!prepareRowStorageForInsertionLocked())
        return -1;

    try
    {
        rows.insert(rows.begin() + insertIdx, std::move(r));
        rebuildRowIdIndexCache();
        publishAutomationSnapshotLocked();

        if (engineInitialized)
        {
            ensureRowBusNodesAttached(insertIdx, kBatchGraphUpdate, true);
            retargetRowMeterTapPointers();
            commitGraphMutationLocked();
        }
        return newRowId;
    }
    catch (...)
    {
        const auto failedIt = std::find_if(rows.begin(), rows.end(),
                                           [newRowId](const RowState &row)
                                           { return row.rowId == newRowId; });
        if (failedIt != rows.end())
        {
            auto failed = std::move(*failedIt);
            for (auto id : failed.fxChain) graph.removeNode(id, kBatchGraphUpdate);
            if (failed.inputNode) graph.removeNode(failed.inputNode->nodeID, kBatchGraphUpdate);
            if (failed.postNode) graph.removeNode(failed.postNode->nodeID, kBatchGraphUpdate);
            rows.erase(failedIt);
        }
        rebuildRowIdIndexCacheBestEffortLocked();
        automationSnapshot = previousAutomationSnapshot;
        automationSnapshotRaw.store(automationSnapshot.get(), std::memory_order_release);
        std::atomic_store_explicit(
            &meterReadoutSnapshot,
            previousMeterSnapshot,
            std::memory_order_release);
        retargetRowMeterTapPointers();
        if (engineInitialized)
            commitGraphMutationLocked();
        return -1;
    }
}

int JuceEngine::insertRowBelow(int referenceRowId, const juce::String &name, int iconId, int preferredRowId)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
    const auto previousAutomationSnapshot = automationSnapshot;
    const auto previousMeterSnapshot = meterReadoutSnapshot;

    const int refIdx = getRowIndexById(referenceRowId);
    const int insertIdx = juce::jlimit(0, (int)rows.size(), refIdx + 1);

    RowState r;
    const int newRowId = allocateRowId(preferredRowId);
    if (newRowId < 0)
        return -1;
    r.rowId = newRowId;
    r.name = name.isNotEmpty() ? name : "Row";
    r.iconId = iconId;

    if (!prepareRowStorageForInsertionLocked())
        return -1;

    try
    {
        rows.insert(rows.begin() + insertIdx, std::move(r));
        rebuildRowIdIndexCache();
        publishAutomationSnapshotLocked();

        if (engineInitialized)
        {
            ensureRowBusNodesAttached(insertIdx, kBatchGraphUpdate, true);
            retargetRowMeterTapPointers();
            commitGraphMutationLocked();
        }
        return newRowId;
    }
    catch (...)
    {
        const auto failedIt = std::find_if(rows.begin(), rows.end(),
                                           [newRowId](const RowState &row)
                                           { return row.rowId == newRowId; });
        if (failedIt != rows.end())
        {
            auto failed = std::move(*failedIt);
            for (auto id : failed.fxChain) graph.removeNode(id, kBatchGraphUpdate);
            if (failed.inputNode) graph.removeNode(failed.inputNode->nodeID, kBatchGraphUpdate);
            if (failed.postNode) graph.removeNode(failed.postNode->nodeID, kBatchGraphUpdate);
            rows.erase(failedIt);
        }
        rebuildRowIdIndexCacheBestEffortLocked();
        automationSnapshot = previousAutomationSnapshot;
        automationSnapshotRaw.store(automationSnapshot.get(), std::memory_order_release);
        std::atomic_store_explicit(
            &meterReadoutSnapshot,
            previousMeterSnapshot,
            std::memory_order_release);
        retargetRowMeterTapPointers();
        if (engineInitialized)
            commitGraphMutationLocked();
        return -1;
    }
}

bool JuceEngine::moveRowOrder(int fromIndex, int toIndex)
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    const int n = (int)rows.size();
    if (n <= 1)
        return false;

    if (fromIndex < 0 || fromIndex >= n)
        return false;
    if (toIndex < 0 || toIndex >= n)
        return false;
    if (fromIndex == toIndex)
        return true;

    // Rotate in-place to avoid copying RowState (contains atomics).
    if (fromIndex < toIndex)
        std::rotate(rows.begin() + fromIndex, rows.begin() + fromIndex + 1, rows.begin() + toIndex + 1);
    else
        std::rotate(rows.begin() + toIndex, rows.begin() + fromIndex, rows.begin() + fromIndex + 1);
    rebuildRowIdIndexCache();
    publishAutomationSnapshotLocked();

    // UI-only row order. Audio routing stays by stable rowId.
    if (engineInitialized)
        retargetRowMeterTapPointers();

    return true;
}

bool JuceEngine::setRowIcon(int rowId, int iconId)
{
    for (auto &r : rows)
    {
        if (r.rowId == rowId)
        {
            r.iconId = iconId;
            return true;
        }
    }
    return false;
}

juce::Array<juce::NamedValueSet> JuceEngine::getRows() const
{
    juce::Array<juce::NamedValueSet> out;
    for (const auto &r : rows)
    {
        juce::NamedValueSet v;
        v.set("rowId", r.rowId);
        v.set("name", r.name);
        v.set("iconId", r.iconId);
        out.add(v);
    }
    return out;
}

// remove row: delete any clips that belong to it
bool JuceEngine::removeRow(int rowId)
{
    std::vector<std::shared_ptr<juce::AudioProcessor>> detachedProcessors;

    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

        if ((int)rows.size() <= 1)
            return false; // always keep at least 1 row

        int idx = -1;
        for (int i = 0; i < (int)rows.size(); ++i)
            if (rows[i].rowId == rowId)
            {
                idx = i;
                break;
            }

        if (idx < 0)
            return false;

        const auto armedVoice = std::atomic_load_explicit(
            &liveRowVoiceSnapshot, std::memory_order_acquire);
        if (armedVoice != nullptr && armedVoice->rowId == rowId)
            releaseLiveRowInstrumentVoiceLocked();

        beginRoutedClipScheduleMutationLocked();
        // Delete clips that belong to this row only.
        juce::Array<int> removedClipIds;
        if (const auto it = rowIdToClipIds.find(rowId); it != rowIdToClipIds.end())
            removedClipIds = it->second;
        for (const auto clipId : removedClipIds)
        {
            if (auto detachedProcessor = clearClipGraphNodes(clipId, kBatchGraphUpdate))
                detachedProcessors.push_back(std::move(detachedProcessor));
        }
        rowHostedInstrumentProcessors.erase(rowId);
        rowIdToClipIds.erase(rowId);
        rowRoutedClipSchedules.erase(rowId);
        requestRoutedClipSchedulePublishLocked();

        // Remove graph nodes owned by the row being deleted (including its FX).
        auto removed = std::move(rows[(size_t)idx]);
        closeHostedPluginEditorWindowsForRow(removed);
        for (auto id : removed.fxChain)
            graph.removeNode(id, kBatchGraphUpdate);
        if (removed.inputNode)
            graph.removeNode(removed.inputNode->nodeID, kBatchGraphUpdate);
        if (removed.postNode)
            graph.removeNode(removed.postNode->nodeID, kBatchGraphUpdate);

        rows.erase(rows.begin() + idx);
        rebuildRowIdIndexCache();
        publishAutomationSnapshotLocked();

        if (engineInitialized)
        {
            retargetRowMeterTapPointers();
        }
        endRoutedClipScheduleMutationLocked();

        commitGraphMutationLocked();
    }

    {
        const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);
        for (auto &processor : detachedProcessors)
            retireLiveClipProcessorLocked(std::move(processor));
        drainRetiredLiveClipProcessorsLocked();
    }

    return true;
}

int JuceEngine::getRowIndexById(int rowId) const
{
    const auto it = rowIdToIndex.find(rowId);
    if (it != rowIdToIndex.end())
        return it->second;
    for (int i = 0; i < (int)rows.size(); ++i)
        if (rows[(size_t)i].rowId == rowId)
            return i;
    return -1;
}

juce::AudioProcessorGraph::Node::Ptr JuceEngine::getRowInputNodeById(int rowId)
{
    const int idx = getRowIndexById(rowId);
    if (idx < 0 || idx >= (int)rows.size())
        return nullptr;
    ensureRowBusNodesAttached(idx);
    return rows[idx].inputNode;
}

// Full rebuild of row/master bus nodes while keeping clip nodes
void JuceEngine::rebuildBusesAndRewireClips()
{
    const std::lock_guard<std::recursive_mutex> renderLock(graphRenderMutex);

    // 1) Remove connections that touch any row/master nodes
    // 2) Remove row bus nodes and master gain/pan nodes (keep FX nodes/chains)
    // 3) Recreate buses via ensureBusGraphInitialised()
    // 4) Rewire row/master FX chains and every alive clip

    // Remove ALL connections first (safe & easiest)
    auto conns = graph.getConnections();
    for (auto &c : conns)
        graph.removeConnection(c, kBatchGraphUpdate);
    liveMonitorConnections.clear();

    // Existing clip chains are now disconnected.
    for (auto &clip : clips)
        clip.wired = false;

    // Remove master gain/pan nodes only (keep master FX nodes + chain IDs).
    if (masterInputNode)
        graph.removeNode(masterInputNode->nodeID, kBatchGraphUpdate);
    if (masterGainNode)
        graph.removeNode(masterGainNode->nodeID, kBatchGraphUpdate);
    if (masterPanNode)
        graph.removeNode(masterPanNode->nodeID, kBatchGraphUpdate);
    masterInputNode = nullptr;
    masterGainNode = nullptr;
    masterPanNode = nullptr;
    masterInputProcessor = nullptr;
    masterGainProcessor = nullptr;
    masterPanProcessor = nullptr;

    for (auto &group : trackGroups)
    {
        if (group.inputNode)
            graph.removeNode(group.inputNode->nodeID, kBatchGraphUpdate);
        if (group.gainNode)
            graph.removeNode(group.gainNode->nodeID, kBatchGraphUpdate);
        if (group.panNode)
            graph.removeNode(group.panNode->nodeID, kBatchGraphUpdate);
        group.inputNode = nullptr;
        group.gainNode = nullptr;
        group.panNode = nullptr;
        group.inputProc = nullptr;
        group.gainProc = nullptr;
        group.panProc = nullptr;
    }

    // Remove all old row bus nodes (keep row FX nodes + chain IDs).
    for (auto &r : rows)
    {
        if (r.inputNode)
            graph.removeNode(r.inputNode->nodeID, kBatchGraphUpdate);
        if (r.postNode)
            graph.removeNode(r.postNode->nodeID, kBatchGraphUpdate);

        r.inputNode = nullptr;
        r.postNode = nullptr;

        r.inputProc = nullptr;
        r.postProc = nullptr;
        r.automationProc = nullptr;
        r.gainProc = nullptr;
        r.panProc = nullptr;
        r.meterTapProc = nullptr;
    }

    busGraphInitialised = false;
    ensureBusGraphInitialised(false);

    // Restore row/master FX routing on top of rebuilt bus nodes.
    for (auto &group : trackGroups)
        rewireTrackGroupFxChain(group.id, kBatchGraphUpdate, true);
    for (int i = 0; i < (int)rows.size(); ++i)
        rewireTrackBusFxChain(i, kBatchGraphUpdate, true);
    reconnectAllRowOutputsToBuses(kBatchGraphUpdate);
    rewireMasterFxChain(kBatchGraphUpdate, true);

    syncLiveInputMonitorRoutingLocked(kBatchGraphUpdate);
    commitGraphMutationLocked();
}

const juce::StringArray JuceEngine::mixroomPlugins{
    "Gain",
    "EQ 3-Band",
    "Compressor",
    "Dynamic Softener",
    "Transient Shaper",
    "Limiter",
    "Clipper",
    "De-Esser",
    "Distortion",
    "Degrade",
    "Delay",
    "Reverb",
    "EQ Parametric",
    "Pitch Shift",
    "Pitch Corrector",
    "Chorus",
    "Vibrato",
    "Stereo",
    "Stereo Pro",
    "Volume Shaper",
    "Time Shaper",
};

#include "../../native/PreparedRecordingEngine.inc"

bool JuceEngine::waitForPreparedRecordingCallback(int timeoutMs)
{
    if (metronomeCallback == nullptr) return false;
    metronomeCallback->beginFirstValidCallbackProof();
    return metronomeCallback->waitForFirstValidCallback(timeoutMs);
}
