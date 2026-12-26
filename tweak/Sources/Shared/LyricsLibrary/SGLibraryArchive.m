#import "Core/SGLanguage.h"
#import "SGLyricsLibrary.h"
#import "SGLibraryModel.h"
#import "SGLibraryOriginal.h"
#import "SGLibraryStore.h"
#import "SGLibraryZIP.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"
#import "Shared/LyricsTranslation/SGChatGPTTranslation.h"

static NSString *const offlineFormat = @"spotify-syna-offline-lyrics";

static NSDictionary *cachedOriginal(NSString *trackID) {
    SGLyricsResult *cached = SGLyricsCachedResultForTrack(trackID);
    if (!cached.title.length || !cached.artist.length) return nil;
    NSDictionary *song = @{@"trackId": trackID,
        @"uri": [@"spotify:track:" stringByAppendingString:trackID],
        @"title": cached.title, @"artists": @[cached.artist]};
    return SGLibraryOriginalFromLines(song, cached.karaokeLines, cached.provider);
}

void SGLibraryMigrateLyricsCache(void) {
    static BOOL requested;
    if (requested || [NSUserDefaults.standardUserDefaults boolForKey:@"spotifyglass.synaLibrary.importedLyricsCache"]) return;
    requested = YES;
    dispatch_async(SGLibraryQueue(), ^{
        SGLibraryStore *store = SGLibraryLocalStore();
        BOOL success = YES, changed = NO;
        for (NSString *track in SGLyricsCachedTrackIDs()) @autoreleasepool {
            if (!SGLibraryTrackID(track) || SGLibraryHasNamedLyrics([store track:track error:nil])) continue;
            NSDictionary *original = cachedOriginal(track);
            if (!SGLibraryHasNamedLyrics(original)) continue;
            if ([store save:original error:nil]) changed = YES;
            else success = NO;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            requested = NO;
            if (success) [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"spotifyglass.synaLibrary.importedLyricsCache"];
            if (changed) [NSNotificationCenter.defaultCenter postNotificationName:SGLibraryDidChange object:nil];
        });
    });
}

BOOL SGLibraryExportOfflineArchive(NSURL *url, NSError **error) {
    SGLibraryStore *store = SGLibraryLocalStore();
    NSMutableOrderedSet<NSString *> *tracks = [NSMutableOrderedSet orderedSet];
    for (NSDictionary *item in store.summaries) if (SGLibraryHasNamedLyrics(item)) [tracks addObject:item[@"trackId"]];
    for (NSString *track in SGLyricsCachedTrackIDs()) if (SGLibraryTrackID(track)) [tracks addObject:track];

    NSArray<NSString *> *backupNames = SGSavedTranslationBackupNames();
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *languagesByTrack = [NSMutableDictionary dictionary];
    for (NSString *name in backupNames) {
        NSArray<NSString *> *parts = [name componentsSeparatedByString:@"."];
        if (!languagesByTrack[parts[0]]) languagesByTrack[parts[0]] = [NSMutableArray array];
        [languagesByTrack[parts[0]] addObject:parts[1]];
    }
    SGLibraryZIPWriter *zip = [[SGLibraryZIPWriter alloc] initWithOutput:url error:error];
    if (!zip) return NO;
    NSMutableArray *trackEntries = [NSMutableArray array];
    for (NSString *track in tracks) @autoreleasepool {
        NSDictionary *record = [store track:track error:nil];
        NSDictionary *cached = cachedOriginal(track);
        if (!SGLibraryHasNamedLyrics(record)) record = cached;
        else if (cached && ![record[@"status"] isEqual:@"translated"]) {
            NSArray *savedLines = SGLibraryTranslationLines(record, NULL);
            NSArray *cachedLines = SGLibraryTranslationLines(cached, NULL);
            for (NSString *language in languagesByTrack[track]) {
                if (!SGChatGPTSavedOrdered(track, language, savedLines) && SGChatGPTSavedOrdered(track, language, cachedLines)) {
                    record = cached;
                    break;
                }
            }
        }
        if (!SGLibraryHasNamedLyrics(record)) continue;
        NSString *name = [NSString stringWithFormat:@"tracks/%@.json", track];
        if (![zip addData:SGLibraryJSON(record, error) name:name error:error]) return NO;
        [trackEntries addObject:track];
    }

    NSMutableArray *translationEntries = [NSMutableArray array];
    for (NSString *name in backupNames) @autoreleasepool {
        NSData *data = SGSavedTranslationBackupData(name);
        if (![zip addData:data name:[@"translations/" stringByAppendingString:name] error:error]) return NO;
        [translationEntries addObject:name];
    }
    if (!trackEntries.count && !translationEntries.count) {
        SGLibraryError(error, SGL(@"There are no saved lyrics or translations to export."));
        return NO;
    }
    NSDictionary *manifest = @{@"format": offlineFormat, @"version": @1,
        @"tracks": trackEntries, @"translations": translationEntries};
    if (![zip addData:SGLibraryJSON(manifest, error) name:@"manifest.json" error:error]) return NO;
    return [zip closeOutput:error];
}

