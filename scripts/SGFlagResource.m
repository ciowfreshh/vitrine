#import "Flags.h"
#include <stdlib.h>
#include <string.h>

static SGFlagDef emptyFlag;
static SGFlagDef *table = &emptyFlag;
static NSUInteger count;

static void loadFlagResource(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *url = [NSBundle.mainBundle URLForResource:@"SYNAFlagTable" withExtension:@"json"];
        NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
        id decoded = data.length && data.length <= 4 * 1024 * 1024 ?
            [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (![decoded isKindOfClass:NSArray.class] || ![decoded count] || [decoded count] > 20000) return;
        NSArray *rows = decoded;
        SGFlagDef *parsed = calloc(rows.count, sizeof(*parsed));
        if (!parsed) return;
        for (NSUInteger i = 0; i < rows.count; i++) {
            id row = rows[i];
            if (![row isKindOfClass:NSArray.class] || [row count] != 5 ||
                ![row[0] isKindOfClass:NSString.class] || ![row[0] length] || [row[0] length] > 512 ||
                ![row[1] isKindOfClass:NSNumber.class] || ![row[2] isKindOfClass:NSNumber.class] ||
                ![row[3] isKindOfClass:NSNumber.class] || ![row[4] isKindOfClass:NSNumber.class] ||
                [row[1] integerValue] < SGFlagUnknown || [row[1] integerValue] > SGFlagEnum) {
                for (NSUInteger j = 0; j < i; j++) free((void *)parsed[j].key);
                free(parsed);
                return;
            }
            parsed[i] = (SGFlagDef){strdup([row[0] UTF8String]), [row[1] integerValue],
                [row[2] longValue], [row[3] longValue], [row[4] longValue]};
            if (!parsed[i].key || (i && strcmp(parsed[i-1].key, parsed[i].key) >= 0)) {
                for (NSUInteger j = 0; j <= i; j++) free((void *)parsed[j].key);
                free(parsed);
                return;
            }
        }
        table = parsed;
        count = rows.count;
    });
}
const SGFlagDef *SGFlagTableResource(void) { loadFlagResource(); return table; }
NSUInteger SGFlagCountResource(void) { loadFlagResource(); return count; }
