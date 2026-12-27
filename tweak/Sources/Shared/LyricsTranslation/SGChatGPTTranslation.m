#import "SGRemake.h"
#import "Core/SGCore.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "LyricsTranslation.h"
#import "SGChatGPTAccount.h"
#import "SGChatGPTTranslation.h"
#import "SGVietnameseLyrics.h"
#import "SGTranslationAlignment.h"
#import "Shared/LyricsLibrary/SGLibraryModel.h"
#import "Shared/LyricsLibrary/SGLibraryOriginal.h"
#import "Shared/LyricsLibrary/SGLibraryStore.h"
#import "Shared/LyricsSources/LyricsSources.h"

NSNotificationName const SGChatGPTPlayerJobDidChange = @"Vitrine.ChatGPTPlayerJobDidChange";

BOOL SGChatGPTChosen(void) {
    return [[NSUserDefaults.standardUserDefaults stringForKey:SGKeyAITranslator] isEqual:SGChatGPTProvider];
}

BOOL SGChatGPTAutoEnabled(void) {
    return SGChatGPTChosen() && SGFlag(SGChatGPTAutoKey, YES) &&
        SGChatGPTAccount.shared.planGranted && !SGChatGPTAccount.shared.limited;
}

BOOL SGChatGPTSaveEnabled(void) { return SGFlag(SGChatGPTSaveKey, YES); }

NSString *SGChatGPTCurrentPrompt(void) {
    return SGChatGPTPromptFromDefaults(NSUserDefaults.standardUserDefaults);
}

NSString *SGChatGPTErrorText(NSError *error) {
    if (!error) return nil;
    NSString *description;
    switch ((SGChatGPTErrorCode)error.code) {
        case SGChatGPTConnection: description = @"Could not reach OpenAI. Check your connection and try again."; break;
        case SGChatGPTTimeout: description = @"The ChatGPT request timed out."; break;
        case SGChatGPTSignIn: description = @"Sign in to your ChatGPT account again."; break;
        case SGChatGPTConsent: description = @"ChatGPT plan permission is required."; break;
        case SGChatGPTRestricted: description = @"ChatGPT plan access is unavailable for this account, workspace, or integration."; break;
        case SGChatGPTUsageLimit: description = @"ChatGPT plan usage is paused. Review app limits in ChatGPT settings."; break;
        case SGChatGPTRateLimit: description = @"OpenAI is limiting requests. Wait before continuing."; break;
        case SGChatGPTUnavailable: description = @"ChatGPT plan usage is temporarily unavailable."; break;
        case SGChatGPTModelMissing: description = @"The selected model is unavailable for this ChatGPT account."; break;
        case SGChatGPTContextLimit: description = @"This song exceeds the model's context or response limit."; break;
        case SGChatGPTInvalidOutput: description = @"ChatGPT returned invalid or incomplete lyric lines."; break;
        case SGChatGPTRefused: description = @"ChatGPT declined to translate this input."; break;
        case SGChatGPTCancelled: description = @"Translation or sign-in cancelled."; break;
        case SGChatGPTChanged: description = @"Translation settings changed. Start or resume with the latest prompt."; break;
        case SGChatGPTBusy: description = @"A ChatGPT operation is already running."; break;
        case SGChatGPTStorage: description = @"Vitrine could not securely save this data on your iPhone."; break;
        case SGChatGPTNoLyrics: description = @"No lyrics are available to translate."; break;
        case SGChatGPTInvalidIdentity: description = @"Vitrine could not verify the ChatGPT sign-in response."; break;
        case SGChatGPTRevokeUnconfirmed: description = @"Signed out here. Confirm disconnection in ChatGPT settings."; break;
        default: description = @"OpenAI did not accept this request."; break;
    }
    NSString *message = SGL(description);
    NSString *requestID = SGChatGPTString(error.userInfo[@"request_id"]);
    return requestID.length ? [NSString stringWithFormat:@"%@\n%@ %@", message, SGL(@"Request ID"), requestID] : message;
}

static NSArray<NSDictionary *> *songRows(NSArray<SGKaraokeLine *> *lines) {
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:lines.count];
    NSCharacterSet *whitespace = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    for (SGKaraokeLine *line in lines) {
        NSString *text = SGKaraokeLineText(line) ?: @"";
        NSString *bare = [text stringByTrimmingCharactersInSet:whitespace];
        NSString *sung = [bare stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"♪♫♬♩ "]];
        [rows addObject:@{@"id": @(rows.count), @"text": text, @"empty": @(!sung.length),
            @"start_ms": @(line.start), @"end_ms": @(line.end), @"timing": @(line.timing)}];
    }
    return rows;
}

NSArray<NSDictionary *> *SGChatGPTExpandedRows(NSArray<SGKaraokeLine *> *lines) {
    NSArray *main = songRows(lines);
    if (!SGFlag(SGChatGPTBackingKey, YES)) return main;
    NSMutableArray *rows = [main mutableCopy];
    for (NSUInteger i = 0; i < lines.count && rows.count < 4000; i++) {
        SGKaraokeLine *backing = lines[i].backing;
        if (!backing.words.count) continue;
        NSMutableDictionary *entry = [songRows(@[backing]).firstObject mutableCopy];
        if ([entry[@"empty"] boolValue]) continue;
        entry[@"id"] = @(rows.count);
        entry[@"backing_of"] = @(i);
        [rows addObject:entry];
    }
    return rows;
}

// An automatic job preserves explicit manual edits and previously saved AI translations.
// Provider text is a fallback, not proof that the chosen AI has translated the song.
static NSArray *automaticRetained(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines, NSArray *rows) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    double threshold = [prefs doubleForKey:SGChatGPTExcludedLanguageThresholdKey];
    if (SGFlag(SGChatGPTExclusionEnabledKey, YES) && SGChatGPTAutoExcluded(rows, [prefs stringArrayForKey:SGChatGPTExcludedLanguagesKey], threshold ?: .75)) return nil;
    NSArray *manual = SGLyricsResolvedManualTranslations(track, language, lines);
    BOOL preferAI = SGFlag(SGChatGPTPreferAIKey, YES);
    NSDictionary *saved = preferAI ? SGChatGPTSavedRecord(track, language) : nil;
    NSArray *known = saved ? SGLyricsResolvedSavedTranslations(track, language, lines) : nil;
    NSArray *backingSaved = SGChatGPTArray(saved[@"backing_rows"]);
    BOOL vietnamese = SGVietnameseTranslationTarget(language);
    NSArray *eligible = vietnamese ? SGVietnameseTranslationRows(rows,
        SGChatGPTAutoExcluded(rows, @[@"vi"], .50) ? @"vi" : nil) : rows;
    NSSet *targetIDs = [NSSet setWithArray:[eligible valueForKey:@"id"]];
    NSMutableArray *retained = [NSMutableArray arrayWithCapacity:rows.count];
    for (NSUInteger i = 0; i < rows.count; i++) {
        NSDictionary *row = rows[i];
        NSNumber *parent = row[@"backing_of"];
        BOOL backing = parent != nil;
        NSUInteger owner = backing ? parent.unsignedIntegerValue : i;
        if (owner >= lines.count) { [retained addObject:@""]; continue; }
        NSString *edit = !backing && manual.count == lines.count ? SGChatGPTString(manual[i]) : nil;
        SGKaraokeLine *line = backing ? lines[owner].backing : lines[owner];
        NSString *existing = line.translation;
        NSString *savedAI = !backing && known.count == lines.count ? SGChatGPTString(known[i]) : nil;
        if (backing) {
            for (NSDictionary *entry in backingSaved) {
                if ([entry[@"parent"] isEqual:@(owner)] && [entry[@"text"] isEqual:row[@"text"]] &&
                    [entry[@"start_ms"] isEqual:row[@"start_ms"]] && [entry[@"main_text"] isEqual:rows[owner][@"text"]]) {
                    savedAI = SGChatGPTString(entry[@"translation"]); break;
                }
            }
        }
        if (edit) [retained addObject:edit];
        else if ([row[@"empty"] boolValue] || ![targetIDs containsObject:row[@"id"]]) [retained addObject:@""];
        else if (preferAI && savedAI.length) [retained addObject:savedAI];
        else if (!preferAI && [existing stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length)
            [retained addObject:existing];
        else [retained addObject:NSNull.null];
    }
    return retained;
}

