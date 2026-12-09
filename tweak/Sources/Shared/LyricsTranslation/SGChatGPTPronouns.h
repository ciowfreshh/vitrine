#import <Foundation/Foundation.h>

@class SGKaraokeLine, UIMenu, UIViewController;

extern NSString *const SGChatGPTResearchVoicesKey;
NSDictionary *SGChatGPTPronounRules(NSString *track);
NSDictionary *SGChatGPTLineVoices(NSString *track, NSArray<SGKaraokeLine *> *lines);
UIMenu *SGChatGPTPronounMenu(UIViewController *presenter, NSString *track, NSArray<SGKaraokeLine *> *lines);
