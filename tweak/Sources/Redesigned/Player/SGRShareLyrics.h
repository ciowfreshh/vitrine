#import <Foundation/Foundation.h>

void SGRShareLyrics(NSString *trackURI);
void SGRShareLyricsLine(NSString *trackURI, NSString *text, NSUInteger index, NSUInteger count);
@class UIViewController;
void SGRShowLyricCard(UIViewController *host, NSString *uri, NSUInteger selected);
