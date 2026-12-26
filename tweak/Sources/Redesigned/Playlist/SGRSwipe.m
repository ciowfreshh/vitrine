#import "SGRSwipe.h"
#import <objc/message.h>
#import "Shared/MusicTools/SGMusicTools.h"
#import "SGRSwipePolicy.h"
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "Shared/HeadGestures/HeadGestures.h"
#import "Shared/LyricsSources/SGPersonal.h"
#import "Shared/Player/PlayerState.h"
#import "Redesigned/Kit/SGRKit.h"
#import <objc/runtime.h>

static NSString *const enabledKey=@"synatify.swipe.enabled", *const paletteKey=@"synatify.swipe.palette";
static NSString *swipeKey(BOOL left, NSString *field) {
    return [NSString stringWithFormat:@"synatify.swipe.%@.%@", left ? @"left" : @"right",field];
}
static NSArray *titles(void) {
    return @[@"None",@"Add to queue",@"Add to Liked Songs",@"Copy song link",@"Share song",@"Add or edit lyrics",@"Remove from Liked Songs"];
}
static NSArray *icons(void) {
    return @[@"minus",@"text.badge.plus",@"heart.fill",@"link",@"square.and.arrow.up",@"quote.bubble",@"heart.slash"];
}
static NSInteger actionIndex(BOOL left, BOOL far) {
    NSInteger n=SGInt(swipeKey(left,far ? @"far" : @"near"),far ? 0 : (left ? 1 : 2));
    return n>=0 && n<(NSInteger)titles().count ? n : 0;
}
static UIColor *shade(BOOL left) {
    NSInteger n=SGInt(swipeKey(left,@"color"),left ? 0xFF9500 : 0xFA2D48);
    return n>=0 && n<=0xffffff ? SGColorRGB(n) : SGRAccent();
}
static void notice(NSString *title, NSString *icon) {
    UIWindow *window = SGTopController().viewIfLoaded.window;
    if (window) [SGAlbumQueueNotice showIn:window title:SGL(title) detail:nil symbol:icon];
}
static void apply(NSInteger choice, NSString *track) {
    if (track.length!=22 || !SGPersonalValidTrack(track)) return;
    NSString *uri=[@"spotify:track:" stringByAppendingString:track];
    NSURL *link=[NSURL URLWithString:[@"https://open.spotify.com/track/" stringByAppendingString:track]];
    UIViewController *host=SGTopController();
    if (choice==1) {
        SGQueueTrackURIs(@[uri], ^(NSUInteger n, NSString *error) {
            notice(n ? @"Added to queue" : error, n ? @"checkmark" : @"exclamationmark.circle");
        });
    } else if (choice==2) {
        if (!SGSaveTrackURI(uri,NO)) notice(@"Spotify could not update Liked Songs.",@"exclamationmark.circle");
    } else if (choice==3) {
        UIPasteboard.generalPasteboard.URL=link;
        notice(@"Link copied",@"checkmark");
    } else if (choice==4 && link) {
        UIActivityViewController *sheet=[[UIActivityViewController alloc] initWithActivityItems:@[link] applicationActivities:nil];
        sheet.popoverPresentationController.sourceView=host.view;
        sheet.popoverPresentationController.sourceRect=CGRectMake(CGRectGetMidX(host.view.bounds),CGRectGetMidY(host.view.bounds),1,1);
        [host presentViewController:sheet animated:YES completion:nil];
    } else if (choice==5) SGPersonalOpen(track, NO);
    else if (choice==6) {
        UIAlertController *alert=[UIAlertController alertControllerWithTitle:SGL(@"Remove from Liked Songs?") message:nil preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Remove") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a){
            if (!SGSaveTrackURI(uri,YES)) notice(@"Spotify could not update Liked Songs.",@"exclamationmark.circle");
        }]];
        SGPresentDark(alert);
        [host presentViewController:alert animated:YES completion:nil];
    }
}

// Only trust a track row with a single, unambiguous Spotify identity. Never guess
// from its title, index, the album, or the song currently playing.
static NSString *song(UIView *cell) {
    __block BOOL row=NO, conflict=NO;
    __block NSString *found;
    SGForEachView(cell, ^(UIView *view) {
        NSString *identifier=view.accessibilityIdentifier;
        if ([identifier hasPrefix:@"Track.Row"] || [identifier hasPrefix:@"Components.UI.RetrievalRow"] ||
            [identifier hasPrefix:@"RetrievalRowElementUI.Title"]) row=YES;
        NSString *value=nil;
        if ([identifier hasPrefix:SGAlbumQueueButtonPrefix]) value=[identifier substringFromIndex:SGAlbumQueueButtonPrefix.length];
        else if ([identifier hasPrefix:@"spotify:track:"]) value=identifier;
        else if ([view respondsToSelector:NSSelectorFromString(@"trackURI")]) {
            NSMethodSignature *sig=[view methodSignatureForSelector:NSSelectorFromString(@"trackURI")];
            if (sig.numberOfArguments==2 && sig.methodReturnType[0]=='@') {
                id result=((id(*)(id,SEL))objc_msgSend)(view,NSSelectorFromString(@"trackURI"));
                NSString *uri=SGURIString(result);
                if ([uri hasPrefix:@"spotify:track:"]) value=uri;
            }
        }
        if ([value hasPrefix:@"spotify:track:"]) value=[value substringFromIndex:14];
        if (value.length!=22 || !SGPersonalValidTrack(value)) return;
        if (found && ![found isEqual:value]) conflict=YES;
        found=value;
    });
    return row && !conflict ? found : nil;
}

