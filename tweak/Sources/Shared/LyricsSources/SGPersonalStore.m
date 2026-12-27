#import "Shared/LyricsTranslation/SGRemake.h"
#import "SGPersonal.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Shared/LocalFiles/LocalLyrics.h"

// Immutable snapshots. Disk writes, migration and archive validation never run on a layout pass.
static NSArray *snapshot;
static dispatch_queue_t writer(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("syna.lyrics.versions", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

static NSURL *storeURL(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [support URLByAppendingPathComponent:@"Vitrine/PersonalLyrics/versions.json"];
}

NSArray *SGPersonalAll(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *url = storeURL();
        NSError *error = nil;
        NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&error];
        // On an unreadable file refuse edits. Never replace a damaged store with an empty one.
        snapshot = data ? SGPersonalDecode(data) : (error.code == NSFileReadNoSuchFileError ? @[] : nil);
    });
    @synchronized (writer()) { return snapshot; }
}

NSArray<NSDictionary *> *SGPersonalVersions(NSString *track) {
    NSString *root = SGPersonalTrack(track);
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *row in SGPersonalAll()) if ([row[@"track"] isEqual:root]) [out addObject:row];
    return out;
}

SGLyricsResult *SGPersonalResult(NSString *track, NSString *key) {
    if (![key hasPrefix:SGPersonalPrefix]) return nil;
    for (NSDictionary *row in SGPersonalVersions(track)) {
        if (![row[@"key"] isEqual:key]) continue;
        return SGPersonalParse(row[@"text"], row[@"name"], NULL);
    }
    return nil;
}

void SGPersonalChange(NSArray *(^transform)(NSArray *rows), void (^completion)(BOOL ok)) {
    dispatch_async(writer(), ^{
        NSArray *current = SGPersonalAll();
        NSArray *next = current ? transform(current) : nil;
        BOOL ok = next && [next isEqual:current];
        if (next && !ok) {
            NSData *data = SGPersonalEncode(next);
            NSURL *url = storeURL();
            ok = data && [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                withIntermediateDirectories:YES attributes:nil error:nil] &&
                [data writeToURL:url options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:nil];
            if (ok) { @synchronized (writer()) { snapshot = [next copy]; } }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ if (ok) SGRemakeScheduleBackup(); completion(ok); });
    });
}

// Snapshot existing links when opening the library. Originals remain available under Imported LRC.
// Record which links were copied only after a successful write so deleting a copy stays effective.
void SGPersonalMigrate(void (^completion)(BOOL ok)) {
    NSString *key = @"spotifyglass.lyrics.legacyCopies";
    NSDictionary *links = [NSUserDefaults.standardUserDefaults dictionaryForKey:SGKeyImportedLRCLinks];
    NSMutableDictionary *done = [[NSUserDefaults.standardUserDefaults dictionaryForKey:key] mutableCopy] ?: [NSMutableDictionary dictionary];
    SGPersonalChange(^NSArray *(NSArray *rows) {
        NSMutableArray *add = [NSMutableArray array];
        for (NSString *uri in links) @autoreleasepool {
            NSString *track = SGPersonalTrack(uri);
            if (!SGPersonalValidTrack(track) || [done[uri] isEqual:links[uri]]) continue;
            NSURL *url = SGLocalLyricsLinkedURL(uri);
            if (!url) continue;
            NSString *text = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil];
            if ([text hasPrefix:@"[syna:plain]\n"]) text = [text substringFromIndex:[@"[syna:plain]\n" length]];
            NSString *ext = nil;
            if (!SGPersonalParse(text,@"Imported LRC",&ext)) continue;
            NSDictionary *info = SGLocalFileInfo(track);
            NSString *name = url.lastPathComponent.stringByDeletingPathExtension;
            if (!name.length || name.length > 160) name = @"Imported LRC";
            [add addObject:@{@"key":[SGPersonalPrefix stringByAppendingString:NSUUID.UUID.UUIDString], @"track":track,
                @"title":info[@"title"] ?: name, @"artist":info[@"artist"] ?: @"", @"name":name, @"text":text, @"ext":ext}];
            done[uri] = links[uri];
        }
        return add.count ? SGPersonalMerge(rows,add) : rows;
    }, ^(BOOL ok) {
        if (ok && done.count && ![done isEqual:[NSUserDefaults.standardUserDefaults dictionaryForKey:key]])
            [NSUserDefaults.standardUserDefaults setObject:done forKey:key];
        completion(ok);
    });
}
