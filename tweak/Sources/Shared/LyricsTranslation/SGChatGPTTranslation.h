#import "SGChatGPTWire.h"

@class SGKaraokeLine, SGTranslationSource;

typedef void (^SGChatGPTTranslationDone)(NSArray<NSString *> *lines, SGTranslationSource *source, NSError *error);
typedef NS_ENUM(NSUInteger, SGChatGPTTranslationMode) {
    SGChatGPTManual, SGChatGPTRetranslate, SGChatGPTAutomatic, SGChatGPTQueued, SGChatGPTPreview
};
typedef NS_ENUM(NSUInteger, SGChatGPTPlayerJobState) {
    SGChatGPTPlayerIdle, SGChatGPTPlayerPending, SGChatGPTPlayerRunning
};
extern NSNotificationName const SGChatGPTPlayerJobDidChange;

// Main queue. A manual request starts fresh unless it is resuming its validated partial checkpoint.
BOOL SGChatGPTChosen(void);
BOOL SGChatGPTAutoEnabled(void);
BOOL SGChatGPTAutoNeedsTranslation(NSString *track, NSArray<SGKaraokeLine *> *lines, NSString *language);
BOOL SGChatGPTSaveEnabled(void);
#define SGChatGPTPreferAIKey @"spotifyglass.lyrics.chatgpt-account.preferAI"
#define SGChatGPTBackingKey @"spotifyglass.lyrics.chatgpt-account.translateBacking"
#define SGChatGPTRepairKey @"spotifyglass.lyrics.chatgpt-account.repairMissing"
// The main IDs remain unchanged; backing IDs are appended and identify their parent.
NSArray<NSDictionary *> *SGChatGPTExpandedRows(NSArray<SGKaraokeLine *> *lines);
NSString *SGChatGPTCurrentPrompt(void);
NSString *SGChatGPTErrorText(NSError *error);
void SGChatGPTTranslate(NSString *track, NSArray<SGKaraokeLine *> *lines, NSString *language, NSDictionary *song,
                        SGChatGPTTranslationMode mode, SGChatGPTTranslationDone done);
void SGChatGPTCancelTranslation(NSString *track);
void SGChatGPTCancelQueuedTranslation(NSString *track);
void SGChatGPTCancelPlayerJob(NSString *track, NSString *language);
void SGChatGPTResumePlayerJob(NSString *track, NSString *language);
void SGChatGPTResumePlayerJobs(void);
void SGChatGPTSuspendPlayerJobs(void);
SGChatGPTPlayerJobState SGChatGPTPlayerState(NSString *track, NSString *language);
void SGChatGPTForgetJobs(NSString *track, NSString *language);
void SGChatGPTApplyTranslation(NSArray<SGKaraokeLine *> *lines, NSArray<NSString *> *translations);
NSString *SGChatGPTLyricsHash(NSArray<SGKaraokeLine *> *lines);

// The existing Saved Translations record gains an ordered snapshot and recipe metadata.
NSDictionary *SGChatGPTSavedRecord(NSString *track, NSString *language);
NSArray<NSString *> *SGChatGPTSavedOrdered(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines);
void SGChatGPTSaveOrdered(NSDictionary *metadata, NSArray<NSDictionary *> *rows, NSArray<NSString *> *translations,
                          void (^done)(SGTranslationSource *saved));

// DJ list generation using the same explicitly authorized account session.
void SGChatGPTAskForList(NSString *prompt, NSUInteger count, NSString *things,
                       void (^done)(NSArray<NSString *> *list, NSString *error));