BOOL SGChatGPTAutoNeedsTranslation(NSString *track, NSArray<SGKaraokeLine *> *lines, NSString *language) {
    if (!lines.count || !language.length) return NO;
    return [automaticRetained(track, language, lines, SGChatGPTExpandedRows(lines)) containsObject:NSNull.null];
}

NSString *SGChatGPTLyricsHash(NSArray<SGKaraokeLine *> *lines) {
    if (!lines.count) return nil;
    return SGChatGPTJSONHash(songRows(lines));
}

void SGChatGPTApplyTranslation(NSArray<SGKaraokeLine *> *lines, NSArray<NSString *> *translations) {
    NSArray *rows = SGChatGPTExpandedRows(lines);
    if (translations.count != lines.count && translations.count != rows.count) return;
    for (id text in translations) if (!SGChatGPTString(text)) return;
    for (NSUInteger i = 0; i < translations.count; i++) {
        NSNumber *parent = rows[i][@"backing_of"];
        SGKaraokeLine *line = parent ? lines[parent.unsignedIntegerValue].backing : lines[i];
        line.translation = translations[i].length ? translations[i] : nil;
        line.translationMade = translations[i].length > 0;
    }
}

typedef void (^SGChatGPTStreamDone)(SGChatGPTStream *, NSHTTPURLResponse *, NSError *);
@interface SGChatGPTStreamRequest : NSObject <NSURLSessionDataDelegate>
- (NSURLSessionTask *)send:(NSURLRequest *)request done:(SGChatGPTStreamDone)done;
@end

