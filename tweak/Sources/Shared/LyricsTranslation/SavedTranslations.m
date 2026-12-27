#import "SGRemake.h"
// Translations kept on disk, whichever way they were made: one small JSON file a song and language in
// Application Support/Vitrine/Translations, each line's text to its translation under "lines" with who made it ("by",
// "model") and when ("made", seconds since 1970), so a song comes back translated after
// a relaunch and lyrics from another source still find their lines. Personal edits stay with each song. iOS may
// clear Caches when it runs low, which costs a translation again.
#import <objc/runtime.h>
#import <stdatomic.h>
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Lyrics/Lyrics.h"
#import "LyricsTranslation.h"
#import "SGChatGPTTranslation.h"
#import "SGTranslationAlignment.h"
#import "Shared/LyricsLibrary/SGLibraryModel.h"
#include <stdint.h>

// Retain the existing translation files when upgrading from the cache-based store.
// Non-destructive upgrade: R17 support files have precedence and cache files are never moved or removed.
static BOOL SGR18CopyMissing(NSURL *source, NSURL *destination) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:source.path]) return YES;
    if (![fm createDirectoryAtURL:destination withIntermediateDirectories:YES attributes:nil error:nil]) return NO;
    NSArray<NSURL *> *entries = [fm contentsOfDirectoryAtURL:source includingPropertiesForKeys:@[NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey] options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    if (!entries) return NO;
    BOOL complete = YES;
    for (NSURL *entry in entries) {
        NSNumber *directory = nil, *symlink = nil;
        if (![entry getResourceValue:&directory forKey:NSURLIsDirectoryKey error:nil] ||
            ![entry getResourceValue:&symlink forKey:NSURLIsSymbolicLinkKey error:nil]) { complete = NO; continue; }
        if (symlink.boolValue) continue;
        NSURL *target = [destination URLByAppendingPathComponent:entry.lastPathComponent isDirectory:directory.boolValue];
        if (directory.boolValue) { if (!SGR18CopyMissing(entry, target)) complete = NO; }
        else if (![fm fileExistsAtPath:target.path]) {
            NSURL *temporary = [destination URLByAppendingPathComponent:[@"." stringByAppendingString:NSUUID.UUID.UUIDString]];
            BOOL copied = [fm copyItemAtURL:entry toURL:temporary error:nil] &&
                          [fm moveItemAtURL:temporary toURL:target error:nil];
            if (!copied) {
                [fm removeItemAtURL:temporary error:nil];
                if (![fm fileExistsAtPath:target.path]) complete = NO;
            }
        }
    }
    return complete;
}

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
        if ([files createDirectoryAtURL:target withIntermediateDirectories:YES attributes:nil error:nil]) {
            folder = target;
            NSString *marker = @"synatify.r18.migration.Translations";
            if (![NSUserDefaults.standardUserDefaults boolForKey:marker] && SGR18CopyMissing(legacy,target))
                [NSUserDefaults.standardUserDefaults setBool:YES forKey:marker];
        } else folder = legacy;
    });
    return folder;
}

static NSURL *fileFor(NSString *track, NSString *language) {
    static NSCharacterSet *unsafe;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        unsafe = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"].invertedSet;
    });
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

static NSArray<NSDictionary *> *alignmentRows(NSArray<SGKaraokeLine *> *lines) {
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:lines.count];
    for (SGKaraokeLine *line in lines) {
        [rows addObject:@{@"text": SGKaraokeLineText(line) ?: @"", @"start_ms": @(line.start), @"timing": @(line.timing)}];
    }
    return rows;
}

static NSArray *checkedAnchors(id input) {
    NSArray *rows = SGChatGPTArray(input);
    if (!rows.count || rows.count > 4000) return nil;
    NSMutableArray *verified = [NSMutableArray arrayWithCapacity:rows.count];
    for (id value in rows) {
        NSDictionary *row = SGChatGPTDictionary(value);
        NSString *text = SGChatGPTString(row[@"text"]);
        id time = row[@"start_ms"], timing = row[@"timing"];
        if (!text || text.length > 16000 || ![time isKindOfClass:NSNumber.class] || [time doubleValue] < 0 ||
            [time doubleValue] > INT32_MAX || ![timing isKindOfClass:NSNumber.class] || [timing integerValue] < 0 ||
            [timing integerValue] > 2) return nil;
        [verified addObject:@{@"text": text, @"start_ms": @([time integerValue]), @"timing": @([timing integerValue])}];
    }
    return verified;
}

