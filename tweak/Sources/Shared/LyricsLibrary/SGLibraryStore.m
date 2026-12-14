#import "Core/SGLanguage.h"
#import "SGLibraryStore.h"
#import "SGLibraryModel.h"
#import "SGLibraryZIP.h"

NSNotificationName const SGLibraryDidChange = @"syna.lyricsLibrary.changed";

@implementation SGLibraryStore {
    NSURL *_directory;
    NSMutableDictionary<NSString *, NSDictionary *> *_index;
}

- (instancetype)initWithDirectory:(NSURL *)directory {
    if ((self = [super init])) _directory = [directory copy];
    return self;
}

- (NSURL *)urlFor:(NSString *)trackID {
    if (!SGLibraryTrackID(trackID)) return nil;
    return [_directory URLByAppendingPathComponent:[trackID stringByAppendingString:@".json"]];
}

- (NSDictionary *)track:(NSString *)trackID error:(NSError **)error {
    NSURL *url = [self urlFor:trackID];
    if (!url || ![NSFileManager.defaultManager fileExistsAtPath:url.path]) return nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
    id object = data ? SGLibraryReadJSON(data, error) : nil;
    NSDictionary *track = object ? SGLibraryTrack(object, error) : nil;
    if (track && ![track[@"trackId"] isEqual:trackID]) {
        SGLibraryError(error, SGL(@"Stored track identifier mismatch."));
        return nil;
    }
    return track;
}

- (NSArray<NSDictionary *> *)summaries {
    if (!_index) {
        _index = [NSMutableDictionary dictionary];
        NSArray<NSURL *> *files = [NSFileManager.defaultManager contentsOfDirectoryAtURL:_directory
            includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
        for (NSURL *url in files) @autoreleasepool {
            NSString *trackID = url.lastPathComponent.stringByDeletingPathExtension;
            if (![url.pathExtension isEqualToString:@"json"] || !SGLibraryTrackID(trackID)) continue;
            NSDictionary *track = [self track:trackID error:nil];
            if (track) _index[trackID] = SGLibraryTrackSummary(track);
        }
    }
    return [_index.allValues sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSComparisonResult result = [a[@"title"] localizedStandardCompare:b[@"title"]];
        return result == NSOrderedSame ? [a[@"trackId"] compare:b[@"trackId"]] : result;
    }];
}

- (BOOL)save:(NSDictionary *)value error:(NSError **)error {
    NSDictionary *track = SGLibraryTrack(value, error);
    if (!track) return NO;
    NSData *data = SGLibraryJSON(track, error);
    if (!data || data.length > 12 * 1024 * 1024) {
        if (data) SGLibraryError(error, SGL(@"Track data exceeds the size limit."));
        return NO;
    }
    NSURL *url = [self urlFor:track[@"trackId"]];
    if (![NSFileManager.defaultManager createDirectoryAtURL:_directory withIntermediateDirectories:YES
                                                attributes:nil error:error] ||
        ![data writeToURL:url options:NSDataWritingAtomic error:error]) return NO;
    _index[track[@"trackId"]] = SGLibraryTrackSummary(track);
    return YES;
}

- (BOOL)remove:(NSString *)trackID error:(NSError **)error {
    NSURL *url = [self urlFor:trackID];
    if (!url) {
        SGLibraryError(error, SGL(@"Invalid track identifier."));
        return NO;
    }
    if ([NSFileManager.defaultManager fileExistsAtPath:url.path] &&
        ![NSFileManager.defaultManager removeItemAtURL:url error:error]) return NO;
    [_index removeObjectForKey:trackID];
    return YES;
}

- (BOOL)exportIDs:(NSArray<NSString *> *)ids toURL:(NSURL *)url error:(NSError **)error {
    return [self exportIDs:ids toURL:url translations:nil error:error];
}

- (BOOL)exportIDs:(NSArray<NSString *> *)ids toURL:(NSURL *)url
    translations:(NSDictionary<NSString *, NSString *> *(^)(NSString *trackID))translations error:(NSError **)error {
    return [self exportIDs:ids toURL:url translations:translations orderedTranslations:nil error:error];
}

