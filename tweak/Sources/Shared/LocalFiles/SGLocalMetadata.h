#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
// Only regular audio files in this application's Documents root are writable.
NSArray<NSURL *> *SGLocalOwnedAudioFiles(void);
NSDictionary * _Nullable SGLocalReadMetadata(NSURL *url);
NSURL * _Nullable SGLocalWriteMetadata(NSURL *url, NSDictionary<NSString *,NSString *> *names,
    UIImage * _Nullable cover, NSInteger coverMode, BOOL renameFile, NSError **error);
NS_ASSUME_NONNULL_END
