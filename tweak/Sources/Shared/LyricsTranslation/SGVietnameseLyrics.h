#import <Foundation/Foundation.h>

BOOL SGVietnameseTranslationTarget(NSString *language);
NSArray<NSDictionary *> *SGVietnameseTranslationRows(NSArray<NSDictionary *> *rows, NSString *sourceLanguage);

extern NSString *const SGChatGPTExclusionEnabledKey;
extern NSString *const SGChatGPTExcludedLanguagesKey;
extern NSString *const SGChatGPTExcludedLanguageThresholdKey;
BOOL SGChatGPTAutoExcluded(NSArray<NSDictionary *> *rows, NSArray<NSString *> *languages, double threshold);
