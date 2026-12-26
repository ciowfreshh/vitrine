#import "SGLocalMetadata.h"
#import <AVFoundation/AVFoundation.h>
#import "LocalFiles.h"
#import "SGLocalTagIO.hpp"
#import "Core/SGCore.h"
#import <sys/stat.h>
#import <stdio.h>
#include <math.h>

static NSURL *documents(void) {
    return [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
}
static BOOL writableAudio(NSURL *url) {
    if (!url.isFileURL || ![url.URLByDeletingLastPathComponent.URLByResolvingSymlinksInPath.path
                            isEqualToString:documents().URLByResolvingSymlinksInPath.path]) return NO;
    if (![@[@"mp3",@"m4a",@"flac",@"wav",@"aac"] containsObject:url.pathExtension.lowercaseString]) return NO;
    struct stat st = {};
    return lstat(url.fileSystemRepresentation, &st) == 0 && S_ISREG(st.st_mode) && st.st_size > 0 && st.st_size <= 500LL*1024*1024;
}
NSArray<NSURL *> *SGLocalOwnedAudioFiles(void) {
    NSArray *urls = [NSFileManager.defaultManager contentsOfDirectoryAtURL:documents() includingPropertiesForKeys:nil
        options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL];
    NSMutableArray *result = [NSMutableArray array];
    for (NSURL *url in urls) if (writableAudio(url)) [result addObject:url];
    [result sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
    }];
    return result;
}
static NSString *stringOf(const std::string &s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding] ?: @"";
}
// Read-only recovery for e.g. ADTS and containers without usable TagLib properties.
// Never send such a file to the tag writer. AVFoundation may perform I/O.
static NSDictionary *recoverAudio(NSURL *url) {
    if ([NSThread isMainThread]) return nil;
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:@{AVURLAssetPreferPreciseDurationAndTimingKey:@NO}];
    if (asset.hasProtectedContent || ![asset tracksWithMediaType:AVMediaTypeAudio].count) return nil;
    double seconds = CMTimeGetSeconds(asset.duration);
    if (!isfinite(seconds) || seconds <= 0 || seconds >= 86400) return nil;
    NSMutableDictionary *tags = [@{@"seconds":@(seconds), @"displayOnly":@YES,
        @"title":url.lastPathComponent.stringByDeletingPathExtension, @"artist":@"", @"album":@""} mutableCopy];
    for (AVMetadataItem *item in asset.commonMetadata) {
        if ([item.commonKey isEqual:AVMetadataCommonKeyArtwork]) {
            NSData *data = item.dataValue;
            if (data.length && data.length <= 12*1024*1024) {
                UIImage *picture = [UIImage imageWithData:data];
                if (picture) tags[@"image"] = picture;
            }
            continue;
        }
        NSString *key = [item.commonKey isEqual:AVMetadataCommonKeyTitle] ? @"title" :
            [item.commonKey isEqual:AVMetadataCommonKeyArtist] ? @"artist" :
            [item.commonKey isEqual:AVMetadataCommonKeyAlbumName] ? @"album" : nil;
        if (key && item.stringValue.length > 0 && item.stringValue.length < 4096) tags[key] = item.stringValue;
    }
    return tags;
}

