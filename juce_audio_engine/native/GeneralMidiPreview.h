#pragma once

#include <juce_core/juce_core.h>

namespace mixroom::midi
{
juce::var renderGeneralMidiPreview(const void* bytes, size_t size,
                                   const juce::File& bank,
                                   const juce::File& output, double projectBpm);
}
