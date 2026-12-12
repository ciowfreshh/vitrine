#import <Foundation/Foundation.h>

#define SGKeyAIPrompt @"spotifyglass.lyrics.prompt"

extern NSString *const SGChatGPTProvider;
extern NSString *const SGChatGPTDefaultPrompt;
extern NSString *const SGChatGPTIssuer;
extern NSString *const SGChatGPTResource;
extern NSString *const SGChatGPTErrorDomain;
extern NSString *const SGChatGPTModelKey;
extern NSString *const SGChatGPTEffortKey;
extern NSString *const SGChatGPTStyleKey;
extern NSString *const SGChatGPTFullContextKey;
extern NSString *const SGChatGPTAutoKey;
extern NSString *const SGChatGPTSaveKey;

typedef NS_ENUM(NSInteger, SGChatGPTErrorCode) {
    SGChatGPTConnection = 1, SGChatGPTTimeout, SGChatGPTSignIn, SGChatGPTConsent,
    SGChatGPTRestricted, SGChatGPTUsageLimit, SGChatGPTRateLimit, SGChatGPTUnavailable,
    SGChatGPTModelMissing, SGChatGPTFormatUnsupported, SGChatGPTContextLimit,
    SGChatGPTInvalidOutput, SGChatGPTRefused, SGChatGPTCancelled, SGChatGPTChanged,
    SGChatGPTBusy, SGChatGPTStorage, SGChatGPTNoLyrics, SGChatGPTInvalidIdentity,
    SGChatGPTRevokeUnconfirmed, SGChatGPTUnsupportedRequest
};

NSError *SGChatGPTError(SGChatGPTErrorCode code);
NSString *SGChatGPTPromptFromDefaults(NSUserDefaults *prefs);
NSDictionary *SGChatGPTDictionary(id value);
NSArray *SGChatGPTArray(id value);
NSString *SGChatGPTString(id value);
id SGChatGPTJSON(NSData *data);
NSString *SGChatGPTHash(NSData *data);
NSString *SGChatGPTJSONHash(id value);
NSString *SGChatGPTBase64URL(NSData *data);
NSData *SGChatGPTDecodeBase64URL(NSString *value);
BOOL SGChatGPTEqualSecret(NSString *left, NSString *right);
BOOL SGChatGPTIssuedClient(NSString *client);
BOOL SGChatGPTGranted(NSString *scopes);
BOOL SGChatGPTValidToken(NSString *value);
NSDictionary *SGChatGPTTokenSet(NSDictionary *json, NSDictionary *old, NSDate *now);
NSURL *SGChatGPTIssuerURL(id value);
NSData *SGChatGPTForm(NSDictionary<NSString *, NSString *> *fields);
NSURL *SGChatGPTAuthorizeURL(NSString *client, NSString *hostID, NSURL *redirect, NSString *state,
                            NSString *nonce, NSString *challenge, BOOL consent, NSString *email);
NSDictionary *SGChatGPTCallback(NSURL *url, NSURL *redirect, NSString *state, NSString *expectedClient);
NSArray<NSDictionary *> *SGChatGPTCatalog(id payload);
NSDictionary *SGChatGPTModel(NSArray<NSDictionary *> *catalog, NSString *selected);
NSArray<NSString *> *SGChatGPTModelEfforts(NSDictionary *model);
NSDictionary *SGChatGPTTranslationModel(NSArray<NSDictionary *> *catalog, NSString *selection, NSString *effort);
NSDictionary *SGChatGPTSongInput(NSDictionary *song, NSString *language, NSString *style, NSArray<NSDictionary *> *rows,
                                  NSArray<NSDictionary *> *batch, NSArray<NSString *> *completed, BOOL fullContext);
NSDictionary *SGChatGPTRecipe(NSString *track, NSString *language, NSString *model, NSString *effort, NSString *style,
                               NSString *prompt, NSArray<NSDictionary *> *rows, BOOL fullContext);
BOOL SGChatGPTSavedUsesPrompt(NSDictionary *metadata, NSString *prompt);
NSDictionary *SGChatGPTResponseBody(NSString *model, NSString *effort, NSString *prompt, NSDictionary *song, BOOL schema);
NSArray<NSString *> *SGChatGPTReadTranslations(NSString *text, NSArray<NSDictionary *> *expected);
// Accept a structurally valid subset only; NSNull marks missing or blank required IDs.
NSArray *SGChatGPTReadPartialTranslations(NSString *text, NSArray<NSDictionary *> *expected);
NSError *SGChatGPTResponseError(id body, NSInteger status, NSString *requestID, NSString *retryAfter);
NSTimeInterval SGChatGPTRetryDelay(NSString *header, NSDate *now, NSUInteger attempt);

@interface SGChatGPTStream : NSObject
@property (nonatomic, readonly) BOOL completed;
@property (nonatomic, readonly) NSString *text;
@property (nonatomic, readonly) NSString *model;
@property (nonatomic, readonly) BOOL searchedWeb;
@property (nonatomic, readonly) NSError *error;
- (void)append:(NSData *)data;
- (void)finish;
@end