- (BOOL)exportIDs:(NSArray<NSString *> *)ids toURL:(NSURL *)url
    translations:(NSDictionary<NSString *, NSString *> *(^)(NSString *trackID))translations
    orderedTranslations:(NSArray *(^)(NSDictionary *track))ordered error:(NSError **)error {
    BOOL single = [url.pathExtension.lowercaseString isEqualToString:@"json"];
    SGLibraryZIPWriter *zip = [SGLibraryZIPWriter new];
    NSMutableArray *manifest = [NSMutableArray arrayWithCapacity:ids.count];
    NSDictionary *individual;
    for (NSString *trackID in [NSOrderedSet orderedSetWithArray:ids]) @autoreleasepool {
        NSDictionary *track = [self track:trackID error:error];
        if (!track) {
            if (error && !*error) SGLibraryError(error, SGL(@"Track missing from storage. Refresh the list."));
            return NO;
        }
        if (!SGLibraryHasNamedLyrics(track)) continue;
        NSArray *byIndex = ordered ? ordered(track) : nil;
        if (byIndex.count != [track[@"lines"] count]) byIndex = nil;
        NSDictionary *saved = !byIndex && translations ? translations(trackID) : nil;
        if (saved.count || byIndex.count) {
            NSMutableArray *lines = [NSMutableArray array];
            BOOL changed = NO, hasTranslations = NO;
            for (NSDictionary *line in track[@"lines"]) {
                id translated = byIndex ? byIndex[lines.count] : saved[line[@"text"]];
                NSString *backing = nil;
                if ([translated isKindOfClass:NSDictionary.class]) {
                    id value = translated[@"backingTranslation"];
                    if ([value isKindOfClass:NSString.class] && [value length] <= 12000 && line[@"karaoke"][@"b"]) backing = value;
                    translated = translated[@"translation"];
                }
                if ((byIndex || !line[@"translation"]) && [translated isKindOfClass:NSString.class] &&
                    [translated length] <= 16000) {
                    NSMutableDictionary *withTranslation = [line mutableCopy];
                    if ([translated stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length)
                        withTranslation[@"translation"] = translated;
                    else [withTranslation removeObjectForKey:@"translation"];
                    [lines addObject:withTranslation];
                    changed |= ![withTranslation isEqual:line];
                } else {
                    [lines addObject:line];
                }
                if (backing.length) {
                    NSMutableDictionary *row = [lines.lastObject mutableCopy];
                    row[@"backingTranslation"] = backing;
                    lines[lines.count-1] = row;
                    changed = YES;
                }
                hasTranslations |= [lines.lastObject[@"translation"] length] > 0 || [lines.lastObject[@"backingTranslation"] length] > 0;
            }
            if (changed) {
                NSMutableDictionary *withTranslations = [track mutableCopy];
                withTranslations[@"status"] = hasTranslations ? @"translated" : @"original";
                withTranslations[@"lines"] = lines;
                track = withTranslations;
            }
        }
        if (single) {
            if (individual) {
                SGLibraryError(error, SGL(@"Only one song can be exported per JSON file."));
                return NO;
            }
            individual = track;
            continue;
        }
        NSString *name = [NSString stringWithFormat:@"tracks/%@.json", trackID];
        if (![zip addData:SGLibraryJSON(track, error) name:name error:error]) return NO;
        NSMutableDictionary *summary = [SGLibraryTrackSummary(track) mutableCopy];
        summary[@"file"] = name;
        [manifest addObject:summary];
    }
    if (single && individual) return [SGLibraryJSON(individual, error) writeToURL:url options:NSDataWritingAtomic error:error];
    if (!manifest.count) {
        SGLibraryError(error, SGL(@"No tracks with lyrics and complete information to export."));
        return NO;
    }
    NSData *metadata = SGLibraryJSON(@{@"format": SGLibraryFormat, @"version": @1, @"tracks": manifest}, error);
    if (![zip addData:metadata name:@"manifest.json" error:error]) return NO;
    return [[zip finish] writeToURL:url options:NSDataWritingAtomic error:error];
}

- (NSURL *)scanURL:(NSString *)name account:(NSString *)account {
    NSData *data = [account dataUsingEncoding:NSUTF8StringEncoding];
    if (!data.length || data.length > 256) return nil;
    NSString *component = [[data base64EncodedStringWithOptions:0] stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    NSURL *folder = [_directory URLByAppendingPathComponent:@"Scans" isDirectory:YES];
    folder = [folder URLByAppendingPathComponent:component isDirectory:YES];
    return [folder URLByAppendingPathComponent:[name stringByAppendingString:@".json"]];
}

- (NSDictionary *)scanRecord:(NSString *)name account:(NSString *)account error:(NSError **)error {
    NSURL *url = [self scanURL:name account:account];
    if (!url || ![NSFileManager.defaultManager fileExistsAtPath:url.path]) return nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
    id value = data ? SGLibraryReadJSON(data, error) : nil;
    if ([value isKindOfClass:NSDictionary.class]) return value;
    if (value) SGLibraryError(error, SGL(@"Invalid scan progress format."));
    return nil;
}

- (BOOL)saveScanRecord:(NSDictionary *)value name:(NSString *)name account:(NSString *)account error:(NSError **)error {
    NSURL *url = [self scanURL:name account:account];
    if (!url) {
        SGLibraryError(error, SGL(@"Cannot identify the Spotify account."));
        return NO;
    }
    NSData *data = SGLibraryJSON(value, error);
    return data && [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                                             withIntermediateDirectories:YES attributes:nil error:error] &&
        [data writeToURL:url options:NSDataWritingAtomic error:error];
}

- (NSDictionary *)importInstantResponse:(id)response error:(NSError **)error {
    NSDictionary *document = [response isKindOfClass:NSDictionary.class] ? response : nil;
    NSArray *tracks = document[@"tracks"];
    if (![document[@"format"] isEqual:@"spotify-syna-instant-v1"] || ![tracks isKindOfClass:NSArray.class] ||
        !tracks.count || tracks.count > 5) {
        SGLibraryError(error, SGL(@"Invalid Instant result."));
        return nil;
    }
    NSMutableDictionary<NSString *, NSDictionary *> *checked = [NSMutableDictionary dictionary];
    for (id entry in tracks) {
        NSDictionary *item = [entry isKindOfClass:NSDictionary.class] ? entry : nil;
        NSString *trackID = item[@"trackId"];
        if (!SGLibraryTrackID(trackID) || checked[trackID]) {
            SGLibraryError(error, SGL(@"Missing or duplicate track ID in the Instant result."));
            return nil;
        }
        NSDictionary *track = [self track:trackID error:error];
        NSArray *original = track[@"lines"], *translated = item[@"translations"];
        if (!original.count || ![SGLibraryLyricsFingerprint(track) isEqual:item[@"fingerprint"]] ||
            ![translated isKindOfClass:NSArray.class] || original.count != translated.count) {
            SGLibraryError(error, SGL(@"Instant result does not match the saved song and lyrics."));
            return nil;
        }
        NSMutableArray *merged = [NSMutableArray arrayWithCapacity:original.count];
        for (NSUInteger index = 0; index < original.count; index++) {
            id translation = translated[index];
            NSString *words = [original[index][@"text"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            BOOL sung = [words rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet].location != NSNotFound;
            if (![translation isKindOfClass:NSString.class] || [translation length] > 16000 ||
                [translation rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound ||
                (sung && ![translation length]) || (!sung && [translation length])) {
                SGLibraryError(error, SGL(@"Invalid, empty or out-of-order line in the Instant result."));
                return nil;
            }
            NSMutableDictionary *line = [original[index] mutableCopy];
            line[@"translation"] = translation;
            [merged addObject:line];
        }
        NSMutableDictionary *document = [track mutableCopy];
        document[@"lines"] = merged;
        NSDictionary *record = SGLibraryTrack(document, error);
        if (!record) return nil;
        checked[trackID] = record;
    }
    NSMutableArray *saved = [NSMutableArray array];
    for (NSString *trackID in checked) if ([self save:checked[trackID] error:nil]) [saved addObject:trackID];
    return @{@"imported": @(saved.count), @"translated": @(saved.count), @"errors": @(checked.count - saved.count),
        @"details": @[], @"instantTracks": saved};
}

- (NSDictionary *)importURL:(NSURL *)url error:(NSError **)error {
    NSNumber *size;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:error]) return nil;
    BOOL isZIP = [url.pathExtension.lowercaseString isEqualToString:@"zip"];
    if (size.unsignedLongLongValue > (isZIP ? 192u : 32u) * 1024u * 1024u) {
        SGLibraryError(error, SGL(@"Import file exceeds the size limit."));
        return nil;
    }
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
    if (!data) return nil;
    SGLibraryZIP *zip;
    NSArray *records;
    if (isZIP) {
        zip = [[SGLibraryZIP alloc] initWithData:data error:error];
        if (!zip) return nil;
        NSData *metadata = [zip dataForName:@"manifest.json" error:error];
        if (!metadata) return nil;
        records = SGLibraryDocument(SGLibraryReadJSON(metadata, error), error);
    } else {
        id document = SGLibraryReadJSON(data, error);
        if ([document isKindOfClass:NSDictionary.class] && [document[@"format"] isEqual:@"spotify-syna-instant-v1"])
            return [self importInstantResponse:document error:error];
        records = SGLibraryDocument(document, error);
    }
    if (!records) return nil;

    NSMutableDictionary<NSString *, NSNumber *> *occurrences = [NSMutableDictionary dictionary];
    NSMutableSet *expectedFiles = [NSMutableSet setWithObject:@"manifest.json"];
    for (id record in records) {
        NSString *trackID = [record isKindOfClass:NSDictionary.class] ? record[@"trackId"] : nil;
        if (!SGLibraryTrackID(trackID)) continue;
        occurrences[trackID] = @(occurrences[trackID].unsignedIntegerValue + 1);
        if (zip) [expectedFiles addObject:[NSString stringWithFormat:@"tracks/%@.json", trackID]];
    }
    if (zip && ![[NSSet setWithArray:zip.names] isSubsetOfSet:expectedFiles]) {
        SGLibraryError(error, SGL(@"ZIP contains songs outside the manifest."));
        return nil;
    }

    NSUInteger imported = 0, translated = 0, errors = 0;
    NSMutableArray *details = [NSMutableArray array];
    for (id record in records) @autoreleasepool {
        NSError *problem;
        NSString *trackID = [record isKindOfClass:NSDictionary.class] ? record[@"trackId"] : nil;
        NSDictionary *incoming;
        if (!SGLibraryTrackID(trackID)) {
            SGLibraryError(&problem, SGL(@"Missing valid Spotify identifier."));
        } else if (occurrences[trackID].unsignedIntegerValue > 1) {
            SGLibraryError(&problem, SGL(@"Duplicate track in the same import."));
        } else if (zip) {
            NSString *name = [NSString stringWithFormat:@"tracks/%@.json", trackID];
            NSData *entry = [record[@"file"] isEqual:name] ? [zip dataForName:name error:&problem] : nil;
            incoming = entry ? SGLibraryTrack(SGLibraryReadJSON(entry, &problem), &problem) : nil;
            if (incoming && ![incoming[@"trackId"] isEqual:trackID]) incoming = nil;
            if (!incoming && !problem) SGLibraryError(&problem, SGL(@"Manifest does not match the song file."));
        } else {
            incoming = SGLibraryTrack(record, &problem);
        }
        NSDictionary *existing = incoming ? [self track:trackID error:&problem] : nil;
        NSDictionary *merged = incoming && !problem ? SGLibraryMerge(existing, incoming, &problem) : nil;
        if (merged && ([merged isEqual:existing] || [self save:merged error:&problem])) {
            imported++;
            if ([merged[@"status"] isEqual:@"translated"]) translated++;
        } else {
            errors++;
            if (details.count < 20) {
                [details addObject:[NSString stringWithFormat:@"%@ · %@", SGLibraryTrackID(trackID) ? trackID : @"?",
                                    [problem.domain isEqual:SGLibraryErrorDomain] ? problem.localizedDescription : SGL(@"Read or write error.")]];
            }
        }
    }
    return @{@"imported": @(imported), @"translated": @(translated), @"errors": @(errors), @"details": details};
}
@end

dispatch_queue_t SGLibraryQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("syna.lyrics-library", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

SGLibraryStore *SGLibraryLocalStore(void) {
    static SGLibraryStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                              inDomains:NSUserDomainMask].firstObject;
        store = [[SGLibraryStore alloc] initWithDirectory:[support URLByAppendingPathComponent:@"Spotify SYNA/Lyrics Library" isDirectory:YES]];
    });
    return store;
}
