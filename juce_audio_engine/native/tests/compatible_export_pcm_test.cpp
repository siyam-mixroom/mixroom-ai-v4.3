// Compile the production renderer in this translation unit, so this test does
// not silently exercise stale renderer code from a previously built framework.
#include "../../ios/Classes/JuceEngine.cpp"
#include <iostream>
#include <stdexcept>

void require(bool condition, const char *message) {
    if (!condition) throw std::runtime_error(message);
}

// A hosted synth/effect whose PCM amplitude encodes restored preset state.
// prepareToPlay deliberately rebuilds its DSP defaults, like plugins which
// require host state to be restored after sample-rate preparation.
class TestPlugin final : public juce::AudioPluginInstance {
public:
    explicit TestPlugin(bool synthIn) : AudioPluginInstance(synthIn
        ? BusesProperties().withOutput("Output", juce::AudioChannelSet::stereo(), true)
        : BusesProperties().withInput("Input", juce::AudioChannelSet::stereo(), true)
                           .withOutput("Output", juce::AudioChannelSet::stereo(), true)), synth(synthIn) {}
    bool synth; float level = 0.05f; std::bitset<128> held;
    void fillInPluginDescription(juce::PluginDescription &) const override {}
    const juce::String getName() const override { return "Export test plugin"; }
    void prepareToPlay(double, int) override { level = 0.05f; held.reset(); }
    void releaseResources() override {}
    void reset() override { held.reset(); }
    void processBlock(juce::AudioBuffer<float> &buffer, juce::MidiBuffer &midi) override {
        if (!synth) { buffer.applyGain(level); return; }
        auto event = midi.begin();
        for (int sample = 0; sample < buffer.getNumSamples(); ++sample) {
            while (event != midi.end() && (*event).samplePosition <= sample) {
                const auto message = (*event).getMessage();
                if (message.isNoteOn()) held.set(message.getNoteNumber());
                if (message.isNoteOff()) held.reset(message.getNoteNumber());
                if (message.isAllNotesOff() || message.isAllSoundOff()) held.reset();
                ++event;
            }
            for (int channel = 0; channel < buffer.getNumChannels(); ++channel)
                buffer.setSample(channel, sample, held.any() ? level : 0.0f);
        }
    }
    bool acceptsMidi() const override { return synth; }
    bool producesMidi() const override { return false; }
    double getTailLengthSeconds() const override { return 0; }
    int getNumPrograms() override { return 1; }
    int getCurrentProgram() override { return 0; }
    void setCurrentProgram(int) override {}
    const juce::String getProgramName(int) override { return {}; }
    void changeProgramName(int, const juce::String &) override {}
    bool hasEditor() const override { return false; }
    juce::AudioProcessorEditor *createEditor() override { return nullptr; }
    void getStateInformation(juce::MemoryBlock &state) override { state.replaceWith(&level, sizeof(level)); }
    void setStateInformation(const void *state, int size) override {
        if (size == sizeof(level)) std::memcpy(&level, state, sizeof(level));
    }
};

class TestFormat final : public juce::AudioPluginFormat {
public:
    juce::String getName() const override { return "MixroomExportTest"; }
    void findAllTypesForFile(juce::OwnedArray<juce::PluginDescription> &, const juce::String &) override {}
    bool fileMightContainThisPluginType(const juce::String &id) override { return id.startsWith("vst3:export-test-"); }
    juce::String getNameOfPluginFromIdentifier(const juce::String &id) override { return id; }
    bool pluginNeedsRescanning(const juce::PluginDescription &) override { return false; }
    bool doesPluginStillExist(const juce::PluginDescription &) override { return true; }
    bool canScanForPlugins() const override { return false; }
    bool isTrivialToScan() const override { return true; }
    juce::StringArray searchPathsForPlugins(const juce::FileSearchPath &, bool, bool) override { return {}; }
    juce::FileSearchPath getDefaultLocationsToSearch() override { return {}; }
    bool requiresUnblockedMessageThreadDuringCreation(const juce::PluginDescription &) const override { return false; }
    void createPluginInstance(const juce::PluginDescription &description, double, int, PluginCreationCallback done) override {
        done(std::make_unique<TestPlugin>(description.isInstrument), {});
    }
};

