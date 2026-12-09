#import <CommonCrypto/CommonDigest.h>
#import <Network/Network.h>
#import <Security/Security.h>
#import "SGChatGPTOAuth.h"
#import "SGChatGPTWire.h"

NSString *SGChatGPTRandomSecret(void) {
    uint8_t bytes[32];
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes) != errSecSuccess) return nil;
    return SGChatGPTBase64URL([NSData dataWithBytes:bytes length:sizeof(bytes)]);
}

NSString *SGChatGPTChallenge(NSString *verifier) {
    NSData *data = [verifier dataUsingEncoding:NSASCIIStringEncoding];
    if (!data.length || data.length > 128) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    return SGChatGPTBase64URL([NSData dataWithBytes:digest length:sizeof(digest)]);
}

static NSData *der(uint8_t tag, NSData *data) {
    NSUInteger length = data.length;
    NSMutableData *result = [NSMutableData dataWithBytes:&tag length:1];
    if (length < 128) {
        uint8_t size = (uint8_t)length;
        [result appendBytes:&size length:1];
    } else {
        uint8_t size[] = {0x82, (uint8_t)(length >> 8), (uint8_t)length};
        if (length < 256) { size[1] = 0x81; [result appendBytes:size + 1 length:2]; }
        else [result appendBytes:size length:3];
    }
    [result appendData:data];
    return result;
}

static NSData *derInteger(NSData *data) {
    const uint8_t *bytes = data.bytes;
    NSUInteger first = 0;
    while (first + 1 < data.length && !bytes[first]) first++;
    NSMutableData *integer = [NSMutableData data];
    if (bytes[first] & 0x80) [integer increaseLengthBy:1];
    [integer appendBytes:bytes + first length:data.length - first];
    return der(0x02, integer);
}

static BOOL signatureValid(NSData *signedBytes, NSData *signature, NSDictionary *jwk) {
    NSData *n = SGChatGPTDecodeBase64URL(SGChatGPTString(jwk[@"n"]));
    NSData *e = SGChatGPTDecodeBase64URL(SGChatGPTString(jwk[@"e"]));
    if (![jwk[@"kty"] isEqual:@"RSA"] || (jwk[@"alg"] && ![jwk[@"alg"] isEqual:@"RS256"]) ||
        (jwk[@"use"] && ![jwk[@"use"] isEqual:@"sig"]) || n.length < 256 || n.length > 1024 ||
        signature.length != n.length || !e.length || e.length > 4) return NO;
    const unsigned char *exponent = e.bytes;
    uint32_t exponentValue = 0;
    for (NSUInteger i = 0; i < e.length; i++) exponentValue = (exponentValue << 8) | exponent[i];
    const unsigned char *modulus = n.bytes;
    if (!modulus[0] || (n.length == 256 && !(modulus[0] & 0x80)) ||
        exponentValue < 3 || exponentValue > INT32_MAX || !(exponentValue & 1)) return NO;
    NSMutableData *integers = [derInteger(n) mutableCopy];
    [integers appendData:derInteger(e)];
    NSDictionary *attributes = @{(__bridge NSString *)kSecAttrKeyType: (__bridge NSString *)kSecAttrKeyTypeRSA,
        (__bridge NSString *)kSecAttrKeyClass: (__bridge NSString *)kSecAttrKeyClassPublic};
    SecKeyRef key = SecKeyCreateWithData((__bridge CFDataRef)der(0x30, integers), (__bridge CFDictionaryRef)attributes, NULL);
    if (!key) return NO;
    BOOL valid = SecKeyVerifySignature(key, kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA256,
        (__bridge CFDataRef)signedBytes, (__bridge CFDataRef)signature, NULL);
    CFRelease(key);
    return valid;
}

