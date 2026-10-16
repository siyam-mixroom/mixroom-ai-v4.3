// Injected code comes verbatim from JuceAudioEnginePlugin.m (base or fix).
#import <Foundation/Foundation.h>
#include <math.h>
#undef TARGET_OS_OSX
#define TARGET_OS_OSX 0

static NSString *const AVAudioSessionCategoryPlayback = @"AVAudioSessionCategoryPlayback";
static NSString *const AVAudioSessionModeDefault = @"AVAudioSessionModeDefault";

@interface AVAudioSession : NSObject
@property (nonatomic, copy) NSDictionary *currentRoute;
@property (nonatomic) double sampleRate;
@property (nonatomic) double IOBufferDuration;
+ (instancetype)sharedInstance;
@end
@implementation AVAudioSession
+ (instancetype)sharedInstance {
    static AVAudioSession *session;
    if (!session) session = [AVAudioSession new];
    return session;
}
@end

static NSDictionary *activatedOutput, *snapshot;
static BOOL openSucceeds, callbacksReady;
static NSInteger openCount, shutdownCount, callbackFrames;
static double callbackRate;
static unsigned long long callbackCount;

@interface JuceBridge : NSObject
+ (NSString *)getAudioRouteImplementationObjC;
+ (void)endIOSIntentOperationV2ObjC;
+ (BOOL)initialisePlaybackV2ObjC:(NSString *)name;
+ (NSDictionary *)getIOSAudioSessionPolicyFactsObjC;
+ (void)beginOutputCallbackProofV2ObjC;
+ (BOOL)waitForOutputCallbackProofV2ObjC:(NSInteger)deadline;
+ (NSNumber *)getOutputCallbackProofSampleRateV2ObjC;
+ (NSNumber *)getOutputCallbackProofFramesV2ObjC;
+ (NSNumber *)getOutputCallbackProofCountV2ObjC;
+ (void)shutdownEngineObjC;
@end
@implementation JuceBridge
+ (NSString *)getAudioRouteImplementationObjC { return @"none"; }
+ (void)endIOSIntentOperationV2ObjC {}
+ (BOOL)initialisePlaybackV2ObjC:(NSString *)name {
    ++openCount;
    if (openSucceeds) [AVAudioSession sharedInstance].currentRoute = activatedOutput;
    return openSucceeds;
}
+ (NSDictionary *)getIOSAudioSessionPolicyFactsObjC {
    return @{ @"policy": @"v2PlaybackOnly", @"diagnosticCode": @"ok", @"activationCount": @1 };
}
+ (void)beginOutputCallbackProofV2ObjC {}
+ (BOOL)waitForOutputCallbackProofV2ObjC:(NSInteger)deadline {
    NSCAssert(deadline == 2000, @"Keep the native callback-proof deadline");
    return callbacksReady;
}
+ (NSNumber *)getOutputCallbackProofSampleRateV2ObjC { return @(callbackRate); }
+ (NSNumber *)getOutputCallbackProofFramesV2ObjC { return @(callbackFrames); }
+ (NSNumber *)getOutputCallbackProofCountV2ObjC { return @(callbackCount); }
+ (void)shutdownEngineObjC { ++shutdownCount; }
@end

// The hardware adapter represents currentRoute by its single output endpoint.
static NSDictionary *MixroomIOSSingleOutputEndpoint(NSDictionary *route) { return route; }
static NSString *MixroomIOSOutputFingerprint(NSDictionary *route) { return route[@"uid"] ?: @""; }

PRODUCTION_HELPERS

@interface TestPlugin : NSObject
PRODUCTION_PROPERTIES
- (NSDictionary *)initialisePlaybackV2;
- (NSDictionary *)buildAudioRouteSnapshotV2;
- (BOOL)recoveryPreferencesValid:(BOOL)recoveringAfterPhysicalInvalidation;
@end
@implementation TestPlugin
- (NSDictionary *)buildAudioRouteSnapshotV2 { return snapshot; }
PRODUCTION_STARTUP
- (BOOL)recoveryPreferencesValid:(BOOL)recoveringAfterPhysicalInvalidation {
PRODUCTION_RECOVERY_GUARD
    return recoveryPlaybackPreferencesValid;
}
@end