@implementation SGChatGPTStreamRequest {
    SGChatGPTStream *_stream;
    NSMutableData *_httpBody;
    NSHTTPURLResponse *_http;
    SGChatGPTStreamDone _done;
}
- (NSURLSessionTask *)send:(NSURLRequest *)request done:(SGChatGPTStreamDone)done {
    _stream = [SGChatGPTStream new];
    _httpBody = [NSMutableData data];
    _done = [done copy];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:SGChatGPTSessionConfig(request.timeoutInterval) delegate:self delegateQueue:nil];
    NSURLSessionTask *task = [session dataTaskWithRequest:request];
    [task resume];
    [session finishTasksAndInvalidate];
    return task;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
    newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion { completion(nil); }

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response
    completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    _http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
    completion(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (_http.statusCode != 200) {
        if (_httpBody.length + data.length <= 65536) [_httpBody appendData:data];
        return;
    }
    [_stream append:data];
    if (_stream.error || _stream.completed) [task cancel];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    NSError *problem = nil;
    if (_http.statusCode && _http.statusCode != 200) {
        problem = SGChatGPTResponseError(SGChatGPTJSON(_httpBody), _http.statusCode,
            [_http valueForHTTPHeaderField:@"x-request-id"], [_http valueForHTTPHeaderField:@"Retry-After"]);
    } else if (_stream.error) {
        NSMutableDictionary *info = [_stream.error.userInfo mutableCopy];
        NSString *requestID = [_http valueForHTTPHeaderField:@"x-request-id"];
        if (requestID.length && requestID.length <= 120 &&
            [requestID rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound) info[@"request_id"] = requestID;
        problem = [NSError errorWithDomain:SGChatGPTErrorDomain code:_stream.error.code userInfo:info];
    } else if (!_stream.completed) {
        [_stream finish];
        problem = error ? SGChatGPTError(error.code == NSURLErrorTimedOut ? SGChatGPTTimeout : SGChatGPTConnection) : _stream.error;
    }
    dispatch_async(dispatch_get_main_queue(), ^{ self->_done(problem ? nil : self->_stream, self->_http, problem); });
}
@end

static NSURL *checkpointFolder(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [support URLByAppendingPathComponent:@"Vitrine/ChatGPTCheckpoints" isDirectory:YES];
}

static dispatch_queue_t checkpointQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("vitrine.chatgpt.checkpoints", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

static NSURL *checkpointURL(NSString *track, NSString *language, NSString *account) {
    return [checkpointFolder() URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@.json",
        SGChatGPTJSONHash(@[track, language]), SGChatGPTJSONHash(@[account])]];
}

static NSDictionary *songInfo(NSString *track, NSDictionary *song) {
    NSMutableDictionary *metadata = [NSMutableDictionary dictionary];
    NSDictionary *local = track.length ? SGLocalFileInfo(track) : nil;
    SPTPlayerTrack *playing = track.length && !local ? SGKaraokeTrackFor(track) : nil;
    NSString *title = SGChatGPTString(song[@"title"]) ?: SGChatGPTString(local[@"title"]) ?: playing.trackTitle;
    NSString *artist = SGChatGPTString(song[@"artist"]) ?: SGChatGPTString(local[@"artist"]) ?: playing.artistName;
    if (!artist.length) {
        NSArray *artists = SGChatGPTArray(song[@"artists"]);
        if (artists.count) artist = [artists componentsJoinedByString:@", "];
    }
    if (title.length) metadata[@"title"] = title;
    if (artist.length) metadata[@"artist"] = artist;
    NSString *language = SGChatGPTString(song[@"language"]);
    if (language.length && ![language isEqual:@"und"]) metadata[@"source_language"] = language;
    return metadata;
}

@interface SGChatGPTJob : NSObject
@property (nonatomic, copy) NSString *track, *language, *prompt, *model, *effort, *requestEffort, *style, *actual, *playerKey, *executionID;
@property (nonatomic, copy) NSString *batchExecutionID;
@property (nonatomic) NSDictionary *song, *recipe, *offlineOriginal;
@property (nonatomic) NSArray<NSDictionary *> *rows, *targets;
@property (nonatomic) NSArray *retained;
@property (nonatomic) NSArray *repairBatch, *repairOriginal;
@property (nonatomic) NSMutableArray *repairValues;
@property (nonatomic) NSArray<NSNumber *> *repairIndices;
@property (nonatomic) NSMutableArray<NSString *> *completed;
@property (nonatomic) NSMutableArray<SGChatGPTTranslationDone> *completions;
@property (nonatomic) NSURLSessionTask *task;
@property (nonatomic) NSURL *checkpoint;
@property (nonatomic) NSUInteger revision, chunk, retries;
@property (nonatomic) BOOL schema, fullContext, saving, force, finished, committing, selective;
@property (nonatomic) SGChatGPTTranslationMode mode;
- (void)begin;
- (void)finish:(NSArray *)lines source:(SGTranslationSource *)source error:(NSError *)error;
@end

static SGChatGPTJob *currentJob;
static NSArray<NSString *> *recentLines;
static NSDictionary *recentRecipe;
static SGTranslationSource *recentSource;
static void playerFinished(SGChatGPTJob *job, NSError *error);
static void startNextPlayerJob(void);

@implementation SGChatGPTJob

- (BOOL)settingsMatch {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    return _revision == SGChatGPTAccount.shared.revision && (SGChatGPTChosen() || _mode == SGChatGPTPreview) &&
        [_prompt isEqual:SGChatGPTCurrentPrompt()] && _fullContext == SGFlag(SGChatGPTFullContextKey, YES) &&
        [_effort isEqual:[prefs stringForKey:SGChatGPTEffortKey] ?: @""] &&
        _saving == (_mode != SGChatGPTPreview && SGChatGPTSaveEnabled());
}

- (void)finish:(NSArray *)lines source:(SGTranslationSource *)source error:(NSError *)error {
    if (_finished) return;
    _finished = YES;
    [_task cancel];
    _task = nil;
    if (currentJob == self) currentJob = nil;
    if (_mode <= SGChatGPTAutomatic) SGRemakeReport(_track,error);
    if (_playerKey) playerFinished(self, error);
    NSArray *completions = [_completions copy];
    [_completions removeAllObjects];
    for (SGChatGPTTranslationDone done in completions) done(lines, source, error);
    startNextPlayerJob();
}

- (void)begin {
    [SGChatGPTAccount.shared modelsRefreshing:NO done:^(NSArray *catalog, NSError *error) {
        if (self->_finished) return;
        if (error || ![self settingsMatch]) {
            [self finish:nil source:nil error:error ?: SGChatGPTError(SGChatGPTChanged)];
            return;
        }
        NSString *selection = [NSUserDefaults.standardUserDefaults stringForKey:SGChatGPTModelKey];
        NSDictionary *model = SGChatGPTTranslationModel(catalog, selection, self->_effort);
        NSArray *efforts = SGChatGPTModelEfforts(model);
        self->_model = SGChatGPTString(model[@"slug"]);
        if (!self->_model || (self->_effort.length && ![efforts containsObject:self->_effort])) {
            [self finish:nil source:nil error:SGChatGPTError(SGChatGPTModelMissing)];
            return;
        }
        self->_requestEffort = self->_effort;
        if (!self->_requestEffort.length) {
            for (NSString *level in @[@"low", @"minimal", @"none"]) {
                if (![efforts containsObject:level]) continue;
                self->_requestEffort = level;
                break;
            }
        }
        [self startTranslation];
    }];
}

- (void)startTranslation {
    if (_finished) return;
    if (_mode == SGChatGPTAutomatic && (!SGChatGPTAutoEnabled() || !SGRemakeAutoNetwork())) {
        [self finish:nil source:nil error:SGChatGPTError(SGChatGPTConnection)]; return;
    }
    if (![self configurationStillMatches]) {
        [self finish:nil source:nil error:SGChatGPTError(SGChatGPTChanged)];
        return;
    }
    NSString *track = _track ?: @"";
    NSMutableDictionary *recipe = [SGChatGPTRecipe(track, _language, _model, _requestEffort,
        _style, _prompt, _rows, _fullContext) mutableCopy];
    if (!recipe) { [self finish:nil source:nil error:SGChatGPTError(SGChatGPTUnsupportedRequest)]; return; }
    if (_selective) recipe[@"bulk_vi"] = @1;
    if (_retained) recipe[@"retained_hash"] = SGChatGPTJSONHash(_retained);
    _recipe = recipe;
    NSString *binding = SGChatGPTAccount.shared.accountBinding ?: SGChatGPTAccount.shared.clientID;
    NSString *execution = _executionID ?: _batchExecutionID;
    if (execution) binding = [binding stringByAppendingFormat:@".%@", execution];
    if (_saving && track.length && binding.length) _checkpoint = checkpointURL(track, _language, binding);
    [self restoreAndStart];
}

- (BOOL)configurationStillMatches {
    if (![self settingsMatch]) return NO;
    NSString *selection = [NSUserDefaults.standardUserDefaults stringForKey:SGChatGPTModelKey];
    NSString *slug = SGChatGPTString(SGChatGPTTranslationModel(SGChatGPTAccount.shared.models, selection, _effort)[@"slug"]);
    return [_model isEqual:slug];
}

- (void)restoreAndStart {
    BOOL canReuse = !_retained && !_force && (_mode == SGChatGPTAutomatic || (_mode == SGChatGPTQueued && SGLyricsBatchSkipSaved()));
    if (canReuse && [recentRecipe isEqual:_recipe]) {
        [self finish:recentLines source:recentSource error:nil];
        return;
    }
    if ((canReuse || _executionID || _batchExecutionID) && _track.length) {
        NSDictionary *saved = SGChatGPTSavedRecord(_track, _language), *metadata = SGChatGPTDictionary(saved[@"metadata"]);
        NSArray *translated = SGChatGPTArray(saved[@"expanded_ordered"]) ?: SGChatGPTArray(saved[@"ordered"]);
        BOOL match = metadata && translated.count == _rows.count;
        NSArray *required = _mode == SGChatGPTQueued ? @[@"track_id", @"language", @"lyrics_hash"] : _recipe.allKeys;
        for (NSString *key in required) if (![_recipe[key] isEqual:metadata[key]]) { match = NO; break; }
        if (match && !canReuse)
            match = [_executionID isEqual:metadata[@"player_job_id"]] || [_batchExecutionID isEqual:metadata[@"batch_job_id"]];
        if (match) {
            SGTranslationSource *source = [SGTranslationSource by:SGChatGPTProvider model:metadata[@"model"]
                made:[NSDate dateWithTimeIntervalSince1970:[saved[@"made"] doubleValue]] metadata:metadata];
            [self finish:translated source:source error:nil];
            return;
        }
    }
    if (!_checkpoint) { [self restoreProgress:nil]; return; }
    NSURL *file = _checkpoint;
    BOOL force = _force && !_executionID;
    dispatch_async(checkpointQueue(), ^{
        if (force) [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        NSDictionary *part = force ? nil : SGChatGPTDictionary(SGChatGPTJSON([NSData dataWithContentsOfURL:file]));
        dispatch_async(dispatch_get_main_queue(), ^{ if (!self->_finished) [self restoreProgress:part]; });
    });
}

- (void)restoreProgress:(NSDictionary *)part {
    NSArray *done = SGChatGPTArray(part[@"validated_lines"]);
    NSString *actual = SGChatGPTString(part[@"actual_model"]);
    if (done.count <= _targets.count && done.count > 0 && actual.length && [part[@"recipe"] isEqual:_recipe]) {
        NSMutableArray *output = [NSMutableArray arrayWithCapacity:done.count];
        for (NSUInteger i = 0; i < done.count; i++) {
            [output addObject:@{@"id": _targets[i][@"id"], @"translation": done[i]}];
        }
        NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"translations": output} options:0 error:nil];
        NSArray *checked = SGChatGPTReadTranslations([[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding],
            [_targets subarrayWithRange:NSMakeRange(0, done.count)]);
        if (checked.count) { [_completed addObjectsFromArray:checked]; _actual = actual; }
    }
    _chunk = _targets.count <= 64 ? _targets.count : _playerKey ? 48u : 64u;
    [self nextReplacing:nil];
}

- (void)checkpointThenContinue {
    if (!_checkpoint) { [self nextReplacing:nil]; return; }
    NSURL *file = _checkpoint;
    NSDictionary *contents = @{@"recipe": _recipe, @"actual_model": _actual, @"validated_lines": [_completed copy]};
    dispatch_async(checkpointQueue(), ^{
        NSData *bytes = [NSJSONSerialization dataWithJSONObject:contents options:0 error:nil];
        NSURL *folder = checkpointFolder();
        BOOL stored = bytes && [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
        if (stored) {
            [folder setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
            stored = [bytes writeToURL:file options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_finished) return;
            if (!stored) [self finish:nil source:nil error:SGChatGPTError(SGChatGPTStorage)];
            else [self nextReplacing:nil];
        });
    });
}

- (void)nextReplacing:(NSString *)rejected {
    if (_finished) return;
    if (_mode == SGChatGPTAutomatic && (!SGChatGPTAutoEnabled() || !SGRemakeAutoNetwork())) {
        [self finish:nil source:nil error:SGChatGPTError(SGChatGPTConnection)]; return;
    }
    if (![self configurationStillMatches]) {
        [self finish:nil source:nil error:SGChatGPTError(SGChatGPTChanged)];
        return;
    }
    if (_completed.count == _targets.count) { [self publish]; return; }
    NSArray *batch = _repairBatch ?: [_targets subarrayWithRange:NSMakeRange(_completed.count, MIN(_chunk, _targets.count - _completed.count))];
    [SGChatGPTAccount.shared accessTokenReplacing:rejected done:^(NSString *token, NSError *error) {
        if (self->_finished) return;
        if (error || ![self configurationStillMatches]) {
            [self finish:nil source:nil error:error ?: SGChatGPTError(SGChatGPTChanged)];
            return;
        }
        NSDictionary *input = SGChatGPTSongInput(self->_song, self->_language, self->_style, self->_rows, batch,
            (self->_selective || self->_retained) ? @[] : self->_completed, self->_fullContext);
        if (self->_selective || self->_retained || self->_repairBatch) {
            NSMutableDictionary *selective = [input mutableCopy];
            if (self->_selective) selective[@"translate_foreign_only"] = @YES;
            if (self->_repairBatch) selective[@"repair_missing"] = @YES;
            if (self->_fullContext && self->_completed.count) {
                NSMutableArray *prior = [NSMutableArray array];
                NSUInteger start = self->_completed.count > 12 ? self->_completed.count - 12 : 0;
                for (NSUInteger i = start; i < self->_completed.count; i++)
                    [prior addObject:@{@"id": self->_targets[i][@"id"], @"translation": self->_completed[i]}];
                selective[@"previous_translations"] = prior;
            }
            input = selective;
        }
        NSDictionary *body = SGChatGPTResponseBody(self->_model, self->_requestEffort, self->_prompt, input, self->_schema);
        NSData *json = body ? [NSJSONSerialization dataWithJSONObject:body options:0 error:nil] : nil;
        if (!json.length || json.length > 512 * 1024) {
            [self finish:nil source:nil error:SGChatGPTError(SGChatGPTContextLimit)];
            return;
        }
        NSUInteger timeout = [NSUserDefaults.standardUserDefaults integerForKey:SGKeyAITimeout];
        NSURL *url = [NSURL URLWithString:[SGChatGPTResource stringByAppendingString:@"/responses"]];
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
        request.timeoutInterval = timeout ? MIN(MAX(timeout, 30u), 300u) : 120;
        request.HTTPMethod = @"POST";
        request.HTTPBody = json;
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [request setValue:@"text/event-stream" forHTTPHeaderField:@"Accept"];
        [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
        self->_task = [[SGChatGPTStreamRequest new] send:request done:^(SGChatGPTStream *stream, NSHTTPURLResponse *http, NSError *error) {
            self->_task = nil;
            if (self->_finished) return;
            if (![self configurationStillMatches]) { [self finish:nil source:nil error:SGChatGPTError(SGChatGPTChanged)]; return; }
            if (error.code == SGChatGPTSignIn && !rejected && http.statusCode == 401) {
                [self nextReplacing:token];
                return;
            }
            NSArray *translations = stream ? SGChatGPTReadTranslations(stream.text, batch) : nil;
            // A valid response with missing meaningful text gets one targeted repair.
            // Keep the already valid rows; never publish missing IDs as completed.
            if (!translations && stream && !self->_repairBatch && SGFlag(SGChatGPTRepairKey, YES)) {
                NSArray *partial = SGChatGPTReadPartialTranslations(stream.text, batch);
                NSMutableArray *missing = [NSMutableArray array], *indices = [NSMutableArray array];
                for (NSUInteger i = 0; i < partial.count; i++) {
                    if (partial[i] == NSNull.null) { [missing addObject:batch[i]]; [indices addObject:@(i)]; }
                }
                if (missing.count && missing.count < batch.count) {
                    if (self->_actual && ![self->_actual isEqual:stream.model]) {
                        [self finish:nil source:nil error:SGChatGPTError(SGChatGPTModelMissing)]; return;
                    }
                    self->_actual = stream.model;
                    self->_repairOriginal = batch;
                    self->_repairValues = [partial mutableCopy];
                    self->_repairIndices = indices; self->_repairBatch = missing;
                    [SGChatGPTAccount.shared noteCompletedInference];
                    [self nextReplacing:nil]; return;
                }
            }
            if (translations) {
                for (NSUInteger i = 0; i < translations.count; i++) {
                    NSUInteger index = [batch[i][@"id"] unsignedIntegerValue];
                    NSString *text = self->_rows[index][@"text"];
                    NSString *translation = translations[i];
                    if ((index + 1 < self->_rows.count && SGTranslationContainsMergedOriginal(translation, text, self->_rows[index + 1][@"text"])) ||
                        (index > 0 && SGTranslationContainsMergedOriginal(translation, text, self->_rows[index - 1][@"text"]))) {
                        translations = nil;
                        break;
                    }
                }
            }
            if (stream) [SGChatGPTAccount.shared noteCompletedInference];
            if (!translations) {
                [self recover:error ?: SGChatGPTError(SGChatGPTInvalidOutput) status:http.statusCode batchSize:batch.count];
                return;
            }
            if (self->_actual && ![self->_actual isEqual:stream.model]) {
                [self finish:nil source:nil error:SGChatGPTError(SGChatGPTModelMissing)];
                return;
            }
            self->_actual = stream.model;
            if (self->_repairBatch) {
                for (NSUInteger i = 0; i < translations.count; i++)
                    self->_repairValues[self->_repairIndices[i].unsignedIntegerValue] = translations[i];
                translations = [self->_repairValues copy];
                // Also validate the retained half of the repaired batch for literal neighbor spill.
                for (NSUInteger i = 0; i < translations.count; i++) {
                    NSUInteger index = [self->_repairOriginal[i][@"id"] unsignedIntegerValue];
                    NSString *text = self->_rows[index][@"text"], *value = translations[i];
                    if ((index + 1 < self->_rows.count && SGTranslationContainsMergedOriginal(value, text, self->_rows[index+1][@"text"])) ||
                        (index > 0 && SGTranslationContainsMergedOriginal(value, text, self->_rows[index-1][@"text"]))) {
                        [self finish:nil source:nil error:SGChatGPTError(SGChatGPTInvalidOutput)]; return;
                    }
                }
                self->_repairBatch = nil; self->_repairOriginal = nil; self->_repairValues = nil; self->_repairIndices = nil;
            }
            [self->_completed addObjectsFromArray:translations];
            self->_retries = 0;
            [self checkpointThenContinue];
        }];
    }];
}

- (void)recover:(NSError *)error status:(NSInteger)status batchSize:(NSUInteger)count {
    [SGChatGPTAccount.shared noteInferenceError:error];
    if (error.code == SGChatGPTFormatUnsupported && _schema) {
        _schema = NO;
        [self nextReplacing:nil];
        return;
    }
    if (_repairBatch && (error.code == SGChatGPTContextLimit || error.code == SGChatGPTInvalidOutput)) {
        [self finish:nil source:nil error:error]; return;
    }
    if (error.code == SGChatGPTContextLimit && count > 1) {
        _chunk = MAX(count / 2, 1u);
        _retries = 0;
        [self nextReplacing:nil];
        return;
    }
    if (error.code == SGChatGPTInvalidOutput && _retries == 0) {
        _retries++;
        [self nextReplacing:nil];
        return;
    }
    // A connection lost while streaming may have spent allowance. Leave it for an explicit resume.
    if (_retries < 2 && (error.code == SGChatGPTRateLimit || (status >= 500 && error.code == SGChatGPTUnavailable))) {
        NSTimeInterval delay = SGChatGPTRetryDelay(error.userInfo[@"retry_after"], NSDate.date, _retries++);
        if (delay <= 120) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self nextReplacing:nil];
            });
            return;
        }
    }
    [self finish:nil source:nil error:error];
}

