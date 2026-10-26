#pragma once
#import <Foundation/Foundation.h>
#include <math.h>

// AUHAL input and JUCE output may have independent clocks. Compare the owned
// input only with its own verified configuration and callback proof.
static inline BOOL MixroomMacPreparedInputConfigurationMatches(
    NSDictionary *current, NSDictionary *verified, NSDictionary *callback) {
    if (![current[@"uid"] isKindOfClass:[NSString class]]) return NO;
    for (NSString *key in @[@"deviceID", @"sampleRateHz", @"bufferFrames", @"inputChannels"])
        if (![current[key] isKindOfClass:[NSNumber class]]) return NO;
    for (NSString *key in @[@"deviceID", @"inputChannels"])
        if (![verified[key] isKindOfClass:[NSNumber class]]) return NO;
    for (NSString *key in @[@"deviceID", @"sampleRateHz", @"bufferFrames", @"channelStart",
                            @"channelCount", @"running", @"callbackCount", @"invalidCallbackCount"])
        if (![callback[key] isKindOfClass:[NSNumber class]]) return NO;
    const double rate = [current[@"sampleRateHz"] doubleValue];
    const double preparedRate = [callback[@"sampleRateHz"] doubleValue];
    const NSInteger frames = [current[@"bufferFrames"] integerValue];
    const NSInteger channels = [current[@"inputChannels"] integerValue];
    const NSInteger start = [callback[@"channelStart"] integerValue];
    const NSInteger count = [callback[@"channelCount"] integerValue];
    return [current[@"uid"] length] > 0 &&
        [current[@"uid"] isEqual:verified[@"uid"]] &&
        [current[@"deviceID"] unsignedIntValue] == [verified[@"deviceID"] unsignedIntValue] &&
        [current[@"deviceID"] unsignedIntValue] == [callback[@"deviceID"] unsignedIntValue] &&
        isfinite(rate) && isfinite(preparedRate) && rate > 1000.0 &&
        fabs(rate - preparedRate) < 1.0 &&
        frames > 0 && frames == [callback[@"bufferFrames"] integerValue] &&
        channels == [verified[@"inputChannels"] integerValue] &&
        start >= 0 && (count == 1 || count == 2) && channels >= count && start <= channels - count &&
        [callback[@"running"] boolValue] &&
        [callback[@"callbackCount"] unsignedLongLongValue] > 0 &&
        [callback[@"invalidCallbackCount"] unsignedLongLongValue] == 0;
}
