#import <Foundation/Foundation.h>

NSString *SGChatGPTRandomSecret(void);
NSString *SGChatGPTChallenge(NSString *verifier);
NSDictionary *SGChatGPTVerifyID(NSString *jwt, NSArray *keys, NSString *client, NSString *nonce, NSDate *now);

@interface SGChatGPTLoopback : NSObject
- (void)start:(void (^)(NSURL *redirect))ready
       accept:(BOOL (^)(NSURL *url))accept
       failed:(void (^)(void))failed;
- (void)stop;
@end
