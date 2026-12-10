#import <Foundation/Foundation.h>

extern NSNotificationName const SGLibraryScanDidChange;
extern NSString *const SGLibrarySourcePreference;

@interface SGLibraryScanner : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, readonly) NSString *progress;
- (void)startWithSource:(NSURL *)source;
- (void)rescanWithSource:(NSURL *)source;
- (void)resumeIfNeeded;
- (void)pause;
- (void)suspendForBackground;
@end

// Only the URI forms used by Spotify's own context pager are accepted.
NSURL *SGLibrarySpotifyPageURL(NSString *address);
NSString *SGLibraryCollectionOwner(id json);
NSArray *SGLibraryCollectionPage(id json, NSString **next, NSError **error);
BOOL SGLibrarySameCollectionPrefix(NSArray<NSString *> *known, NSArray<NSString *> *current, BOOL complete);
NSSet<NSString *> *SGLibraryScannedLikedIDs(void);
