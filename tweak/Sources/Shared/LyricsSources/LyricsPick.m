// One selection per stable track: absent = automatic, off, personal UUID, or provider.
// The menu probes providers only on demand. A failed probe never changes the selection.
#import "SGPersonal.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Core/SGCore.h"
#import "LyricsSources.h"
#import "Shared/Lyrics/Lyrics.h"

NSNotificationName const SGLyricsSourceChosenNotification = @"spotifyglass.lyricsSourceChosen";
NSNotificationName const SGLyricsOffersDidChangeNotification = @"spotifyglass.lyricsOffersDidChange";

// Each track's asks are kept for the menu opened on it again; the picks are kept for the replays, and what
// Automatic puts back, which holds lines, for as many tracks as the walk keeps.
static const NSUInteger kAskedTracks = 10;

// Every source asked for one track, and who waits for them all.
@interface SGLyricsOfferAsk : NSObject
@property (nonatomic, copy) NSString *trackID;
// A result with lines, else NSNull. A source unasked for want of a name, or whose request may have failed, has
// none, and is asked again the next time the menu opens, as is one switched on since.
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *answers;
@property (nonatomic, strong) NSMutableSet<NSString *> *asking;
@property (nonatomic, strong) NSMutableArray<void (^)(void)> *waiting;
@end

@implementation SGLyricsOfferAsk
@end

static NSMutableDictionary<NSString *, SGLyricsOfferAsk *> *sg_asks;
static NSMutableDictionary<NSString *, NSString *> *sg_chosen;
static NSUInteger choiceRevision;
static NSString *const sourceChoicesKey = @"spotifyglass.lyrics.sourceByTrack";

NSString *SGPersonalTrack(NSString *track) {
    if (SGLocalFileIs(track)) return SGLocalFilePersistentURI(track);
    return [track hasPrefix:@"spotify:track:"] ? [track substringFromIndex:14] : track;
}

static NSString *liveTrack(NSString *track) {
    NSString *live = SGKaraokePlayingTrack();
    return [SGPersonalTrack(live) isEqual:SGPersonalTrack(track)] ? live : track;
}

NSString *SGLyricsChosenSource(NSString *track) {
    if (!track.length) return nil;
    NSString *root = SGPersonalTrack(track);
    NSString *session = sg_chosen[root];
    if (session) return session;
    NSDictionary *choices = [NSUserDefaults.standardUserDefaults dictionaryForKey:sourceChoicesKey];
    NSString *key = choices[root] ?: choices[track];
    if (!key && SGLocalFileIs(root) && choices.count) {
        // R12 may have used the metadata revision as part of a local source preference.
        for (NSString *old in choices) if ([SGPersonalTrack(old) isEqual:root]) { key = choices[old]; break; }
    }
    if (![key isKindOfClass:NSString.class]) return nil;
    if (SGMode(key) == SGSourceDisabled || SGMode(key) == SGSourcePersonal) return key;
    return SGFlag(SGKeyRememberLyricsSource, YES) && SGLyricsProviderFor(key) ? key : nil;
}

static void setChoice(NSString *track, NSString *key) {
    NSString *root = SGPersonalTrack(track);
    if (!root.length) return;
    if (!sg_chosen) sg_chosen = [NSMutableDictionary dictionary];
    sg_chosen[root] = key;
    ++choiceRevision;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSDictionary *old = [defaults dictionaryForKey:sourceChoicesKey];
    NSMutableDictionary *choices = [old mutableCopy] ?: [NSMutableDictionary dictionary];
    if (SGLocalFileIs(root)) {
        for (NSString *alias in old) if ([SGPersonalTrack(alias) isEqual:root]) [choices removeObjectForKey:alias];
    }
    BOOL persist = SGMode(key) != SGSourceProvider || SGFlag(SGKeyRememberLyricsSource, YES);
    choices[root] = persist ? key : nil;
    if (![old isEqual:choices]) [defaults setObject:choices forKey:sourceChoicesKey];
    SGLyricsSetFailure(track, NO);
    SGLyricsNotesEmptied();
}

void SGLyricsResetOffers(void) { [sg_asks removeAllObjects]; }