static NSArray *checkedEdits(id input) {
    NSArray *values = SGChatGPTArray(input);
    if (!values.count || values.count > 4000) return nil;
    NSMutableArray *edits = [NSMutableArray array];
    for (id value in values) {
        NSDictionary *edit = SGChatGPTDictionary(value);
        NSString *hash = SGChatGPTString(edit[@"hash"]), *text = SGChatGPTString(edit[@"translation"]);
        NSDictionary *row = SGChatGPTDictionary(edit[@"row"]);
        NSArray *checked = row ? checkedAnchors(@[row]) : nil;
        id index = edit[@"index"];
        if (hash.length != 64 || !text || text.length > 12000 || !checked.count ||
            ![index isKindOfClass:NSNumber.class] || [index integerValue] < 0 || [index integerValue] >= 4000) continue;
        [edits addObject:@{@"hash": hash, @"index": @([index integerValue]), @"translation": text, @"row": checked[0]}];
    }
    return edits.count ? edits : nil;
}

static NSArray *resolve(NSDictionary *json, NSArray<SGKaraokeLine *> *lines, SGTranslationSource **source) {
    if (!json || !lines.count) return nil;
    NSDictionary *saved = SGSavedTranslationLines(json, source);
    NSArray *ordered = SGChatGPTArray(json[@"ordered"]);
    NSArray *edits = SGChatGPTArray(json[@"edits"]);
    NSArray *anchors = SGChatGPTArray(json[@"anchors"]);
    NSString *hash = SGChatGPTLyricsHash(lines);
    NSDictionary *metadata = SGChatGPTDictionary(json[@"metadata"]);
    BOOL share = SGFlag(SGKeyReuseTranslationsAcrossSources, YES);
    BOOL exact = ordered.count == lines.count && [(metadata[@"main_lyrics_hash"] ?: metadata[@"lyrics_hash"]) isEqual:hash] && hash;
    NSArray *current = alignmentRows(lines);
    NSMutableArray *result = nil;
    if (exact) result = [ordered mutableCopy];
    else if (share && anchors.count && anchors.count == ordered.count)
        result = [SGAlignLyricTranslations(anchors, ordered, current, YES) mutableCopy];

    if (!result) {
        result = [NSMutableArray arrayWithCapacity:lines.count];
        // R5 lacked ordered source rows for cross-source reuse. Only use an unambiguous text key.
        NSMutableDictionary *byKey = [NSMutableDictionary dictionary];
        NSMutableDictionary *occurrences = [NSMutableDictionary dictionary];
        if (share) {
            for (NSString *text in saved) {
                NSString *value = SGChatGPTString(saved[text]), *key = SGTranslationLineKey(text);
                if (value && key.length) byKey[key] = byKey[key] && ![byKey[key] isEqual:value] ? NSNull.null : value;
            }
            for (NSDictionary *row in current) {
                NSString *key = SGTranslationLineKey(row[@"text"]);
                if (key.length) occurrences[key] = @([occurrences[key] unsignedIntegerValue] + 1);
            }
        }
        for (NSDictionary *row in current) {
            NSString *key = SGTranslationLineKey(row[@"text"]);
            NSString *value = !ordered.count ? SGChatGPTString(saved[row[@"text"]]) : nil;
            if (!value && [occurrences[key] unsignedIntegerValue] == 1) value = SGChatGPTString(byKey[key]);
            [result addObject:value ?: NSNull.null];
        }
    }

    // Legacy records may have a source line plus its neighbor stored as one translation.
    // Do not render that invalid result; retain the on-disk original and apply manual edits below.
    for (NSUInteger i = 0; i < result.count; i++) {
        NSString *translation = SGChatGPTString(result[i]);
        NSString *text = current[i][@"text"];
        if (translation.length &&
            ((i + 1 < current.count && SGTranslationContainsMergedOriginal(translation, text, current[i + 1][@"text"])) ||
             (i > 0 && SGTranslationContainsMergedOriginal(translation, text, current[i - 1][@"text"]))))
            result[i] = NSNull.null;
    }

    if (edits.count) {
        // A manual correction wins over provider/model data. Only a same-source edit may be applied by index.
        if (share) {
            NSMutableDictionary *bySource = [NSMutableDictionary dictionary];
            NSMutableArray *sources = [NSMutableArray array];
            for (NSDictionary *edit in edits.reverseObjectEnumerator) {
                NSString *key = edit[@"hash"];
                if ([key isEqual:hash]) continue;
                if (!bySource[key]) {
                    bySource[key] = [NSMutableArray array];
                    [sources addObject:key];
                }
                [bySource[key] addObject:edit];
            }
            NSMutableIndexSet *applied = [NSMutableIndexSet indexSet];
            for (NSString *key in sources) {
                NSArray *group = bySource[key];
                NSArray *aligned = SGAlignLyricTranslations([group valueForKey:@"row"], [group valueForKey:@"translation"], current, NO);
                for (NSUInteger i = 0; i < aligned.count; i++) {
                    if (aligned[i] == NSNull.null || [applied containsIndex:i]) continue;
                    result[i] = aligned[i];
                    [applied addIndex:i];
                }
            }
        }
        for (NSDictionary *edit in edits) {
            if (![edit[@"hash"] isEqual:hash]) continue;
            NSUInteger i = [edit[@"index"] unsignedIntegerValue];
            NSString *text = SGChatGPTString(edit[@"translation"]);
            if (i < result.count && text) result[i] = text;
        }
    }
    for (id line in result) if ([line isKindOfClass:NSString.class]) return result;
    return nil;
}

