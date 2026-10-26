#import "../../ios/Classes/MixroomPreparedInputPolicy.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    @autoreleasepool {
        NSDictionary *verified = @{@"uid": @"usb-interface", @"deviceID": @42,
            @"sampleRateHz": @48000, @"bufferFrames": @256, @"inputChannels": @8};
        NSDictionary *proof = @{@"deviceID": @42, @"sampleRateHz": @48000,
            @"bufferFrames": @256, @"channelStart": @4, @"channelCount": @2,
            @"running": @YES, @"callbackCount": @10, @"invalidCallbackCount": @0};
        assert(MixroomMacPreparedInputConfigurationMatches(verified, verified, proof));
        // The input's rate is independent of the output. It is its own
        // subsequent format change, including at the same UID, that revokes it.
        for (NSDictionary *change in @[
            @{@"sampleRateHz": @44100}, @{@"sampleRateHz": @(NAN)},
            @{@"bufferFrames": @512}, @{@"inputChannels": @6},
            @{@"deviceID": @43}, @{@"uid": @"replacement"},
            @{@"sampleRateHz": [NSNull null]}, @{@"uid": [NSNull null]}]) {
            NSMutableDictionary *current = [verified mutableCopy];
            [current addEntriesFromDictionary:change];
            assert(!MixroomMacPreparedInputConfigurationMatches(current, verified, proof));
        }
        for (NSDictionary *change in @[
            @{@"running": @NO}, @{@"callbackCount": @0}, @{@"invalidCallbackCount": @1},
            @{@"channelStart": @7}, @{@"channelStart": @(-1)}, @{@"channelCount": @3},
            @{@"deviceID": @43}, @{@"sampleRateHz": @44100}, @{@"bufferFrames": @512}]) {
            NSMutableDictionary *callback = [proof mutableCopy];
            [callback addEntriesFromDictionary:change];
            assert(!MixroomMacPreparedInputConfigurationMatches(verified, verified, callback));
        }
        NSMutableDictionary *mono = [proof mutableCopy];
        mono[@"channelStart"] = @7; mono[@"channelCount"] = @1;
        assert(MixroomMacPreparedInputConfigurationMatches(verified, verified, mono));
        assert(!MixroomMacPreparedInputConfigurationMatches(nil, verified, proof));
        assert(!MixroomMacPreparedInputConfigurationMatches(verified, nil, proof));
        assert(!MixroomMacPreparedInputConfigurationMatches(verified, verified, nil));
        for (NSString *key in proof) {
            NSMutableDictionary *missing = [proof mutableCopy];
            [missing removeObjectForKey:key];
            assert(!MixroomMacPreparedInputConfigurationMatches(verified, verified, missing));
        }
    }
    puts("PASS: prepared independent input identity/format/channels/callback invalidation");
    return 0;
}
