#import <Foundation/Foundation.h>
// Standalone Foundation harness has no app language preference.
extern const char *const SGLanguage_vi[];
NSString *SGL(NSString *text) {
    for (const char *const *pair = SGLanguage_vi; pair[0]; pair += 2)
        if ([text isEqualToString:@(pair[0])]) return @(pair[1]);
    return text;
}
#include <float.h>
#import "Shared/LyricsLibrary/SGLibraryModel.h"
#import "Shared/LyricsLibrary/SGLibraryStore.h"
#import "Shared/LyricsLibrary/SGLibraryZIP.h"
#import "Shared/LyricsLibrary/SGLibraryScan.h"
#import "Shared/LyricsLibrary/SGLyricsLibrary.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/LyricsLibrary/SGLibraryOriginal.h"
#import "Shared/LyricsTranslation/SGTranslationAlignment.h"
#import "Shared/LyricsTranslation/SGVietnameseLyrics.h"

void SGSpclientHeaders(void (^completion)(NSDictionary *headers)) { completion(nil); }
void SGLog(NSString *format, ...) {}
NSString *SGKaraokeCollectionContext(void) { return nil; }
NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *trackID) { return nil; }
NSString *SGLyricsCreditFor(NSString *trackID) { return nil; }
BOOL SGLyricsEnabled(void) { return NO; }
void SGLyricsFetchForQuery(SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) { done(nil); }
NSString *const SGLyricsOwnRequestKey = @"TestOwnedRequest";
@implementation SGLyricsQuery
@end

static void check(BOOL condition, NSString *message) {
    if (condition) return;
    NSLog(@"FAIL: %@", message);
    exit(1);
}

static NSString *trackID(NSUInteger index) { return [NSString stringWithFormat:@"%022lu", (unsigned long)index]; }