NSArray *SGLyricsResolvedSavedTranslations(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines) {
    if (!track.length || !language.length) return nil;
    NSDictionary *file = SGChatGPTDictionary(SGChatGPTJSON([NSData dataWithContentsOfURL:fileFor(track, language)]));
    return resolve(file, lines, NULL);
}

NSArray *SGLyricsResolvedManualTranslations(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines) {
    if (!track.length || !language.length) return nil;
    NSDictionary *file = SGChatGPTDictionary(SGChatGPTJSON([NSData dataWithContentsOfURL:fileFor(track, language)]));
    NSArray *edits = SGChatGPTArray(file[@"edits"]);
    return edits.count ? resolve(@{@"lines": @{}, @"edits": edits}, lines, NULL) : nil;
}

SGTranslationSource *SGLyricsSyncSavedTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines) {
    if (!track.length || !language.length || !lines.count) return nil;
    NSDictionary *json = SGChatGPTDictionary(SGChatGPTJSON([NSData dataWithContentsOfURL:fileFor(track, language)]));
    SGTranslationSource *source = nil;
    NSArray *resolved = resolve(json, lines, &source);
    BOOL shown = NO;
    NSArray *backing = SGChatGPTArray(json[@"backing_rows"]);
    for (NSDictionary *entry in backing) {
        if (![entry isKindOfClass:NSDictionary.class] || ![entry[@"parent"] isKindOfClass:NSNumber.class]) continue;
        NSUInteger parent = [entry[@"parent"] unsignedIntegerValue];
        if (parent >= lines.count) continue;
        SGKaraokeLine *main = lines[parent], *voice = main.backing;
        NSString *value = SGChatGPTString(entry[@"translation"]);
        // Never apply a backing translation to a different source occurrence.
        if (voice && value && [entry[@"main_text"] isEqual:SGKaraokeLineText(main)] &&
            [entry[@"text"] isEqual:SGKaraokeLineText(voice)] && [entry[@"start_ms"] isEqual:@(voice.start)]) {
            voice.translation = value.length ? value : nil;
            voice.translationMade = YES;
            shown |= value.length > 0;
        }
    }
    for (NSUInteger i = 0; i < lines.count; i++) {
        SGKaraokeLine *line = lines[i];
        NSString *text = resolved ? SGChatGPTString(resolved[i]) : nil;
        if (text) {
            line.translation = text.length ? text : nil;
            line.translationMade = YES;
            shown |= text.length > 0;
        } else if (line.translationMade) {
            line.translation = nil;
            line.translationMade = NO;
        }
    }
    return shown ? source : nil;
}

// Counts the saved files deleted, and for each track the ones written, so lines synced before one of them are
// synced again. A save counts for its own track alone: a playlist translated song by song does not make the
// playing song's file be read again at every one. Main thread.
static NSString *sg_summary;
static NSUInteger sg_filesChanged;
static NSMutableDictionary<NSString *, NSNumber *> *sg_savedFor;