NSDictionary *SGChatGPTVerifyID(NSString *jwt, NSArray *keys, NSString *client, NSString *nonce, NSDate *now) {
    if (jwt.length > 65536 || !SGChatGPTIssuedClient(client) || !nonce.length) return nil;
    NSArray<NSString *> *pieces = [jwt componentsSeparatedByString:@"."];
    if (pieces.count != 3) return nil;
    NSDictionary *header = SGChatGPTDictionary(SGChatGPTJSON(SGChatGPTDecodeBase64URL(pieces[0])));
    NSString *kid = SGChatGPTString(header[@"kid"]);
    if (![header[@"alg"] isEqual:@"RS256"] || !kid.length || header[@"crit"]) return nil;
    NSDictionary *key = nil;
    for (id entry in keys) {
        NSDictionary *candidate = SGChatGPTDictionary(entry);
        if (![candidate[@"kid"] isEqual:kid]) continue;
        if (key) return nil;
        key = candidate;
    }
    NSData *input = [[NSString stringWithFormat:@"%@.%@", pieces[0], pieces[1]] dataUsingEncoding:NSASCIIStringEncoding];
    if (!key || !signatureValid(input, SGChatGPTDecodeBase64URL(pieces[2]), key)) return nil;
    NSDictionary *claims = SGChatGPTDictionary(SGChatGPTJSON(SGChatGPTDecodeBase64URL(pieces[1])));
    NSString *subject = SGChatGPTString(claims[@"sub"]);
    NSArray *audience = SGChatGPTArray(claims[@"aud"]) ?: (SGChatGPTString(claims[@"aud"]) ? @[claims[@"aud"]] : @[]);
    NSTimeInterval epoch = now.timeIntervalSince1970;
    if (![claims[@"iss"] isEqual:SGChatGPTIssuer] || ![audience containsObject:client] ||
        ((audience.count > 1 || claims[@"azp"]) && ![claims[@"azp"] isEqual:client]) ||
        ![claims[@"exp"] isKindOfClass:NSNumber.class] || [claims[@"exp"] doubleValue] <= epoch - 5 ||
        ![claims[@"iat"] isKindOfClass:NSNumber.class] || [claims[@"iat"] doubleValue] > epoch + 5 ||
        (claims[@"nbf"] && (![claims[@"nbf"] isKindOfClass:NSNumber.class] || [claims[@"nbf"] doubleValue] > epoch + 5)) ||
        ![subject stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length ||
        !SGChatGPTEqualSecret(SGChatGPTString(claims[@"nonce"]), nonce)) return nil;
    return claims;
}

@implementation SGChatGPTLoopback {
    nw_listener_t _listener;
    NSMutableSet *_connections;
    BOOL (^_accept)(NSURL *);
    uint16_t _port;
}

- (void)start:(void (^)(NSURL *))ready accept:(BOOL (^)(NSURL *))accept failed:(void (^)(void))failed {
    nw_parameters_t params = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_parameters_set_local_endpoint(params, nw_endpoint_create_host("127.0.0.1", "0"));
    _listener = nw_listener_create(params);
    if (!_listener) { failed(); return; }
    _accept = [accept copy];
    _connections = [NSMutableSet set];
    nw_listener_set_queue(_listener, dispatch_get_main_queue());
    __weak typeof(self) weakSelf = self;
    nw_listener_set_state_changed_handler(_listener, ^(nw_listener_state_t state, nw_error_t error) {
        SGChatGPTLoopback *self = weakSelf;
        if (!self || !self->_listener) return;
        if (state == nw_listener_state_ready && !self->_port) {
            self->_port = nw_listener_get_port(self->_listener);
            if (self->_port) ready([NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%u/auth/callback", (unsigned)self->_port]]);
            else failed();
        } else if (state == nw_listener_state_failed) {
            failed();
        }
    });
    nw_listener_set_new_connection_handler(_listener, ^(nw_connection_t connection) { [weakSelf connect:connection]; });
    nw_listener_start(_listener);
}

- (void)connect:(nw_connection_t)connection {
    if (!_listener || _connections.count >= 8) { nw_connection_cancel(connection); return; }
    [_connections addObject:connection];
    nw_connection_set_queue(connection, dispatch_get_main_queue());
    __weak typeof(self) weakSelf = self;
    nw_connection_set_state_changed_handler(connection, ^(nw_connection_state_t state, nw_error_t error) {
        if (state == nw_connection_state_ready) [weakSelf receive:connection into:[NSMutableData data]];
        if (state == nw_connection_state_failed || state == nw_connection_state_cancelled) [weakSelf close:connection];
    });
    nw_connection_start(connection);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [weakSelf close:connection];
    });
}

- (void)close:(nw_connection_t)connection {
    if (![_connections containsObject:connection]) return;
    [_connections removeObject:connection];
    nw_connection_set_state_changed_handler(connection, nil);
    nw_connection_cancel(connection);
}

- (void)receive:(nw_connection_t)connection into:(NSMutableData *)bytes {
    __weak typeof(self) weakSelf = self;
    nw_connection_receive(connection, 1, 4096, ^(dispatch_data_t content, nw_content_context_t context, bool complete, nw_error_t error) {
        SGChatGPTLoopback *self = weakSelf;
        if (!self || ![self->_connections containsObject:connection]) return;
        if (content) dispatch_data_apply(content, ^bool(dispatch_data_t segment, size_t offset, const void *buffer, size_t size) {
            [bytes appendBytes:buffer length:size];
            return true;
        });
        if (error || bytes.length > 16384) { [self close:connection]; return; }
        NSData *end = [@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];
        NSRange header = [bytes rangeOfData:end options:0 range:NSMakeRange(0, bytes.length)];
        if (header.location != NSNotFound) [self reply:connection header:[bytes subdataWithRange:NSMakeRange(0, header.location)]];
        else if (complete) [self close:connection];
        else [self receive:connection into:bytes];
    });
}

- (void)reply:(nw_connection_t)connection header:(NSData *)data {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding];
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\r\n"];
    NSArray<NSString *> *request = [lines.firstObject componentsSeparatedByString:@" "];
    NSString *host = [NSString stringWithFormat:@"127.0.0.1:%u", (unsigned)_port];
    NSString *expectedHeader = [@"host: " stringByAppendingString:host];
    NSURL *url = nil;
    if (request.count == 3 && [request[0] isEqual:@"GET"] && [request[1] hasPrefix:@"/auth/callback?"] &&
        [request[2] isEqual:@"HTTP/1.1"] && [[lines valueForKey:@"lowercaseString"] containsObject:expectedHeader]) {
        url = [NSURL URLWithString:[NSString stringWithFormat:@"http://%@%@", host, request[1]]];
    }
    BOOL accepted = url && _accept && _accept(url);
    if (accepted && _listener) {
        nw_listener_cancel(_listener);
        _listener = nil;
    }
    NSData *body = [(accepted ? @"Return to Vitrine to finish signing in." : @"Invalid callback.") dataUsingEncoding:NSUTF8StringEncoding];
    NSString *headers = [NSString stringWithFormat:@"HTTP/1.1 %@\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\nContent-Length: %lu\r\n\r\n",
        accepted ? @"200 OK" : @"400 Bad Request", (unsigned long)body.length];
    NSMutableData *message = [[headers dataUsingEncoding:NSASCIIStringEncoding] mutableCopy];
    [message appendData:body];
    dispatch_data_t response = dispatch_data_create(message.bytes, message.length, dispatch_get_main_queue(), ^{ (void)message; });
    __weak typeof(self) weakSelf = self;
    nw_connection_send(connection, response, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t error) {
        [weakSelf close:connection];
    });
}

- (void)stop {
    if (_listener) nw_listener_cancel(_listener);
    _listener = nil;
    for (nw_connection_t connection in _connections.allObjects) [self close:connection];
    _accept = nil;
}

- (void)dealloc { [self stop]; }
@end
