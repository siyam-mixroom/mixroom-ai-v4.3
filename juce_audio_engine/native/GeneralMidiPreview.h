#pragma once

#include <juce_core/juce_core.h>

namespace mixroom::midi
{
// Call reuse and release from the same serial preparation worker. The caller
// supplies a privately staged, verified bank and releases it after the batch.
juce::var renderGeneralMidiPreview(const void* bytes, size_t size,
                                  const juce::File& bank,
                                  const juce::File& output, double projectBpm,
                                  bool reuseBank = false);
void releaseGeneralMidiPreviewBank(const juce::File& bank = {});
}