juce::AudioBuffer<float> renderPcm(const ExportProjectSnapshot &snapshot, const juce::File &output,
                                 juce::AudioFormatManager &audioFormats,
                                 juce::AudioPluginFormatManager &formats,
                                 const juce::KnownPluginList &plugins,
                                 double sampleRate = 48000, int blockSize = 512) {
    JuceEngine::ExportOptions options;
    options.format = "wav"; options.sampleRate = sampleRate; options.wavBitDepth = 32; options.wavDithering = false;
    require(renderOfflineSnapshotToFile(snapshot, output, options, blockSize, 1.0, audioFormats, formats, plugins, {}).isNotEmpty(), "Export failed");
    std::unique_ptr<juce::AudioFormatReader> reader(audioFormats.createReaderFor(output));
    require(reader != nullptr && reader->lengthInSamples >= sampleRate, "WAV reader failed");
    juce::AudioBuffer<float> pcm(2, static_cast<int>(reader->lengthInSamples));
    require(reader->read(&pcm, 0, pcm.getNumSamples(), 0, true, true), "PCM decode failed");
    return pcm;
}

void testSynthetic(const juce::File &directory, juce::AudioFormatManager &audioFormats) {
    juce::AudioPluginFormatManager formats;
    formats.addFormat(new TestFormat());
    juce::KnownPluginList plugins;
    for (bool synth : {true, false}) {
        juce::PluginDescription description;
        description.pluginFormatName = "MixroomExportTest";
        description.fileOrIdentifier = synth ? "vst3:export-test-synth" : "vst3:export-test-effect";
        description.name = description.fileOrIdentifier;
        description.isInstrument = synth;
        description.uniqueId = synth ? 1 : 2;
        plugins.addType(description);
    }
    ExportProjectSnapshot snapshot;
    snapshot.rows.push_back({}); snapshot.rows.back().rowId = 7;
    ExportClipSnapshot clip;
    clip.alive = clip.isMidi = true; clip.clipId = 42; clip.rowId = 7; clip.lengthSec = 1.0;
    clip.midiInstrumentId = "vst3:export-test-synth";
    const float presetLevel = 0.4f;
    clip.midiPluginState.replaceWith(&presetLevel, sizeof(presetLevel));
    TimelineMidiNote note; note.pitch = 60; note.velocity = 0.8; note.startBeat = 0; note.lengthBeats = 1;
    clip.midiNotes.add(note); snapshot.clips.push_back(clip);
    auto pcm = renderPcm(snapshot, directory.getChildFile("synthetic.wav"), audioFormats, formats, plugins);
    const auto peak = pcm.getMagnitude(0, pcm.getNumSamples());
    std::cout << "SYNTHETIC_PCM peak=" << peak << " expected=" << presetLevel << std::endl;
    require(std::abs(peak - presetLevel) < 0.00001f, "Beat-zero MIDI or hosted preset lost during export");
    require(pcm.getSample(0, 0) == presetLevel, "First MIDI onset shifted after preroll");
    require(pcm.getSample(0, 24001) == 0, "MIDI note-off missing from WAV");
    for (double rate : {44100.0, 48000.0, 96000.0}) for (int block : {64, 257, 512, 1024}) {
        auto varied = renderPcm(snapshot, directory.getChildFile("rate-" + juce::String(rate) + "-" + juce::String(block) + ".wav"),
                               audioFormats, formats, plugins, rate, block);
        require(varied.getSample(0, 0) == presetLevel, "Rate/block-size change lost beat-zero note");
    }
    snapshot.clips[0].midiNotes.clear();
    auto silent = renderPcm(snapshot, directory.getChildFile("no-notes.wav"), audioFormats, formats, plugins);
    require(silent.getMagnitude(0, silent.getNumSamples()) == 0, "No-note synth should be silent");
    snapshot.clips[0].midiNotes.add(note); snapshot.rows[0].muted = true;
    silent = renderPcm(snapshot, directory.getChildFile("muted.wav"), audioFormats, formats, plugins);
    require(silent.getMagnitude(0, silent.getNumSamples()) == 0, "Muted row leaked audio");
    snapshot.rows[0].muted = false;
    ExportEffectSnapshot effect; effect.pluginId = "vst3:export-test-effect";
    const float effectLevel = 0.5f; effect.state.replaceWith(&effectLevel, sizeof(effectLevel));
    snapshot.rows[0].effects.push_back(effect);
    pcm = renderPcm(snapshot, directory.getChildFile("synthetic-row-effect.wav"), audioFormats, formats, plugins);
    require(std::abs(pcm.getMagnitude(0, pcm.getNumSamples()) - presetLevel * effectLevel) < 0.00001f, "Row effect state or routing lost");
    snapshot.rows[0].effects.clear();
    ExportGroupSnapshot group; group.id = "band"; group.rowIds.add(7); group.effects.push_back(effect);
    snapshot.groups.push_back(group);
    pcm = renderPcm(snapshot, directory.getChildFile("synthetic-group-effect.wav"), audioFormats, formats, plugins);
    require(std::abs(pcm.getMagnitude(0, pcm.getNumSamples()) - presetLevel * effectLevel) < 0.00001f, "Group effect state or routing lost");
    snapshot.groups.clear(); snapshot.masterEffects.push_back(effect);
    pcm = renderPcm(snapshot, directory.getChildFile("synthetic-master-effect.wav"), audioFormats, formats, plugins);
    require(std::abs(pcm.getMagnitude(0, pcm.getNumSamples()) - presetLevel * effectLevel) < 0.00001f, "Master effect state or routing lost");
    // The Dart snapshot must supply MIDI/preset data, while native routing
    // remains authoritative even if the UI row identity briefly lags.
    auto authoritative = snapshot.clips;
    authoritative[0].midiNotes.clear();
    auto *jsonClip = new juce::DynamicObject();
    jsonClip->setProperty("clipId", 42); jsonClip->setProperty("rowId", 999);
    jsonClip->setProperty("startSec", 0.0); jsonClip->setProperty("lengthSec", 1.0);
    jsonClip->setProperty("isMidi", true);
    jsonClip->setProperty("midiInstrumentId", "vst3:export-test-synth");
    jsonClip->setProperty("hostedInstrumentStateB64", clip.midiPluginState.toBase64Encoding());
    jsonClip->setProperty("midiNotes", juce::JSON::parse(R"([{"pitch":60,"startBeat":0,"lengthBeats":1,"velocity":0.8}])"));
    juce::Array<juce::var> jsonClips; jsonClips.add(juce::var(jsonClip));
    std::vector<ExportClipSnapshot> overrides;
    juce::String mergeError;
    require(parseExportClipSnapshotJson(juce::JSON::toString(juce::var(jsonClips)), overrides, mergeError), "Dart MIDI snapshot parse failed");
    require(mergeExportClipSnapshotsIntoProject(authoritative, std::move(overrides), mergeError), "Snapshot merge failed");
    require(authoritative[0].rowId == 7 && authoritative[0].midiNotes.size() == 1, "Snapshot lost MIDI or native routing");
    snapshot.clips = std::move(authoritative);
    pcm = renderPcm(snapshot, directory.getChildFile("synthetic-snapshot.wav"), audioFormats, formats, plugins);
    require(std::abs(pcm.getMagnitude(0, pcm.getNumSamples()) - presetLevel * effectLevel) < 0.00001f, "Dart snapshot lost MIDI/preset in actual PCM");
    std::cout << "SYNTHETIC_PCM rate_block_cases=12 midi=restored preset=restored row_group_master_effects=restored mute=silent" << std::endl;
}

