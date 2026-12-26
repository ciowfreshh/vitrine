#import "SGPersonalModel.h"
#include "Shared/LocalFiles/SGLocalZIP.hpp"

// Only our own fixed manifest is accepted. No archive member ever becomes a filesystem path.
static NSURL *temporary(void) {
    return [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
}
BOOL SGPersonalZip(NSURL *url, NSData *data) {
    if (!data.length || data.length > SGPersonalArchiveLimit || !url.isFileURL) return NO;
    NSURL *tmp = temporary();
    if (![data writeToURL:tmp options:NSDataWritingWithoutOverwriting error:nil]) return NO;
    BOOL ok = SGLocalZIP::write(url.fileSystemRepresentation, {{"lyrics.json",tmp.fileSystemRepresentation}});
    [NSFileManager.defaultManager removeItemAtURL:tmp error:nil];
    return ok;
}
NSData *SGPersonalUnzip(NSURL *url) {
    if (!url.isFileURL) return nil;
    std::vector<SGLocalZIP::Entry> entries;
    if (!SGLocalZIP::inspect(url.fileSystemRepresentation, entries) || entries.size()!=1 ||
        entries[0].name!="lyrics.json" || entries[0].size>SGPersonalArchiveLimit) return nil;
    NSURL *tmp = temporary();
    if (!SGLocalZIP::extract(url.fileSystemRepresentation,entries[0],tmp.fileSystemRepresentation)) return nil;
    NSData *data = [NSData dataWithContentsOfURL:tmp];
    [NSFileManager.defaultManager removeItemAtURL:tmp error:nil];
    return data;
}
