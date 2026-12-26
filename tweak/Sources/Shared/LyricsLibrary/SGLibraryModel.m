#import "Core/SGLanguage.h"
#import "SGLibraryModel.h"
#import <CoreFoundation/CoreFoundation.h>
#import <CommonCrypto/CommonDigest.h>

NSString *const SGLibraryFormat = @"spotify-syna-lyrics";
NSString *const SGLibraryErrorDomain = @"SpotifySYNA.LyricsLibrary";

void SGLibraryError(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:SGLibraryErrorDomain code:1
                                      userInfo:@{NSLocalizedDescriptionKey: message}];
}

static BOOL text(id value, NSUInteger limit) {
    return [value isKindOfClass:NSString.class] && [value length] <= limit;
}

static BOOL integer(id value, NSInteger maximum) {
    if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return NO;
    double number = [value doubleValue];
    return number >= 0 && number <= maximum && (double)[value integerValue] == number;
}

BOOL SGLibraryTrackID(id value) {
    if (!text(value, 22) || [value length] != 22) return NO;
    static NSCharacterSet *invalid;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        invalid = [NSCharacterSet characterSetWithCharactersInString:@"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"].invertedSet;
    });
    return [value rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

BOOL SGLibraryTranslationFileName(NSString *name) {
    NSArray<NSString *> *parts = [name componentsSeparatedByString:@"."];
    if (parts.count != 3 || !SGLibraryTrackID(parts[0]) || ![parts[2] isEqualToString:@"json"]) return NO;
    NSString *tag = parts[1];
    NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"].invertedSet;
    return tag.length && tag.length <= 64 && [tag rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

static NSDictionary *checkedKaraoke(id value, NSUInteger depth) {
    if (depth > 2 || ![value isKindOfClass:NSDictionary.class]) return nil;
    NSArray *words = value[@"w"];
    if (![words isKindOfClass:NSArray.class] || words.count > 1024 ||
        !integer(value[@"s"], INT32_MAX) || !integer(value[@"e"], INT32_MAX) ||
        !integer(value[@"t"], 2) || !integer(value[@"a"], 1)) return nil;
    for (id word in words) {
        if (![word isKindOfClass:NSArray.class] || [word count] != 4 || !text(word[0], 16000) ||
            !integer(word[1], INT32_MAX) || !integer(word[2], INT32_MAX) ||
            ![word[3] isKindOfClass:NSNumber.class] || ([word[3] doubleValue] != 0 && [word[3] doubleValue] != 1)) return nil;
    }
    NSMutableDictionary *checked = [value dictionaryWithValuesForKeys:@[@"w", @"s", @"e", @"a", @"t"]].mutableCopy;
    if (text(value[@"v"], 64)) checked[@"v"] = value[@"v"];
    for (NSString *key in @[@"b", @"p"]) {
        NSDictionary *part = checkedKaraoke(value[key], depth + 1);
        if (part) checked[key] = part;
    }
    return checked;
}

static NSString *nullableText(id value) {
    return [value isKindOfClass:NSString.class] ? value : nil;
}

BOOL SGLibraryHasNamedLyrics(NSDictionary *track) {
    if (![@[@"original", @"translated"] containsObject:track[@"status"] ?: @""]) return NO;
    NSCharacterSet *whitespace = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    if (![track[@"title"] stringByTrimmingCharactersInSet:whitespace].length) return NO;
    BOOL named = NO;
    for (NSString *artist in track[@"artists"]) {
        if ([artist stringByTrimmingCharactersInSet:whitespace].length) named = YES;
    }
    if (!named) return NO;
    if (!track[@"lines"]) return [track[@"hasLyrics"] boolValue];
    for (NSDictionary *line in track[@"lines"]) {
        NSString *words = [line[@"text"] stringByTrimmingCharactersInSet:whitespace];
        if (words.length && ![words isEqual:@"♪"]) return YES;
    }
    return NO;
}

NSDictionary *SGLibraryTrack(id value, NSError **error) {
    if (![value isKindOfClass:NSDictionary.class]) {
        SGLibraryError(error, SGL(@"Track data must be a JSON object."));
        return nil;
    }
    NSString *trackID = value[@"trackId"];
    NSString *uri = value[@"uri"];
    NSString *title = value[@"title"];
    NSArray *artists = value[@"artists"];
    NSString *source = value[@"source"];
    NSString *language = value[@"language"];
    NSString *status = value[@"status"];
    NSArray *lines = value[@"lines"];
    if (!SGLibraryTrackID(trackID) || ![uri isEqual:[@"spotify:track:" stringByAppendingString:trackID]] ||
        !text(title, 1000) || ![artists isKindOfClass:NSArray.class] || artists.count > 100 ||
        !text(source, 256) || !text(language, 64) ||
        ![@[@"original", @"translated", @"missing", @"error"] containsObject:status ?: NSNull.null] ||
        ![lines isKindOfClass:NSArray.class] || lines.count > 4000) {
        SGLibraryError(error, SGL(@"Invalid track information or lyric format."));
        return nil;
    }
    for (id artist in artists) {
        if (!text(artist, 1000)) {
            SGLibraryError(error, SGL(@"Invalid artist name."));
            return nil;
        }
    }
    if ((lines.count && !source.length) || (!lines.count && [@[@"original", @"translated"] containsObject:status])) {
        SGLibraryError(error, SGL(@"Lyrics status or source does not match the data."));
        return nil;
    }

    NSMutableArray *checked = [NSMutableArray arrayWithCapacity:lines.count];
    BOOL hasTranslation = NO;
    for (id item in lines) {
        NSUInteger index = checked.count;
        NSString *lineID = [NSString stringWithFormat:@"%lu", (unsigned long)index];
        if (![item isKindOfClass:NSDictionary.class] || ![item[@"id"] isEqual:lineID] ||
            !integer(item[@"index"], 3999) || [item[@"index"] unsignedIntegerValue] != index ||
            !text(item[@"text"], 16000) ||
            (item[@"translation"] && item[@"translation"] != NSNull.null && !text(item[@"translation"], 16000))) {
            SGLibraryError(error, [NSString stringWithFormat:SGL(@"Line %lu is invalid or out of order."), (unsigned long)index + 1]);
            return nil;
        }
        id start = item[@"startMs"], end = item[@"endMs"];
        BOOL untimed = start == NSNull.null && end == NSNull.null;
        if (!untimed && (!integer(start, INT32_MAX) ||
            (end != NSNull.null && (!integer(end, INT32_MAX) || [end integerValue] < [start integerValue])))) {
            SGLibraryError(error, [NSString stringWithFormat:SGL(@"Invalid timestamp on line %lu."), (unsigned long)index + 1]);
            return nil;
        }
        NSMutableDictionary *line = [@{@"id": lineID, @"index": @(index), @"text": item[@"text"],
                                        @"startMs": start, @"endMs": end} mutableCopy];
        NSString *voice = nullableText(item[@"voice"]);
        if (text(voice, 64) && voice.length) line[@"voice"] = voice;
        NSDictionary *karaoke = checkedKaraoke(item[@"karaoke"], 0);
        if (karaoke) line[@"karaoke"] = karaoke;
        NSString *backing = nullableText(item[@"backingTranslation"]);
        if (karaoke[@"b"] && backing.length <= 12000 && backing.length) {
            line[@"backingTranslation"] = backing; hasTranslation = YES;
        }
        NSString *translation = nullableText(item[@"translation"]);
        if ([translation stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) {
            line[@"translation"] = translation;
            hasTranslation = YES;
        }
        [checked addObject:[line copy]];
    }
    // Construct the record from the schema. Unknown input members can never reach disk or an export.
    NSMutableDictionary *record = [@{@"trackId": trackID, @"uri": uri, @"title": title, @"artists": [artists copy],
             @"source": source, @"language": language, @"lines": [checked copy],
             @"status": lines.count ? (hasTranslation ? @"translated" : @"original") :
                           ([status isEqual:@"error"] ? @"error" : @"missing")} mutableCopy];
    NSString *sourceKey = nullableText(value[@"sourceKey"]);
    if (sourceKey.length && text(sourceKey, 64)) record[@"sourceKey"] = sourceKey;
    return record;
}

NSDictionary *SGLibraryMerge(NSDictionary *original, NSDictionary *incoming, NSError **error) {
    NSArray *savedLines = original[@"lines"];
    NSArray *newLines = incoming[@"lines"];
    if (!savedLines.count) return incoming;
    if (!newLines.count && [incoming[@"status"] isEqual:@"missing"]) return original;
    if (![original[@"trackId"] isEqual:incoming[@"trackId"]] || ![original[@"source"] isEqual:incoming[@"source"]] ||
        ![original[@"language"] isEqual:incoming[@"language"]] || savedLines.count != newLines.count) {
        SGLibraryError(error, SGL(@"Source, language or line count changed."));
        return nil;
    }
    NSMutableArray *merged = [NSMutableArray arrayWithCapacity:savedLines.count];
    for (NSUInteger i = 0; i < savedLines.count; i++) {
        NSDictionary *oldLine = savedLines[i], *newLine = newLines[i];
        for (NSString *key in @[@"id", @"text", @"startMs", @"endMs"]) {
            if (![oldLine[key] isEqual:newLine[key]]) {
                SGLibraryError(error, [NSString stringWithFormat:SGL(@"Original text or timestamp changed on line %lu."),
                                       (unsigned long)i + 1]);
                return nil;
            }
        }
        NSMutableDictionary *line = [oldLine mutableCopy];
        if (newLine[@"translation"]) line[@"translation"] = newLine[@"translation"];
        if (newLine[@"backingTranslation"] && [newLine[@"karaoke"][@"b"] isEqual:(line[@"karaoke"] ?: newLine[@"karaoke"])[@"b"]])
            line[@"backingTranslation"] = newLine[@"backingTranslation"];
        if (!line[@"voice"] && newLine[@"voice"]) line[@"voice"] = newLine[@"voice"];
        if (!line[@"karaoke"] && newLine[@"karaoke"]) line[@"karaoke"] = newLine[@"karaoke"];
        [merged addObject:line];
    }
    NSMutableDictionary *result = [original mutableCopy];
    result[@"lines"] = merged;
    return SGLibraryTrack(result, error);
}

NSDictionary *SGLibraryTrackSummary(NSDictionary *track) {
    NSMutableDictionary *summary = [[track dictionaryWithValuesForKeys:@[@"trackId", @"uri", @"title", @"artists", @"source", @"language", @"status"]] mutableCopy];
    summary[@"hasLyrics"] = @(SGLibraryHasNamedLyrics(track));
    return summary;
}

NSData *SGLibraryJSON(id object, NSError **error) {
    return [NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes error:error];
}

id SGLibraryReadJSON(NSData *data, NSError **error) {
    if (!data.length) {
        SGLibraryError(error, SGL(@"Empty JSON file."));
        return nil;
    }
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
}

NSArray *SGLibraryDocument(id object, NSError **error) {
    if ([object isKindOfClass:NSDictionary.class]) {
        if (object[@"trackId"]) return @[object];
        if ([object[@"format"] isEqual:SGLibraryFormat] && integer(object[@"version"], 1) &&
            [object[@"version"] integerValue] == 1 && [object[@"tracks"] isKindOfClass:NSArray.class] &&
            [object[@"tracks"] count] <= 40000) return object[@"tracks"];
    }
    SGLibraryError(error, SGL(@"JSON must contain a track or list in Spotify SYNA version 1 format."));
    return nil;
}

NSString *SGLibraryLyricsFingerprint(NSDictionary *track) {
    NSArray *lines = track[@"lines"];
    if (!lines.count) return nil;
    NSMutableArray *original = [NSMutableArray arrayWithCapacity:lines.count];
    for (NSDictionary *line in lines) {
        [original addObject:@[line[@"id"], line[@"text"], line[@"startMs"], line[@"endMs"], line[@"voice"] ?: @""]];
    }
    NSData *data = SGLibraryJSON(@[track[@"trackId"], track[@"language"], original], nil);
    if (!data.length || data.length > UINT32_MAX) return nil;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
    NSMutableString *digest = [NSMutableString stringWithCapacity:sizeof(hash) * 2];
    for (NSUInteger i = 0; i < sizeof(hash); i++) [digest appendFormat:@"%02x", hash[i]];
    return digest;
}
