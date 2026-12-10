#import <Foundation/Foundation.h>

extern NSNotificationName const SGChatGPTBatchDidChange;

@interface SGChatGPTBatch : NSObject
@property (class, nonatomic, readonly) SGChatGPTBatch *shared;
@property (nonatomic, readonly) BOOL running;
@property (nonatomic, readonly) BOOL pending;
@property (nonatomic, readonly) NSString *progress;
- (NSError *)startTracks:(NSArray<NSString *> *)tracks language:(NSString *)language;
- (NSError *)resume;
- (void)resumeIfNeeded;
- (void)suspendForBackground;
- (void)pause;
- (void)cancel;
@end
