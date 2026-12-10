#import "SGTranslationAlignment.h"
#include <limits.h>
#include <stdlib.h>

NSString *const SGKeyReuseTranslationsAcrossSources = @"spotifyglass.lyrics.reuseAcrossSources";

NSString *SGTranslationLineKey(NSString *text) {
    if (![text isKindOfClass:NSString.class]) return @"";
    static NSCharacterSet *separators;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ separators = NSCharacterSet.alphanumericCharacterSet.invertedSet; });
    NSString *canonical = text.precomposedStringWithCanonicalMapping.lowercaseString;
    canonical = [[canonical stringByReplacingOccurrencesOfString:@"'" withString:@""]
                 stringByReplacingOccurrencesOfString:@"’" withString:@""];
    NSMutableArray *words = [NSMutableArray array];
    for (NSString *word in [canonical componentsSeparatedByCharactersInSet:separators])
        if (word.length) [words addObject:word];
    return [words componentsJoinedByString:@" "];
}

static NSArray<NSString *> *keysFor(NSArray<NSDictionary *> *rows) {
    NSMutableArray *keys = [NSMutableArray arrayWithCapacity:rows.count];
    for (NSDictionary *row in rows) [keys addObject:SGTranslationLineKey(row[@"text"])];
    return keys;
}

static NSDictionary<NSString *, NSArray<NSNumber *> *> *positions(NSArray<NSString *> *keys) {
    NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *found = [NSMutableDictionary dictionary];
    [keys enumerateObjectsUsingBlock:^(NSString *key, NSUInteger index, BOOL *stop) {
        if (!key.length) return;
        if (!found[key]) found[key] = [NSMutableArray array];
        [found[key] addObject:@(index)];
    }];
    return found;
}

static NSNumber *timeAt(NSArray<NSDictionary *> *rows, NSUInteger index) {
    NSDictionary *row = rows[index];
    id time = row[@"start_ms"];
    return [time isKindOfClass:NSNumber.class] && [row[@"timing"] integerValue] < 2 ? time : nil;
}

// Match contiguous groups only when their whole normalized texts agree and the placement is unique.
static NSDictionary<NSString *, NSArray<NSNumber *> *> *uniquePairs(NSArray<NSString *> *keys,
                                                                    NSIndexSet *used) {
    NSMutableDictionary *pairs = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i + 1 < keys.count; i++) {
        if ([used containsIndex:i] || [used containsIndex:i + 1] || !keys[i].length || !keys[i + 1].length) continue;
        NSString *key = [NSString stringWithFormat:@"%@ %@", keys[i], keys[i + 1]];
        if (key.length < 8) continue;
        pairs[key] = pairs[key] ? @[] : @[@(i), @(i + 1)];
    }
    return pairs;
}

NSArray *SGAlignLyricTranslations(NSArray<NSDictionary *> *source, NSArray<NSString *> *translations,
                                   NSArray<NSDictionary *> *destination, BOOL matchAdjacent) {
    if (!destination.count || source.count != translations.count) return nil;
    NSArray *fromKeys = keysFor(source), *toKeys = keysFor(destination);
    NSDictionary *from = positions(fromKeys), *to = positions(toKeys);
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:destination.count];
    for (NSUInteger i = 0; i < destination.count; i++) [result addObject:NSNull.null];
    NSMutableIndexSet *usedFrom = [NSMutableIndexSet indexSet], *usedTo = [NSMutableIndexSet indexSet];
    NSMutableArray<NSNumber *> *offsets = [NSMutableArray array];
    for (NSString *key in to) {
        NSArray<NSNumber *> *a = from[key], *b = to[key];
        if (a.count != 1 || b.count != 1) continue;
        NSUInteger i = a[0].unsignedIntegerValue, j = b[0].unsignedIntegerValue;
        result[j] = translations[i];
        [usedFrom addIndex:i];
        [usedTo addIndex:j];
        NSNumber *aTime = timeAt(source, i), *bTime = timeAt(destination, j);
        if (aTime && bTime && key.length >= 8)
            [offsets addObject:@(bTime.longLongValue - aTime.longLongValue)];
    }
    [offsets sortUsingSelector:@selector(compare:)];
    long long offset = offsets.count ? offsets[offsets.count / 2].longLongValue : 0;

    for (NSUInteger j = 0; j < destination.count; j++) {
        if ([usedTo containsIndex:j]) continue;
        NSArray<NSNumber *> *candidates = from[toKeys[j]];
        NSNumber *bTime = timeAt(destination, j);
        if (!candidates.count || !bTime) continue;
        NSUInteger best = NSNotFound;
        long long bestDistance = 2300, nextDistance = LLONG_MAX;
        for (NSNumber *entry in candidates) {
            NSUInteger i = entry.unsignedIntegerValue;
            if ([usedFrom containsIndex:i]) continue;
            NSNumber *aTime = timeAt(source, i);
            if (!aTime) continue;
            long long distance = llabs(bTime.longLongValue - aTime.longLongValue - offset);
            if (distance < bestDistance) {
                nextDistance = bestDistance; bestDistance = distance; best = i;
            } else nextDistance = MIN(nextDistance, distance);
        }
        if (best != NSNotFound && nextDistance - bestDistance >= 350) {
            result[j] = translations[best];
            [usedFrom addIndex:best];
            [usedTo addIndex:j];
        }
    }

    if (!matchAdjacent) return result;
    NSDictionary *fromPairs = uniquePairs(fromKeys, usedFrom);
    NSDictionary *toPairs = uniquePairs(toKeys, usedTo);
    for (NSUInteger j = 0; j < destination.count; j++) {
        if ([usedTo containsIndex:j]) continue;
        NSString *key = toKeys[j];
        NSArray<NSNumber *> *pair = fromPairs[key];
        if ([to[key] count] != 1 || pair.count != 2) continue;
        NSUInteger i = pair[0].unsignedIntegerValue, next = pair[1].unsignedIntegerValue;
        if ([usedFrom containsIndex:i] || [usedFrom containsIndex:next]) continue;
        NSString *a = translations[i], *b = translations[next];
        if (![a isKindOfClass:NSString.class] || ![b isKindOfClass:NSString.class]) continue;
        result[j] = a.length && b.length ? [NSString stringWithFormat:@"%@ %@", a, b] : a.length ? a : b;
        [usedFrom addIndex:i]; [usedFrom addIndex:next]; [usedTo addIndex:j];
    }
    for (NSUInteger i = 0; i < source.count; i++) {
        if ([usedFrom containsIndex:i]) continue;
        NSString *key = fromKeys[i];
        NSArray<NSNumber *> *pair = toPairs[key];
        if ([from[key] count] != 1 || pair.count != 2) continue;
        NSUInteger j = pair[0].unsignedIntegerValue, next = pair[1].unsignedIntegerValue;
        if ([usedTo containsIndex:j] || [usedTo containsIndex:next] || ![translations[i] isKindOfClass:NSString.class]) continue;
        result[j] = translations[i];
        result[next] = @"";
        [usedTo addIndex:j]; [usedTo addIndex:next];
    }
    return result;
}
