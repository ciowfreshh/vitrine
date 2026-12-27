#import "SGMusicTools.h"
#import "SGMusicPolicy.h"
#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SpeedPitch.h"
#import "Shared/LyricsSources/SGPersonal.h"
#import "Shared/Navigation/Links.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import <AVFoundation/AVFoundation.h>

static NSString *const rangeKey=@"synatify.music.range", *const soundsKey=@"synatify.music.profiles";
static NSString *currentSong(void) { return SGPersonalTrack(SGKaraokePlayingTrack()); }
static NSString *outputID(void) {
    NSArray<AVAudioSessionPortDescription *> *outputs=AVAudioSession.sharedInstance.currentRoute.outputs;
    if (outputs.count!=1 || [outputs.firstObject.portType isEqual:AVAudioSessionPortAirPlay]) return nil;
    return outputs.firstObject.UID;
}
static NSDictionary *profile(void) {
    return @{@"speed":@(SGPlayerSpeed()), @"pitch":@(SGPlayerPitch()), @"reverb":@(SGPlayerReverb()),
             @"follow":@(SGPlayerPitchFollowsSpeed())};
}
static void loadSound(NSDictionary *data) {
    if (![data isKindOfClass:NSDictionary.class]) return;
    for (NSString *key in @[@"speed",@"pitch",@"reverb",@"follow"]) if (![data[key] isKindOfClass:NSNumber.class]) return;
    double speed=[data[@"speed"] doubleValue], pitch=[data[@"pitch"] doubleValue], reverb=[data[@"reverb"] doubleValue];
    if (!(speed>=.25 && speed<=4 && fabs(pitch)<=24 && reverb>=0 && reverb<=100)) return;
    SGSetPlayerPitchFollowsSpeed([data[@"follow"] boolValue]);
    SGSetPlayerSpeed(speed);
    if (SGPlayerPitchAvailable()) SGSetPlayerPitch((float)pitch);
    SGPlayerSetReverb((float)reverb);
}
static NSDictionary *mapFor(NSString *key) {
    return [NSUserDefaults.standardUserDefaults dictionaryForKey:key] ?: @{};
}
static void store(NSString *key, NSString *identifier, NSDictionary *record) {
    if (!identifier.length) return;
    NSMutableDictionary *map=[mapFor(key) mutableCopy];
    if (record) map[identifier]=record;
    else [map removeObjectForKey:identifier];
    [NSUserDefaults.standardUserDefaults setObject:map forKey:key];
}

@interface SGPracticeObserver : NSObject <SGPlayerStateObserver>
@property(nonatomic,copy) NSString *song, *device, *pending;
@property(nonatomic,copy) NSDictionary *baseline;
@property(nonatomic) NSInteger a,b,start,end,stamp;
@property(nonatomic) CFTimeInterval expires,retry;
@property(nonatomic) BOOL entered,exited;
@property(nonatomic,strong) NSTimer *clock;
@end
static SGPracticeObserver *observer;

