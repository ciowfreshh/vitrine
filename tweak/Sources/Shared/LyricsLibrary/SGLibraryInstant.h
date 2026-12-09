#import <Foundation/Foundation.h>

@class UIViewController, SGKaraokeLine;

BOOL SGLibraryHasInstantQueue(void);
void SGLibraryStartInstant(UIViewController *presenter, NSArray<NSString *> *tracks);
void SGLibraryNextInstant(UIViewController *presenter);
void SGLibraryClearInstantQueue(void);
void SGLibraryInstantDidImport(NSDictionary *report);
void SGLibraryPasteInstant(UIViewController *presenter);
void SGLibraryInstantForTrack(UIViewController *presenter, NSString *track, NSArray<SGKaraokeLine *> *lines);
