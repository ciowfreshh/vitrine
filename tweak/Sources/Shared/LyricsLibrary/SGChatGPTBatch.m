#import "Core/SGCore.h"
#import "SGLibraryModel.h"
#import "SGLibraryStore.h"
#import "SGLyricsLibrary.h"
#import "SGChatGPTBatch.h"
#import "Shared/LyricsTranslation/BatchTranslation.h"
#import "Shared/LyricsTranslation/SGChatGPTAccount.h"
#import "Shared/LyricsTranslation/SGChatGPTTranslation.h"

NSNotificationName const SGChatGPTBatchDidChange = @"Vitrine.ChatGPTBatchDidChange";

static NSURL *queueFile(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [support URLByAppendingPathComponent:@"Vitrine/ChatGPTTranslationQueue.json"];
}

static BOOL writePlan(NSDictionary *plan) {
    NSURL *file = queueFile();
    NSFileManager *manager = NSFileManager.defaultManager;
    if (!plan) return ![manager fileExistsAtPath:file.path] || [manager removeItemAtURL:file error:nil];
    NSData *data = [NSJSONSerialization dataWithJSONObject:plan options:0 error:nil];
    return data && [manager createDirectoryAtURL:file.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil] &&
        [data writeToURL:file options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
}

@implementation SGChatGPTBatch {
    NSDictionary *_plan;
    NSString *_activeTrack;
    NSUInteger _generation, _accountRevision;
    BOOL _loaded;
}

+ (SGChatGPTBatch *)shared {
    static SGChatGPTBatch *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [SGChatGPTBatch new]; });
    return shared;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(accountChanged:) name:SGChatGPTAccountDidChange object:nil];
    dispatch_async(SGLibraryQueue(), ^{
        NSDictionary *plan = SGChatGPTDictionary(SGChatGPTJSON([NSData dataWithContentsOfURL:queueFile()]));
        NSArray *tracks = SGChatGPTArray(plan[@"tracks"]);
        BOOL valid = tracks.count && [plan[@"schema"] isEqual:@1] && SGChatGPTString(plan[@"language"]).length &&
            SGChatGPTString(plan[@"account"]).length && [plan[@"cursor"] isKindOfClass:NSNumber.class] &&
            [plan[@"cursor"] unsignedIntegerValue] <= tracks.count;
        for (id track in tracks) if (!SGLibraryTrackID(track)) { valid = NO; break; }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_loaded = YES;
            self->_plan = valid ? plan : nil;
            if (self.pending) {
                [self report:SGL(@"Translation queue paused")];
                if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) [self resumeIfNeeded];
            }
        });
    });
    return self;
}

- (BOOL)pending { return _plan != nil; }

- (void)report:(NSString *)state {
    NSArray *tracks = _plan[@"tracks"];
    _progress = tracks.count ? [NSString stringWithFormat:@"%@ · %lu/%lu", state,
        (unsigned long)[_plan[@"cursor"] unsignedIntegerValue], (unsigned long)tracks.count] : state;
    [NSNotificationCenter.defaultCenter postNotificationName:SGChatGPTBatchDidChange object:self];
}

- (NSError *)canRun {
    if (!_loaded || _running) return SGChatGPTError(SGChatGPTBusy);
    if (!SGChatGPTSaveEnabled()) return [NSError errorWithDomain:SGChatGPTErrorDomain code:SGChatGPTStorage
        userInfo:@{NSLocalizedDescriptionKey: SGL(@"Enable saving translations before starting a queue.")}];
    if (!SGChatGPTChosen() || !SGChatGPTAccount.shared.signedIn) return SGChatGPTError(SGChatGPTSignIn);
    if (!SGChatGPTAccount.shared.planGranted) return SGChatGPTError(SGChatGPTConsent);
    if (SGChatGPTAccount.shared.limited) return SGChatGPTError(SGChatGPTUsageLimit);
    return nil;
}

- (NSString *)accountHash {
    return SGChatGPTAccount.shared.accountBinding;
}

- (NSError *)startTracks:(NSArray<NSString *> *)tracks language:(NSString *)language {
    NSError *error = [self canRun];
    if (error) return error;
    if (_plan) return SGChatGPTError(SGChatGPTBusy);
    NSMutableOrderedSet *checked = [NSMutableOrderedSet orderedSet];
    for (NSString *track in tracks) if (SGLibraryTrackID(track)) [checked addObject:track];
    if (!checked.count || !language.length) return SGChatGPTError(SGChatGPTNoLyrics);
    NSString *account = [self accountHash];
    if (!account.length) return SGChatGPTError(SGChatGPTSignIn);
    _plan = @{@"schema": @1, @"tracks": checked.array, @"language": language, @"account": account,
        @"cursor": @0, @"execution": NSUUID.UUID.UUIDString};
    [self begin];
    return nil;
}

- (NSError *)resume {
    NSError *error = [self canRun];
    if (error) return error;
    if (!_plan) return SGChatGPTError(SGChatGPTNoLyrics);
    NSString *account = [self accountHash];
    if (!account.length) return SGChatGPTError(SGChatGPTSignIn);
    if (![_plan[@"account"] isEqual:account]) {
        NSString *oldStyle = SGChatGPTHash([SGChatGPTAccount.shared.clientID dataUsingEncoding:NSUTF8StringEncoding]);
        if (_plan[@"execution"] || ![_plan[@"account"] isEqual:oldStyle]) return SGChatGPTError(SGChatGPTChanged);
        NSMutableDictionary *updated = [_plan mutableCopy];
        updated[@"account"] = account;
        _plan = updated;
    }
    [self begin];
    return nil;
}