- (void)publish {
    NSArray *translations = [_completed copy];
    if (_retained) {
        NSMutableArray *all = [_retained mutableCopy];
        for (NSUInteger i = 0; i < _targets.count; i++)
            all[[_targets[i][@"id"] unsignedIntegerValue]] = translations[i];
        translations = all;
    } else if (_selective) {
        NSMutableArray *all = [NSMutableArray arrayWithCapacity:_rows.count];
        for (NSUInteger i = 0; i < _rows.count; i++) [all addObject:@""];
        for (NSUInteger i = 0; i < _targets.count; i++) {
            NSDictionary *row = _targets[i];
            NSString *translation = translations[i];
            if (translation.length && ![SGTranslationLineKey(translation) isEqual:SGTranslationLineKey(row[@"text"])])
                all[[row[@"id"] unsignedIntegerValue]] = translation;
        }
        BOOL hasTranslation = NO;
        for (NSString *line in all) if (line.length) { hasTranslation = YES; break; }
        if (!hasTranslation) {
            NSURL *checkpoint = _checkpoint;
            if (checkpoint) dispatch_async(checkpointQueue(), ^{ [NSFileManager.defaultManager removeItemAtURL:checkpoint error:nil]; });
            [self finish:nil source:nil error:SGChatGPTError(SGChatGPTNoLyrics)];
            return;
        }
        translations = all;
    }
    NSMutableDictionary *metadata = [_recipe mutableCopy];
    if (_retained) metadata[@"auto_repair"] = @YES;
    if (_executionID) metadata[@"player_job_id"] = _executionID;
    if (_batchExecutionID) metadata[@"batch_job_id"] = _batchExecutionID;
    metadata[@"model"] = _actual;
    metadata[@"artist"] = _song[@"artist"] ?: @"";
    metadata[@"title"] = _song[@"title"] ?: @"";
    metadata[@"complete"] = @YES;
    NSDate *now = NSDate.date;
    metadata[@"timestamp"] = @(now.timeIntervalSince1970);
    SGTranslationSource *source = [SGTranslationSource by:SGChatGPTProvider model:_actual made:now metadata:metadata];
    if (!_saving || !_track.length) {
        if (_mode != SGChatGPTPreview) {
            recentLines = translations; recentRecipe = _recipe; recentSource = source;
        }
        [self finish:translations source:source error:nil];
        return;
    }
    _committing = YES;
    SGChatGPTSaveOrdered(metadata, _rows, translations, ^(SGTranslationSource *saved) {
        self->_committing = NO;
        if (self->_finished) return;
        if (!saved) { [self finish:nil source:nil error:SGChatGPTError(SGChatGPTStorage)]; return; }
        NSURL *checkpoint = self->_checkpoint;
        if (checkpoint) dispatch_async(checkpointQueue(), ^{ [NSFileManager.defaultManager removeItemAtURL:checkpoint error:nil]; });
        recentLines = translations; recentRecipe = self->_recipe; recentSource = saved;
        NSDictionary *original = self->_offlineOriginal;
        if (original) {
            dispatch_async(SGLibraryQueue(), ^{
                SGLibraryStore *store = SGLibraryLocalStore();
                NSDictionary *existing = [store track:original[@"trackId"] error:nil];
                if (!SGLibraryHasNamedLyrics(existing) && [store save:original error:nil]) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [NSNotificationCenter.defaultCenter postNotificationName:SGLibraryDidChange object:original[@"trackId"]];
                    });
                }
            });
        }
        [self finish:translations source:saved error:nil];
        [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:self->_track];
    });
}
@end