static void checkR6Lyrics(void) {
    NSArray *from = @[
        @{@"text": @"A different phrase", @"start_ms": @1000}, @{@"text": @"Hold on", @"start_ms": @4000},
        @{@"text": @"Hold on", @"start_ms": @9000},
    ];
    NSArray *to = @[
        @{@"text": @"A different phrase!", @"start_ms": @1400}, @{@"text": @"Hold on.", @"start_ms": @9400},
        @{@"text": @"Unrelated", @"start_ms": @12400},
    ];
    NSArray *aligned = SGAlignLyricTranslations(from, @[@"Khác", @"Chờ nhé", @"Chờ thêm"], to, YES);
    check([aligned isEqual:@[@"Khác", @"Chờ thêm", NSNull.null]], @"only the right timed occurrence reuses a repeated line");
    NSArray *combined = @[@{@"text": @"Two lines together", @"start_ms": @1000}];
    NSArray *split = @[@{@"text": @"Two lines", @"start_ms": @1000}, @{@"text": @"together", @"start_ms": @2000}];
    check([SGAlignLyricTranslations(combined, @[@"Hai dòng gộp lại"], split, YES) isEqual:@[NSNull.null, NSNull.null]],
          @"R7 never places a combined translation under half of its source");
    check(SGTranslationContainsMergedOriginal(@"Nhớ em rồi lại chờ em", @"Nhớ em", @"rồi lại chờ em") &&
          !SGTranslationContainsMergedOriginal(@"Nhớ em nhiều lắm", @"Nhớ em", @"rồi lại chờ em"),
          @"R7 detects a literal accidental adjacent-row merge without treating a paraphrase as one");
    NSArray *cached = SGLibraryKaraokeLines(@{@"lines": @[@{@"text": @"This is a long offline lyric that must wrap correctly", @"startMs": @1000, @"endMs": @4000, @"translation": @"Bản dịch cũ"}]});
    SGKaraokeLine *cachedLine = cached.firstObject;
    check(cached.count == 1 && cachedLine.words.count > 5 && cachedLine.start == 1000 && cachedLine.end == 4000 &&
          [SGKaraokeLineText(cachedLine) isEqual:@"This is a long offline lyric that must wrap correctly"] &&
          [cachedLine.translation isEqual:@"Bản dịch cũ"], @"R7 cached line wraps and keeps the saved boundaries and translation");
    NSArray *english = @[@{@"text": @"We were walking through the city in the rain"},
                         @{@"text": @"The lights are shining through the open window"},
                         @{@"text": @"I will always remember the days we spent together"},
                         @{@"text": @"Everything will be fine when morning comes"}];
    check(SGChatGPTAutoExcluded(english, @[@"en"], .75) && !SGChatGPTAutoExcluded(english, @[@"vi"], .75),
          @"R7 respects selected dominant language, not any Latin script");
    NSArray *known = @[@"a", @"b", @"c", @"d", @"e", @"f", @"g", @"h"];
    check(SGLibrarySameCollectionPrefix(known, [@[@"new"] arrayByAddingObjectsFromArray:known], NO) &&
          !SGLibrarySameCollectionPrefix(known, @[@"a", @"b", @"c", @"d", @"e", @"f", @"g", @"x"], NO),
          @"resume same liked collection after token rotation only when its ordered track anchor matches");
    NSArray *rows = @[
        @{@"id": @0, @"text": @"Người ơi, đừng giấu yêu thương", @"empty": @NO},
        @{@"id": @1, @"text": @"Anh vẫn nhớ em, baby", @"empty": @NO},
        @{@"id": @2, @"text": @"我爱你，好想你", @"empty": @NO},
        @{@"id": @3, @"text": @"Em vẫn chờ so please come back", @"empty": @NO},
        @{@"id": @4, @"text": @"Don't go", @"empty": @NO},
        @{@"id": @5, @"text": @"♪", @"empty": @YES},
    ];
    check(SGVietnameseTranslationTarget(@"vi-VN") &&
          [[SGVietnameseTranslationRows(rows, @"vi") valueForKey:@"id"] isEqual:@[@2, @3, @4]],
          @"Vietnamese batches target the foreign and meaningful mixed lines");
    for (NSDictionary *target in SGVietnameseTranslationRows(rows, @"vi"))
        check(![target[@"allow_blank"] boolValue], @"R8 requires nonblank content for selected rows");
    SGKaraokeLine *voiceMain = SGKaraokeStaticLines(@[@"I remember you"]).firstObject;
    voiceMain.backing = SGKaraokeStaticLines(@[@"Don't go"]).firstObject;
    voiceMain.backing.translation = @"Đừng đi";
    NSDictionary *voiceRecord = SGLibraryOriginalFromLines(@{@"trackId":trackID(999), @"uri":[@"spotify:track:" stringByAppendingString:trackID(999)], @"title":@"R8 fixture", @"artists":@[@"Fixture"]}, @[voiceMain], @"fixture");
    SGKaraokeLine *restored = SGLibraryKaraokeLines(voiceRecord).firstObject;
    check([restored.backing.translation isEqual:@"Đừng đi"], @"R8 archive keeps a separate backing translation");
}

@interface SGLibraryScanner (TestHooks)
- (SGLibraryStore *)store;
- (NSTimeInterval)uptime;
- (void)after:(NSTimeInterval)delay perform:(dispatch_block_t)action;
- (void)loadRequest:(NSURLRequest *)request reply:(void (^)(id, NSHTTPURLResponse *))reply;
@end

@interface SGMockScanner : SGLibraryScanner
@property SGLibraryStore *fixtureStore;
@property NSMutableArray<NSString *> *requests;
@property NSMutableArray<NSNumber *> *pages;
@property NSTimeInterval time, lastRateLimit, minimumDelay;
@property NSUInteger suspendAfterTrack;
@property BOOL suspendBeforeSecondPage, suspended;
@end