- (void)resumeIfNeeded {
    if (!_loaded || _running || ![_plan[@"resumeOnOpen"] boolValue]) return;
    NSError *error = [self resume];
    if (error) [self report:SGChatGPTErrorText(error)];
}

- (void)begin {
    NSMutableDictionary *plan = [_plan mutableCopy];
    if (!plan[@"execution"]) plan[@"execution"] = NSUUID.UUID.UUIDString;
    plan[@"resumeOnOpen"] = @YES;
    _plan = plan;
    _running = YES;
    _accountRevision = SGChatGPTAccount.shared.revision;
    _generation++;
    [self commitThenContinue];
}

- (void)accountChanged:(NSNotification *)notification {
    if (_running && _accountRevision != SGChatGPTAccount.shared.revision) [self pause];
}

- (void)suspendForBackground {
    if (_running) [self stop:SGL(@"Batch translation paused. Synatify will resume at the current song.")];
}

- (void)stop:(NSString *)reason {
    _running = NO;
    _generation++;
    NSString *track = _activeTrack;
    _activeTrack = nil;
    if (track.length) SGChatGPTCancelQueuedTranslation(track);
    [self report:reason];
}

- (void)pause {
    if (!_running) return;
    NSMutableDictionary *plan = [_plan mutableCopy];
    plan[@"resumeOnOpen"] = @NO;
    _plan = plan;
    [self stop:SGL(@"Translation queue paused")];
    NSUInteger generation = _generation;
    dispatch_async(SGLibraryQueue(), ^{
        if (writePlan(plan)) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation == self->_generation) [self report:SGChatGPTErrorText(SGChatGPTError(SGChatGPTStorage))];
        });
    });
}

- (void)cancel {
    if (!_plan) return;
    [self stop:SGL(@"Translation queue cancelled")];
    _plan = nil;
    dispatch_async(SGLibraryQueue(), ^{
        BOOL ok = writePlan(nil);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok && !self->_plan) [self report:SGChatGPTErrorText(SGChatGPTError(SGChatGPTStorage))];
        });
    });
    [self report:SGL(@"Translation queue cancelled")];
}

- (void)commitThenContinue {
    NSUInteger generation = _generation;
    NSDictionary *plan = _plan;
    dispatch_async(SGLibraryQueue(), ^{
        BOOL stored = writePlan(plan);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self->_generation) return;
            if (!stored) [self stop:SGChatGPTErrorText(SGChatGPTError(SGChatGPTStorage))];
            else [self next];
        });
    });
}

- (void)next {
    if (!SGChatGPTChosen() || !SGChatGPTSaveEnabled() || _accountRevision != SGChatGPTAccount.shared.revision) {
        [self stop:SGChatGPTErrorText(SGChatGPTError(SGChatGPTChanged))];
        return;
    }
    NSArray *tracks = _plan[@"tracks"];
    NSUInteger cursor = [_plan[@"cursor"] unsignedIntegerValue];
    if (cursor >= tracks.count) {
        NSUInteger generation = _generation;
        dispatch_async(SGLibraryQueue(), ^{
            BOOL stored = writePlan(nil);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != self->_generation) return;
                if (stored) self->_plan = nil;
                [self stop:stored ? SGL(@"Translation queue complete") : SGChatGPTErrorText(SGChatGPTError(SGChatGPTStorage))];
            });
        });
        return;
    }
    NSString *track = tracks[cursor], *language = _plan[@"language"];
    NSString *execution = _plan[@"execution"];
    [self report:SGL(@"Translating songs…")];
    NSUInteger generation = _generation;
    dispatch_async(SGLibraryQueue(), ^{
        NSDictionary *record = [SGLibraryLocalStore() track:track error:nil];
        NSArray *local = SGLibraryTranslationLines(record, NULL);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self->_generation) return;
            void (^ready)(NSArray<SGKaraokeLine *> *) = ^(NSArray *lines) {
                if (generation != self->_generation || self->_activeTrack) return;
                if (!lines.count) { [self advanceTo:cursor + 1]; return; }
                self->_activeTrack = track;
                NSMutableDictionary *song = [record mutableCopy] ?: [NSMutableDictionary dictionary];
                song[@"translation_queue_execution"] = execution;
                SGChatGPTTranslate(track, lines, language, song, SGChatGPTQueued,
                    ^(NSArray *translated, SGTranslationSource *source, NSError *error) {
                    if (generation != self->_generation) return;
                    self->_activeTrack = nil;
                    if (error.code == SGChatGPTBusy) {
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                            if (generation == self->_generation) [self next];
                        });
                    } else if (error.code == SGChatGPTNoLyrics) [self advanceTo:cursor + 1];
                    else if (error) [self stop:SGChatGPTErrorText(error)];
                    else [self advanceTo:cursor + 1];
                });
            };
            if (local.count) ready(local);
            else {
                SGBatchFetchTrackLyrics(track, ready);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                    if (generation == self->_generation && !self->_activeTrack &&
                        [self->_plan[@"cursor"] unsignedIntegerValue] == cursor)
                        [self stop:SGChatGPTErrorText(SGChatGPTError(SGChatGPTTimeout))];
                });
            }
        });
    });
}

- (void)advanceTo:(NSUInteger)cursor {
    NSMutableDictionary *plan = [_plan mutableCopy];
    plan[@"cursor"] = @(cursor);
    _plan = plan;
    [self commitThenContinue];
}
@end