static NSUInteger changesFor(NSString *track) {
    return sg_filesChanged + (track ? sg_savedFor[track].unsignedIntegerValue : 0);
}
// Saves asked and not yet on disk. A sync while one is out would read the file without the lines just translated,
// and take their translations off.
// Called on main after a successful write, including edits outside the AI request pipeline.
static void savedForTrack(NSString *track) {
    SGRemakeScheduleBackup();
    if (!sg_savedFor) sg_savedFor = [NSMutableDictionary dictionary];
    if (track.length) sg_savedFor[track] = @(sg_savedFor[track].unsignedIntegerValue + 1);
    else sg_filesChanged++;
    sg_summary = nil;
}

static atomic_uint sg_saving;
static char kSyncedKey;

void SGLyricsSyncSavedTranslationOnce(NSString *track, NSArray<SGKaraokeLine *> *lines) {
    // The lines are Karaoke's, kept and changed on main only.
    if (!lines.count || !NSThread.isMainThread || atomic_load(&sg_saving)) return;
    NSArray *synced = objc_getAssociatedObject(lines, &kSyncedKey);
    NSString *language = SGLyricsTranslationTarget();
    if (!language.length) return;
    NSUInteger changes = changesFor(track);
    if ([synced.lastObject unsignedIntegerValue] == changes && [synced.firstObject isEqual:language]) return;
    objc_setAssociatedObject(lines, &kSyncedKey, @[language, @(changes)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SGLyricsSyncSavedTranslation(track, language, lines);
}

// One at a time, in the order asked: a song is saved after every batch, and an older write must not land last.
// Nothing waits on a write, so the queue runs in the background.
static dispatch_queue_t writes(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("vitrine.translations", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    });
    return queue;
}

static BOOL safeTrack(NSString *track);

// History lives beside the active folder. Legacy readers and ZIP manifests see only the selected version.
static NSURL *historyFor(NSURL *url) {
    return [[[folder() URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"SynatifyVersions" isDirectory:YES]
        URLByAppendingPathComponent:url.lastPathComponent isDirectory:YES];
}
static NSString *lockKey(NSURL *url) {
    return [@"synatify.protected." stringByAppendingString:SGChatGPTHash([url.lastPathComponent dataUsingEncoding:NSUTF8StringEncoding])];
}
static BOOL protectedFile(NSURL *url) { return [NSUserDefaults.standardUserDefaults boolForKey:lockKey(url)]; }
BOOL SGRemakeLocked(NSString *track, NSString *language) {
    return safeTrack(track) && language.length && protectedFile(fileFor(track,language));
}
static BOOL archivePrevious(NSURL *url, NSData *replacement, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:url.path]) return YES;
    NSData *prior = [NSData dataWithContentsOfURL:url options:0 error:error];
    if (!prior.length) return NO;
    if ([prior isEqual:replacement]) return YES;
    NSURL *directory = historyFor(url);
    if (![fm createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSString *name = [NSString stringWithFormat:@"%013lld-%@.json",(long long)(NSDate.date.timeIntervalSince1970*1000),NSUUID.UUID.UUIDString];
    return [prior writeToURL:[directory URLByAppendingPathComponent:name] options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:error];
}
static BOOL writeTranslation(NSDictionary *entry, NSURL *url, NSError **error) {
    if (protectedFile(url)) {
        SGLibraryError(error,SGL(@"Unlock this translation first.")); return NO;
    }
    NSData *data = SGLibraryJSON(entry, error);
    return data && archivePrevious(url,data,error) && [NSFileManager.defaultManager createDirectoryAtURL:folder() withIntermediateDirectories:YES attributes:nil error:error] &&
        [data writeToURL:url options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:error];
}

void SGLyricsEditSavedLine(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines, NSUInteger index,
                          NSString *text, void (^done)(BOOL saved)) {
    NSString *hash = SGChatGPTLyricsHash(lines);
    if (!safeTrack(track) || !language.length || !hash || index >= lines.count || lines.count > 4000 || text.length > 12000) {
        done(NO);
        return;
    }
    NSDictionary *row = alignmentRows(@[lines[index]]).firstObject;
    NSString *value = text ? [[text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "] : nil;
    dispatch_async(writes(), ^{
        NSURL *url = fileFor(track, language);
        NSDictionary *existing = SGChatGPTDictionary(SGChatGPTJSON([NSData dataWithContentsOfURL:url]));
        NSMutableDictionary *file = [existing mutableCopy] ?: [NSMutableDictionary dictionary];
        NSDictionary *legacy = SGSavedTranslationLines(existing, NULL) ?: @{};
        if (![file[@"lines"] isKindOfClass:NSDictionary.class]) file = [@{@"lines": legacy} mutableCopy];
        NSMutableArray *edits = [SGChatGPTArray(file[@"edits"]) mutableCopy] ?: [NSMutableArray array];
        NSIndexSet *older = [edits indexesOfObjectsPassingTest:^BOOL(NSDictionary *edit, NSUInteger ignored, BOOL *stop) {
            return [edit[@"hash"] isEqual:hash] && [edit[@"index"] unsignedIntegerValue] == index;
        }];
        [edits removeObjectsAtIndexes:older];
        if (value) [edits addObject:@{@"hash": hash, @"index": @(index), @"row": row, @"translation": value}];
        if (!file[@"by"]) file[@"by"] = @"manual";
        file[@"edits"] = edits;
        BOOL ok = edits.count <= 4000 && writeTranslation(file, url, nil);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ok) savedForTrack(track);
            if (ok) [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:track];
            done(ok);
        });
    });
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
    NSArray *edits = checkedEdits(parsed[@"edits"]);
    if (!SGLibraryTranslationFileName(name) || (!lines.count && !edits.count && !SGChatGPTArray(parsed[@"backing_rows"]).count) || lines.count > 4000) {
        SGLibraryError(error, SGL(@"Invalid translation file format."));
        return NO;
    }
    for (NSString *key in lines) {
        if (key.length > 16000 || !SGChatGPTString(lines[key]) || [lines[key] length] > 16000) {
            SGLibraryError(error, SGL(@"Invalid line in translation file."));
            return NO;
        }
    }
    NSMutableDictionary *restored = [@{@"lines": lines ?: @{}} mutableCopy];
    if (edits) restored[@"edits"] = edits;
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
            SGLibraryError(error, SGL(@"ChatGPT translation has a different track ID or language."));
            return NO;
        }
        for (id line in ordered) {
            if (!SGChatGPTString(line) || [line length] > 16000) {
                SGLibraryError(error, SGL(@"Invalid ChatGPT translation line."));
                return NO;
            }
        }
        NSMutableDictionary *cleanMetadata = [NSMutableDictionary dictionary];
        for (NSString *key in @[@"track_id", @"language", @"schema", @"complete", @"requested_model", @"model",
                                @"effort", @"style", @"prompt_contract", @"prompt_hash", @"lyrics_hash", @"full_context",
                                @"timestamp", @"title", @"artist", @"bulk_vi", @"auto_repair", @"retained_hash", @"main_lyrics_hash"]) {
            id value = metadata[key];
            if ([value isKindOfClass:NSNumber.class] || ([value isKindOfClass:NSString.class] && [value length] <= 1000))
                cleanMetadata[key] = value;
        }
        restored[@"metadata"] = cleanMetadata;
        restored[@"ordered"] = ordered;
        NSArray *voices = SGChatGPTArray(parsed[@"backing_rows"]);
        NSMutableArray *validVoices = [NSMutableArray array];
        for (NSDictionary *entry in voices) {
            if (validVoices.count >= 4000 || ![entry isKindOfClass:NSDictionary.class]) break;
            NSNumber *parent = entry[@"parent"], *start = entry[@"start_ms"];
            NSString *main = SGChatGPTString(entry[@"main_text"]), *text = SGChatGPTString(entry[@"text"]),
                *value = SGChatGPTString(entry[@"translation"]);
            if (![parent isKindOfClass:NSNumber.class] || parent.integerValue < 0 || parent.unsignedIntegerValue >= ordered.count ||
                ![start isKindOfClass:NSNumber.class] || start.doubleValue < 0 || start.doubleValue > INT32_MAX ||
                !main || main.length > 16000 || !text.length || text.length > 16000 || !value || value.length > 12000) continue;
            [validVoices addObject:@{@"parent":parent, @"main_text":main, @"text":text, @"start_ms":start, @"translation":value}];
        }
        if (validVoices.count) {
            restored[@"backing_rows"] = validVoices;
            if (ordered.count + validVoices.count <= 4000) {
                NSMutableArray *expanded = [ordered mutableCopy];
                [expanded addObjectsFromArray:[validVoices valueForKey:@"translation"]];
                restored[@"expanded_ordered"] = expanded;
            }
        }
        NSArray *anchors = checkedAnchors(parsed[@"anchors"]);
        if (anchors.count == ordered.count) restored[@"anchors"] = anchors;
    }
    __block NSError *problem;
    __block BOOL ok;
    dispatch_sync(writes(), ^{
        NSURL *url = [folder() URLByAppendingPathComponent:name];
        NSDictionary *current = SGChatGPTDictionary(SGChatGPTJSON([NSData dataWithContentsOfURL:url]));
        if (!current) {
            ok = writeTranslation(restored, url, &problem);
            return;
        }
        NSMutableArray *merged = [checkedEdits(current[@"edits"]) mutableCopy] ?: [NSMutableArray array];
        NSMutableSet *known = [NSMutableSet set];
        for (NSDictionary *edit in merged) [known addObject:@[edit[@"hash"], edit[@"index"]]];
        NSUInteger before = merged.count;
        for (NSDictionary *edit in edits) {
            NSArray *key = @[edit[@"hash"], edit[@"index"]];
            if (![known containsObject:key] && merged.count < 4000) {
                [merged addObject:edit];
                [known addObject:key];
            }
        }
        if (merged.count == before) { ok = YES; return; }
        NSMutableDictionary *withEdits = [current[@"lines"] isKindOfClass:NSDictionary.class] ?
            [current mutableCopy] : [@{@"lines": current} mutableCopy];
        withEdits[@"edits"] = merged;
        ok = writeTranslation(withEdits, url, &problem);
    });
    if (ok) dispatch_async(dispatch_get_main_queue(), ^{ savedForTrack(nil); });
    if (!ok && error) *error = problem;
    return ok;
}


