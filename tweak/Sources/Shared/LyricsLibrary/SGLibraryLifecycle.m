#import <UIKit/UIKit.h>
#import "SGChatGPTBatch.h"
#import "SGLibraryScan.h"

__attribute__((constructor)) static void watchLibraryResume(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
        object:nil queue:nil usingBlock:^(__unused NSNotification *notification) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [SGLibraryScanner.shared resumeIfNeeded];
                [SGChatGPTBatch.shared resumeIfNeeded];
            });
        }];
}