@implementation SGMockScanner
- (SGLibraryStore *)store { return self.fixtureStore; }
- (NSTimeInterval)uptime { return self.time; }
- (void)after:(NSTimeInterval)delay perform:(dispatch_block_t)action {
    if (delay == 0.75 && self.suspendAfterTrack && self.requests.count == self.suspendAfterTrack) {
        self.suspended = YES;
        return;
    }
    self.time += delay;
    dispatch_async(dispatch_get_main_queue(), action);
}
- (void)loadRequest:(NSURLRequest *)request reply:(void (^)(id, NSHTTPURLResponse *))reply {
    NSURL *url = request.URL;
    if ([url.path isEqual:@"/v1/me"]) {
        reply(@{@"id": @"fixture-account"}, [[NSHTTPURLResponse alloc] initWithURL:url statusCode:200 HTTPVersion:nil headerFields:nil]);
        return;
    }
    if ([url.path isEqual:@"/v1/me/tracks"]) {
        BOOL secondPage = [url.query containsString:@"offset=50"];
        [self.pages addObject:secondPage ? @50 : @0];
        if (secondPage && self.suspendBeforeSecondPage) {
            self.suspended = YES;
            return;
        }
        NSMutableArray *items = [NSMutableArray array];
        for (NSUInteger i = secondPage ? 51 : 1; i <= (secondPage ? 84 : 50); i++) {
            NSString *uri = [@"spotify:track:" stringByAppendingString:trackID(i)];
            [items addObject:@{@"track": @{@"uri": uri, @"name": @"Test", @"artists": @[@"Test"]}}];
        }
        id next = secondPage ? (id)NSNull.null : @"https://api.spotify.com/v1/me/tracks?limit=50&offset=50";
        reply(@{@"items": items, @"next": next}, [[NSHTTPURLResponse alloc] initWithURL:url statusCode:200 HTTPVersion:nil headerFields:nil]);
        return;
    }
    NSString *identifier = url.lastPathComponent;
    [self.requests addObject:identifier];
    NSUInteger count = [self.requests filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF == %@", identifier]].count;
    NSInteger status = [identifier isEqual:trackID(82)] && count <= 3 ? 429 :
                       [identifier isEqual:trackID(83)] && count == 1 ? 503 : 200;
    if (self.lastRateLimit > 0) self.minimumDelay = MIN(self.minimumDelay, self.time - self.lastRateLimit);
    self.lastRateLimit = status == 429 ? self.time : 0;
    id json = status == 200 ? @{@"lyrics": @{@"syncType": @"LINE_SYNCED", @"lines": @[
        @{@"startTimeMs": @"1000", @"words": @"The original line"},
    ]}} : nil;
    reply(json, [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:nil
                                          headerFields:status == 429 ? @{@"Retry-After": @"12"} : nil]);
}
@end

static SGMockScanner *mockScanner(NSURL *directory) {
    SGMockScanner *scanner = [SGMockScanner new];
    scanner.fixtureStore = [[SGLibraryStore alloc] initWithDirectory:directory];
    scanner.requests = [NSMutableArray array];
    scanner.pages = [NSMutableArray array];
    scanner.minimumDelay = DBL_MAX;
    return scanner;
}

static void waitForScanner(SGMockScanner *scanner) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:15];
    while (scanner.running && !scanner.suspended && [deadline timeIntervalSinceNow] > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}

