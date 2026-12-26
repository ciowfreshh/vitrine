// Foundation-only so the exact import and editing rules also run on the CI host.
#import "SGPersonalModel.h"
#import "Shared/LocalFiles/SGLRCStamp.h"

static BOOL stringFits(id value, NSUInteger length) {
    return [value isKindOfClass:NSString.class] && [value length] <= length;
}

BOOL SGPersonalValidTrack(NSString *track) {
    if (!stringFits(track, 4096)) return NO;
    if ([track hasPrefix:@"spotify:local:"]) {
        NSArray *fields = [track componentsSeparatedByString:@":"];
        if (fields.count != 6 || ![fields[4] length] || ![fields.lastObject length]) return NO;
        return [fields.lastObject rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound &&
               [track rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound;
    }
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"].invertedSet;
    return track.length == 22 && [track rangeOfCharacterFromSet:bad].location == NSNotFound;
}

static BOOL validRow(NSDictionary *row) {
    if (![row isKindOfClass:NSDictionary.class] || row.count != 7 ||
        !SGPersonalValidTrack(row[@"track"]) || !stringFits(row[@"key"], 45) ||
        ![row[@"key"] hasPrefix:SGPersonalPrefix] ||
        ![[NSUUID alloc] initWithUUIDString:[row[@"key"] substringFromIndex:SGPersonalPrefix.length]] ||
        !stringFits(row[@"title"], 4096) || !stringFits(row[@"artist"], 4096) ||
        !stringFits(row[@"name"], 160) || ![row[@"name"] length] ||
        ![@[@"lrc", @"txt", @"ttml"] containsObject:row[@"ext"]] ||
        !stringFits(row[@"text"], SGPersonalLimit) || ![row[@"text"] length]) return NO;
    return [row[@"text"] lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= SGPersonalLimit;
}

static BOOL validList(NSArray *rows) {
    if (![rows isKindOfClass:NSArray.class] || rows.count > 10000) return NO;
    NSMutableSet *seen = [NSMutableSet set];
    for (NSDictionary *row in rows) {
        if (!validRow(row) || [seen containsObject:row[@"key"]]) return NO;
        [seen addObject:row[@"key"]];
    }
    return YES;
}

NSArray *SGPersonalDecode(NSData *data) {
    if (!data.length || data.length > SGPersonalArchiveLimit) return nil;
    NSDictionary *doc = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![doc isKindOfClass:NSDictionary.class] || ![doc[@"format"] isEqual:@"SYNA-personal-lyrics-v1"]) return nil;
    return validList(doc[@"versions"]) ? doc[@"versions"] : nil;
}

NSData *SGPersonalEncode(NSArray *rows) {
    if (!validList(rows)) return nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"format":@"SYNA-personal-lyrics-v1", @"versions":rows}
        options:0 error:nil];
    return data.length <= SGPersonalArchiveLimit ? data : nil;
}

// Reimporting a backup is idempotent. A divergent revision keeps its own identity.
NSArray *SGPersonalMerge(NSArray *existing, NSArray *incoming) {
    if (!validList(existing) || !validList(incoming)) return nil;
    NSMutableArray *rows = [existing mutableCopy];
    NSMutableDictionary *used = [NSMutableDictionary dictionary];
    for (NSDictionary *row in existing) used[row[@"key"]] = row;
    for (NSDictionary *item in incoming) {
        NSDictionary *old = used[item[@"key"]];
        if ([old isEqual:item]) continue;
        NSMutableDictionary *row = [item mutableCopy];
        if (old) {
            BOOL found = NO;
            for (NSDictionary *prior in rows) {
                if ([prior[@"track"] isEqual:item[@"track"]] && [prior[@"text"] isEqual:item[@"text"]] &&
                    [prior[@"name"] isEqual:item[@"name"]]) { found = YES; break; }
            }
            if (found) continue;
            row[@"key"] = [SGPersonalPrefix stringByAppendingString:NSUUID.UUID.UUIDString];
        }
        used[row[@"key"]] = row;
        [rows addObject:[row copy]];
    }
    return validList(rows) ? [rows copy] : nil;
}

// A nil patch deletes exactly the requested version. Never turn a failed edit into an insert.
NSArray *SGPersonalUpdate(NSArray *rows, NSString *track, NSString *key, NSDictionary *changes) {
    NSMutableArray *next = [rows mutableCopy];
    for (NSUInteger i = 0; i < rows.count; i++) {
        NSDictionary *row = rows[i];
        if (![row[@"track"] isEqual:track] || ![row[@"key"] isEqual:key]) continue;
        if (changes) {
            if (changes[@"key"] || changes[@"track"]) return nil;
            NSMutableDictionary *updated = [row mutableCopy];
            [updated addEntriesFromDictionary:changes];
            if (!validRow(updated)) return nil;
            next[i] = [updated copy];
        } else [next removeObjectAtIndex:i];
        return [next copy];
    }
    return nil;
}

NSString *SGPersonalNormalize(NSString *text, NSString **ext) {
    if (!stringFits(text, SGPersonalLimit) || [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > SGPersonalLimit) return nil;
    NSString *body = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([body hasPrefix:@"\uFEFF"]) body = [body substringFromIndex:1];
    if (!body.length || [body rangeOfCharacterFromSet:[NSCharacterSet characterSetWithRange:NSMakeRange(0,1)]].location != NSNotFound) return nil;
    if ([body hasPrefix:@"<?xml"] || [body hasPrefix:@"<tt"] || [body hasPrefix:@"<!"]) {
        if ([body rangeOfString:@"<!DOCTYPE" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [body rangeOfString:@"<!ENTITY" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [body rangeOfString:@"<tt"].location == NSNotFound) return nil;
        NSXMLParser *parser = [[NSXMLParser alloc] initWithData:[body dataUsingEncoding:NSUTF8StringEncoding]];
        parser.shouldResolveExternalEntities = NO;
        if (![parser parse]) return nil;
        *ext = @"ttml";
        return body;
    }
    static NSRegularExpression *stamp;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        stamp = [NSRegularExpression regularExpressionWithPattern:@"\\[([0-9]{1,3}):([0-9]{2})(?::([0-9]{2})|\\.[0-9]{1,3})?\\]" options:0 error:nil];
    });
    NSArray *matches = [stamp matchesInString:body options:0 range:NSMakeRange(0,body.length)];
    if (matches.count > 8192) return nil;
    NSUInteger lines = 0;
    for (NSUInteger at=0; at<body.length; ) {
        NSRange line = [body lineRangeForRange:NSMakeRange(at,0)];
        if (++lines > 8192 || line.length > 16384) return nil;
        at = NSMaxRange(line);
    }
    if (!matches.count) {
        *ext = @"txt";
        return [@"[syna:plain]\n" stringByAppendingString:body];
    }
    NSMutableString *normalized = [body mutableCopy];
    for (NSTextCheckingResult *match in matches.reverseObjectEnumerator) {
        if ([[body substringWithRange:[match rangeAtIndex:2]] integerValue] >= 60) return nil;
        if ([match rangeAtIndex:3].location == NSNotFound) continue;
        NSString *clock = [body substringWithRange:NSMakeRange(match.range.location + 1, match.range.length - 2)];
        uint32_t seconds = 0;
        if (!SGLRCHourStamp(clock.UTF8String,clock.length,&seconds)) return nil;
        [normalized replaceCharactersInRange:match.range withString:[NSString stringWithFormat:@"[%02u:%02u]",seconds/60,seconds%60]];
    }
    *ext = @"lrc";
    return normalized;
}