NSDictionary *SGLocalReadMetadata(NSURL *url) {
    if (!writableAudio(url)) return nil;
    SGLocalTagIO::Tags t;
    if (!SGLocalTagIO::read(url.fileSystemRepresentation,t)) return recoverAudio(url);
    NSMutableDictionary *d = [@{@"title":stringOf(t.title), @"artist":stringOf(t.artist), @"album":stringOf(t.album),
        @"seconds":@(t.durationMs/1000.0)} mutableCopy];
    if (![d[@"title"] length]) d[@"title"] = url.lastPathComponent.stringByDeletingPathExtension;
    if (!t.cover.empty() && t.cover.size() <= 12*1024*1024) {
        UIImage *image = [UIImage imageWithData:[NSData dataWithBytes:t.cover.data() length:t.cover.size()]];
        if (image) d[@"image"] = image;
    }
    return d;
}
NSString *SGLocalUniqueURIForFile(NSURL *url,NSDictionary *tags) {
    NSString *candidate=SGLocalFileCanonicalURI(tags);
    if (!candidate || !writableAudio(url)) return nil;
    for (NSURL *other in SGLocalOwnedAudioFiles()) {
        if ([other.path isEqual:url.path]) continue;
        @autoreleasepool {
            NSDictionary *o=SGLocalReadMetadata(other);
            if (!o) continue;
            BOOL same=YES;
            for (NSString *key in @[@"title",@"artist",@"album"]) if (![(o[key]?:@"") isEqual:(tags[key]?:@"")]) {same=NO;break;}
            if (same && fabs([o[@"seconds"] doubleValue]-[tags[@"seconds"] doubleValue])<=1.5) return nil;
        }
    }
    return candidate;
}
static NSURL *fail(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"SYNA.LocalMetadata" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
    return nil;
}
static BOOL sameFile(const struct stat &a, const struct stat &b) {
    return a.st_dev==b.st_dev && a.st_ino==b.st_ino && a.st_size==b.st_size &&
        a.st_mtimespec.tv_sec==b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec==b.st_mtimespec.tv_nsec;
}
NSURL *SGLocalWriteMetadata(NSURL *url, NSDictionary<NSString *,NSString *> *names, UIImage *cover,
                            NSInteger coverMode, BOOL renameFile, NSError **error) {
    if (!writableAudio(url)) return fail(error,SGL(@"Select a supported audio file in Spotify's folder."));
    NSString *title = [names[@"title"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!title.length) return fail(error,SGL(@"Enter a song title."));
    NSFileManager *fs = NSFileManager.defaultManager;
    struct stat original = {};
    if (lstat(url.fileSystemRepresentation,&original) != 0) return fail(error,SGL(@"The audio file could not be read."));
    NSURL *target = url;
    if (renameFile) {
        NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:\n\r\t"];
        NSString *stem = [[title componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"-"];
        if ([stem hasPrefix:@"."] || stem.length>180 || !stem.length)
            return fail(error,SGL(@"The new file name is not valid."));
        target = [documents() URLByAppendingPathComponent:[stem stringByAppendingPathExtension:url.pathExtension]];
        // APFS may resolve different Unicode/case spellings to the same physical file.
        // Do not mistake it for a different track, nor replace another track.
        struct stat destination = {};
        if (lstat(target.fileSystemRepresentation, &destination) == 0) {
            if (destination.st_dev == original.st_dev && destination.st_ino == original.st_ino) target = url;
            else {
                // A genuine collision: choose a new name without touching the existing audio.
                for (NSUInteger n = 2; n <= 10000; n++) {
                    NSURL *candidate = [documents() URLByAppendingPathComponent:
                        [[NSString stringWithFormat:@"%@ (%lu)",stem,(unsigned long)n] stringByAppendingPathExtension:url.pathExtension]];
                    if (![fs fileExistsAtPath:candidate.path] && lstat(candidate.fileSystemRepresentation,&destination) != 0) {
                        target = candidate; break;
                    }
                }
                if (lstat(target.fileSystemRepresentation,&destination) == 0)
                    return fail(error,SGL(@"A file with this name already exists."));
            }
        }
    }
    // Backup is outside Spotify's scanner. Work only on a separate copy until verified.
    NSURL *support = [fs URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *folder = [[support URLByAppendingPathComponent:@"Vitrine/Audio backups" isDirectory:YES]
                     URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    if (![fs createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    NSURL *backup = [folder URLByAppendingPathComponent:url.lastPathComponent];
    NSURL *staged = [folder URLByAppendingPathComponent:[@"staged" stringByAppendingPathExtension:url.pathExtension]];
    if (![fs copyItemAtURL:url toURL:backup error:error] || ![fs copyItemAtURL:backup toURL:staged error:error]) return nil;
    SGLocalTagIO::Tags tags;
    tags.title = title.UTF8String ?: "";
    tags.artist = [names[@"artist"] UTF8String] ?: "";
    tags.album = [names[@"album"] UTF8String] ?: "";
    if (coverMode == 1 && cover) {
        CGFloat longest=MAX(cover.size.width,cover.size.height);
        if (longest<=0) return fail(error,SGL(@"The cover could not be saved."));
        CGFloat scale=MIN(1.0,1200.0/longest);
        UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat preferredFormat]; format.scale=1;
        CGSize size=CGSizeMake(MAX(1,cover.size.width*scale),MAX(1,cover.size.height*scale));
        UIImage *image=[[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [cover drawInRect:(CGRect){CGPointZero,size}];
        }];
        NSData *data=UIImageJPEGRepresentation(image,.9);
        if (!data.length) return fail(error,SGL(@"The cover could not be saved."));
        const unsigned char *bytes=(const unsigned char *)data.bytes;
        tags.cover.assign(bytes,bytes+data.length);
    }
    auto mode=coverMode==1?SGLocalTagIO::CoverMode::Replace:coverMode==2?SGLocalTagIO::CoverMode::Remove:SGLocalTagIO::CoverMode::Keep;
    if (!SGLocalTagIO::write(staged.fileSystemRepresentation,tags,mode)) {
        [fs removeItemAtURL:staged error:NULL];
        return fail(error,SGL(@"This file's metadata could not be written and verified. The original was not changed."));
    }
    struct stat current={};
    if (lstat(url.fileSystemRepresentation,&current)!=0 || !sameFile(original,current)) {
        [fs removeItemAtURL:staged error:NULL];
        return fail(error,SGL(@"The original file changed while editing. Try again."));
    }
    if (![target.path isEqualToString:url.path]) {
        // moveItem refuses collisions. Only remove the old name once the new copy is in place.
        if (![fs moveItemAtURL:staged toURL:target error:error]) return nil;
        if (![fs removeItemAtURL:url error:error]) {
            [fs removeItemAtURL:target error:NULL]; return nil;
        }
    } else if (rename(staged.fileSystemRepresentation,url.fileSystemRepresentation) != 0) {
        [fs removeItemAtURL:staged error:NULL];
        return fail(error,SGL(@"The verified file could not replace the original."));
    }
    return target;
}