static NSMutableDictionary<NSString *, NSDictionary *> *playerIndex;
static NSMutableDictionary<NSString *, SGChatGPTTranslationDone> *playerReplies;
static NSMutableSet<NSString *> *playerDeferred, *playerWriting, *playerRemoved;
static BOOL playerLoaded, playerLoading, playerSuspended;
static NSString *playerReading;

static NSURL *playerDirectory(void) {
    return [checkpointFolder() URLByAppendingPathComponent:@"Player" isDirectory:YES];
}

static NSURL *playerFile(NSString *key) {
    return [playerDirectory() URLByAppendingPathComponent:[key stringByAppendingPathExtension:@"json"]];
}

static NSString *playerKey(NSString *track, NSString *language, NSString *account) {
    return SGLibraryTrackID(track) && language.length && account.length ? SGChatGPTJSONHash(@[track, language, account]) : nil;
}

static NSDictionary *playerSummary(NSDictionary *entry) {
    NSString *track = SGChatGPTString(entry[@"track"]), *language = SGChatGPTString(entry[@"language"]);
    NSString *account = SGChatGPTString(entry[@"account"]), *execution = SGChatGPTString(entry[@"execution"]);
    if (!SGLibraryTrackID(track) || !language.length || account.length != 64 || execution.length != 36 ||
        ![entry[@"created"] isKindOfClass:NSNumber.class] || ![entry[@"schema"] isEqual:@1] ||
        ![entry[@"mode"] isKindOfClass:NSNumber.class] || [entry[@"mode"] unsignedIntegerValue] > SGChatGPTAutomatic) return nil;
    return @{@"track": track, @"language": language, @"account": account, @"execution": execution, @"created": entry[@"created"], @"mode":entry[@"mode"]};
}

static void announcePlayer(NSString *track) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGChatGPTPlayerJobDidChange object:track];
}

static void removePlayer(NSString *key) {
    if (!key) return;
    if (!playerLoaded) [playerRemoved addObject:key];
    [playerIndex removeObjectForKey:key];
    [playerWriting removeObject:key];
    [playerReplies removeObjectForKey:key];
    [playerDeferred removeObject:key];
    NSURL *url = playerFile(key);
    dispatch_async(checkpointQueue(), ^{ [NSFileManager.defaultManager removeItemAtURL:url error:nil]; });
}

