#include "../../ios/Classes/NativeEffects.h"
#include <iostream>
#include <stdexcept>

static void require(bool condition, const char *message)
{
    if (!condition) throw std::runtime_error(message);
}

static void checkRawValue(juce::AudioProcessor &processor,
                          juce::AudioProcessorValueTreeState &state,
                          const juce::String &id, float actual)
{
    auto *parameter = state.getParameter(id);
    auto *raw = state.getRawParameterValue(id);
    require(parameter != nullptr && raw != nullptr, "missing fixture parameter");
    const float base = parameter->getValue();
    // Use the same raw write as the engine's real-time automation path.
    raw->store(actual, std::memory_order_relaxed);
    const float normalized = mixroom::fx::normalizedParameterValueForUi(processor, *parameter);
    require(std::abs(normalized - parameter->convertTo0to1(actual)) < 1.0e-5f,
            "UI did not read the effective automation value");
    require(std::abs(parameter->convertFrom0to1(normalized) - actual) < 0.01f,
            "UI changed the parameter units or range mapping");
    require(parameter->getValue() == base, "UI read modified the base parameter");
    require(raw->load() == actual, "UI read modified the DSP value");
    parameter->setValueNotifyingHost(parameter->convertTo0to1(actual * 0.5f));
    require(std::abs(mixroom::fx::normalizedParameterValueForUi(processor, *parameter)
                     - parameter->getValue()) < 1.0e-5f,
            "manual parameter edit did not reach the UI");
}

int main()
{
    try
    {
        juce::ScopedJuceInitialiser_GUI initialiser;
        ReverbAudioProcessor reverb;
        checkRawValue(reverb, reverb.parameters, "mix", 10.0f);
        checkRawValue(reverb, reverb.parameters, "mix", 50.0f);
        checkRawValue(reverb, reverb.parameters, "hpfFreq", 1000.0f);
        EQAudioProcessor eq;
        checkRawValue(eq, eq.parameters, "hpfBypass", 1.0f);
        checkRawValue(eq, eq.parameters, "hpfSlope", 2.0f);
        // External/unsupported processors must continue reading their JUCE value.
        juce::AudioParameterFloat external("external", "External", 0.0f, 1.0f, 0.3f);
        external.setValueNotifyingHost(0.7f);
        require(mixroom::fx::normalizedParameterValueForUi(reverb, external) ==
                    static_cast<juce::AudioProcessorParameter &>(external).getValue(),
                "external parameter fallback changed");
        std::cout << "Automation parameter UI values passed\n";
        return 0;
    }
    catch (const std::exception &error)
    {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