NSDictionary *SGLibraryImportOfflineArchive(NSURL *url, BOOL *recognized, NSError **error) {
    *recognized = NO;
    if (![url.pathExtension.lowercaseString isEqual:@"zip"]) return nil;
    NSNumber *size;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:nil] || size.unsignedLongLongValue > 192u * 1024u * 1024u) return nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil];
    if (!data) return nil;
    SGLibraryZIP *zip = [[SGLibraryZIP alloc] initWithData:data error:nil];
    id manifest = SGLibraryReadJSON([zip dataForName:@"manifest.json" error:nil], nil);
    if (![manifest isKindOfClass:NSDictionary.class] || ![manifest[@"format"] isEqual:offlineFormat]) return nil;
    *recognized = YES;
    NSArray *tracks = manifest[@"tracks"], *translations = manifest[@"translations"];
    if (![manifest[@"version"] isEqual:@1] || ![tracks isKindOfClass:NSArray.class] ||
        ![translations isKindOfClass:NSArray.class] || tracks.count + translations.count > 40000) {
        SGLibraryError(error, SGL(@"Invalid offline lyrics archive format or version."));
        return nil;
    }

    NSMutableSet *files = [NSMutableSet setWithObject:@"manifest.json"];
    for (id track in tracks) {
        if (!SGLibraryTrackID(track)) {
            SGLibraryError(error, SGL(@"Invalid track ID in the lyrics archive."));
            return nil;
        }
        [files addObject:[NSString stringWithFormat:@"tracks/%@.json", track]];
    }
    for (id name in translations) {
        if (![name isKindOfClass:NSString.class] || !SGLibraryTranslationFileName(name)) {
            SGLibraryError(error, SGL(@"Invalid translation filename in the lyrics archive."));
            return nil;
        }
        [files addObject:[@"translations/" stringByAppendingString:name]];
    }
    if (files.count != tracks.count + translations.count + 1 || ![files isEqualToSet:[NSSet setWithArray:zip.names]]) {
        SGLibraryError(error, SGL(@"File list does not match the offline lyrics archive."));
        return nil;
    }

    SGLibraryStore *store = SGLibraryLocalStore();
    NSUInteger imported = 0, translated = 0, errors = 0;
    NSMutableArray *details = [NSMutableArray array];
    for (NSString *track in tracks) @autoreleasepool {
        NSError *problem;
        NSData *entry = [zip dataForName:[NSString stringWithFormat:@"tracks/%@.json", track] error:&problem];
        NSDictionary *record = entry ? SGLibraryTrack(SGLibraryReadJSON(entry, &problem), &problem) : nil;
        NSDictionary *existing = [store track:track error:&problem];
        NSDictionary *merged = !problem && [record[@"trackId"] isEqual:track] ? SGLibraryMerge(existing, record, &problem) : nil;
        if (merged && ([merged isEqual:existing] || [store save:merged error:&problem])) imported++;
        else {
            errors++;
            if (details.count < 20) [details addObject:[NSString stringWithFormat:@"%@ · %@", track,
                problem.localizedDescription ?: SGL(@"Saved lyrics do not match.")]];
        }
    }
    for (NSString *name in translations) @autoreleasepool {
        NSError *problem;
        NSData *entry = [zip dataForName:[@"translations/" stringByAppendingString:name] error:&problem];
        if (entry && SGRestoreSavedTranslationBackup(name, entry, &problem)) translated++;
        else {
            errors++;
            if (details.count < 20) [details addObject:[NSString stringWithFormat:@"%@ · %@", name,
                problem.localizedDescription ?: SGL(@"Cannot read the translation.")]];
        }
    }
    return @{@"imported": @(imported), @"translated": @(translated), @"errors": @(errors), @"details": details};
}