static void playerFinished(SGChatGPTJob *job, NSError *error) {
    SGChatGPTErrorCode code = error.code;
    BOOL keep = (playerSuspended && code == SGChatGPTCancelled) || code == SGChatGPTConnection || code == SGChatGPTTimeout ||
        code == SGChatGPTUsageLimit || code == SGChatGPTRateLimit || code == SGChatGPTUnavailable ||
        code == SGChatGPTSignIn || code == SGChatGPTConsent || code == SGChatGPTChanged || code == SGChatGPTStorage;
    if (keep && playerIndex[job.playerKey]) {
        [playerDeferred addObject:job.playerKey];
        if (job.mode == SGChatGPTAutomatic && (code == SGChatGPTConnection || code == SGChatGPTTimeout || code == SGChatGPTUnavailable)) {
            NSString *key = job.playerKey, *execution = job.executionID;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60*NSEC_PER_SEC),dispatch_get_main_queue(), ^{
                if (!playerSuspended && SGRemakeAutoNetwork() && [playerIndex[key][@"execution"] isEqual:execution]) {
                    [playerDeferred removeObject:key]; startNextPlayerJob();
                }
            });
        }
    }
    else {
        removePlayer(job.playerKey);
        NSURL *checkpoint = job.checkpoint;
        if (checkpoint) dispatch_async(checkpointQueue(), ^{ [NSFileManager.defaultManager removeItemAtURL:checkpoint error:nil]; });
    }
    announcePlayer(job.track);
}

static SGChatGPTJob *newJob(NSString *track, NSString *language, NSDictionary *song, NSArray *rows,
                           SGChatGPTTranslationMode mode, NSArray *retained, SGChatGPTTranslationDone done) {
    SGChatGPTJob *job = [SGChatGPTJob new];
    job.track = track;
    job.language = language;
    job.prompt = SGChatGPTCurrentPrompt();
    job.rows = rows;
    job.song = song;
    job.mode = mode;
    job.selective = mode == SGChatGPTQueued && SGVietnameseTranslationTarget(language);
    job.targets = job.selective ? SGVietnameseTranslationRows(rows, song[@"source_language"]) : rows;
    BOOL validRetained = retained.count == rows.count && mode == SGChatGPTAutomatic;
    for (NSUInteger i = 0; validRetained && i < rows.count; i++)
        validRetained = [rows[i][@"id"] isEqual:@(i)] &&
            (retained[i] == NSNull.null || [retained[i] isKindOfClass:NSString.class]);
    if (validRetained) {
        job.retained = retained;
        NSMutableArray *missing = [NSMutableArray array];
        for (NSDictionary *row in rows)
            if (retained[[row[@"id"] unsignedIntegerValue]] == NSNull.null) [missing addObject:row];
        job.targets = missing;
    }
    job.revision = SGChatGPTAccount.shared.revision;
    job.completed = [NSMutableArray arrayWithCapacity:job.targets.count];
    job.completions = [NSMutableArray array];
    if (done) [job.completions addObject:[done copy]];
    job.schema = YES;
    job.force = mode == SGChatGPTRetranslate;
    job.saving = mode != SGChatGPTPreview && SGChatGPTSaveEnabled();
    job.fullContext = SGFlag(SGChatGPTFullContextKey, YES);
    job.style = @"prompt";
    job.effort = [NSUserDefaults.standardUserDefaults stringForKey:SGChatGPTEffortKey] ?: @"";
    return job;
}

static void initPlayerIndex(void) {
    if (playerIndex) return;
    playerIndex = [NSMutableDictionary dictionary];
    playerReplies = [NSMutableDictionary dictionary];
    playerWriting = [NSMutableSet set];
    playerDeferred = [NSMutableSet set];
    playerRemoved = [NSMutableSet set];
}

static void startNextPlayerJob(void) {
    SGChatGPTAccount *account = SGChatGPTAccount.shared;
    NSString *binding = account.accountBinding;
    if (!playerLoaded || playerSuspended || playerReading || currentJob || !binding.length || !account.planGranted ||
        account.limited || !SGChatGPTChosen() || !SGChatGPTSaveEnabled()) return;
    NSString *key;
    for (NSString *candidate in playerIndex) {
        NSDictionary *entry = playerIndex[candidate];
        if ([playerDeferred containsObject:candidate] || [playerWriting containsObject:candidate] || ![entry[@"account"] isEqual:binding]) continue;
        if ([entry[@"mode"] unsignedIntegerValue] == SGChatGPTAutomatic && (!SGChatGPTAutoEnabled() || !SGRemakeAutoNetwork())) continue;
        if (!key || [entry[@"created"] compare:playerIndex[key][@"created"]] == NSOrderedAscending) key = candidate;
    }
    if (!key) return;
    playerReading = key;
    NSDictionary *expected = playerIndex[key];
    dispatch_async(checkpointQueue(), ^{
        NSDictionary *entry = SGChatGPTDictionary(SGChatGPTJSON([NSData dataWithContentsOfURL:playerFile(key)]));
        NSArray *rows = SGChatGPTArray(entry[@"rows"]);
        dispatch_async(dispatch_get_main_queue(), ^{
            playerReading = nil;
            NSDictionary *summary = playerIndex[key];
            if (summary != expected || ![summary[@"execution"] isEqual:entry[@"execution"]] || !rows.count || rows.count > 4000) {
                if (summary == expected) {
                    SGChatGPTTranslationDone done = playerReplies[key];
                    removePlayer(key);
                    announcePlayer(summary[@"track"]);
                    if (done) done(nil, nil, SGChatGPTError(SGChatGPTStorage));
                }
                startNextPlayerJob();
                return;
            }
            if (currentJob || playerSuspended || ![binding isEqual:SGChatGPTAccount.shared.accountBinding] ||
                !SGChatGPTChosen() || !SGChatGPTSaveEnabled()) return;
            if ([entry[@"mode"] unsignedIntegerValue] == SGChatGPTAutomatic && (!SGChatGPTAutoEnabled() || !SGRemakeAutoNetwork())) {
                startNextPlayerJob(); return;
            }
            SGChatGPTJob *job = newJob(summary[@"track"], summary[@"language"], SGChatGPTDictionary(entry[@"song"]) ?: @{},
                rows, [entry[@"mode"] unsignedIntegerValue], SGChatGPTArray(entry[@"retained"]), playerReplies[key]);
            [playerReplies removeObjectForKey:key];
            if (job.mode == SGChatGPTAutomatic) {
                NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
                double threshold = [prefs doubleForKey:SGChatGPTExcludedLanguageThresholdKey];
                if (SGFlag(SGChatGPTExclusionEnabledKey, YES) && SGChatGPTAutoExcluded(rows, [prefs stringArrayForKey:SGChatGPTExcludedLanguagesKey], threshold ?: .75)) {
                    removePlayer(key);
                    announcePlayer(job.track);
                    [job finish:nil source:nil error:nil];
                    return;
                }
            }
            job.playerKey = key;
            job.executionID = summary[@"execution"];
            job.offlineOriginal = SGChatGPTDictionary(entry[@"original"]);
            currentJob = job;
            announcePlayer(job.track);
            [job begin];
        });
    });
}

