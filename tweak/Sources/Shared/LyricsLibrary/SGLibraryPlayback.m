#import "SGLyricsLibrary.h"
#import "SGLibraryOriginal.h"
#import "Shared/Lyrics/Lyrics.h"

NSString *const SGLibraryShowTranslationKey = @"spotifyglass.synaLibrary.showTranslation";

BOOL SGLibraryShowsTranslation(void) {
    NSNumber *value = [NSUserDefaults.standardUserDefaults objectForKey:SGLibraryShowTranslationKey];
    return value ? value.boolValue : YES;
}

static NSArray<SGKaraokeLine *> *karaokeLines(NSDictionary *record, BOOL keepSeparators, NSArray<NSNumber *> **documentIndices) {
    NSMutableArray<SGKaraokeLine *> *result = [NSMutableArray array];
    NSMapTable<SGKaraokeLine *, NSNumber *> *indices = documentIndices ? [NSMapTable strongToStrongObjectsMapTable] : nil;
    NSUInteger index = 0;
    for (NSDictionary *row in record[@"lines"]) {
        NSUInteger documentIndex = index++;
        NSString *text = row[@"text"];
        if (!keepSeparators && (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length ||
            [text isEqual:@"♪"])) continue;
        BOOL timed = row[@"startMs"] != NSNull.null;
        NSInteger start = timed ? [row[@"startMs"] integerValue] : 0;
        NSInteger end = row[@"endMs"] != NSNull.null ? [row[@"endMs"] integerValue] : start + 1800;
        NSDictionary *karaoke = row[@"karaoke"];
        SGKaraokeLine *line = karaoke ? SGKaraokeLinesFromPlist(@[karaoke]).firstObject : nil;
        if (line && [SGLibraryLineText(line) isEqual:text] && (!timed || line.start == start)) {
            line.translation = row[@"translation"];
            [indices setObject:@(documentIndex) forKey:line];
            [result addObject:line];
            continue;
        }
        line = [SGKaraokeLine new];
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.text = text;
        word.start = start;
        word.end = timed ? end : 0;
        line.words = @[word];
        line.start = word.start;
        line.end = word.end;
        line.timing = timed ? SGKaraokeTimingLine : SGKaraokeTimingNone;
        line.translation = row[@"translation"];
        line.voice = row[@"voice"];
        [indices setObject:@(documentIndex) forKey:line];
        [result addObject:line];
    }
    NSArray *sorted = result.count ? SGKaraokeInTimeOrder(result) : nil;
    if (documentIndices) {
        NSMutableArray *order = [NSMutableArray arrayWithCapacity:sorted.count];
        for (SGKaraokeLine *line in sorted) [order addObject:[indices objectForKey:line]];
        *documentIndices = order;
    }
    return sorted;
}

NSArray<SGKaraokeLine *> *SGLibraryKaraokeLines(NSDictionary *record) {
    return karaokeLines(record, NO, NULL);
}

NSArray<SGKaraokeLine *> *SGLibraryTranslationLines(NSDictionary *record, NSArray<NSNumber *> **documentIndices) {
    return karaokeLines(record, YES, documentIndices);
}


NSArray<SGKaraokeLine *> *SGLibraryOverlayTranslations(NSArray<SGKaraokeLine *> *original, NSArray<SGKaraokeLine *> *imported) {
    if (!original.count) return imported;
    if (original.count != imported.count) return original;
    NSMutableArray<SGKaraokeLine *> *merged = [NSMutableArray arrayWithCapacity:original.count];
    for (NSUInteger i = 0; i < original.count; i++) {
        SGKaraokeLine *base = original[i], *library = imported[i];
        if (![SGLibraryLineText(base) isEqual:SGKaraokeLineText(library)]) return original;
        SGKaraokeLine *line = [base copy];
        line.translation = library.translation;
        line.translationMade = NO;
        [merged addObject:line];
    }
    return merged;
}
