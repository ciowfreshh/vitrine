#import "SGAutoMixAudioProbe.h"
#import "AutoMix.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SpeedPitch.h"
#import <stdatomic.h>
#import <stdbool.h>
#import <mach/mach_time.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <string.h>

enum { kGraphLinks = 128, kTaps = 32 };
typedef struct {
    AudioUnit destination, source;
    UInt32 input, output;
} Connection;

typedef struct {
    AudioUnit unit;
    UInt32 bus, stride;
    atomic_bool active;
    atomic_uint_fast64_t frames, signalAt;
} Tap;

static Connection links[kGraphLinks];
static Tap taps[kTaps];
static NSUInteger usedTaps;
static AudioUnit observedMixer;
static BOOL graphFull, measuring;

static OSStatus observeRender(void *opaque, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time,
                              UInt32 bus, UInt32 frames, AudioBufferList *data) {
    Tap *tap = opaque;
    if (!atomic_load_explicit(&tap->active, memory_order_relaxed) ||
        !(*flags & kAudioUnitRenderAction_PostRender) || bus != tap->bus || !data || !frames ||
        !data->mNumberBuffers) return noErr;
    atomic_fetch_add_explicit(&tap->frames, frames, memory_order_relaxed);
    if (*flags & kAudioUnitRenderAction_OutputIsSilence) return noErr;
    const AudioBuffer *buffer = &data->mBuffers[0];
    const uint8_t *samples = buffer->mData;
    if (buffer->mNumberChannels != tap->stride) return noErr;
    const UInt32 available = buffer->mDataByteSize / sizeof(float) / tap->stride;
    const UInt32 count = MIN(frames, available);
    if (!samples || !count) return noErr;
    const UInt32 step = MAX(1u, count / 12);
    for (UInt32 index = 0; index < count; index += step) {
        float sample;
        memcpy(&sample, samples + index * tap->stride * sizeof(float), sizeof sample);
        if (isfinite(sample) && fabsf(sample) > 0.0001f) {
            atomic_store_explicit(&tap->signalAt, mach_absolute_time(), memory_order_relaxed);
            break;
        }
    }
    return noErr;
}

static void detach(Tap *tap) {
    if (!atomic_exchange_explicit(&tap->active, false, memory_order_relaxed)) return;
    AudioUnitRemoveRenderNotify(tap->unit, observeRender, tap);
}

static void SGAutoMixProbeStop(void) {
    for (NSUInteger i = 0; i < usedTaps; i++) detach(&taps[i]);
    observedMixer = NULL;
}

static void SGAutoMixProbeConnection(AudioUnit unit, const AudioUnitConnection *connection) {
    if (!unit || !connection) return;
    Connection *empty = NULL;
    for (NSUInteger i = 0; i < kGraphLinks; i++) {
        Connection *link = &links[i];
        if (link->destination == unit && link->input == connection->destInputNumber) {
            empty = link;
            break;
        }
        if (!link->destination && !empty) empty = link;
    }
    if (!empty) { graphFull = YES; return; }
    *empty = (Connection){0};
    if (connection->sourceAudioUnit)
        *empty = (Connection){unit, connection->sourceAudioUnit, connection->destInputNumber, connection->sourceOutputNumber};
}

static void SGAutoMixProbeForget(AudioUnit unit) {
    if (unit == observedMixer) SGAutoMixProbeStop();
    for (NSUInteger i = 0; i < usedTaps; i++) {
        if (taps[i].unit == unit) detach(&taps[i]);
    }
    for (NSUInteger i = 0; i < kGraphLinks; i++) {
        if (links[i].destination == unit || links[i].source == unit) links[i] = (Connection){0};
    }
}