@implementation SGPracticeObserver
- (void)route {
    if (!SGMusicActive(SGMusicProfiles) || !SGPlayerSpeedAllowed()) return;
    NSString *uid=outputID();
    if ([_device isEqual:uid]) return;
    self.device=uid;
    NSDictionary *next=uid.length ? mapFor(soundsKey)[uid] : nil;
    if (next && !_baseline) self.baseline=profile();
    if (next) loadSound(next);
    else if (_baseline) { loadSound(_baseline); self.baseline=nil; }
}
- (void)clockIfNeeded {
    BOOL need=_b>=0 || _end>0 || (_start>0 && !_entered) || _pending.length;
    if (!need) { [_clock invalidate]; self.clock=nil; return; }
    if (_clock) return;
    // repeats: loop, intro and outro points have no boundary notification; ends when no boundary or queued seek remains.
    self.clock=[NSTimer timerWithTimeInterval:.10 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    self.clock.tolerance = .015;
    [NSRunLoop.mainRunLoop addTimer:_clock forMode:NSRunLoopCommonModes];
}
- (void)reloadRange {
    NSDictionary *range=_song.length && SGMusicActive(SGMusicTrim)?mapFor(rangeKey)[_song]:nil;
    _start=[range[@"start"] integerValue]; _end=[range[@"end"] integerValue];
    _exited=NO;
    [self clockIfNeeded];
}
- (void)playerStateDidChange:(SPTPlayerState *)state {
    if (SGMusicActive(SGMusicProfiles) && !_device) [self route];
    NSString *next=currentSong();
    if (![_song isEqual:next] && (_song || next)) {
        self.song=next;
        _a=_b=-1; _entered=NO; _retry=0;
        [self reloadRange];
    }
    if (_clock) [self tick:nil];
}
- (void)tick:(NSTimer *)timer {
    CFTimeInterval now=CACurrentMediaTime();
    if (_pending && now>_expires) { self.pending=nil; [self clockIfNeeded]; }
    if (now<_retry) return;
    SPTPlayerState *state=SGPlayerState();
    if (!state || state.isLoading || !_song.length || ![_song isEqual:currentSong()]) return;
    NSInteger ms=SGKaraokePositionMs(), duration=(NSInteger)(state.duration*1000);
    if (ms<0 || duration<=0) return;
    if ([_pending isEqual:_song]) {
        self.pending=nil;
        _entered=YES;
        [self clockIfNeeded];
        if (_stamp>=0 && _stamp<duration) SGKaraokeSeek(_stamp+SGKaraokeDelayMs());
        _retry=now+.65; return;
    }
    if (state.isPaused || !state.isPlaying) return;
    if (_b>=0) {
        if (SGMusicShouldLoop(ms,_a,_b,duration,true)) {
            SGKaraokeSeek(_a);
            _retry=now+.65;
        }
        return;
    }
    if (!_entered) {
        _entered=YES;
        [self clockIfNeeded];
        if (ms<1500 && ms<_start && _start<duration-1000) {
            SGKaraokeSeek(_start); _retry=now+.65; return;
        }
    }
    if (!_exited && _end>0 && ms>=_end && SGMusicInterval(_start,_end,duration)) {
        id<SPTPlayer> player=SGPlayer();
        _exited=YES;
        if ([player respondsToSelector:@selector(skipToNextTrackWithOptions:)]) [player skipToNextTrackWithOptions:nil];
        _end=0;
        [self clockIfNeeded];
    }
}
@end

void SGMusicPlaybackStart(void) {
    if (!SGMusicActive(SGMusicLoop) && !SGMusicActive(SGMusicTrim) && !SGMusicActive(SGMusicProfiles) &&
        !SGMusicActive(SGMusicQuotes) && !SGMusicActive(SGMusicSearch)) return;
    if (!observer) {
        observer=[SGPracticeObserver new];
        observer.a=observer.b=-1;
        SGAddPlayerStateObserver(observer);
        if (SGMusicActive(SGMusicProfiles)) {
            [NSNotificationCenter.defaultCenter addObserverForName:AVAudioSessionRouteChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
                dispatch_async(dispatch_get_main_queue(), ^{ [observer route]; });
            }];
        }
    }
    [observer route];
    [observer playerStateDidChange:SGPlayerState()];
}
void SGMusicOpenMoment(NSString *track, NSInteger stamp) {
    if (!SGPersonalValidTrack(track)) return;
    SGMusicPlaybackStart();
    observer.pending=nil;
    if ([currentSong() isEqual:track]) {
        if (stamp>=0 && stamp<SGPlayerState().duration*1000) SGKaraokeSeek(stamp+SGKaraokeDelayMs());
        return;
    }
    if (SGLocalFileIs(track)) { SGMusicMessage(@"Play this local song first."); return; }
    NSURL *url=[NSURL URLWithString:[@"spotify:track:" stringByAppendingString:track]];
    if (!SGOpenSpotifyURI(url)) { SGMusicMessage(@"Spotify could not open this item."); return; }
    if (stamp>=0) {
        observer.pending=track;
        observer.stamp=stamp;
        observer.expires=CACurrentMediaTime()+10;
        [observer clockIfNeeded];
    }
}

