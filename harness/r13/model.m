#import "Shared/LyricsSources/SGPersonalModel.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    @autoreleasepool {
        NSString *ext = nil;
        assert([SGPersonalNormalize(@"[00:00:01] A\n[00:00:05] B",&ext) isEqual:@"[00:01] A\n[00:05] B"]);
        assert([ext isEqual:@"lrc"]);
        assert([SGPersonalNormalize(@"[01:03:05] Test",&ext) isEqual:@"[63:05] Test"]);
        assert([SGPersonalNormalize(@"[00:05.12] A",&ext) isEqual:@"[00:05.12] A"]);
        assert(!SGPersonalNormalize(@"[00:75] Bad",&ext));
        assert(!SGPersonalNormalize(@"[00:00:99] Bad",&ext));
        assert([SGPersonalNormalize(@"[Verse]\nA\nB",&ext) isEqual:@"[syna:plain]\n[Verse]\nA\nB"]);
        assert([ext isEqual:@"txt"]);
        assert(!SGPersonalNormalize(@"<!DOCTYPE tt><tt/>",&ext));
        assert(SGPersonalNormalize(@"<tt><body><p begin='0s' end='1s'>A</p></body></tt>",&ext));
        assert([ext isEqual:@"ttml"]);
        assert(!SGPersonalNormalize(@"<tt><body>",&ext));
        NSString *track=@"0123456789ABCDEFGHIJKL";
        assert(SGPersonalValidTrack(track));
        assert(SGPersonalValidTrack(@"spotify:local:artist::title:180"));
        assert(!SGPersonalValidTrack(@"../lyrics.json"));
        NSMutableArray *rows=[NSMutableArray array];
        for (int i=0;i<3;i++) {
            NSString *key=[SGPersonalPrefix stringByAppendingString:NSUUID.UUID.UUIDString];
            [rows addObject:@{@"name":@"Same", @"key":key, @"title":@"Title", @"artist":@"Name",
                @"ext":@"txt",@"text":@"Body",@"track":track}];
        }
        NSString *key=rows[1][@"key"];
        NSArray *edited=SGPersonalUpdate(rows,track,key,@{@"name":@"Two"});
        assert([edited[1][@"name"] isEqual:@"Two"] && [edited[1][@"key"] isEqual:key]);
        assert([edited[0] isEqual:rows[0]] && [edited[2] isEqual:rows[2]]);
        assert(SGPersonalUpdate(edited,track,key,nil).count==2);
        assert(!SGPersonalUpdate(edited,@"other",key,nil));
        assert(!SGPersonalUpdate(edited,track,key,@{@"track":@"other"}));
        assert(SGPersonalMerge(rows,edited).count==4);
        assert(SGPersonalMerge(rows,rows).count==3);
        assert(!SGPersonalEncode([rows arrayByAddingObject:rows[0]]));
        assert(!SGPersonalDecode([@"{}" dataUsingEncoding:NSUTF8StringEncoding]));
        NSURL *zip=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        assert(SGPersonalZip(zip,SGPersonalEncode(edited)));
        assert([SGPersonalDecode(SGPersonalUnzip(zip)) isEqual:edited]);
        assert(!SGPersonalZip(zip,SGPersonalEncode(rows)));
        [NSFileManager.defaultManager removeItemAtURL:zip error:nil];
        puts("PASS R13 Foundation timestamps, plain text, XML safety, independent UUIDs, merge and ZIP roundtrip");
    }
    return 0;
}
