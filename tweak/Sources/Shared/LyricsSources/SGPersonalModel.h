#pragma once
#import <Foundation/Foundation.h>
#ifdef __cplusplus
extern "C" {
#endif
#define SGPersonalLimit (1024u * 1024u)
#define SGPersonalArchiveLimit (24u * 1024u * 1024u)
#define SGPersonalPrefix @"personal:"
// A stored source identifier, never a defaults key.
static NSString *const SGLyricsOffKey = @"syna.lyrics.off";
BOOL SGPersonalValidTrack(NSString *track);
NSArray *SGPersonalDecode(NSData *data);
NSData *SGPersonalEncode(NSArray *rows);
NSArray *SGPersonalMerge(NSArray *existing, NSArray *incoming);
NSArray *SGPersonalUpdate(NSArray *rows, NSString *track, NSString *key, NSDictionary *changes);
NSString *SGPersonalNormalize(NSString *text, NSString **ext);
BOOL SGPersonalZip(NSURL *url, NSData *data);
NSData *SGPersonalUnzip(NSURL *url);
#ifdef __cplusplus
}
#endif