static void loadPlayerJobs(void) {
    initPlayerIndex();
    if (playerLoaded) { startNextPlayerJob(); return; }
    if (playerLoading) return;
    playerLoading = YES;
    dispatch_async(checkpointQueue(), ^{
        NSMutableDictionary *loaded = [NSMutableDictionary dictionary];
        for (NSURL *file in [NSFileManager.defaultManager contentsOfDirectoryAtURL:playerDirectory()
             includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil]) @autoreleasepool {
            NSDictionary *summary = playerSummary(SGChatGPTDictionary(SGChatGPTJSON([NSData dataWithContentsOfURL:file])));
            NSString *key = playerKey(summary[@"track"], summary[@"language"], summary[@"account"]);
            if (key && [file.lastPathComponent isEqual:[key stringByAppendingPathExtension:@"json"]]) loaded[key] = summary;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            for (NSString *key in loaded) if (!playerIndex[key] && ![playerRemoved containsObject:key]) playerIndex[key] = loaded[key];
            [playerRemoved removeAllObjects];
            playerLoading = NO;
            playerLoaded = YES;
            announcePlayer(nil);
            startNextPlayerJob();
        });
    });
}

static void enqueuePlayerJob(NSString *key, NSString *account, NSString *track, NSString *language, NSArray *rows,
                             NSDictionary *song, NSDictionary *original, SGChatGPTTranslationMode mode, NSArray *retained, SGChatGPTTranslationDone done) {
    initPlayerIndex();
    if (!playerLoaded) {
        loadPlayerJobs();
        dispatch_async(checkpointQueue(), ^{
            dispatch_async(dispatch_get_main_queue(), ^{
                enqueuePlayerJob(key, account, track, language, rows, song, original, mode, retained, done);
            });
        });
        return;
    }
    if (playerIndex[key]) {
        [playerDeferred removeObject:key];
        loadPlayerJobs();
        done(nil, nil, nil);
        return;
    }
    NSMutableDictionary *entry = [@{@"schema": @1, @"mode": @(mode), @"track": track, @"language": language,
        @"account": account, @"execution": NSUUID.UUID.UUIDString, @"created": @(NSDate.date.timeIntervalSince1970),
        @"rows": rows, @"song": song} mutableCopy];
    if (original) entry[@"original"] = original;
    if (retained) entry[@"retained"] = retained;
    NSDictionary *summary = playerSummary(entry);
    BOOL immediate = !playerIndex.count && !currentJob && !playerSuspended;
    playerIndex[key] = summary;
    [playerWriting addObject:key];
    if (immediate) playerReplies[key] = [done copy];
    announcePlayer(track);
    dispatch_async(checkpointQueue(), ^{
        NSURL *directory = playerDirectory();
        NSData *bytes = [NSJSONSerialization dataWithJSONObject:entry options:0 error:nil];
        BOOL stored = bytes && [NSFileManager.defaultManager createDirectoryAtURL:directory
            withIntermediateDirectories:YES attributes:nil error:nil] &&
            [bytes writeToURL:playerFile(key) options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
        if (stored) [directory setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (playerIndex[key] != summary) {
                done(nil, nil, SGChatGPTError(SGChatGPTCancelled));
                return;
            }
            [playerWriting removeObject:key];
            if (!stored) {
                removePlayer(key);
                announcePlayer(track);
                done(nil, nil, SGChatGPTError(SGChatGPTStorage));
                return;
            }
            if (!immediate) done(nil, nil, nil);
            loadPlayerJobs();
        });
    });
}

void SGChatGPTResumePlayerJobs(void) {
    playerSuspended = NO;
    [playerDeferred removeAllObjects];
    loadPlayerJobs();
}

void SGChatGPTSuspendPlayerJobs(void) {
    playerSuspended = YES;
    if (currentJob.playerKey && !currentJob.committing)
        [currentJob finish:nil source:nil error:SGChatGPTError(SGChatGPTCancelled)];
}

SGChatGPTPlayerJobState SGChatGPTPlayerState(NSString *track, NSString *language) {
    if (currentJob && currentJob.mode <= SGChatGPTAutomatic && [currentJob.track isEqual:track] &&
        [currentJob.language isEqual:language]) return SGChatGPTPlayerRunning;
    NSString *key = playerKey(track, language, SGChatGPTAccount.shared.accountBinding);
    return key && playerIndex[key] ? SGChatGPTPlayerPending : SGChatGPTPlayerIdle;
}

void SGChatGPTTranslate(NSString *track, NSArray<SGKaraokeLine *> *lines, NSString *language, NSDictionary *song,
                      SGChatGPTTranslationMode mode, SGChatGPTTranslationDone done) {
    if (track.length && mode != SGChatGPTPreview && SGRemakeLocked(track,language)) {
        done(nil,nil,SGChatGPTError(SGChatGPTStorage)); return;
    }
    if (!lines.count || !language.length) { done(nil, nil, SGChatGPTError(SGChatGPTNoLyrics)); return; }
    if (lines.count > 4000) { done(nil, nil, SGChatGPTError(SGChatGPTContextLimit)); return; }
    NSArray *rows = SGChatGPTExpandedRows(lines);
    if (![[rows valueForKey:@"empty"] containsObject:@NO]) { done(nil, nil, SGChatGPTError(SGChatGPTNoLyrics)); return; }
    NSArray *retained = mode == SGChatGPTAutomatic ? automaticRetained(track, language, lines, rows) : nil;
    if (mode == SGChatGPTAutomatic && ![retained containsObject:NSNull.null]) { done(nil, nil, nil); return; }
    NSDictionary *info = songInfo(track, song);
    NSString *binding = SGChatGPTAccount.shared.accountBinding;
    NSString *key = playerKey(track, language, binding);
    if (mode <= SGChatGPTAutomatic && key && SGChatGPTSaveEnabled() && SGChatGPTChosen() && SGChatGPTAccount.shared.planGranted) {
        NSDictionary *original = nil;
        if ([info[@"title"] length] && [info[@"artist"] length]) {
            NSDictionary *trackInfo = @{@"trackId": track, @"uri": [@"spotify:track:" stringByAppendingString:track],
                @"title": info[@"title"], @"artists": @[info[@"artist"]]};
            original = SGLibraryOriginalFromLines(trackInfo, lines, SGLyricsCreditFor(track));
        }
        enqueuePlayerJob(key, binding, track, language, rows, info, original, mode, retained, done);
        return;
    }
    NSString *prompt = SGChatGPTCurrentPrompt();
    if (currentJob) {
        if (mode == currentJob.mode && ((track == currentJob.track) || [track isEqual:currentJob.track]) &&
            [language isEqual:currentJob.language] && [rows isEqual:currentJob.rows] && [prompt isEqual:currentJob.prompt] &&
            currentJob.revision == SGChatGPTAccount.shared.revision) {
            [currentJob.completions addObject:[done copy]];
        } else {
            done(nil, nil, SGChatGPTError(SGChatGPTBusy));
        }
        return;
    }
    SGChatGPTJob *job = newJob(track, language, info, rows, mode, retained, done);
    if (!job.targets.count) { done(nil, nil, SGChatGPTError(SGChatGPTNoLyrics)); return; }
    if (mode == SGChatGPTQueued) {
        job.batchExecutionID = SGChatGPTString(song[@"translation_queue_execution"]);
        if (SGLyricsBatchSkipSaved() && SGLyricsHasSavedTranslation(track, language)) {
            NSArray *saved = SGLyricsResolvedSavedTranslations(track, language, lines);
            BOOL covered = saved.count == rows.count;
            for (NSDictionary *target in job.targets) {
                NSUInteger index = [target[@"id"] unsignedIntegerValue];
                if (![target[@"empty"] boolValue] && (!covered || ![saved[index] isKindOfClass:NSString.class])) {
                    covered = NO;
                    break;
                }
            }
            if (covered) { done(nil, nil, nil); return; }
        }
    }
    if (job.saving && mode != SGChatGPTQueued && SGLibraryTrackID(track) && [job.song[@"title"] length] && [job.song[@"artist"] length]) {
        NSDictionary *trackInfo = @{@"trackId": track, @"uri": [@"spotify:track:" stringByAppendingString:track],
            @"title": job.song[@"title"], @"artists": @[job.song[@"artist"]]};
        job.offlineOriginal = SGLibraryOriginalFromLines(trackInfo, lines, SGLyricsCreditFor(track));
    }
    currentJob = job;
    [job begin];
}