@interface SGRSongSwipe : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic,weak) UIView *cell;
@property(nonatomic,strong) UIPanGestureRecognizer *pan;
@property(nonatomic,strong) UIView *rail;
@property(nonatomic,strong) UIImageView *glyph;
@property(nonatomic,copy) NSString *track;
@property(nonatomic) BOOL left;
@property(nonatomic) NSInteger nearAction,farAction;
@property(nonatomic) unsigned level;
@end
@implementation SGRSongSwipe
- (BOOL)gestureRecognizerShouldBegin:(UIPanGestureRecognizer *)pan {
    if (!SGFlag(enabledKey, NO) || !_cell.window || UIAccessibilityIsVoiceOverRunning()) return NO;
    CGPoint v=[pan velocityInView:_cell], at=[pan locationInView:_cell];
    if (!SGRSwipeHorizontal(v.x,v.y) || (v.x>0 && at.x-[pan translationInView:_cell].x<25)) return NO;
    _left=v.x<0;
    _nearAction=actionIndex(_left,NO);
    _farAction=SGMusicActive(SGMusicLongSwipe) ? actionIndex(_left,YES) : 0;
    if (!_nearAction && !_farAction) return NO;
    _track=song(_cell);
    return _track!=nil;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    if ([other isKindOfClass:UIScreenEdgePanGestureRecognizer.class] || !SGFlag(enabledKey, NO)) return NO;
    if ([other.view isKindOfClass:UIScrollView.class] && ((UIScrollView *)other.view).panGestureRecognizer==other) return NO;
    return [other isKindOfClass:UIPanGestureRecognizer.class] || [other isKindOfClass:UISwipeGestureRecognizer.class] ||
        [NSStringFromClass(other.class) containsString:@"Swipe"];
}
- (void)move:(UIPanGestureRecognizer *)pan {
    UIView *cell=_cell;
    CGFloat w=CGRectGetWidth(cell.bounds), h=CGRectGetHeight(cell.bounds);
    if (pan.state==UIGestureRecognizerStateBegan) {
        _level=0;
        _rail=[UIView new];
        _rail.userInteractionEnabled=NO;
        _rail.clipsToBounds=YES;
        _rail.layer.cornerCurve=kCACornerCurveContinuous;
        _rail.layer.cornerRadius=12;
        _rail.backgroundColor=shade(_left);
        _glyph=[UIImageView new];
        _glyph.contentMode=UIViewContentModeScaleAspectFit;
        CGFloat white=0,red=0,green=0,blue=0;
        if ([_rail.backgroundColor getRed:&red green:&green blue:&blue alpha:nil]) white=.2126*red+.7152*green+.0722*blue;
        _glyph.tintColor=white>.64 ? UIColor.blackColor : UIColor.whiteColor;
        [_rail addSubview:_glyph];
        [cell addSubview:_rail];
    }
    CGFloat x=MAX(0,[pan translationInView:cell].x*(_left ? -1 : 1));
    unsigned level=SGRSwipeLevel(w,x,_farAction!=0);
    NSInteger action=level==2 || !_nearAction ? _farAction : _nearAction;
    if (level!=_level && level>0 && (level==2 || _nearAction)) [[[UISelectionFeedbackGenerator alloc] init] selectionChanged];
    if (!_glyph.image || _level!=level) _glyph.image=[UIImage systemImageNamed:icons()[action]];
    _level=level;
    CGFloat d=MIN(x, w*.55);
    _rail.frame=CGRectMake(_left ? w-d : 0,2,d,MAX(0,h-4));
    _glyph.frame=CGRectMake((d-25)*.5,(h-29)*.5,25,25);
    _glyph.alpha=level ? 1 : .76;
    if (pan.state==UIGestureRecognizerStateChanged || pan.state==UIGestureRecognizerStateBegan) return;
    UIView *rail=_rail;
    _rail=nil;
    _glyph=nil;
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled()?0:.17 animations:^{
        rail.alpha=0; rail.transform=CGAffineTransformMakeTranslation(self.left ? d : -d,0);
    } completion:^(BOOL done){ [rail removeFromSuperview]; }];
    if (pan.state==UIGestureRecognizerStateEnded && level && (level==2 || _nearAction) && SGFlag(enabledKey,NO) &&
        cell.window && [_track isEqual:song(cell)]) apply(action,_track);
    _track=nil;
}
@end
void SGRSwipeWatch(UIView *cell) {
    static char holder;
    SGRSongSwipe *current=objc_getAssociatedObject(cell,&holder);
    if (!SGFlag(enabledKey, NO)) {
        if (current) {
            [cell removeGestureRecognizer:current.pan];
            [current.rail removeFromSuperview];
            objc_setAssociatedObject(cell,&holder,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (current) return;
    current=[SGRSongSwipe new];
    current.cell=cell;
    current.pan=[[UIPanGestureRecognizer alloc] initWithTarget:current action:@selector(move:)];
    current.pan.maximumNumberOfTouches=1;
    current.pan.delegate=current;
    objc_setAssociatedObject(cell,&holder,current,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [cell addGestureRecognizer:current.pan];
}

static void enterColor(NSString *key) {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:SGL(@"Save a color") message:SGL(@"Enter six hexadecimal digits, for example #FA2D48.") preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.autocorrectionType=UITextAutocorrectionTypeNo;
        f.autocapitalizationType=UITextAutocapitalizationTypeAllCharacters;
        f.placeholder=SGL(@"#FA2D48");
    }];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weak=alert;
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *input=[weak.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        int value=SGRSwipeRGB(input.UTF8String);
        if (value<0 || input.length!=(NSUInteger)(6+[input hasPrefix:@"#"])) {
            dispatch_async(dispatch_get_main_queue(), ^{ notice(@"Invalid HEX color",@"exclamationmark.circle"); }); return;
        }
        NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
        NSMutableArray *saved=[[defaults arrayForKey:paletteKey] mutableCopy] ?: [NSMutableArray array];
        [saved removeObject:@(value)];
        [saved insertObject:@(value) atIndex:0];
        if (saved.count>32) [saved removeObjectsInRange:NSMakeRange(32,saved.count-32)];
        [defaults setObject:saved forKey:paletteKey];
        SGSetInt(key,value);
        dispatch_async(dispatch_get_main_queue(), ^{ [SGTopController().navigationController popViewControllerAnimated:YES]; });
    }]];
    SGPresentDark(alert);
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}
static UIViewController *colorPage(BOOL left) {
    NSString *key=swipeKey(left,@"color");
    NSMutableArray *pages=[NSMutableArray array];
    NSArray *palette=@[@(0xFA2D48),@(0xFF9500),@(0xFFD60A),@(0x1DB954),@(0x00B4C0),@(0x007AFF),@(0x5856D6),@(0xAF52DE),@(0xFF375F),@(0x303038)];
    [pages addObject:SGSection(nil, @[SGWithSymbol(SGActionRow(@"Add HEX color",nil,^{ enterColor(key); }),@"plus"),
        SGWithTile(SGActionRow(@"Accent color",nil,^{ SGSetInt(key,-1); [SGTopController().navigationController popViewControllerAnimated:YES]; }),@"paintpalette",SGRAccent())])];
    NSArray *saved=[NSUserDefaults.standardUserDefaults arrayForKey:paletteKey] ?: @[];
    for (NSArray *colors in @[saved,palette]) {
        NSMutableArray *rows=[NSMutableArray array];
        for (NSNumber *n in colors) {
            if (![n isKindOfClass:NSNumber.class] || n.integerValue<0 || n.integerValue>0xffffff) continue;
            NSString *name=[NSString stringWithFormat:@"#%06X",n.unsignedIntValue];
            SGModRow *row=SGActionRow(name,nil,^{
                SGSetInt(key,n.integerValue);
                [SGTopController().navigationController popViewControllerAnimated:YES];
            });
            [rows addObject:SGWithTile(row,SGInt(key,left?0xFF9500:0xFA2D48)==n.integerValue ? @"checkmark" : @"paintbrush.fill",SGColorRGB(n.integerValue))];
        }
        if (rows.count) [pages addObject:SGSection(colors==saved ? @"Saved colors" : @"Preset colors",rows)];
    }
    return [[SGModPage alloc] initWithTitle:@"Swipe color" intro:nil sections:pages footer:nil];
}
UIViewController *SGRSwipeSettings(void) {
    NSMutableArray *sections=[NSMutableArray arrayWithObject:SGNotedSection(nil,@[SGOptionRow(@"Custom song swipes",nil,enabledKey)],
        @"Turn off to use Spotify gestures. Unsupported rows keep their original actions.")];
    for (NSNumber *direction in @[@YES,@NO]) {
        BOOL left=direction.boolValue;
        SGModRow *color=SGPageRow(@"Swipe color", ^UIViewController *{ return colorPage(left); });
        color.value=^NSString *{
            NSInteger n=SGInt(swipeKey(left,@"color"),left?0xFF9500:0xFA2D48);
            return n<0 ? SGL(@"Accent color") : [NSString stringWithFormat:@"#%06X",(unsigned)n];
        };
        NSMutableArray *rows=[NSMutableArray arrayWithObject:SGPickRow(@"Short swipe",nil,swipeKey(left,@"near"),titles(),left?1:2)];
        if (SGMusicActive(SGMusicLongSwipe)) [rows addObject:SGPickRow(@"Long swipe",nil,swipeKey(left,@"far"),titles(),0)];
        [rows addObject:color];
        [sections addObject:SGSection(left ? @"Swipe left" : @"Swipe right", rows)];
    }
    return [[SGModPage alloc] initWithTitle:@"Song swipes" intro:nil sections:sections footer:nil];
}