static Tap *tapFor(Connection link) {
    for (NSUInteger i = 0; i < usedTaps; i++) {
        Tap *tap = &taps[i];
        if (tap->unit == link.source && tap->bus == link.output &&
            atomic_load_explicit(&tap->active, memory_order_relaxed)) return tap;
    }
    if (usedTaps == kTaps) return NULL;
    AudioStreamBasicDescription format = {0};
    UInt32 size = sizeof format;
    if (AudioUnitGetProperty(link.source, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, link.output, &format, &size) != noErr ||
        format.mFormatID != kAudioFormatLinearPCM || !(format.mFormatFlags & kAudioFormatFlagIsFloat) ||
        !(format.mFormatFlags & kAudioFormatFlagIsPacked) || (format.mFormatFlags & kAudioFormatFlagIsBigEndian) ||
        format.mBitsPerChannel != 32 || !format.mChannelsPerFrame || format.mChannelsPerFrame > 8) return NULL;
    UInt32 stride = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) ? 1 : format.mChannelsPerFrame;
    if (format.mBytesPerFrame != stride * sizeof(float)) return NULL;
    Tap *tap = &taps[usedTaps];
    tap->unit = link.source;
    tap->bus = link.output;
    tap->stride = stride;
    if (AudioUnitAddRenderNotify(link.source, observeRender, tap) != noErr) return NULL;
    usedTaps++;
    atomic_store_explicit(&tap->active, true, memory_order_relaxed);
    return tap;
}

static NSDictionary *SGAutoMixProbeInspect(AudioUnit mixer) {
    if (observedMixer != mixer) {
        SGAutoMixProbeStop();
        observedMixer = mixer;
    }
    UInt32 channels = 0, size = sizeof channels;
    if (mixer) AudioUnitGetProperty(mixer, kAudioUnitProperty_ElementCount, kAudioUnitScope_Input, 0, &channels, &size);
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    uint64_t now = mach_absolute_time();
    NSUInteger graphLinks = 0, connections = 0, sampled = 0, rendered = 0, audible = 0;
    Tap *seen[kGraphLinks] = {0};
    for (NSUInteger i = 0; i < kGraphLinks; i++) {
        Connection link = links[i];
        if (link.source && link.destination) graphLinks++;
        if (!mixer || link.destination != mixer || !link.source || link.source == mixer) continue;
        connections++;
        Tap *tap = tapFor(link);
        if (!tap) continue;
        BOOL duplicate = NO;
        for (NSUInteger j = 0; j < sampled; j++) if (seen[j] == tap) { duplicate = YES; break; }
        if (duplicate) continue;
        seen[sampled++] = tap;
        if (atomic_load_explicit(&tap->frames, memory_order_relaxed)) rendered++;
        uint64_t last = atomic_load_explicit(&tap->signalAt, memory_order_relaxed);
        if (last && last <= now && (now - last) * (double)timebase.numer / timebase.denom < 350e6) audible++;
    }
    return @{@"output_mixer": @(mixer != NULL), @"input_buses": @(channels), @"connections": @(connections),
             @"graph_links": @(graphLinks),
        @"independent_taps": @(sampled), @"rendering_taps": @(rendered), @"taps_with_recent_signal": @(audible), @"graph_limit": @(graphFull),
        @"tap_limit": @(usedTaps == kTaps)};
}

// Only counters and timings leave the app. Track identities are compared in memory.
static NSUInteger generation, samples, largestBusCount, largestConnections, largestTaps, largestRenderingTaps, withMixer, parallelSamples;
static BOOL limited;
static NSString *currentTrack;
static NSDate *firstParallel, *expires;
static NSString *lastReport;
static NSMutableArray<NSDictionary *> *transitions;
static NSUInteger largestGraphLinks, samplesWithTaps;
static NSTimeInterval previousPosition, previousDuration;
static NSDictionary *previousAudio;
static CFTimeInterval startedAt;
static NSDictionary *initialPlaybackSettings;