static NSDictionary *output(NSString *kind) {
    return @{ @"uid": [@"test-" stringByAppendingString:kind],
              @"nativePortType": kind, @"normalizedKind": kind };
}

static NSDictionary *healthySnapshot(NSDictionary *endpoint, double rate, NSInteger frames) {
    return @{ @"captureConsistency": @"stable", @"inputs": @[], @"outputs": @[endpoint],
              @"session": @{ @"category": AVAudioSessionCategoryPlayback,
                             @"mode": AVAudioSessionModeDefault,
                             @"inputChannelCount": @0, @"sampleRateHz": @(rate),
                             @"ioBufferDurationSeconds": @(frames / rate) },
              @"juce": @{ @"deviceOpen": @YES, @"audioCallbackAttached": @YES,
                          @"activeInputChannels": @0, @"activeOutputChannels": @2,
                          @"sampleRateHz": @(rate), @"bufferFrames": @(frames),
                          @"projectGraphSampleRateHz": @(rate),
                          @"projectGraphBufferFrames": @(frames) } };
}

static NSMutableArray *observations;
static BOOL allPassed = YES;
static void record(NSString *scenario, BOOL passed, NSInteger checks) {
    [observations addObject:@{ @"scenario": scenario, @"passed": @(passed), @"checks": @(checks) }];
    allPassed &= passed;
}

static void checkStartup(NSString *name, NSDictionary *initialOutput, BOOL proof, BOOL shouldOpen) {
    BOOL passed = YES;
    // Fresh plugin and identical OS conditions on every cycle: reopening or
    // reinstalling alone cannot repair an incorrect pre-activation decision.
    for (int cycle = 0; cycle < 20; ++cycle) {
        @autoreleasepool {
            openCount = shutdownCount = 0;
            openSucceeds = YES;
            callbacksReady = proof;
            [AVAudioSession sharedInstance].currentRoute = initialOutput;
            NSDictionary *result = [[TestPlugin new] initialisePlaybackV2];
            passed &= [result[@"success"] boolValue] == shouldOpen;
            passed &= openCount == 1;
            passed &= shutdownCount == (shouldOpen ? 0 : 1);
        }
    }
    record(name, passed, 20);
}

