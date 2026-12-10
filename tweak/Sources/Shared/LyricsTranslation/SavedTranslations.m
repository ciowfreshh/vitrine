#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Lyrics/Lyrics.h"
#import "LyricsTranslation.h"
#import "SGChatGPTTranslation.h"
#import "Shared/LyricsLibrary/SGLibraryModel.h"

// Retain the existing translation files when upgrading from the cache-based store.
static NSURL *folder(void) {
    static NSURL *folder;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSFileManager *files = NSFileManager.defaultManager;
        NSURL *support = [files URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
        NSURL *caches = [files URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
        NSURL *legacy = [caches URLByAppendingPathComponent:@"Vitrine/Translations" isDirectory:YES];
        NSURL *parent = [support URLByAppendingPathComponent:@"Vitrine" isDirectory:YES];
        NSURL *target = [parent URLByAppendingPathComponent:@"Translations" isDirectory:YES];
        folder = target;
        if ([files fileExistsAtPath:legacy.path] && ![files fileExistsAtPath:target.path]) {
            if (![files createDirectoryAtURL:parent withIntermediateDirectories:YES attributes:nil error:nil] ||
                ![files moveItemAtURL:legacy toURL:target error:nil]) folder = legacy;
        }
    });
    return folder;
}

static NSURL *fileFor(NSString *track, NSString *language) {
    NSCharacterSet *unsafe = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"].invertedSet;
    NSString *tag = [[language componentsSeparatedByCharactersInSet:unsafe] componentsJoinedByString:@"_"];
    return [folder() URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@.json", track, tag]];
}

static NSArray<NSURL *> *files(void) {
    return [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder() includingPropertiesForKeys:@[NSURLContentModificationDateKey, NSURLFileSizeKey]
                                                          options:NSDirectoryEnumerationSkipsHiddenFiles error:nil] ?: @[];
}

NSDictionary<NSString *, NSString *> *SGSavedTranslationLines(id json, SGTranslationSource **source) {
    if (![json isKindOfClass:NSDictionary.class]) return nil;
    id lines = json[@"lines"];
    if (![lines isKindOfClass:NSDictionary.class]) {
        if (source) *source = [SGTranslationSource by:nil model:nil made:nil];   // saved before sources were kept
        return json;
    }
    id by = json[@"by"], model = json[@"model"], made = json[@"made"];
    if (source) *source = [SGTranslationSource by:[by isKindOfClass:NSString.class] ? by : nil model:[model isKindOfClass:NSString.class] ? model : nil
                                 made:[made isKindOfClass:NSNumber.class] ? [NSDate dateWithTimeIntervalSince1970:[made doubleValue]] : nil
                           metadata:SGChatGPTDictionary(json[@"metadata"])];
    return lines;
}

SGTranslationSource *SGLyricsSyncSavedTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines) {
    if (!track.length || !language.length || !lines.count) return nil;
    id json = SGChatGPTJSON([NSData dataWithContentsOfURL:fileFor(track, language)]);
    SGTranslationSource *source = nil;
    NSDictionary *saved = SGSavedTranslationLines(json, &source);
    if ([source.by isEqual:SGChatGPTProvider] && source.metadata) {
        NSArray *ordered = [source.metadata[@"lyrics_hash"] isEqual:SGChatGPTLyricsHash(lines)] ?
            SGChatGPTArray(json[@"ordered"]) : nil;
        if (ordered.count == lines.count) {
            SGChatGPTApplyTranslation(lines, ordered);
            return source;
        }
        saved = nil;
    }
    BOOL shown = NO;
    for (SGKaraokeLine *line in lines) {
        id translation = saved[SGKaraokeLineText(line) ?: @""];
        BOOL has = [translation isKindOfClass:NSString.class] && [translation length];
        if (line.translationMade && !has) {
            line.translation = nil;
            line.translationMade = NO;
        } else if (!line.translation.length && has) {
            line.translation = translation;
            line.translationMade = YES;
        }
        shown |= line.translationMade;
    }
    // A file none of these lines matched (lyrics from another source) made nothing that shows.
    return shown ? source : nil;
}