static NSDictionary<NSString *, SGLyricsResult *> *offersIn(SGLyricsOfferAsk *ask) {
    NSMutableDictionary<NSString *, SGLyricsResult *> *offers = [NSMutableDictionary dictionary];
    [ask.answers enumerateKeysAndObjectsUsingBlock:^(NSString *key, id answer, BOOL *stop) {
        if (answer != NSNull.null) offers[key] = answer;
    }];
    return offers;
}

static void askMissing(SGLyricsOfferAsk *ask) {
    NSString *trackID = ask.trackID;
    NSMutableDictionary<NSString *, SGLyricsQuery *> *queries = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (NSString *key in SGLyricsOrder()) {
        if (ask.answers[key] || [ask.asking containsObject:key]) continue;
        // A query each, so what one source learns does not change what the next is asked.
        SGLyricsQuery *query = SGLyricsQueryFor(trackID);
        if (SGLyricsProviderFor(key).needsName && !(query.title.length && query.artist.length)) continue;
        queries[key] = query;
        [keys addObject:key];
    }
    if (!keys.count) return;
    SGLog(@"lyrics: asking %@ at once for %@, for the player's ⋯", [keys componentsJoinedByString:@", "], trackID);
    [ask.asking addObjectsFromArray:keys];
    for (NSString *key in keys) {
        SGLyricsProvider *provider = SGLyricsProviderFor(key);
        SGLyricsQuery *query = queries[key];
        NSUInteger failures = SGLyricsFailures();
        provider.ask(query, ^(SGLyricsResult *result) {
            if (result.karaokeLines.count && !result.provider) result.provider = provider.name;
            // As in the walk: nothing, while a request failed, may be a busy server rather than no lyrics.
            BOOL failed = !result.karaokeLines.count && SGLyricsFailures() != failures;
            SGLog(@"lyrics: %@ offers %lu lines for %@%@", key, (unsigned long)result.karaokeLines.count, trackID,
                  failed ? @", a request failed on the way; not kept" : @"");
            if (failed) SGLyricsSetFailure(trackID, YES);
            if (!failed) ask.answers[key] = result.karaokeLines.count ? result : NSNull.null;
            [ask.asking removeObject:key];
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsOffersDidChangeNotification object:trackID];
            });
            if (ask.asking.count) return;
            NSArray *waiting = [ask.waiting copy];
            [ask.waiting removeAllObjects];
            for (void (^done)(void) in waiting) done();
        });
    }
}

static SGLyricsOfferAsk *askFor(NSString *trackID) {
    if (!sg_asks) sg_asks = [NSMutableDictionary dictionary];
    SGLyricsOfferAsk *ask = sg_asks[trackID];
    if (!ask) {
        if (sg_asks.count >= kAskedTracks) [sg_asks removeAllObjects];
        ask = sg_asks[trackID] = [SGLyricsOfferAsk new];
        ask.trackID = trackID;
        ask.answers = [NSMutableDictionary dictionary];
        ask.asking = [NSMutableSet set];
        ask.waiting = [NSMutableArray array];
    }
    askMissing(ask);
    return ask;
}

void SGLyricsAskOffers(NSString *trackID) {
    askFor(trackID);
}

NSDictionary<NSString *, SGLyricsResult *> *SGLyricsOffersSoFar(NSString *trackID, NSArray<NSString *> **asking) {
    SGLyricsOfferAsk *ask = trackID ? sg_asks[trackID] : nil;
    if (asking) *asking = ask.asking.allObjects ?: @[];
    return ask ? offersIn(ask) : @{};
}

void SGLyricsOffers(NSString *trackID, NSTimeInterval wait, void (^done)(NSDictionary<NSString *, SGLyricsResult *> *offers)) {
    SGLyricsOfferAsk *ask = askFor(trackID);
    __block BOOL called = NO;
    void (^once)(void) = ^{
        if (called) return;
        called = YES;
        done(offersIn(ask));
    };
    if (!ask.asking.count) {
        once();
        return;
    }
    [ask.waiting addObject:once];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), once);
}

