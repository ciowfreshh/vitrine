#import <UIKit/UIKit.h>

extern NSNotificationName const SGChatGPTAccountDidChange;

// Session state, UI and account completions are owned by the main queue.
@interface SGChatGPTAccount : NSObject
@property (class, nonatomic, readonly) SGChatGPTAccount *shared;
@property (nonatomic, readonly) NSString *clientID;
@property (nonatomic, readonly) NSString *email;
@property (nonatomic, readonly) NSArray<NSDictionary *> *registrations;
@property (nonatomic, readonly) NSArray<NSDictionary *> *models;
@property (nonatomic, readonly) NSUInteger revision;
@property (nonatomic, readonly) BOOL signedIn;
@property (nonatomic, readonly) BOOL instantVerified;
@property (nonatomic, readonly) BOOL planGranted;
@property (nonatomic, readonly) BOOL inferenceVerified;
@property (nonatomic, readonly) BOOL limited;
@property (nonatomic, readonly) BOOL busy;
@property (nonatomic, readonly) NSError *accessIssue;
- (void)connectFrom:(UIViewController *)presenter client:(NSString *)client consent:(BOOL)consent
               done:(void (^)(NSError *error))done;
- (void)signOut:(void (^)(NSError *error))done;
- (void)forgetLocalAccounts;
- (void)allowUsageRetry;
- (void)noteCompletedInference;
- (BOOL)recordInstantVerified:(BOOL)verified;
- (void)noteInferenceError:(NSError *)error;
- (void)modelsRefreshing:(BOOL)force done:(void (^)(NSArray<NSDictionary *> *models, NSError *error))done;
- (void)accessTokenReplacing:(NSString *)rejected done:(void (^)(NSString *token, NSError *error))done;
@end

NSURLSessionConfiguration *SGChatGPTSessionConfig(NSTimeInterval timeout);
