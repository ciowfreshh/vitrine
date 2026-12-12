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
        if (line && [SGLibraryLineText(line) isEqual:text] && (!timed || line.start == start) &&
            !(line.timing != SGKaraokeTimingWords && !line.backing && !line.pronunciation && line.words.count == 1 &&
              SGKaraokeStaticLines(@[text ?: @""]).firstObject.words.count > 1)) {
            line.translation = row[@"translation"];
            if (line.backing) line.backing.translation = row[@"backingTranslation"];
            [indices setObject:@(documentIndex) forKey:line];
            [result addObject:line];
            continue;
        }
        // Reconstruct layout words rather than treating an entire cached lyric as one word.
        line = SGKaraokeStaticLines(@[text ?: @""]).firstObject ?: [SGKaraokeLine new];
        if (!line.words.count) {
            SGKaraokeWord *separator = [SGKaraokeWord new];
            separator.text = text ?: @"";
            line.words = @[separator];
        }
        // Retain the archive's exact line boundaries; word positions here are only estimates.
        line.start = start;
        line.end = timed ? MAX(start, end) : 0;
        NSUInteger weight = 0;
        for (SGKaraokeWord *word in line.words) weight += MAX(word.text.length, 1u);
        NSUInteger consumed = 0;
        for (SGKaraokeWord *word in line.words) {
            word.start = timed ? start + (line.end - start) * consumed / MAX(weight, 1u) : 0;
            consumed += MAX(word.text.length, 1u);
            word.end = timed ? start + (line.end - start) * consumed / MAX(weight, 1u) : 0;
        }
        line.timing = timed ? SGKaraokeTimingLine : SGKaraokeTimingNone;
        line.translation = row[@"translation"];
        line.voice = row[@"voice"];
        [indices setObject:@(documentIndex) forKey:line];
        [result addObject:line];
    }
    NSArray *sorted = result.count ? SGKaraokeInTimeOrder(result) : nil;
    // Repair the display of legacy imported snapshots without modifying their disk data.
    for (NSUInteger i = 0; i < sorted.count; i++) {
        SGKaraokeLine *line = sorted[i];
        NSString *text = SGKaraokeLineText(line);
        if ((i + 1 < sorted.count && SGTranslationContainsMergedOriginal(line.translation, text, SGKaraokeLineText(sorted[i + 1]))) ||
            (i > 0 && SGTranslationContainsMergedOriginal(line.translation, text, SGKaraokeLineText(sorted[i - 1]))))
            line.translation = nil;
    }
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
            if ([SGLibraryLineText(original[i]) isEqual:SGLibraryLineText(imported[i])]) continue;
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
        if ([translated isKindOfClass:NSString.class] &&
            ((i + 1 < original.count && SGTranslationContainsMergedOriginal(translated, SGKaraokeLineText(base), SGKaraokeLineText(original[i + 1]))) ||
             (i > 0 && SGTranslationContainsMergedOriginal(translated, SGKaraokeLineText(base), SGKaraokeLineText(original[i - 1])))))
            {
                if ([base.translation isEqual:translated]) { line.translation = nil; hasOverlay = YES; }
                translated = NSNull.null;
            }
        if (exact && base.backing && imported[i].backing &&
            [SGKaraokeLineText(base.backing) isEqual:SGKaraokeLineText(imported[i].backing)] &&
            base.backing.start == imported[i].backing.start && imported[i].backing.translation.length) {
            line.backing.translation = imported[i].backing.translation;
            hasOverlay = YES;
        }
        if ([translated isKindOfClass:NSString.class]) {
            line.translation = translated;
            line.translationMade = NO;
            hasOverlay = YES;
        }
        [merged addObject:line];
    }
    return hasOverlay ? merged : original;
}
