#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
#ifdef __cplusplus
extern "C" {
#endif
// Only regular audio files in this application's Documents root are writable.
NSArray<NSURL *> *SGLocalOwnedAudioFiles(void);
NSDictionary * _Nullable SGLocalReadMetadata(NSURL *url);
NSString * _Nullable SGLocalUniqueURIForFile(NSURL *url,NSDictionary *tags);
NSURL * _Nullable SGLocalWriteMetadata(NSURL *url, NSDictionary<NSString *,NSString *> *names,
    UIImage * _Nullable cover, NSInteger coverMode, BOOL renameFile, NSError **error);
#ifdef __cplusplus
}
#endif
NS_ASSUME_NONNULL_END