int main(int argc, char **argv) {
    juce::ScopedJuceInitialiser_GUI gui;
    require(argc == 4, "Expected output directory, instrument and effect identifiers");
    const juce::File directory(argv[1]);
    const juce::String instrumentId(argv[2]);
    juce::AudioFormatManager audioFormats;
    audioFormats.registerBasicFormats();
    testSynthetic(directory, audioFormats);
    if (instrumentId == "synthetic") return 0;
    juce::AudioPluginFormatManager pluginFormats;
    pluginFormats.addDefaultFormats();
    juce::KnownPluginList plugins;
    juce::PluginDescription description;
    bool found = false;
    for (int i = 0; i < pluginFormats.getNumFormats(); ++i) {
        juce::OwnedArray<juce::PluginDescription> types;
        auto *format = pluginFormats.getFormat(i);
        if (!format->fileMightContainThisPluginType(instrumentId)) continue;
        format->findAllTypesForFile(types, instrumentId);
        for (auto *type : types) if (type->isInstrument) { description = *type; found = true; break; }
        if (found) break;
    }
    require(found, "Instrument scan failed");
    plugins.addType(description);
    juce::String directError;
    auto direct = pluginFormats.createPluginInstance(description, 48000, 512, directError);
    require(direct != nullptr, "Direct instrument creation failed");
    direct->enableAllBuses();
    direct->setRateAndBufferSizeDetails(48000, 512);
    direct->prepareToPlay(48000, 512);
    juce::AudioBuffer<float> directAudio(std::max(direct->getTotalNumInputChannels(), direct->getTotalNumOutputChannels()), 512);
    juce::MidiBuffer directMidi;
    double directPeak = 0;
    for (int block = 0; block < 100; ++block) {
        directAudio.clear(); directMidi.clear();
        if (block == 0) directMidi.addEvent(juce::MidiMessage::noteOn(1, 60, 0.8f), 0);
        direct->processBlock(directAudio, directMidi);
        directPeak = std::max(directPeak, static_cast<double>(directAudio.getMagnitude(0, 512)));
    }
    std::cout << "DIRECT_PLUGIN peak=" << directPeak << std::endl;
    juce::MemoryBlock capturedInstrumentState;
    direct->getStateInformation(capturedInstrumentState);
    direct->releaseResources(); direct.reset();
    ExportProjectSnapshot snapshot;
    snapshot.rows.push_back({});
    snapshot.rows.back().rowId = 7;
    ExportClipSnapshot clip;
    clip.alive = clip.isMidi = true;
    clip.clipId = 42; clip.rowId = 7; clip.lengthSec = 1.0;
    clip.midiInstrumentId = instrumentId;
    clip.midiInstrumentName = description.name;
    clip.midiPluginState = capturedInstrumentState;
    TimelineMidiNote note;
    note.pitch = 60; note.velocity = 0.8; note.startBeat = 0.0; note.lengthBeats = 1.0;
    clip.midiNotes.add(note);
    snapshot.clips.push_back(clip);
    JuceEngine::ExportOptions options;
    options.format = "wav"; options.sampleRate = 48000; options.wavBitDepth = 32; options.wavDithering = false;
    const auto output = directory.getChildFile("instrument.wav");
    require(renderOfflineSnapshotToFile(snapshot, output, options, 512, 1.0, audioFormats, pluginFormats, plugins, {}) .isNotEmpty(), "Export failed");
    std::unique_ptr<juce::AudioFormatReader> reader(audioFormats.createReaderFor(output));
    require(reader != nullptr && reader->lengthInSamples >= 48000, "WAV reader failed");
    juce::AudioBuffer<float> pcm(2, static_cast<int>(reader->lengthInSamples));
    require(reader->read(&pcm, 0, pcm.getNumSamples(), 0, true, true), "PCM decode failed");
    const auto rms = pcm.getRMSLevel(0, 0, pcm.getNumSamples());
    const auto peak = pcm.getMagnitude(0, pcm.getNumSamples());
    std::cout << "COMPATIBLE_PCM samples=" << pcm.getNumSamples() << " rms=" << rms << " peak=" << peak << std::endl;
    require(rms > 1.0e-5 && peak > 0.01, "Hosted instrument export is silent");
    ExportEffectSnapshot effect;
    effect.pluginId = argv[3];
    require(resolvePluginDescriptionFromFile(pluginFormats, effect.pluginId, description, false, true), "Installed effect scan failed");
    plugins.addType(description);
    for (int scope = 0; scope < 3; ++scope) {
        auto processed = snapshot;
        if (scope == 0) processed.rows[0].effects.push_back(effect);
        if (scope == 1) { ExportGroupSnapshot group; group.id = "band"; group.rowIds.add(7); group.effects.push_back(effect); processed.groups.push_back(group); }
        if (scope == 2) processed.masterEffects.push_back(effect);
        auto effected = renderPcm(processed, directory.getChildFile("installed-effect-" + juce::String(scope) + ".wav"), audioFormats, pluginFormats, plugins);
        const auto effectRms = effected.getRMSLevel(0, 0, effected.getNumSamples());
        double difference = 0;
        for (int sample = 0; sample < std::min(pcm.getNumSamples(), effected.getNumSamples()); ++sample)
            difference += std::abs(pcm.getSample(0, sample) - effected.getSample(0, sample));
        std::cout << "INSTALLED_EFFECT scope=" << scope << " rms=" << effectRms << " absoluteDifference=" << difference << std::endl;
        require(effectRms > 1.0e-5 && difference > 0.01, "Installed effect output missing or bypassed");
    }
}
