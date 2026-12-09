#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import "SGChatGPTOAuth.h"
#import "SGChatGPTWire.h"

#define CHECK(...) do { if (!(__VA_ARGS__)) { fprintf(stderr, "FAIL identity line %d: %s\n", __LINE__, #__VA_ARGS__); exit(1); } } while (0)

static NSString *json64(NSDictionary *value) {
    return SGChatGPTBase64URL([NSJSONSerialization dataWithJSONObject:value options:0 error:nil]);
}

static NSString *signedToken(NSDictionary *claims, SecKeyRef signingKey) {
    NSString *jwt = [NSString stringWithFormat:@"%@.%@", json64(@{@"alg": @"RS256", @"kid": @"fixture"}), json64(claims)];
    NSData *signedBytes = [jwt dataUsingEncoding:NSASCIIStringEncoding];
    NSData *sig = (__bridge_transfer NSData *)SecKeyCreateSignature(signingKey,
        kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA256, (__bridge CFDataRef)signedBytes, NULL);
    return sig ? [jwt stringByAppendingFormat:@".%@", SGChatGPTBase64URL(sig)] : nil;
}

int main(void) {
    @autoreleasepool {
        NSString *verifier = @"dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";
        CHECK([SGChatGPTChallenge(verifier) isEqual:@"E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"]);
        NSString *nonce = SGChatGPTRandomSecret();
        CHECK(nonce.length == 43 && ![nonce isEqual:SGChatGPTRandomSecret()]);
        NSDictionary *attributes = @{(__bridge NSString *)kSecAttrKeyType: (__bridge NSString *)kSecAttrKeyTypeRSA,
            (__bridge NSString *)kSecAttrKeySizeInBits: @2048};
        SecKeyRef secret = SecKeyCreateRandomKey((__bridge CFDictionaryRef)attributes, NULL);
        CHECK(secret);
        SecKeyRef public = SecKeyCopyPublicKey(secret);
        CHECK(public);
        NSData *der = (__bridge_transfer NSData *)SecKeyCopyExternalRepresentation(public, NULL);
        CFRelease(public);
        // The generated 2048-bit key's PKCS#1 DER has a 257-byte positive modulus and exponent 65537.
        const uint8_t *bytes = der.bytes;
        CHECK(der.length == 270 && bytes[0] == 0x30 && bytes[4] == 0x02 && bytes[8] == 0);
        NSData *modulus = [der subdataWithRange:NSMakeRange(9, 256)];
        NSData *exponent = [der subdataWithRange:NSMakeRange(267, 3)];
        NSArray *keys = @[@{@"kty": @"RSA", @"alg": @"RS256", @"use": @"sig", @"kid": @"fixture",
            @"n": SGChatGPTBase64URL(modulus), @"e": SGChatGPTBase64URL(exponent)}];
        NSDate *now = NSDate.date;
        NSTimeInterval t = now.timeIntervalSince1970;
        NSMutableDictionary *claims = [@{@"iss": SGChatGPTIssuer, @"aud": @"oaiapp_fixture", @"sub": @"fixture-user",
            @"nonce": nonce, @"exp": @(t + 3600), @"iat": @(t)} mutableCopy];
        NSString *token = signedToken(claims, secret);
        CHECK([SGChatGPTVerifyID(token, keys, @"oaiapp_fixture", nonce, now)[@"sub"] isEqual:@"fixture-user"]);
        CHECK(!SGChatGPTVerifyID(token, keys, @"oaiapp_fixture", @"wrong", now));
        CHECK(!SGChatGPTVerifyID(token, keys, @"oaiapp_other", nonce, now));
        CHECK(!SGChatGPTVerifyID(token, keys, @"oaiapp_fixture", nonce, [now dateByAddingTimeInterval:3650]));
        NSArray *parts = [token componentsSeparatedByString:@"."];
        claims[@"sub"] = @"different";
        NSString *tampered = [NSString stringWithFormat:@"%@.%@.%@", parts[0], json64(claims), parts[2]];
        CHECK(!SGChatGPTVerifyID(tampered, keys, @"oaiapp_fixture", nonce, now));
        CHECK(!SGChatGPTVerifyID(token, @[keys.firstObject, keys.firstObject], @"oaiapp_fixture", nonce, now));
        CFRelease(secret);
        puts("PASS PKCE and signed OIDC token validation");
    }
}