static void show(NSString *trackID, NSString *credit, NSArray<SGKaraokeLine *> *lines) {
    // The credit before the lines, which the lyrics page asks for once it has them.
    SGLyricsSetCredit(trackID, credit);
    SGKaraokeKeepLines(trackID, lines ?: @[]);
    // Queued behind the keep above, so a page that drops its lines on this finds the new ones kept.
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsSourceChosenNotification object:trackID];
    });
}

void SGLyricsChooseSource(NSString *trackID, NSString *key) {
    id result = sg_asks[trackID].answers[key];
    if (![result isKindOfClass:SGLyricsResult.class]) return;
    SGLyricsResult *lyrics = result;
    trackID = liveTrack(trackID);
    setChoice(trackID, key);
    SGLyricsKeepChosen(trackID, lyrics);
    show(trackID, lyrics.provider, lyrics.karaokeLines);
}

void SGChoosePersonal(NSString *track, NSString *key) {
    track = liveTrack(track);
    if (!track.length) return;
    BOOL off = [key isEqual:SGLyricsOffKey];
    SGLyricsResult *lyrics = off ? nil : SGPersonalResult(track, key);
    if (!off && !lyrics.karaokeLines.count) return;
    setChoice(track, key);
    if (off) {
        SGLyricsRestoreKept(track, NSNull.null);
        [sg_asks removeObjectForKey:track];
    } else SGLyricsKeepChosen(track, lyrics);
    show(track, off ? SGL(@"No lyrics") : lyrics.provider, lyrics.karaokeLines);
}

void SGLyricsChooseAutomatic(NSString *track) {
    track = liveTrack(track);
    if (!track.length) return;
    setChoice(track, nil);
    SGLyricsRestoreKept(track, nil);
    SGLyricsSetCredit(track, nil);
    SGKaraokeAskAgain(track);
    if ([SGKaraokePlayingTrack() isEqual:track]) SGLyricsPrefetch(track);
    [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsSourceChosenNotification object:track];
}

void SGForgetPersonal(NSString *track, NSString *key) {
    if ([SGLyricsChosenSource(track) isEqual:key]) SGLyricsChooseAutomatic(track);
}

void SGLyricsFetchAgain(NSString *trackID) {
    if (!trackID.length) return;
    SGLog(@"lyrics: %@ fetched again, everything kept for it forgotten", trackID);
    if (SGLyricsOff(trackID)) return;
    SGLyricsSetFailure(trackID, NO);
    [sg_asks removeObjectForKey:trackID];
    SGLyricsCacheDelete(trackID);
    SGLyricsRestoreKept(trackID, nil);
    SGMusixmatchForget(trackID);
    SGSpicyLyricsForget(trackID);
    SGKaraokeAskAgain(trackID);
    [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsSourceChosenNotification object:trackID];
}

// Read only the presentation model. A late cached translation cannot displace an explicit choice.
NSArray<SGKaraokeLine *> *SGPresentationLyrics(NSString *track) {
    if (!track.length) return nil;
    static NSString *lastTrack, *lastKey;
    static NSUInteger lastRevision;
    static SGLyricsResult *personal;
    if (lastRevision != choiceRevision || ![track isEqual:lastTrack]) {
        lastTrack = [track copy];
        lastRevision = choiceRevision;
        lastKey = SGLyricsChosenSource(track);
        personal = SGMode(lastKey) == SGSourcePersonal ? SGPersonalResult(track,lastKey) : nil;
    }
    if (!lastKey) {
        NSArray *base = SGKaraokeLinesForTrack(track);
        SGLyricsResult *answer = SGLyricsKeptAnswer(track);
        if (!base.count && !answer.picked) return answer.karaokeLines;
        return base.count ? base : nil;
    }
    if (SGMode(lastKey) == SGSourceDisabled) return nil;
    if (personal) return personal.karaokeLines;
    SGLyricsResult *selected = SGLyricsKeptAnswer(track);
    return selected.picked ? selected.karaokeLines : nil;
}

void SGPresentationRequest(NSString *track) {
    if (track.length && !SGLyricsOff(track)) SGKaraokeRequestLyrics(track);
}