SGTranslationSource *SGLyricsSaveTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines, SGTranslationSource *source, void (^completion)(BOOL)) {
    if (!track.length || !language.length) return nil;
    NSMutableDictionary<NSString *, NSString *> *saved = [NSMutableDictionary dictionary];
    for (SGKaraokeLine *line in lines) {
        NSString *text = SGKaraokeLineText(line);
        if (text.length && line.translation.length) saved[text] = line.translation;
        if (line.givenText.length && line.translation.length) saved[line.givenText] = line.translation;
    }
    if (!saved.count) return nil;
    // The source of the last translation asked: a song finished by a second translator names the second.
    NSDate *now = [NSDate date];
    NSMutableDictionary *file = [@{@"lines": saved, @"made": @(floor(now.timeIntervalSince1970))} mutableCopy];
    if (source.by) file[@"by"] = source.by;
    if (source.model) file[@"model"] = source.model;
    atomic_fetch_add(&sg_saving, 1);
    dispatch_async(writes(), ^{
        NSURL *url = fileFor(track, language);
        id previous = SGChatGPTJSON([NSData dataWithContentsOfURL:url]);
        NSArray *edits = SGChatGPTArray(SGChatGPTDictionary(previous)[@"edits"]);
        if (edits.count) file[@"edits"] = edits;
        BOOL success = writeTranslation(file, url, nil);
        atomic_fetch_sub(&sg_saving, 1);
        dispatch_async(dispatch_get_main_queue(), ^{ if (success) savedForTrack(track); if (completion) completion(success); });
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
    return ordered.count && ordered.count == lines.count &&
        [(file[@"metadata"][@"main_lyrics_hash"] ?: file[@"metadata"][@"lyrics_hash"]) isEqual:SGChatGPTLyricsHash(lines)] ? ordered : nil;
}

void SGChatGPTSaveOrdered(NSDictionary *metadata, NSArray<NSDictionary *> *rows, NSArray<NSString *> *translations,
                          void (^done)(SGTranslationSource *saved)) {
    NSString *track = metadata[@"track_id"], *language = metadata[@"language"];
    if (!safeTrack(track) || !language.length || !rows.count || rows.count != translations.count) { done(nil); return; }
    NSUInteger mainCount = rows.count;
    for (NSUInteger i = 0; i < rows.count; i++) if (rows[i][@"backing_of"]) { mainCount = i; break; }
    if (!mainCount) { done(nil); return; }
    NSMutableArray *backingRows = [NSMutableArray array];
    for (NSUInteger i = mainCount; i < rows.count; i++) {
        NSNumber *parent = rows[i][@"backing_of"];
        if (![parent isKindOfClass:NSNumber.class] || parent.unsignedIntegerValue >= mainCount) { done(nil); return; }
        [backingRows addObject:@{@"parent":parent, @"main_text":rows[parent.unsignedIntegerValue][@"text"],
            @"text":rows[i][@"text"], @"start_ms":rows[i][@"start_ms"], @"translation":translations[i]}];
    }
    NSMutableDictionary *legacy = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < mainCount; i++) {
        NSString *text = rows[i][@"text"];
        if (text.length && translations[i].length && !legacy[text]) legacy[text] = translations[i];
    }
    NSDate *now = NSDate.date;
    NSArray *mainRows = [rows subarrayWithRange:NSMakeRange(0, mainCount)];
    NSArray *mainTranslations = [translations subarrayWithRange:NSMakeRange(0, mainCount)];
    NSMutableDictionary *savedMetadata = [metadata mutableCopy];
    savedMetadata[@"main_lyrics_hash"] = SGChatGPTJSONHash(mainRows);
    NSMutableDictionary *file = [@{@"lines": legacy, @"ordered": mainTranslations, @"by": SGChatGPTProvider, @"model": metadata[@"model"],
        @"metadata": savedMetadata, @"made": @(now.timeIntervalSince1970)} mutableCopy];
    if (backingRows.count) {
        file[@"backing_rows"] = backingRows;
        file[@"expanded_ordered"] = translations;
    }
    NSArray *anchors = checkedAnchors(mainRows);
    if (anchors.count == mainCount) file[@"anchors"] = anchors;
    dispatch_async(writes(), ^{
        NSURL *url = fileFor(track, language);
        id previous = SGChatGPTJSON([NSData dataWithContentsOfURL:url]);
        NSDictionary *old = SGChatGPTDictionary(previous);
        NSArray *edits = SGChatGPTArray(old[@"edits"]);
        if (edits.count) file[@"edits"] = edits;
        if (!backingRows.count && [old[@"metadata"][@"main_lyrics_hash"] isEqual:savedMetadata[@"main_lyrics_hash"]]) {
            NSArray *oldBacking = SGChatGPTArray(old[@"backing_rows"]);
            if (oldBacking.count) file[@"backing_rows"] = oldBacking;
        }
        BOOL success = writeTranslation(file, url, nil);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (success) savedForTrack(track);
            SGTranslationSource *source = success ? [SGTranslationSource by:SGChatGPTProvider model:metadata[@"model"] made:now metadata:savedMetadata] : nil;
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
        NSArray *targets = [url isEqual:folder()] ? files() : @[url];
        for (NSURL *file in targets) {
            if (!protectedFile(file) && archivePrevious(file,nil,nil)) [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            sg_filesChanged++;
            sg_summary = nil;
            SGLog(@"translation: %@ deleted", what);
            [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:nil];
        });
    });
}

void SGLyricsDeleteSavedTranslation(NSString *track, NSString *language) {
    if (!track.length || !language.length) return;
    if (SGRemakeLocked(track,language)) return;
    SGLyricsForgetAITranslation(track, language);
    SGChatGPTForgetJobs(track, language);
    deleteQueued(fileFor(track, language), [NSString stringWithFormat:@"%@ in %@", track, language]);
}

static NSString *summary(void) {
    if (sg_summary) return sg_summary;
    NSArray<NSURL *> *all = files();
    if (!all.count) return sg_summary = @"None";
    long long bytes = 0;
    for (NSURL *file in all) {
        NSNumber *size;
        [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        bytes += size.longLongValue;
    }
    return sg_summary = [NSString stringWithFormat:@"%lu · %@", (unsigned long)all.count,
            [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile]];
}

SGModRow *SGSavedTranslationsRow(void) {
    return SGStatActionRow(@"Saved translations", @"Songs translated on this iPhone or by an AI translator come back translated",
                           ^NSString *{ return summary(); }, ^{
        if (!files().count) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Delete saved translations?")
            message:SGL(@"Songs translated before are translated again the next time you ask.") preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            SGLyricsForgetAITranslation(nil, nil);
            SGChatGPTForgetJobs(nil, nil);
            deleteQueued(folder(), @"saved translations");
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    });
}

void SGLyricsWhenTranslationsSaved(void (^done)(void)) {
    dispatch_async(writes(), ^{ dispatch_async(dispatch_get_main_queue(), done); });
}

static NSArray<NSURL *> *folderFiles(NSURL *directory) {
    return [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory includingPropertiesForKeys:@[NSURLContentModificationDateKey, NSURLFileSizeKey]
                                                          options:NSDirectoryEnumerationSkipsHiddenFiles error:nil] ?: @[];
}

static long long bytesOf(NSArray<NSURL *> *all) {
    long long bytes = 0;
    for (NSURL *file in all) {
        NSNumber *size = nil;
        [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        bytes += size.longLongValue;
    }
    return bytes;
}

long long SGLyricsKeepNewestFiles(NSURL *directory, long long most) {
    NSArray<NSURL *> *all = folderFiles(directory);
    long long bytes = bytesOf(all);
    NSMutableArray<NSArray *> *dated = [NSMutableArray arrayWithCapacity:all.count];
    for (NSURL *file in all) {
        NSDate *changed = nil;
        [file getResourceValue:&changed forKey:NSURLContentModificationDateKey error:nil];
        [dated addObject:@[changed ?: NSDate.distantPast, file]];
    }
    [dated sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
    for (NSArray *each in dated) {
        if (bytes <= most) break;
        long long size = bytesOf(@[each[1]]);
        if ([NSFileManager.defaultManager removeItemAtURL:each[1] error:nil]) bytes -= size;
    }
    return bytes;
}


void SGRemakeVersions(NSString *track, NSString *language) {
    if (!safeTrack(track) || !language.length) return;
    NSURL *url = fileFor(track,language);
    dispatch_async(writes(), ^{
        NSFileManager *fm = NSFileManager.defaultManager;
        NSArray *versions = [[fm contentsOfDirectoryAtPath:historyFor(url).path error:nil] sortedArrayUsingSelector:@selector(compare:)];
        BOOL current = [fm fileExistsAtPath:url.path];
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL locked = protectedFile(url);
            UIAlertController *sheet = [UIAlertController alertControllerWithTitle:SGL(@"Translation versions")
                message:SGL(@"The current version is saved before each change.") preferredStyle:UIAlertControllerStyleActionSheet];
            if (current || locked) [sheet addAction:[UIAlertAction actionWithTitle:SGL(locked ? @"Unlock translation" : @"Protect translation")
                style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                    [NSUserDefaults.standardUserDefaults setBool:!locked forKey:lockKey(url)];
                    if (!locked) SGChatGPTCancelPlayerJob(track,language);
                    [NSNotificationCenter.defaultCenter postNotificationName:SGChatGPTPlayerJobDidChange object:track];
                }]];
            if (!locked) for (NSString *name in versions.reverseObjectEnumerator) {
                if (![name.pathExtension isEqual:@"json"] || name.length < 14) continue;
                NSDate *date = [NSDate dateWithTimeIntervalSince1970:[name substringToIndex:13].longLongValue/1000.0];
                NSString *stamp = [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterMediumStyle];
                [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ · %@",SGL(@"Restore"),stamp]
                    style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                        SGChatGPTForgetJobs(track,language);
                        SGLyricsForgetAITranslation(track,language);
                        dispatch_async(writes(), ^{
                            NSData *data = [NSData dataWithContentsOfURL:[historyFor(url) URLByAppendingPathComponent:name]];
                            NSDictionary *entry = SGChatGPTDictionary(SGChatGPTJSON(data));
                            BOOL ok = entry && SGSavedTranslationLines(entry,NULL) && writeTranslation(entry,url,nil);
                            dispatch_async(dispatch_get_main_queue(), ^{
                                if (!ok) { SGShowNotice(SGTopController(),SGL(@"Restore"),SGL(@"Restore failed")); return; }
                                savedForTrack(track);
                                [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:track];
                            });
                        });
                    }]];
            }
            [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
            UIViewController *host = SGTopController();
            sheet.popoverPresentationController.sourceView = host.view;
            sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(host.view.bounds),CGRectGetMaxY(host.view.bounds)-50,1,1);
            SGPresentDark(sheet); [host presentViewController:sheet animated:YES completion:nil];
        });
    });
}