void SGChatGPTCancelTranslation(NSString *track) {
    if (!currentJob.committing && (!track || [currentJob.track isEqual:track]))
        [currentJob finish:nil source:nil error:SGChatGPTError(SGChatGPTCancelled)];
}

void SGChatGPTCancelQueuedTranslation(NSString *track) {
    if (currentJob.mode == SGChatGPTQueued) SGChatGPTCancelTranslation(track);
}

void SGChatGPTCancelPlayerJob(NSString *track, NSString *language) {
    NSString *key = playerKey(track, language, SGChatGPTAccount.shared.accountBinding);
    if (currentJob.committing && [currentJob.playerKey isEqual:key]) return;
    if (key && playerIndex[key]) {
        SGChatGPTTranslationDone done = [playerWriting containsObject:key] ? nil : playerReplies[key];
        removePlayer(key);
        announcePlayer(track);
        if (done) done(nil, nil, SGChatGPTError(SGChatGPTCancelled));
    }
    if (currentJob && currentJob.mode <= SGChatGPTAutomatic && [currentJob.language isEqual:language])
        SGChatGPTCancelTranslation(track);
}

void SGChatGPTResumePlayerJob(NSString *track, NSString *language) {
    NSString *key = playerKey(track, language, SGChatGPTAccount.shared.accountBinding);
    if (!key) return;
    [playerDeferred removeObject:key];
    loadPlayerJobs();
}

void SGChatGPTForgetJobs(NSString *track, NSString *language) {
    if (track) SGChatGPTCancelPlayerJob(track, language);
    else SGChatGPTCancelTranslation(nil);
    if (!track || ([recentRecipe[@"track_id"] isEqual:track] && [recentRecipe[@"language"] isEqual:language])) {
        recentRecipe = nil; recentLines = nil; recentSource = nil;
    }
    NSURL *folder = checkpointFolder();
    NSString *prefix = track.length && language.length ? [SGChatGPTJSONHash(@[track, language]) stringByAppendingString:@"."] : nil;
    for (NSString *key in [playerIndex.allKeys copy]) {
        NSDictionary *entry = playerIndex[key];
        if (!track || ([entry[@"track"] isEqual:track] && [entry[@"language"] isEqual:language])) removePlayer(key);
    }
    announcePlayer(track);
    dispatch_async(checkpointQueue(), ^{
        for (NSURL *file in [NSFileManager.defaultManager contentsOfDirectoryAtURL:playerDirectory()
            includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil]) {
            NSDictionary *entry = playerSummary(SGChatGPTDictionary(SGChatGPTJSON([NSData dataWithContentsOfURL:file])));
            if (!track || ([entry[@"track"] isEqual:track] && [entry[@"language"] isEqual:language]))
                [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        }
        for (NSURL *file in [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil
                                                                            options:NSDirectoryEnumerationSkipsHiddenFiles error:nil]) {
            if ([file.pathExtension isEqual:@"json"] && (!prefix || [file.lastPathComponent hasPrefix:prefix]))
                [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        }
    });
}

void SGChatGPTAskForList(NSString *prompt, NSUInteger count, NSString *things,
                       void (^done)(NSArray<NSString *> *, NSString *)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        SGChatGPTAccount *account = SGChatGPTAccount.shared;
        if (!account.planGranted || account.limited) {
            done(nil, SGL(@"Sign in to ChatGPT Account and grant plan access first."));
            return;
        }
        if (!prompt.length || prompt.length > 48000 || !count || count > 100) {
            done(nil, SGL(@"The DJ request is empty or too large."));
            return;
        }
        NSUInteger revision = account.revision;
        [account modelsRefreshing:NO done:^(NSArray *catalog, NSError *error) {
            if (error || revision != account.revision) { done(nil, SGChatGPTErrorText(error ?: SGChatGPTError(SGChatGPTChanged))); return; }
            NSString *effort = [NSUserDefaults.standardUserDefaults stringForKey:SGChatGPTEffortKey];
            NSDictionary *model = SGChatGPTTranslationModel(catalog, [NSUserDefaults.standardUserDefaults stringForKey:SGChatGPTModelKey], effort);
            NSString *slug = SGChatGPTString(model[@"slug"]);
            if (!slug.length) { done(nil, SGChatGPTErrorText(SGChatGPTError(SGChatGPTModelMissing))); return; }
            [account accessTokenReplacing:nil done:^(NSString *token, NSError *problem) {
                if (problem || !token.length || revision != account.revision) {
                    done(nil, SGChatGPTErrorText(problem ?: SGChatGPTError(SGChatGPTChanged))); return;
                }
                NSString *instructions = [NSString stringWithFormat:@"Respond only with a valid JSON object containing a lines array of up to %lu nonempty strings. Each string must be one requested %@. No markdown, no explanations outside JSON.", (unsigned long)count, things ?: @"items"];
                NSMutableDictionary *body = [@{@"model":slug, @"store":@NO, @"stream":@YES,
                                               @"input":@[@{@"role":@"user", @"content":prompt}],
                                               @"instructions":instructions, @"max_output_tokens":@4096} mutableCopy];
                if (effort.length && [SGChatGPTModelEfforts(model) containsObject:effort]) body[@"reasoning"] = @{@"effort":effort};
                NSData *data = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
                if (!data.length) { done(nil, SGL(@"Could not format the request.")); return; }
                NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[SGChatGPTResource stringByAppendingString:@"/responses"]]];
                request.timeoutInterval = 120;
                request.HTTPMethod = @"POST";
                request.HTTPBody = data;
                [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
                [request setValue:@"text/event-stream" forHTTPHeaderField:@"Accept"];
                [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
                [[SGChatGPTStreamRequest new] send:request done:^(SGChatGPTStream *stream, NSHTTPURLResponse *http, NSError *failure) {
                    if (revision != account.revision) { done(nil, SGChatGPTErrorText(SGChatGPTError(SGChatGPTChanged))); return; }
                    if (failure) { [account noteInferenceError:failure]; done(nil, SGChatGPTErrorText(failure)); return; }
                    NSDictionary *root = SGChatGPTDictionary(SGChatGPTJSON([stream.text dataUsingEncoding:NSUTF8StringEncoding]));
                    NSArray *raw = SGChatGPTArray(root[@"lines"]);
                    NSMutableArray *list = [NSMutableArray array];
                    for (id item in raw) {
                        NSString *value = SGChatGPTString(item);
                        if (!value.length || value.length > 4096) continue;
                        [list addObject:value];
                        if (list.count >= count) break;
                    }
                    if (!list.count) { done(nil,SGL(@"ChatGPT returned no usable DJ results. Try again.")); return; }
                    [account noteCompletedInference];
                    done(list,nil);
                }];
            }];
        }];
    });
}