static void sample(NSUInteger token) {
    if (token != generation || !measuring) return;
    if ([expires timeIntervalSinceNow] <= 0) {
        SGAutoMixTestEnd();
        return;
    }
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
        SPTPlayerState *state = SGPlayerState();
        NSString *track = SGURIString(state.track.URI);
        NSDictionary *reading = SGPlayerAutoMixAudioSnapshot();
        NSDate *now = NSDate.date;
        samples++;
        largestGraphLinks = MAX(largestGraphLinks, [reading[@"graph_links"] unsignedIntegerValue]);
        samplesWithTaps += [reading[@"rendering_taps"] unsignedIntegerValue] > 0;
        withMixer += [reading[@"output_mixer"] boolValue];
        largestBusCount = MAX(largestBusCount, [reading[@"input_buses"] unsignedIntegerValue]);
        largestConnections = MAX(largestConnections, [reading[@"connections"] unsignedIntegerValue]);
        largestTaps = MAX(largestTaps, [reading[@"independent_taps"] unsignedIntegerValue]);
        largestRenderingTaps = MAX(largestRenderingTaps, [reading[@"rendering_taps"] unsignedIntegerValue]);
        limited |= [reading[@"tap_limit"] boolValue] || [reading[@"graph_limit"] boolValue];
        if (track.length && ![track isEqual:currentTrack]) {
            if (currentTrack.length && transitions.count < 20)
                [transitions addObject:@{@"dual_signal_lead_seconds": firstParallel ? @([now timeIntervalSinceDate:firstParallel]) : NSNull.null,
                                         @"position_seconds": @(state.positionAsOfTimestamp),
                                         @"previous_position_seconds": @(previousPosition),
                                         @"previous_duration_seconds": @(previousDuration),
                                         @"before": previousAudio ?: @{}, @"after": reading}];
            currentTrack = track;
            firstParallel = nil;
        }
        if ([reading[@"taps_with_recent_signal"] unsignedIntegerValue] >= 2) {
            parallelSamples++;
            if (!firstParallel && track.length) firstParallel = now;
        } else firstParallel = nil;
        if (track.length) {
            previousAudio = reading;
            previousPosition = state.positionAsOfTimestamp;
            previousDuration = state.duration;
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        sample(token);
    });
}

void SGAutoMixTestStart(void) {
    if (measuring) return;
    measuring = YES;
    expires = [NSDate dateWithTimeIntervalSinceNow:360];
    lastReport = nil;
    currentTrack = nil;
    firstParallel = nil;
    transitions = [NSMutableArray array];
    samples = largestBusCount = largestConnections = largestTaps = largestRenderingTaps = withMixer = parallelSamples = 0;
    limited = NO;
    largestGraphLinks = samplesWithTaps = 0;
    previousAudio = nil;
    startedAt = CACurrentMediaTime();
    SGTransitionSettings settings;
    initialPlaybackSettings = SGTransitionSettingsRead(&settings) ? @{
        @"automix": @(settings.automix), @"crossfade": @(settings.crossfade),
        @"crossfade_milliseconds": @(settings.milliseconds)} : @{};
    sample(++generation);
}

NSString *SGAutoMixTestEnd(void) {
    if (!measuring) return lastReport;
    measuring = NO;
    generation++;
    SGPlayerStopAutoMixAudioSnapshot();
    NSDictionary *report = @{@"format": @"vitrine-automix-probe-2", @"samples": @(samples),
        @"elapsed_seconds": @(CACurrentMediaTime() - startedAt), @"playback_settings_at_start": initialPlaybackSettings ?: @{},
        @"max_observed_graph_links": @(largestGraphLinks), @"samples_with_rendering_taps": @(samplesWithTaps),
        @"samples_with_mixer": @(withMixer), @"max_input_buses": @(largestBusCount), @"max_connections": @(largestConnections),
        @"max_independent_taps": @(largestTaps), @"max_rendering_taps": @(largestRenderingTaps),
        @"parallel_signal_samples": @(parallelSamples),
        @"observation_limit": @(limited), @"track_changes": transitions ?: @[]};
    NSData *json = [NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:nil];
    currentTrack = nil;
    firstParallel = nil;
    transitions = nil;
    previousAudio = nil;
    initialPlaybackSettings = nil;
    lastReport = json ? [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] : nil;
    return lastReport;
}

__attribute__((constructor)) static void registerAudioGraphProbe(void) {
    SGPlayerSetAudioGraphProbe((SGPlayerAudioGraphProbe){
        SGAutoMixProbeConnection, SGAutoMixProbeForget, SGAutoMixProbeInspect, SGAutoMixProbeStop
    });
}