static void testScanner(NSURL *root) {
    NSURL *directory = [root URLByAppendingPathComponent:@"scan"];
    SGMockScanner *scanner = mockScanner(directory);
    [scanner startWithSource:nil];
    waitForScanner(scanner);
    check(!scanner.running && scanner.requests.count == 88, @"real scanner loop automatically retries and finishes");
    check(scanner.minimumDelay >= 12, @"scanner honors Retry-After across Spotify requests");
    check([scanner.requests.lastObject isEqual:trackID(82)] &&
          [scanner.requests containsObject:trackID(84)], @"scanner advances beyond track 82 and retries it once at the end");
    check([[scanner.fixtureStore track:trackID(82) error:nil][@"status"] isEqual:@"original"] &&
          [scanner.progress containsString:@"84 có lời gốc"], @"all recovered lyrics are persisted and counted once");
    puts("PASS: scanner continues past 82, honors Retry-After, recovers 503 and retries deferred track");

    directory = [root URLByAppendingPathComponent:@"interrupted"];
    SGMockScanner *discovery = mockScanner(directory);
    discovery.suspendBeforeSecondPage = YES;
    [discovery startWithSource:nil];
    waitForScanner(discovery);
    check(discovery.suspended && [discovery.pages isEqual:@[@0, @50]], @"first page was committed before interruption");

    SGMockScanner *lyrics = mockScanner(directory);
    lyrics.suspendAfterTrack = 14;
    [lyrics resumeIfNeeded];
    waitForScanner(lyrics);
    check(lyrics.suspended && [lyrics.pages isEqual:@[@50]] && lyrics.requests.count == 14,
          @"relaunch resumes discovery at the pending page");

    SGMockScanner *reopened = mockScanner(directory);
    [reopened resumeIfNeeded];
    waitForScanner(reopened);
    check(!reopened.running && !reopened.pages.count && [reopened.requests.firstObject isEqual:trackID(15)] &&
          [reopened.progress containsString:@"84 có lời gốc"], @"relaunch resumes the exact lyrics cursor and keeps counts");
    puts("PASS: new scanner instances resume both pagination and the next unprocessed song");
}

static NSDictionary *fixture(NSUInteger index) {
    NSString *identifier = trackID(index);
    BOOL missing = index % 13 == 0;
    BOOL timed = index % 7 != 0;
    return @{@"trackId": identifier, @"uri": [@"spotify:track:" stringByAppendingString:identifier],
             @"title": [NSString stringWithFormat:@"Bài %lu", (unsigned long)index], @"artists": @[@"Nghệ sĩ mô phỏng"],
             @"source": missing ? @"" : @"Bộ dữ liệu mô phỏng", @"language": @"en",
             @"status": missing ? @"missing" : @"original", @"token": @"not-a-real-secret",
             @"lines": missing ? @[] : @[
                 @{@"id": @"0", @"index": @0, @"text": @"Synthetic repeated line", @"startMs": timed ? @1000 : NSNull.null,
                   @"endMs": timed ? @2000 : NSNull.null},
                 @{@"id": @"1", @"index": @1, @"text": @"Synthetic repeated line", @"startMs": timed ? @3000 : NSNull.null,
                   @"endMs": timed ? @4000 : NSNull.null},
             ]};
}

static NSDictionary *translatedTrack(NSDictionary *original) {
    NSMutableDictionary *record = [original mutableCopy];
    NSMutableArray *lines = [NSMutableArray array];
    for (NSDictionary *line in original[@"lines"]) {
        NSMutableDictionary *translated = [line mutableCopy];
        translated[@"translation"] = [line[@"id"] isEqual:@"0"] ? @"Dòng thứ nhất" : @"Dòng điệp khúc";
        [lines addObject:translated];
    }
    record[@"lines"] = lines;
    return record;
}

static NSURL *temporary(NSURL *root, NSString *name) { return [root URLByAppendingPathComponent:name]; }

static void writeJSON(id value, NSURL *url) {
    check([SGLibraryJSON(value, nil) writeToURL:url atomically:YES], @"write JSON fixture");
}

