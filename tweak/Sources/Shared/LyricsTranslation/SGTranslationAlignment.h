#import <Foundation/Foundation.h>

extern NSString *const SGKeyReuseTranslationsAcrossSources;

// Inputs are rows with text, start_ms and timing (2 means untimed).
// An unmatched destination is NSNull. An empty string hides a deliberately skipped line.
NSArray *SGAlignLyricTranslations(NSArray<NSDictionary *> *source, NSArray<NSString *> *translations,
                                   NSArray<NSDictionary *> *destination, BOOL matchAdjacent);
NSString *SGTranslationLineKey(NSString *text);

// Detect the exact original text of two neighboring lines accidentally placed under one row.
BOOL SGTranslationContainsMergedOriginal(NSString *translation, NSString *current, NSString *neighbor);
