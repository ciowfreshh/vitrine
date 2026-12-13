#import "Core/SGCore.h"
#import "SGRLyricsControlsLock.h"

NSString *const SGRLyricsControlLockDidChangeNotification = @"SGRLyricsControlLockDidChangeNotification";

SGRLyricsControlMode SGRLyricsControlModeStored(void) {
    return SGRLyricsControlModeFrom(SGInt(SGRKeyLyricsControlLock, SGRLyricsControlsAutomatic));
}

SGRLyricsLockGesture SGRLyricsLockGestureStored(void) {
    return SGRLyricsLockGestureFrom(SGInt(SGRKeyLyricsControlGesture, SGRLyricsLockTripleTap));
}

void SGRLyricsControlLockChanged(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ SGRLyricsControlLockChanged(); });
        return;
    }
    [NSNotificationCenter.defaultCenter postNotificationName:SGRLyricsControlLockDidChangeNotification object:nil];
}

void SGRLyricsControlToggle(BOOL currentlyHidden) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ SGRLyricsControlToggle(currentlyHidden); });
        return;
    }
    SGRLyricsControlMode mode = SGRLyricsControlModeStored();
    SGRLyricsControlMode next = SGRLyricsControlsToggle(mode, currentlyHidden);
    if (next != mode) SGSetInt(SGRKeyLyricsControlLock, next);
    SGRLyricsControlLockChanged();
}

static SGRLyricsLockLayout lockLayout(CGRect rect) {
    return SGRLyricsLockLayoutFor((SGRLyricsLockRect){CGRectGetMinX(rect), CGRectGetMinY(rect),
        CGRectGetWidth(rect), CGRectGetHeight(rect)});
}

static CGRect lockCGRect(SGRLyricsLockRect rect) {
    return CGRectMake(rect.x, rect.y, rect.width, rect.height);
}

CGRect SGRLyricsLockContentRect(CGRect lyricsRect) {
    return lockCGRect(lockLayout(lyricsRect).lines);
}

CGRect SGRLyricsLockTargetRect(CGRect lyricsRect) {
    return lockCGRect(lockLayout(lyricsRect).target);
}

@implementation SGRLyricsControlsLockView {
    UIImageView *_glyph;
    UITapGestureRecognizer *_tap;
    UILongPressGestureRecognizer *_hold;
    SGRLyricsControlMode _mode;
    SGRLyricsLockGesture _gesture;
    BOOL _indicator, _configured, _autoHide;
    NSUInteger _hideGeneration;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityIdentifier = @"syna.lyrics.controlsLock";
    self.accessibilityLabel = SGL(@"Lyrics control lock");
    self.accessibilityHint = SGL(@"Switch between visible controls and lyrics only.");
    _glyph = [UIImageView new];
    _glyph.contentMode = UIViewContentModeCenter;
    _glyph.tintColor = UIColor.whiteColor;
    _glyph.userInteractionEnabled = NO;
    _glyph.frame = CGRectMake(MAX(0,self.bounds.size.width-44),0,MIN(44,self.bounds.size.width),self.bounds.size.height);
    _glyph.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleHeight;
    [self addSubview:_glyph];
    _tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)];
    _hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    _hold.minimumPressDuration = 0.62;
    _hold.allowableMovement = 9;
    _tap.enabled = NO;
    _hold.enabled = NO;
    [self addGestureRecognizer:_tap];
    [self addGestureRecognizer:_hold];
    [self refresh];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _glyph.frame = CGRectMake(MAX(0,self.bounds.size.width-44),0,MIN(44,self.bounds.size.width),self.bounds.size.height);
}

- (void)revealIndicator {
    NSUInteger generation = ++_hideGeneration;
    BOOL shown = SGFlag(SGRKeyLyricsControlIndicator,YES);
    _glyph.alpha = shown ? .7 : 0;
    if (!shown || !SGFlag(SGRKeyLyricsControlAutoHide,NO)) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4*NSEC_PER_SEC),dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_hideGeneration != generation) return;
        [UIView animateWithDuration:.2 animations:^{ strongSelf->_glyph.alpha=0; }];
    });
}

- (void)refresh {
    SGRLyricsControlMode mode = SGRLyricsControlModeStored();
    SGRLyricsLockGesture gesture = SGRLyricsLockGestureStored();
    BOOL indicator = SGFlag(SGRKeyLyricsControlIndicator, YES);
    // Change recognizers only when configured differently, never on every layout or
    // in the middle of a two/three-tap sequence. At most one recognizer is enabled.
    if (!_configured || gesture != _gesture) {
        _tap.enabled = NO;
        _hold.enabled = NO;
        NSUInteger taps = SGRLyricsLockTapCount(gesture);
        if (taps) {
            _tap.numberOfTapsRequired = taps;
            _tap.enabled = YES;
        } else _hold.enabled = YES;
    }
    if (!_configured || mode != _mode) {
        NSString *symbol = mode == SGRLyricsControlsAutomatic ? @"lock.open" :
                           mode == SGRLyricsControlsHidden ? @"eye.slash" : @"lock";
        _glyph.image = [UIImage systemImageNamed:symbol withConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]];
        self.accessibilityValue = SGL(mode == SGRLyricsControlsAutomatic ? @"Automatic" :
            mode == SGRLyricsControlsHidden ? @"Lyrics only" : @"Always visible");
    }
    BOOL autoHide = SGFlag(SGRKeyLyricsControlAutoHide,NO);
    if (!_configured || indicator != _indicator || autoHide != _autoHide || mode != _mode) [self revealIndicator];
    _autoHide = autoHide;
    // Only the glyph is transparent. The dedicated touch target still exists.
    _gesture = gesture; _mode = mode; _indicator = indicator; _configured = YES;
}

- (void)trigger {
    if (!self.window || self.hidden || !self.activated) return;
    [self revealIndicator];
    self.activated();
    [[[UISelectionFeedbackGenerator alloc] init] selectionChanged];
}

- (void)tapped:(UITapGestureRecognizer *)tap {
    if (tap.state == UIGestureRecognizerStateRecognized) [self trigger];
}

- (void)held:(UILongPressGestureRecognizer *)hold {
    if (hold.state == UIGestureRecognizerStateBegan) [self trigger];
}

- (BOOL)accessibilityActivate {
    [self trigger];
    return YES;
}
@end