int main(void) {
    @autoreleasepool {
        NSURL *root = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        testScanner(root);
        NSURL *storeURL = temporary(root, @"db");
        SGLibraryStore *store = [[SGLibraryStore alloc] initWithDirectory:storeURL];
        NSMutableArray *ids = [NSMutableArray array];
        for (NSUInteger i = 1; i <= 2100; i++) @autoreleasepool {
            check([store save:fixture(i) error:nil], @"write generated track");
            [ids addObject:trackID(i)];
        }
        store = [[SGLibraryStore alloc] initWithDirectory:storeURL];
        check(store.summaries.count == 2100, @"relaunch 2,100 tracks");
        NSURL *fromSaved = temporary(root, @"saved-map.json");
        NSString *first = trackID(1);
        NSDictionary *record = [store track:first error:nil];
        NSString *firstLine = [record[@"lines"] firstObject][@"text"];
        check([store exportIDs:@[first] toURL:fromSaved translations:^NSDictionary *(NSString *idValue) {
            return [idValue isEqual:first] ? @{firstLine: @"Bản dịch đã lưu"} : nil;
        } error:nil], @"export with existing local translation");
        NSDictionary *exportedRecord = SGLibraryReadJSON([NSData dataWithContentsOfURL:fromSaved], nil);
        check([[exportedRecord[@"lines"] firstObject][@"translation"] isEqual:@"Bản dịch đã lưu"] &&
              [[exportedRecord[@"lines"] firstObject][@"text"] isEqual:firstLine] &&
              ![[[store track:first error:nil][@"lines"] firstObject] objectForKey:@"translation"],
              @"export includes local translation without mutating the stored song");
        NSURL *backup = temporary(root, @"liked.zip");
        check([store exportIDs:ids toURL:backup error:nil], @"export named songs with lyrics");
        NSUInteger exported = 2100 - 2100 / 13;
        SGLibraryZIP *zip = [[SGLibraryZIP alloc] initWithData:[NSData dataWithContentsOfURL:backup] error:nil];
        check(zip.names.count == exported + 1, @"one manifest and only songs with lyrics");
        NSArray *manifest = SGLibraryDocument(SGLibraryReadJSON([zip dataForName:@"manifest.json" error:nil], nil), nil);
        check(manifest.count == exported && ![[manifest valueForKey:@"trackId"] containsObject:trackID(13)], @"missing tracks are excluded");
        NSDictionary *original = SGLibraryReadJSON([zip dataForName:[NSString stringWithFormat:@"tracks/%@.json", ids[0]] error:nil], nil);
        check(!original[@"token"] && [original[@"lines"] count] == 2, @"export original and exclude unknown fields");
        NSURL *single = temporary(root, @"edited.json");
        check([store exportIDs:@[ids[0]] toURL:single error:nil] &&
              [SGLibraryReadJSON([NSData dataWithContentsOfURL:single], nil) isEqual:original], @"one track exports as a standalone JSON");
        writeJSON(translatedTrack(original), single);
        check([[store importURL:single error:nil][@"translated"] intValue] == 1, @"import translations");

        SGLibraryStore *instant = [[SGLibraryStore alloc] initWithDirectory:temporary(root, @"instant")];
        NSMutableDictionary *withVoice = [original mutableCopy];
        NSMutableDictionary *firstVoice = [original[@"lines"][0] mutableCopy];
        firstVoice[@"voice"] = @"A";
        withVoice[@"lines"] = @[firstVoice, original[@"lines"][1]];
        check([instant save:withVoice error:nil], @"save original timings and voice for Instant");
        NSMutableDictionary *result = [@{@"trackId": first, @"fingerprint": @"wrong",
            @"translations": @[@"Dòng một", @"Dòng hai"]} mutableCopy];
        NSDictionary *response = @{@"format": @"spotify-syna-instant-v1", @"tracks": @[result]};
        check(![instant importInstantResponse:response error:nil] &&
            [[instant track:first error:nil][@"status"] isEqual:@"original"], @"wrong fingerprint does not change the song");
        result[@"fingerprint"] = SGLibraryLyricsFingerprint([instant track:first error:nil]);
        check([[instant importInstantResponse:response error:nil][@"instantTracks"] isEqual:@[first]],
              @"accept matching Instant lines");
        NSDictionary *instantResult = [instant track:first error:nil];
        check([instantResult[@"lines"][0][@"translation"] isEqual:@"Dòng một"] &&
              [instantResult[@"lines"][0][@"voice"] isEqual:@"A"] &&
              [instantResult[@"lines"][1][@"startMs"] isEqual:original[@"lines"][1][@"startMs"]],
              @"Instant imports text while preserving sync and voices");
        NSDictionary *saved = [store track:ids[0] error:nil];
        NSArray<SGKaraokeLine *> *playback = SGLibraryKaraokeLines(saved);
        check(playback.count == 2 && playback[0].start == 1000 && playback[1].start == 3000 &&
              [playback[0].translation isEqual:@"Dòng thứ nhất"] && [playback[1].translation isEqual:@"Dòng điệp khúc"] &&
              SGKaraokeLeadLine(playback, 3500) == 1, @"repeated line playback uses index and exact timing");
        NSMutableDictionary *laterFirst = [saved mutableCopy];
        NSMutableDictionary *later = [saved[@"lines"][0] mutableCopy];
        later[@"startMs"] = @5000;
        later[@"endMs"] = @6000;
        laterFirst[@"lines"] = @[later, saved[@"lines"][1], @{@"id": @"2", @"index": @2, @"text": @"♪", @"startMs": @4500, @"endMs": @4700}];
        NSArray<NSNumber *> *documentOrder = nil;
        NSArray<SGKaraokeLine *> *withBreak = SGLibraryTranslationLines(laterFirst, &documentOrder);
        check(withBreak.count == 3 && [documentOrder isEqual:@[@1, @2, @0]] && withBreak[1].start == 4500 &&
              withBreak[2].start == 5000, @"translation retains separator and stable document IDs through timing sort");
        NSURL *orderedJSON = temporary(root, @"ordered-saved.json");
        check([store exportIDs:@[first] toURL:orderedJSON translations:nil
            orderedTranslations:^NSArray *(NSDictionary *track) { return @[@"Bản thứ nhất", @"Bản điệp khúc"]; } error:nil],
            @"export ordered translations for repeated text");
        NSDictionary *orderedExport = SGLibraryReadJSON([NSData dataWithContentsOfURL:orderedJSON], nil);
        check([orderedExport[@"lines"][0][@"translation"] isEqual:@"Bản thứ nhất"] &&
              [orderedExport[@"lines"][1][@"translation"] isEqual:@"Bản điệp khúc"] &&
              [orderedExport[@"lines"][1][@"startMs"] isEqual:@3000], @"ordered export preserves times and repeated lines");
        NSArray<SGKaraokeLine *> *plain = SGLibraryKaraokeLines([store track:trackID(7) error:nil]);
        check(SGKaraokeLinesTiming(plain) == SGKaraokeTimingNone, @"untimed lyrics");
        NSMutableDictionary *damaged = [translatedTrack(original) mutableCopy];
        NSMutableArray *lines = [damaged[@"lines"] mutableCopy];
        NSMutableDictionary *changed = [lines[0] mutableCopy];
        changed[@"startMs"] = @1001;
        lines[0] = changed;
        damaged[@"lines"] = lines;
        writeJSON(damaged, single);
        check([[store importURL:single error:nil][@"errors"] intValue] == 1 &&
              [[store track:ids[0] error:nil] isEqual:saved], @"changed timestamp leaves persisted good data");
        writeJSON(@{@"format": SGLibraryFormat, @"version": @1, @"tracks": @[original, original, translatedTrack(fixture(2))]}, single);
        NSDictionary *duplicates = [store importURL:single error:nil];
        check([duplicates[@"errors"] integerValue] == 2 && [duplicates[@"translated"] integerValue] == 1,
              @"reject both duplicates and keep valid independent import");
        [@"{broken" writeToURL:single atomically:YES encoding:NSUTF8StringEncoding error:nil];
        check(![store importURL:single error:nil], @"malformed JSON rejected");
        NSMutableData *badZIP = [[NSData dataWithContentsOfURL:backup] mutableCopy];
        badZIP.length -= 1;
        check(![[SGLibraryZIP alloc] initWithData:badZIP error:nil], @"truncated ZIP rejected");
        SGLibraryStore *restored = [[SGLibraryStore alloc] initWithDirectory:temporary(root, @"restore")];
        check([[restored importURL:backup error:nil][@"imported"] unsignedIntegerValue] == exported, @"ZIP round trip");
        check([restored remove:trackID(5) error:nil], @"delete local record");
        restored = [[SGLibraryStore alloc] initWithDirectory:temporary(root, @"restore")];
        check(restored.summaries.count == exported - 1 && ![restored track:trackID(5) error:nil], @"local delete persisted");
        check([[restored importURL:backup error:nil][@"errors"] integerValue] == 0 && restored.summaries.count == exported,
              @"retry is idempotent after interruption and restores deleted copy");
        NSMutableDictionary *wordTimed = [translatedTrack(fixture(1)) mutableCopy];
        NSMutableArray *wordRows = [wordTimed[@"lines"] mutableCopy];
        NSMutableDictionary *wordRow = [wordRows[0] mutableCopy];
        wordRow[@"karaoke"] = @{@"s": @1000, @"e": @2000, @"a": @0, @"t": @0,
            @"w": @[@[@"Synthetic", @1000, @1300, @NO], @[@"repeated", @1300, @1600, @NO], @[@"line", @1600, @2000, @NO]]};
        wordRows[0] = wordRow;
        wordTimed[@"lines"] = wordRows;
        NSArray<SGKaraokeLine *> *wordPlayback = SGLibraryKaraokeLines(SGLibraryTrack(wordTimed, nil));
        check(wordPlayback.firstObject.words.count == 3 && wordPlayback.firstObject.words[1].start == 1300 &&
              [wordPlayback.firstObject.translation isEqual:@"Dòng thứ nhất"], @"offline record preserves word times and translation");
        NSURL *streamed = temporary(root, @"streamed.zip");
        SGLibraryZIPWriter *writer = [[SGLibraryZIPWriter alloc] initWithOutput:streamed error:nil];
        NSString *translationName = [NSString stringWithFormat:@"translations/%@.vi.json", first];
        NSData *payload = SGLibraryJSON(@{@"Synthetic repeated line": @"Dòng dịch"}, nil);
        check(![writer addData:payload name:@"translations/../secret.json" error:nil] &&
              [writer addData:payload name:translationName error:nil] &&
              [writer addData:payload name:@"manifest.json" error:nil] && [writer closeOutput:nil],
              @"stream to ZIP with safe translation entries only");
        SGLibraryZIP *streamedZIP = [[SGLibraryZIP alloc] initWithData:[NSData dataWithContentsOfURL:streamed] error:nil];
        check([[streamedZIP dataForName:translationName error:nil] isEqual:payload] &&
              [[streamedZIP dataForName:@"manifest.json" error:nil] isEqual:payload], @"streamed ZIP entries round trip");
        NSString *next;
        check([SGLibraryCollectionOwner(@{@"context": @{@"metadata": @{@"owner_uri": @"spotify:user:fixture"}}}) isEqual:@"fixture"],
              @"resolve owner in wrapped context");
        check([SGLibraryCollectionOwner(@{@"uri": @"spotify:user:fixture:collection"}) isEqual:@"fixture"] &&
              [SGLibraryCollectionOwner(@{@"metadata": @{@"owner_uri": @"spotify:user:fixture"}}) isEqual:@"fixture"] &&
              !SGLibraryCollectionOwner(@{@"uri": @"spotify:collection:tracks"}) &&
              !SGLibraryCollectionOwner(@{@"uri": @"spotify:user:fixture:playlist"}), @"resolve a liked collection owner");
        NSDictionary *page = @{@"pages": @[@{@"tracks": @[@{@"uri": original[@"uri"], @"metadata": @{@"name": @"Tên bài"}},
            @{@"uri": @"spotify:local:skip"}], @"next_page_url": @"hm://collection/v1/page2"}]};
        check(SGLibraryCollectionPage(page, &next, nil).count == 1 &&
              [SGLibrarySpotifyPageURL(next).host isEqual:@"spclient.wg.spotify.com"] &&
              !SGLibrarySpotifyPageURL(@"https://example.org/collection/redirect"), @"pagination does not send headers off host");
        NSDictionary *savedTracks = @{@"items": @[@{@"track": @{@"uri": original[@"uri"], @"name": @"Tên bài",
            @"artists": @[@{@"name": @"Nghệ sĩ"}]}}], @"next": @"https://api.spotify.com/v1/me/tracks?offset=50&limit=50"};
        NSArray *liked = SGLibraryCollectionPage(savedTracks, &next, nil);
        check(liked.count == 1 && [liked[0][@"title"] isEqual:@"Tên bài"] &&
            [liked[0][@"artists"] isEqual:@[@"Nghệ sĩ"]] && SGLibrarySpotifyPageURL(next) &&
            !SGLibrarySpotifyPageURL(@"https://api.spotify.com/v1/me"), @"Spotify Web API pagination");
        NSDictionary *source = @{@"lyrics": @{@"syncType": @"LINE_SYNCED", @"providerDisplayName": @"Fixture",
            @"language": @"en", @"lines": @[
                @{@"startTimeMs": @"1500", @"endTimeMs": @"2000", @"words": @"A quiet line ((Hey))"},
                @{@"startTimeMs": @"3500", @"endTimeMs": @"0", @"words": @"A quiet line ((Hey))"},
            ]}};
        NSDictionary *scanned = SGLibrarySpotifyOriginal(fixture(13), source);
        check([scanned[@"status"] isEqual:@"original"] && [scanned[@"language"] isEqual:@"en"] &&
              [scanned[@"lines"][0][@"text"] isEqual:@"A quiet line ((Hey))"] &&
              [scanned[@"lines"][0][@"startMs"] isEqual:@1500] && [scanned[@"lines"][1][@"endMs"] isEqual:NSNull.null],
              @"lyrics scan fills a previously metadata-only track with original lyrics");
        check([store save:scanned error:nil] && [store exportIDs:@[trackID(13)] toURL:backup error:nil],
              @"newly scanned lyrics export straight from Liked Songs");
        SGLibraryZIP *scannedZip = [[SGLibraryZIP alloc] initWithData:[NSData dataWithContentsOfURL:backup] error:nil];
        NSString *trackFile = [NSString stringWithFormat:@"tracks/%@.json", trackID(13)];
        NSDictionary *scannedFile = SGLibraryReadJSON([scannedZip dataForName:trackFile error:nil], nil);
        writeJSON(translatedTrack(scannedFile), single);
        check([[store importURL:single error:nil][@"translated"] intValue] == 1, @"import a translation of the newly scanned lyrics");
        NSArray<SGKaraokeLine *> *scanLines = SGLibraryKaraokeLines(scanned);
        NSArray<SGKaraokeLine *> *importedLines = SGLibraryKaraokeLines([store track:trackID(13) error:nil]);
        NSArray<SGKaraokeLine *> *overlay = SGLibraryOverlayTranslations(scanLines, importedLines);
        check(overlay.count == 2 && overlay[0].words == scanLines[0].words &&
              [overlay[0].translation isEqual:@"Dòng thứ nhất"] && [overlay[1].translation isEqual:@"Dòng điệp khúc"],
              @"inline player displays the imported translations on separate original lines");
        NSArray *alternate = @[scanLines[0]];
        NSArray<SGKaraokeLine *> *partial = SGLibraryOverlayTranslations(alternate, importedLines);
        check(partial.firstObject.words == scanLines[0].words && [partial.firstObject.translation isEqual:@"Dòng thứ nhất"],
              @"an alternate source keeps its original timing while reusing a matching translation");
        checkR6Lyrics();
        check(!SGLibrarySpotifyOriginal(fixture(13), @{@"lyrics": @{@"lines": @[]}}), @"empty network lyrics stay missing");
        [NSFileManager.defaultManager removeItemAtURL:root error:nil];
        puts("PASS: Spotify original lyrics fixture and inline translations; 2100 tracks, JSON/ZIP round trip, playback line timing, missing, duplicates, invalid data, deletion and resume");
    }
    return 0;
}
