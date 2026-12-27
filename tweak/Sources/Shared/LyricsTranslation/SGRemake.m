#import "SGRemake.h"
#import <Network/Network.h>
#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/MusicTools/SGMusicTools.h"
#import "Shared/LyricsSources/SGPersonal.h"
#import "Shared/LyricsLibrary/SGLibraryModel.h"
#import "Shared/LyricsLibrary/SGLibraryStore.h"
#import "Shared/LyricsLibrary/SGLyricsLibrary.h"
#import "SGChatGPTAccount.h"
#import "SGChatGPTTranslation.h"
#import "SGVietnameseLyrics.h"
#import "LyricsTranslation.h"

static nw_path_monitor_t monitor;
static BOOL online, wifi;
static NSMutableDictionary<NSString *,NSString *> *failures;
static NSString *observed, *requested;
static id lastLines;
static NSString *lastKey;
static BOOL pending, reading;
static NSString *libraryTrack;
static NSArray *libraryLines;
static BOOL libraryTranslated;
static NSUInteger revision;

BOOL SGRemakeOnline(void) { return online; }
BOOL SGRemakeAutoNetwork(void) { return online && (wifi || !SGFlag(SGRemakeWiFiKey, NO)); }
NSString *SGRemakeStatus(NSString *track) {
    if (!track.length) return nil;
    if (!online) return SGL(@"Offline");
    if (!SGRemakeAutoNetwork()) return SGL(@"Waiting for Wi-Fi");
    return failures[track];
}
void SGRemakeReport(NSString *track, NSError *error) {
    if (!track.length) return;
    if (failures.count > 80) [failures removeAllObjects];
    if (error && error.code != SGChatGPTCancelled) failures[track] = SGChatGPTErrorText(error);
    else [failures removeObjectForKey:track];
    [NSNotificationCenter.defaultCenter postNotificationName:SGChatGPTPlayerJobDidChange object:track];
}

// Triggered by the player and by the source's delivery, even with neither lyrics view loaded.
static void evaluate(void) {
    SPTPlayerState *state = SGPlayerState();
    NSString *track = SGKaraokeTrackIn(state);
    if (![observed isEqual:track]) {
        observed = [track copy]; requested = nil; lastLines = nil; lastKey = nil;
        libraryTrack = nil; libraryLines = nil; libraryTranslated = NO; reading = NO; revision++;
    }
    if (!state.isPlaying || state.isPaused || !SGChatGPTAutoEnabled() ||
        !SGLibraryTrackID(track) || SGLyricsOff(track)) return;
    NSString *language = SGLyricsTranslationTarget();
    if (!language.length || SGRemakeLocked(track,language)) return;
    BOOL automaticSource = !SGLyricsChosenSource(track);
    if (automaticSource && ![libraryTrack isEqual:track]) {
        libraryTrack = track; reading = YES;
        NSUInteger request = ++revision;
        dispatch_async(SGLibraryQueue(), ^{
            NSDictionary *record = [SGLibraryLocalStore() track:track error:nil];
            NSArray *imported = SGLibraryTranslationLines(record,NULL);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (request != revision || ![track isEqual:observed]) return;
                reading = NO;
                libraryTranslated = [record[@"status"] isEqual:@"translated"] && imported.count;
                libraryLines = imported;
                SGRemakeCheck();
            });
        });
        return;
    }
    if (automaticSource && reading) return;
    if (automaticSource && libraryTranslated && !SGLyricsHasSavedTranslation(track,language)) return;
    NSArray *lines = SGPresentationLyrics(track);
    if (!lines.count && automaticSource) lines = libraryLines;
    if (!lines.count) {
        if (![requested isEqual:track] && !SGKaraokeLooking(track) && online) {
            requested = track;
            SGPresentationRequest(track);
        }
        return;
    }
    NSString *key = [NSString stringWithFormat:@"%@/%@/%lu",track,language,(unsigned long)SGChatGPTAccount.shared.revision];
    if ((lines == lastLines && [lastKey isEqual:key]) || SGChatGPTPlayerState(track,language) != SGChatGPTPlayerIdle) return;
    if (!SGRemakeAutoNetwork() && !SGChatGPTSaveEnabled()) return;
    lastLines = lines;
    lastKey = key;
    if (!(SGVietnameseTranslationTarget(language) || SGHidden(SGKeyLyricsTranslateEverySong) ||
          SGKaraokeInAnotherLanguage(lines,language)) || !SGChatGPTAutoNeedsTranslation(track,lines,language)) return;
    [failures removeObjectForKey:track];
    SGChatGPTTranslate(track,lines,language,nil,SGChatGPTAutomatic,^(NSArray *result, SGTranslationSource *source, NSError *error) {
        if (error) SGRemakeReport(track,error);
        if (error.code == SGChatGPTBusy && [key isEqual:lastKey]) {
            lastKey = nil;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5*NSEC_PER_SEC),dispatch_get_main_queue(),^{ SGRemakeCheck(); });
        }
        if (!result.count || SGChatGPTSaveEnabled() || ![language isEqual:SGLyricsTranslationTarget()] ||
            ![track isEqual:SGKaraokePlayingTrack()] || SGPresentationLyrics(track) != lines) return;
        SGChatGPTApplyTranslation(lines,result);
        [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:track];
    });
}
void SGRemakeCheck(void) {
    if (pending) return;
    pending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{ pending = NO; evaluate(); });
}
@interface SGRemakeListener : NSObject <SGPlayerStateObserver>
@end
@implementation SGRemakeListener
- (void)playerStateDidChange:(SPTPlayerState *)state {
    if (state.isPlaying && !state.isPaused && UIApplication.sharedApplication.applicationState == UIApplicationStateBackground &&
        SGRemakeAutoNetwork() && SGChatGPTAutoEnabled()) SGChatGPTResumePlayerJobs();
    SGRemakeCheck();
}
@end
static SGRemakeListener *listener;
void SGRemakeStart(void) {
    if (listener) return;
    listener = [SGRemakeListener new];
    failures = [NSMutableDictionary dictionary];
    SGAddPlayerStateObserver(listener);
    SGMusicPlaybackStart();
    monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor,dispatch_get_main_queue());
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        BOOL was = SGRemakeAutoNetwork();
        online = nw_path_get_status(path) == nw_path_status_satisfied;
        wifi = nw_path_uses_interface_type(path, nw_interface_type_wifi);
        if (!was && SGRemakeAutoNetwork()) {
            requested = nil; lastKey = nil;
            SGChatGPTResumePlayerJobs();
        }
        [NSNotificationCenter.defaultCenter postNotificationName:SGChatGPTPlayerJobDidChange object:nil];
        SGRemakeCheck();
    });
    nw_path_monitor_start(monitor);
    for (NSString *name in @[SGKaraokeLinesKeptNotification,SGChatGPTAccountDidChange,UIApplicationDidBecomeActiveNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([note.name isEqual:UIApplicationDidBecomeActiveNotification]) requested = nil;
                SGRemakeCheck();
            });
        }];
    }
    SGRemakeCheck();
}
