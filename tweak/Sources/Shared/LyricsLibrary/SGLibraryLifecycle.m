#import "Shared/Player/PlayerState.h"
#import "Shared/LyricsTranslation/SGRemake.h"
#import <UIKit/UIKit.h>
#import "SGChatGPTBatch.h"
#import "SGLibraryScan.h"
#import "SGLyricsLibrary.h"
#import "Shared/LyricsTranslation/SGChatGPTAccount.h"
#import "Shared/LyricsTranslation/SGChatGPTTranslation.h"

static UIBackgroundTaskIdentifier libraryTask;

static void endLibraryTask(void) {
    if (libraryTask == UIBackgroundTaskInvalid) return;
    [UIApplication.sharedApplication endBackgroundTask:libraryTask];
    libraryTask = UIBackgroundTaskInvalid;
}

__attribute__((constructor)) static void watchLibraryResume(void) {
    libraryTask = UIBackgroundTaskInvalid;
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification
        object:nil queue:nil usingBlock:^(__unused NSNotification *notification) {
            if (libraryTask != UIBackgroundTaskInvalid) return;
            libraryTask = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"Vitrine lyrics"
                expirationHandler:^{
                    [SGChatGPTBatch.shared suspendForBackground];
                    [SGLibraryScanner.shared suspendForBackground];
                    SPTPlayerState *state = SGPlayerState();
                    if (!state.isPlaying || state.isPaused) SGChatGPTSuspendPlayerJobs();
                    endLibraryTask();
                }];
        }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
        object:nil queue:nil usingBlock:^(__unused NSNotification *notification) {
            dispatch_async(dispatch_get_main_queue(), ^{
                endLibraryTask();
                SGRemakeStart();
                SGChatGPTResumePlayerJobs();
                [SGLibraryScanner.shared resumeIfNeeded];
                [SGChatGPTBatch.shared resumeIfNeeded];
                SGLibraryMigrateLyricsCache();
            });
        }];
    __block NSUInteger revision = NSNotFound;
    [NSNotificationCenter.defaultCenter addObserverForName:SGChatGPTAccountDidChange
        object:nil queue:nil usingBlock:^(__unused NSNotification *notification) {
            dispatch_async(dispatch_get_main_queue(), ^{
                NSUInteger updated = SGChatGPTAccount.shared.revision;
                if (revision == updated) return;
                revision = updated;
                if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) SGChatGPTResumePlayerJobs();
            });
        }];
}
