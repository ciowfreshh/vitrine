#pragma once
#import "SGPersonalModel.h"
#import "SGPersonalPolicy.h"
#import "LyricsSources.h"
NSString *SGPersonalTrack(NSString *track);
NSArray<NSDictionary *> *SGPersonalVersions(NSString *track);
SGLyricsResult *SGPersonalParse(NSString *text, NSString *name, NSString **format);
SGLyricsResult *SGPersonalResult(NSString *track, NSString *key);
void SGPersonalOpen(NSString *track, BOOL add);
UIViewController *SGPersonalPage(void);
UIViewController *SGTimingPage(void);
void SGChoosePersonal(NSString *track, NSString *key);
void SGForgetPersonal(NSString *track, NSString *key);
NSArray<SGKaraokeLine *> *SGPresentationLyrics(NSString *track);
void SGPresentationRequest(NSString *track);
void SGLyricsPolicyChanged(void);
void SGLyricsResetOffers(void);
BOOL SGLyricsRequestFailed(NSString *track);
void SGLyricsSetFailure(NSString *track, BOOL failure);
NSArray<NSNumber *> *SGTimingOrder(void);
NSUInteger SGTimingRank(NSUInteger timing);
#define SGTimingOrderKey @"spotifyglass.lyrics.timingOrder"
static inline enum SGSourceMode SGMode(NSString *key) {
    return SGSourceModeFor(key.length>0, [key isEqual:SGLyricsOffKey], [key hasPrefix:SGPersonalPrefix]);
}
static inline BOOL SGLyricsOff(NSString *track) {
    return [SGLyricsChosenSource(track) isEqual:SGLyricsOffKey];
}
NSArray *SGPersonalAll(void);
void SGPersonalChange(NSArray *(^transform)(NSArray *rows), void (^completion)(BOOL ok));
void SGPersonalMigrate(void (^completion)(BOOL ok));
