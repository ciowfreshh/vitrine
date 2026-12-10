#import "SGLyricsLibrary.h"
#import "SGLibraryOriginal.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsTranslation/SGTranslationAlignment.h"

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
    if (!imported.count) return original;
    BOOL exact = original.count == imported.count;
    if (exact) {
        for (NSUInteger i = 0; i < original.count; i++) {
            if ([SGLibraryLineText(original[i]) isEqual:SGKaraokeLineText(imported[i])]) continue;
            exact = NO;
            break;
        }
    }
    NSArray *translations;
    if (exact) translations = [imported valueForKey:@"translation"];
    else {
        NSNumber *setting = [NSUserDefaults.standardUserDefaults objectForKey:SGKeyReuseTranslationsAcrossSources];
        if (setting && !setting.boolValue) return original;
        NSMutableArray *rows = [NSMutableArray arrayWithCapacity:imported.count];
        NSMutableArray *target = [NSMutableArray arrayWithCapacity:original.count];
        for (SGKaraokeLine *line in imported)
            [rows addObject:@{@"text": SGLibraryLineText(line) ?: @"", @"start_ms": @(line.start), @"timing": @(line.timing)}];
        for (SGKaraokeLine *line in original)
            [target addObject:@{@"text": SGKaraokeLineText(line) ?: @"", @"start_ms": @(line.start), @"timing": @(line.timing)}];
        translations = SGAlignLyricTranslations(rows, [imported valueForKey:@"translation"], target, YES);
    }
    if (translations.count != original.count) return original;
    BOOL hasOverlay = NO;
    NSMutableArray<SGKaraokeLine *> *merged = [NSMutableArray arrayWithCapacity:original.count];
    for (NSUInteger i = 0; i < original.count; i++) {
        SGKaraokeLine *base = original[i];
        SGKaraokeLine *line = [base copy];
        id translated = translations[i];
        if ([translated isKindOfClass:NSString.class]) {
            line.translation = translated;
            line.translationMade = NO;
            hasOverlay = YES;
        }
        [merged addObject:line];
    }
    return hasOverlay ? merged : original;
}
