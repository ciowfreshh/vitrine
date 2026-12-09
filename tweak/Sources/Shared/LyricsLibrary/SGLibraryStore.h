#import <Foundation/Foundation.h>

// A store is used on one serial queue. A track write is atomic and recoverable independently.
@interface SGLibraryStore : NSObject
- (instancetype)initWithDirectory:(NSURL *)directory;
- (NSArray<NSDictionary *> *)summaries;
- (NSDictionary *)track:(NSString *)trackID error:(NSError **)error;
- (BOOL)save:(NSDictionary *)track error:(NSError **)error;
- (BOOL)remove:(NSString *)trackID error:(NSError **)error;
- (BOOL)exportIDs:(NSArray<NSString *> *)ids toURL:(NSURL *)url error:(NSError **)error;
- (BOOL)exportIDs:(NSArray<NSString *> *)ids toURL:(NSURL *)url
    translations:(NSDictionary<NSString *, NSString *> *(^)(NSString *trackID))translations error:(NSError **)error;
- (BOOL)exportIDs:(NSArray<NSString *> *)ids toURL:(NSURL *)url
    translations:(NSDictionary<NSString *, NSString *> *(^)(NSString *trackID))translations
    orderedTranslations:(NSArray<NSString *> *(^)(NSDictionary *track))ordered error:(NSError **)error;
- (NSDictionary *)importInstantResponse:(id)response error:(NSError **)error;
- (NSDictionary *)importURL:(NSURL *)url error:(NSError **)error;
// Scan records use separate atomic files and do not touch the track index.
- (NSDictionary *)scanRecord:(NSString *)name account:(NSString *)account error:(NSError **)error;
- (BOOL)saveScanRecord:(NSDictionary *)value name:(NSString *)name account:(NSString *)account error:(NSError **)error;
@end

SGLibraryStore *SGLibraryLocalStore(void);
dispatch_queue_t SGLibraryQueue(void);
extern NSNotificationName const SGLibraryDidChange;
