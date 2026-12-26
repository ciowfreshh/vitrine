#import <Foundation/Foundation.h>

@class UIViewController, SGKaraokeLine;
UIViewController *SGLyricsLibraryPage(void);
UIViewController *SGLibraryPlayingLyricsPage(void);
void SGLibraryEditPlayingTranslation(NSString *track);
BOOL SGLibraryExportOfflineArchive(NSURL *url, NSError **error);
void SGLibraryMigrateLyricsCache(void);
NSDictionary *SGLibraryImportOfflineArchive(NSURL *url, BOOL *recognized, NSError **error);
NSArray<SGKaraokeLine *> *SGLibraryKaraokeLines(NSDictionary *record);
// Retains separators and maps display order back to document indices for JSON/ZIP export.
NSArray<SGKaraokeLine *> *SGLibraryTranslationLines(NSDictionary *record, NSArray<NSNumber *> **documentIndices);
NSArray<SGKaraokeLine *> *SGLibraryOverlayTranslations(NSArray<SGKaraokeLine *> *original, NSArray<SGKaraokeLine *> *imported);
BOOL SGLibraryShowsTranslation(void);
extern NSString *const SGLibraryShowTranslationKey;
