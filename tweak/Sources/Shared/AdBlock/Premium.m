#import "AdBlock.h"
#import "Protobuf.h"

// Preserve the account and playback configuration delivered by Spotify.
NSData *SGPatchCustomize(__unused NSData *body) {
    return nil;
}

NSData *SGPatchBootstrap(__unused NSData *body) {
    return nil;
}

NSData *SGPatchNebulaAttributes(__unused NSData *body) {
    return nil;
}

NSData *SGPatchRemoteConfiguration(__unused NSData *body) {
    return nil;
}

// A false BoolValue is an empty message, as protobuf writes it.
static NSData *boolValue(BOOL on) {
    return on ? SGPBSerialize(@[SGPBVarint(1, 1)]) : [NSData data];
}

static void setValue(NSMutableArray<SGPBField *> *value, SGPBField *replacement) {
    [value filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SGPBField *field, NSDictionary *bindings) {
        return field.number < 3 || field.number > 5;
    }]];
    [value addObject:replacement];
}

NSData *SGForceRemoteBool(NSData *body, NSString *scope, NSString *name) {
    return SGPBEdit(body, @[@1], ^NSData *(NSData *configuration) {
        NSMutableArray<SGPBField *> *fields = SGPBParse(configuration);
        if (!fields) return nil;
        BOOL found = NO;
        for (SGPBField *field in fields) {
            NSMutableArray<SGPBField *> *value = field.number == 3 && field.wire == 2 ? SGPBParse(field.payload) : nil;
            NSArray<SGPBField *> *parts = SGPBFirst(value, 1) ? SGPBParse(SGPBFirst(value, 1).payload) : nil;
            if (![SGPBText(SGPBFirst(parts, 1)) isEqualToString:scope] || ![SGPBText(SGPBFirst(parts, 2)) isEqualToString:name]) continue;
            setValue(value, SGPBBytes(3, boolValue(YES)));
            field.payload = SGPBSerialize(value);
            found = YES;
        }
        if (!found) {
            NSData *identifier = SGPBSerialize(@[SGPBString(1, scope), SGPBString(2, name)]);
            [fields addObject:SGPBBytes(3, SGPBSerialize(@[SGPBBytes(1, identifier), SGPBBytes(3, boolValue(YES))]))];
        }
        return SGPBSerialize(fields);
    });
}