static UIAction *button(NSString *name,NSString *symbol,NSString *uri,void (^run)(NSInteger ms)) {
    return [UIAction actionWithTitle:SGL(name) image:[UIImage systemImageNamed:symbol] identifier:nil handler:^(UIAction *sender){
        if (![uri isEqual:SGURIString(SGPlayerState().track.URI)]) return;
        NSInteger ms=SGKaraokePositionMs();
        if (ms<0) { SGMusicMessage(@"Play this song first."); return; }
        SGMusicPlaybackStart();
        run(ms);
    }];
}
static void updateRange(NSInteger start, NSInteger end) {
    NSInteger duration=(NSInteger)(SGPlayerState().duration*1000);
    if (!SGMusicInterval(start,end ?: duration,duration)) { SGMusicMessage(@"Leave at least one second between the two points."); return; }
    store(rangeKey,currentSong(),(start||end) ? @{@"start":@(start),@"end":@(end)} : nil);
    // The new bounds take effect on the next play. Setting the end at the
    // current position must not immediately skip the track.
    observer.entered=YES;
    observer.start=observer.end=0;
    [observer clockIfNeeded];
}
NSArray<UIMenuElement *> *SGMusicPracticeItems(NSString *uri) {
    NSMutableArray *items=[NSMutableArray array];
    if (SGMusicActive(SGMusicLoop)) {
        UIAction *a=button(@"Set point A",@"a.circle",uri,^(NSInteger ms){
            observer.a=ms; observer.b=-1;
            [observer clockIfNeeded];
        });
        UIAction *b=button(@"Loop to point B",@"b.circle",uri,^(NSInteger ms){
            if (!SGMusicInterval(observer.a,ms,(NSInteger)(SGPlayerState().duration*1000))) {
                SGMusicMessage(@"Leave at least one second between the two points."); return;
            }
            observer.b=ms;
            [observer clockIfNeeded];
        });
        if (observer && observer.a>=0) a.subtitle=[NSString stringWithFormat:@"%ld:%02ld",(long)observer.a/60000,(long)observer.a/1000%60];
        else b.attributes=UIMenuElementAttributesDisabled;
        if (observer && observer.b>=0) b.subtitle=[NSString stringWithFormat:@"%ld:%02ld",(long)observer.b/60000,(long)observer.b/1000%60];
        [items addObject:[UIMenu menuWithTitle:SGL(@"Repeat A–B") image:[UIImage systemImageNamed:@"repeat"] identifier:nil options:0 children:@[
            a,b,button(@"Stop repeating",@"stop.circle",uri,^(NSInteger ms){
                observer.a=observer.b=-1; [observer clockIfNeeded];
            })]]];
    }
    if (SGMusicActive(SGMusicTrim)) {
        UIAction *start=button(@"Start here next time",@"backward.end",uri,^(NSInteger ms){
            updateRange(ms,[mapFor(rangeKey)[currentSong()][@"end"] integerValue]);
        });
        UIAction *end=button(@"End here next time",@"forward.end",uri,^(NSInteger ms){
            updateRange([mapFor(rangeKey)[currentSong()][@"start"] integerValue],ms);
        });
        NSDictionary *r=currentSong()?mapFor(rangeKey)[currentSong()]:nil;
        NSInteger from=[r[@"start"] integerValue],to=[r[@"end"] integerValue];
        if (from>0) start.subtitle=[NSString stringWithFormat:@"%ld:%02ld",(long)from/60000,(long)from/1000%60];
        if (to>0) end.subtitle=[NSString stringWithFormat:@"%ld:%02ld",(long)to/60000,(long)to/1000%60];
        [items addObject:[UIMenu menuWithTitle:SGL(@"Playback range") image:[UIImage systemImageNamed:@"scissors"] identifier:nil options:0 children:@[
            start,end,button(@"Play the entire song",@"arrow.counterclockwise",uri,^(NSInteger ms){ updateRange(0,0); })]]];
    }
    if (SGMusicActive(SGMusicProfiles) && outputID().length) {
        NSString *uid=outputID();
        UIAction *save=button(@"Save sound for this device",@"speaker.wave.2",uri,^(NSInteger ms){
            if (![outputID() isEqual:uid] || !SGPlayerSpeedAllowed()) { SGMusicMessage(@"This audio output is unavailable."); return; }
            store(soundsKey,uid,profile());
            observer.device=uid;
        });
        save.subtitle=AVAudioSession.sharedInstance.currentRoute.outputs.firstObject.portName;
        [items addObject:save];
        if (mapFor(soundsKey)[uid]) [items addObject:button(@"Forget device sound",@"minus.circle",uri,^(NSInteger ms){
            store(soundsKey,uid,nil); observer.device=nil; [observer route];
        })];
    }
    return items;
}

void SGMusicLoopLine(NSString *track, NSInteger ms, BOOL end) {
    if (!track.length || ![SGPersonalTrack(track) isEqual:currentSong()] || ms < 0) return;
    SGMusicPlaybackStart();
    NSInteger pos = MAX(0,ms + SGKaraokeDelayMs());
    if (!end) { observer.a = pos; observer.b = -1; }
    else {
        if (!SGMusicInterval(observer.a,pos,(NSInteger)(SGPlayerState().duration*1000))) {
            SGMusicMessage(@"Leave at least one second between the two points."); return;
        }
        observer.b = pos;
        SGKaraokeSeek(observer.a);
    }
    [observer clockIfNeeded];
}