int main(void) {
    @autoreleasepool {
        observations = [NSMutableArray array];
        activatedOutput = output(@"builtIn");
        snapshot = healthySnapshot(activatedOutput, 48000, 512);
        callbackRate = 48000; callbackFrames = 512; callbackCount = 1;
        checkStartup(@"cold startup activates before rejecting an empty route", nil, YES, YES);
        checkStartup(@"cold startup replaces a previous call profile", output(@"bluetoothDuplex"), YES, YES);
        checkStartup(@"startup requires fresh callbacks", activatedOutput, NO, NO);
        checkStartup(@"control: ordinary speaker startup", activatedOutput, YES, YES);

        BOOL openFailureRecoverable = YES;
        for (int cycle = 0; cycle < 20; ++cycle) {
            [AVAudioSession sharedInstance].currentRoute = activatedOutput;
            openSucceeds = NO;
            TestPlugin *fresh = [TestPlugin new];
            NSDictionary *failed = [fresh initialisePlaybackV2];
            openFailureRecoverable &= ![failed[@"success"] boolValue] &&
                [failed[@"diagnosticCode"] isEqualToString:@"juce_open_failed"];
            openSucceeds = YES;
            openFailureRecoverable &= [[fresh initialisePlaybackV2][@"success"] boolValue];
        }
        record(@"device open failure reports a retryable failure even when session activation succeeded",
               openFailureRecoverable, 20);

        TestPlugin *plugin = [TestPlugin new];
        plugin.preferredPlaybackSampleRateV2 = 0;
        plugin.preferredPlaybackBufferFramesV2 = 0;
        record(@"physical route invalidation accepts default device preferences",
               [plugin recoveryPreferencesValid:YES], 1);
        plugin.preferredPlaybackSampleRateV2 = 48000;
        plugin.preferredPlaybackBufferFramesV2 = 512;
        BOOL guardControls = [plugin recoveryPreferencesValid:YES];
        plugin.preferredPlaybackBufferFramesV2 = -1;
        guardControls &= ![plugin recoveryPreferencesValid:YES];
        plugin.preferredPlaybackBufferFramesV2 = 123;
        guardControls &= ![plugin recoveryPreferencesValid:YES];
        plugin.preferredPlaybackBufferFramesV2 = 512;
        plugin.preferredPlaybackSampleRateV2 = 12345;
        guardControls &= ![plugin recoveryPreferencesValid:YES];
        record(@"control: explicit valid/invalid preferences stay validated", guardControls, 4);

        BOOL clocks = YES, rejected = YES;
        NSInteger clockChecks = 0, rejectionChecks = 0;
        for (NSString *kind in @[@"builtIn", @"wired", @"external", @"bluetoothMedia", @"bluetoothLe"]) {
            NSDictionary *endpoint = output(kind);
            for (NSNumber *rateValue in @[@44100, @48000, @88200, @96000]) {
                double rate = rateValue.doubleValue;
                // Actual system buffers need not match the settings UI's list.
                for (NSNumber *frameValue in @[@64, @128, @240, @256, @480, @512, @960, @1024, @2048, @4096]) {
                    NSInteger frames = frameValue.integerValue;
                    AVAudioSession *session = [AVAudioSession sharedInstance];
                    session.sampleRate = rate;
                    session.IOBufferDuration = frames / rate;
                    NSDictionary *facts = healthySnapshot(endpoint, rate, frames);
                    clocks &= MixroomIOSPlaybackOpenRate(endpoint, session, 0) == rate;
                    clocks &= MixroomIOSPlaybackOpenBuffer(endpoint, session, 0) == frames;
                    clocks &= MixroomIOSPlaybackSnapshotMatchesClock(facts, endpoint, rate, frames, 1);
                    ++clockChecks;
                    rejected &= !MixroomIOSPlaybackSnapshotMatchesClock(facts, endpoint, rate, frames, 0);
                    rejected &= !MixroomIOSPlaybackSnapshotMatchesClock(facts, endpoint, rate + 100, frames, 1);
                    rejected &= !MixroomIOSPlaybackSnapshotMatchesClock(facts, endpoint, rate, frames + 1, 1);
                    rejected &= !MixroomIOSPlaybackSnapshotMatchesClock(facts, output(@"other"), rate, frames, 1);
                    for (NSString *key in @[@"deviceOpen", @"audioCallbackAttached", @"activeOutputChannels",
                                             @"projectGraphSampleRateHz", @"projectGraphBufferFrames"]) {
                        NSMutableDictionary *bad = [facts mutableCopy];
                        NSMutableDictionary *juce = [facts[@"juce"] mutableCopy];
                        juce[key] = @0;
                        bad[@"juce"] = juce;
                        rejected &= !MixroomIOSPlaybackSnapshotMatchesClock(bad, endpoint, rate, frames, 1);
                    }
                    rejectionChecks += 9;
                }
            }
        }
        record(@"control: native clock matrix follows actual device values", clocks, clockChecks);
        record(@"control: missing callbacks, wrong route, and graph/clock failures reject readiness", rejected, rejectionChecks);
        NSData *data = [NSJSONSerialization dataWithJSONObject:observations options:0 error:nil];
        puts([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String);
    }
    return allPassed ? 0 : 1;
}
