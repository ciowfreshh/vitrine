#import "SGVietnameseLyrics.h"
#import <NaturalLanguage/NaturalLanguage.h>

BOOL SGVietnameseTranslationTarget(NSString *language) {
    NSString *code = [language componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-_"]].firstObject;
    return [code.lowercaseString isEqual:@"vi"];
}

NSArray<NSDictionary *> *SGVietnameseTranslationRows(NSArray<NSDictionary *> *rows, NSString *sourceLanguage) {
    static NSRegularExpression *words, *otherScript;
    static NSCharacterSet *vietLetters;
    static NSSet *fillers, *foreignMarkers, *foreignStandalone, *vietWords;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        words = [NSRegularExpression regularExpressionWithPattern:@"\\p{L}+(?:['’]\\p{L}+)*" options:0 error:nil];
        otherScript = [NSRegularExpression regularExpressionWithPattern:
            @"[\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}\\p{Cyrillic}\\p{Arabic}\\p{Thai}\\p{Devanagari}\\p{Greek}\\p{Hebrew}]"
            options:0 error:nil];
        vietLetters = [NSCharacterSet characterSetWithCharactersInString:
            @"ăđơưạảấầẩẫậắằẳẵặẹẻẽếềểễệỉịọỏốồổỗộớờởỡợụủứừửữựỳỵỷỹ"];
        fillers = [NSSet setWithArray:[@"oh ooh ah aah uh uhh eh ay ayy hey yo yeah yea huh nah woah wow hmm mm mmm la na baby" componentsSeparatedByString:@" "]];
        foreignMarkers = [NSSet setWithArray:[@"i you your love goodbye hello don't can't won't never wanna gonna only miss sorry forever come back without always the c'est quiero amour ich liebe" componentsSeparatedByString:@" "]];
        foreignStandalone = [NSSet setWithArray:[@"goodbye forever sorry hello never please always" componentsSeparatedByString:@" "]];
        vietWords = [NSSet setWithArray:[@"anh em con cua yeu thuong nguoi toi chung minh nguoi toi hom nay ngay mai chung ta thoi roi khong trong duong muon" componentsSeparatedByString:@" "]];
    });
    NLLanguageRecognizer *recognizer = [NLLanguageRecognizer new];
    NSMutableArray *selected = [NSMutableArray array];
    NSMutableDictionary *seen = [NSMutableDictionary dictionary];
    BOOL sourceVietnamese = SGVietnameseTranslationTarget(sourceLanguage);
    for (NSDictionary *row in rows) {
        NSString *text = [row[@"text"] precomposedStringWithCanonicalMapping].lowercaseString;
        if ([row[@"empty"] boolValue] || !text.length) continue;
        NSNumber *needs = seen[text];
        if (!needs) {
            NSRange range = NSMakeRange(0, text.length);
            NSUInteger meaningful = 0, viTokens = 0, foreignTokens = 0;
            BOOL standalone = NO;
            for (NSTextCheckingResult *match in [words matchesInString:text options:0 range:range]) {
                NSString *word = [[text substringWithRange:match.range] stringByReplacingOccurrencesOfString:@"’" withString:@"'"];
                if ([fillers containsObject:word]) continue;
                meaningful++;
                NSString *folded = [word stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
                if ([vietWords containsObject:folded]) viTokens++;
                if ([foreignMarkers containsObject:word]) foreignTokens++;
                standalone |= [foreignStandalone containsObject:word];
            }
            BOOL foreign = [otherScript firstMatchInString:text options:0 range:range] != nil;
            BOOL viAccent = [text rangeOfCharacterFromSet:vietLetters].location != NSNotFound;
            if (meaningful && !foreign) {
                [recognizer reset];
                [recognizer processString:text];
                NSDictionary *hypotheses = [recognizer languageHypothesesWithMaximum:3];
                double vi = [hypotheses[NLLanguageVietnamese] doubleValue];
                if (viAccent || vi >= .65 || viTokens >= 3 || (sourceVietnamese && viTokens >= 2))
                    foreign = foreignTokens >= 2 || standalone;
                else if (sourceVietnamese && viTokens > 0)
                    foreign = foreignTokens > 0;
                else
                    foreign = foreignTokens > 0 || meaningful >= 2 || !sourceVietnamese;
            }
            needs = @(meaningful && foreign);
            seen[text] = needs;
        }
        if (!needs.boolValue) continue;
        NSMutableDictionary *target = [row mutableCopy];
        target[@"allow_blank"] = @YES;
        [selected addObject:target];
    }
    return selected;
}