// One at a time, in the order asked: a song is saved after every batch, and an older write must not land last.
static dispatch_queue_t writes(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("vitrine.translations", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

NSArray<NSString *> *SGSavedTranslationBackupNames(void) {
    NSMutableArray *names = [NSMutableArray array];
    for (NSURL *file in files()) {
        NSString *name = file.lastPathComponent;
        if (SGLibraryTranslationFileName(name)) [names addObject:name];
    }
    return [names sortedArrayUsingSelector:@selector(compare:)];
}

NSData *SGSavedTranslationBackupData(NSString *name) {
    return SGLibraryTranslationFileName(name) ? [NSData dataWithContentsOfURL:[folder() URLByAppendingPathComponent:name]] : nil;
}

// Restore the saved-translation schema only. These files must never contain login or session data.
BOOL SGRestoreSavedTranslationBackup(NSString *name, NSData *data, NSError **error) {
    NSDictionary *parsed = SGChatGPTDictionary(SGChatGPTJSON(data));
    NSDictionary *lines = SGSavedTranslationLines(parsed, NULL);
    if (!SGLibraryTranslationFileName(name) || !lines.count || lines.count > 4000) {
        SGLibraryError(error, @"Tệp bản dịch không đúng định dạng.");
        return NO;
    }
    for (NSString *key in lines) {
        if (key.length > 16000 || !SGChatGPTString(lines[key]) || [lines[key] length] > 16000) {
            SGLibraryError(error, @"Tệp bản dịch có dòng không hợp lệ.");
            return NO;
        }
    }
    NSMutableDictionary *restored = [@{@"lines": lines} mutableCopy];
    for (NSString *key in @[@"by", @"model"]) {
        NSString *value = SGChatGPTString(parsed[key]);
        if (value.length && value.length <= 256) restored[key] = value;
    }
    if ([parsed[@"made"] isKindOfClass:NSNumber.class]) restored[@"made"] = parsed[@"made"];
    if ([restored[@"by"] isEqual:SGChatGPTProvider]) {
        NSDictionary *metadata = SGChatGPTDictionary(parsed[@"metadata"]);
        NSString *track = SGChatGPTString(metadata[@"track_id"]), *language = SGChatGPTString(metadata[@"language"]);
        NSArray *ordered = SGChatGPTArray(parsed[@"ordered"]);
        if (!SGLibraryTrackID(track) || !language.length || ![fileFor(track, language).lastPathComponent isEqual:name] ||
            ![metadata[@"complete"] isEqual:@YES] || ![metadata[@"schema"] isEqual:@1] ||
            !ordered.count || ordered.count > 4000 || ![SGChatGPTString(metadata[@"lyrics_hash"]) length]) {
            SGLibraryError(error, @"Bản dịch ChatGPT không khớp mã bài hoặc ngôn ngữ.");
            return NO;
        }
        for (id line in ordered) {
            if (!SGChatGPTString(line) || [line length] > 16000) {
                SGLibraryError(error, @"Bản dịch ChatGPT có dòng không hợp lệ.");
                return NO;
            }
        }
        NSMutableDictionary *cleanMetadata = [NSMutableDictionary dictionary];
        for (NSString *key in @[@"track_id", @"language", @"schema", @"complete", @"requested_model", @"model",
                                @"effort", @"style", @"prompt_contract", @"prompt_hash", @"lyrics_hash", @"full_context",
                                @"timestamp", @"title", @"artist"]) {
            id value = metadata[key];
            if ([value isKindOfClass:NSNumber.class] || ([value isKindOfClass:NSString.class] && [value length] <= 1000))
                cleanMetadata[key] = value;
        }
        restored[@"metadata"] = cleanMetadata;
        restored[@"ordered"] = ordered;
    }
    NSData *bytes = SGLibraryJSON(restored, error);
    if (!bytes) return NO;
    __block NSError *problem;
    __block BOOL ok;
    dispatch_sync(writes(), ^{
        NSURL *url = [folder() URLByAppendingPathComponent:name];
        NSFileManager *manager = NSFileManager.defaultManager;
        ok = [manager fileExistsAtPath:url.path] ||
            ([manager createDirectoryAtURL:folder() withIntermediateDirectories:YES attributes:nil error:&problem] &&
             [bytes writeToURL:url options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:&problem]);
    });
    if (!ok && error) *error = problem;
    return ok;
}

SGTranslationSource *SGLyricsSaveTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines, SGTranslationSource *source) {
    if (!track.length || !language.length) return nil;
    NSMutableDictionary<NSString *, NSString *> *saved = [NSMutableDictionary dictionary];
    for (SGKaraokeLine *line in lines) {
        NSString *text = SGKaraokeLineText(line);
        if (text.length && line.translation.length) saved[text] = line.translation;
    }
    if (!saved.count) return nil;
    // The source of the last translation asked: a song finished by a second translator names the second.
    NSDate *now = [NSDate date];
    NSMutableDictionary *file = [@{@"lines": saved, @"made": @(floor(now.timeIntervalSince1970))} mutableCopy];
    if (source.by) file[@"by"] = source.by;
    if (source.model) file[@"model"] = source.model;
    NSData *data = [NSJSONSerialization dataWithJSONObject:file options:0 error:nil];
    dispatch_async(writes(), ^{
        [NSFileManager.defaultManager createDirectoryAtURL:folder() withIntermediateDirectories:YES attributes:nil error:nil];
        [data writeToURL:fileFor(track, language) atomically:YES];

    });
    return [SGTranslationSource by:source.by model:source.model made:now];
}

NSDictionary<NSString *, NSString *> *SGLyricsSavedTranslationText(NSString *track, NSString *language) {
    if (!track.length || !language.length) return nil;
    id json = SGChatGPTJSON([NSData dataWithContentsOfURL:fileFor(track, language)]);
    if ([SGChatGPTDictionary(json)[@"by"] isEqual:SGChatGPTProvider] && SGChatGPTArray(json[@"ordered"])) return nil;
    SGTranslationSource *source = nil;
    return SGSavedTranslationLines(json, &source);
}

static BOOL safeTrack(NSString *track) {
    if (!track.length || track.length > 160 || [track isEqual:@"."] || [track isEqual:@".."]) return NO;
    NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._:-"].invertedSet;
    return [track rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

NSDictionary *SGChatGPTSavedRecord(NSString *track, NSString *language) {
    if (!safeTrack(track) || !language.length) return nil;
    NSDictionary *file = SGChatGPTDictionary(SGChatGPTJSON([NSData dataWithContentsOfURL:fileFor(track, language)]));
    NSDictionary *metadata = SGChatGPTDictionary(file[@"metadata"]);
    return [file[@"by"] isEqual:SGChatGPTProvider] && [metadata[@"complete"] isEqual:@YES] &&
        [metadata[@"schema"] isEqual:@1] ? file : nil;
}

NSArray<NSString *> *SGChatGPTSavedOrdered(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines) {
    NSDictionary *file = SGChatGPTSavedRecord(track, language);
    NSArray *ordered = SGChatGPTArray(file[@"ordered"]);
    return ordered.count && ordered.count == lines.count && [file[@"metadata"][@"lyrics_hash"] isEqual:SGChatGPTLyricsHash(lines)] ? ordered : nil;
}

void SGChatGPTSaveOrdered(NSDictionary *metadata, NSArray<NSDictionary *> *rows, NSArray<NSString *> *translations,
                          void (^done)(SGTranslationSource *saved)) {
    NSString *track = metadata[@"track_id"], *language = metadata[@"language"];
    if (!safeTrack(track) || !language.length || !rows.count || rows.count != translations.count) { done(nil); return; }
    NSMutableDictionary *legacy = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < rows.count; i++) {
        NSString *text = rows[i][@"text"];
        if (text.length && translations[i].length && !legacy[text]) legacy[text] = translations[i];
    }
    NSDate *now = NSDate.date;
    NSDictionary *file = @{@"lines": legacy, @"ordered": translations, @"by": SGChatGPTProvider, @"model": metadata[@"model"],
        @"metadata": metadata, @"made": @(now.timeIntervalSince1970)};
    dispatch_async(writes(), ^{
        NSData *data = [NSJSONSerialization dataWithJSONObject:file options:0 error:nil];
        BOOL success = data && [NSFileManager.defaultManager createDirectoryAtURL:folder() withIntermediateDirectories:YES attributes:nil error:nil] &&
            [data writeToURL:fileFor(track, language) options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            SGTranslationSource *source = success ? [SGTranslationSource by:SGChatGPTProvider model:metadata[@"model"] made:now metadata:metadata] : nil;
            done(source);
        });
    });
}

BOOL SGLyricsHasSavedTranslation(NSString *track, NSString *language) {
    if (!track.length || !language.length) return NO;
    return [NSFileManager.defaultManager fileExistsAtPath:fileFor(track, language).path];
}

// After any write still queued, so it cannot bring a file back.
static void deleteQueued(NSURL *url, NSString *what) {
    dispatch_async(writes(), ^{
        [NSFileManager.defaultManager removeItemAtURL:url error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            SGLog(@"translation: %@ deleted", what);
            [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:nil];
        });
    });
}

void SGLyricsDeleteSavedTranslation(NSString *track, NSString *language) {
    if (!track.length || !language.length) return;
    SGLyricsForgetAITranslation(track, language);
    SGChatGPTForgetJobs(track, language);
    deleteQueued(fileFor(track, language), [NSString stringWithFormat:@"%@ in %@", track, language]);
}

static NSString *summary(void) {
    NSArray<NSURL *> *all = files();
    if (!all.count) return @"None";
    long long bytes = 0;
    for (NSURL *file in all) {
        NSNumber *size;
        [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        bytes += size.longLongValue;
    }
    return [NSString stringWithFormat:@"%lu · %@", (unsigned long)all.count,
            [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile]];
}

SGModRow *SGSavedTranslationsRow(void) {
    return SGStatActionRow(@"Saved translations", @"Songs translated on this iPhone or by an AI translator come back translated",
                           ^NSString *{ return summary(); }, ^{
        if (!files().count) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Delete saved translations?"
            message:@"Songs translated before are translated again the next time you ask." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            SGLyricsForgetAITranslation(nil, nil);
            SGChatGPTForgetJobs(nil, nil);
            deleteQueued(folder(), @"saved translations");
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    });
}
