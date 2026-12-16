#import "ShortsSpeed.h"
#import "YouModPlaybackSpeed.h"
#import <objc/runtime.h>
#import "YouModPlaybackRate.h"

// Local protocols describe messages, not private class inheritance. In
// particular, this file needs no YTReelPlayerViewControllerSub declaration.
@protocol YMShortsSpeedOwner <NSObject>
- (id)player;
- (NSString *)videoId;
- (NSString *)currentVideoID;
- (id)currentVideo;
- (id)activeVideo;
- (id)activeVideoPlayerOverlay;
@end

@protocol YMShortsSpeedPlayback <NSObject>
- (void)setPlaybackRate:(float)rate;
- (BOOL)isPlayingAd;
@end

static char YMShortsSpeedControlKey;
static char YMShortsLastRateKey;

static const CGFloat YMShortsSwipeStripWidth = 44.0;
static const CGFloat YMShortsSwipeStepPoints = 28.0;

void YMShortsRememberPlaybackRate(id player, float rate) {
    if (player && isfinite(rate) && rate > 0) {
        objc_setAssociatedObject(player, &YMShortsLastRateKey, @(rate), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static float YMShortsCurrentRate(id player) {
    float rate;
    if (YMReadPlaybackRate(player, &rate)) return rate;
    id<YMShortsSpeedOwner> owner = player;
    id video = [owner respondsToSelector:@selector(activeVideo)] ? [owner activeVideo] : nil;
    if (YMReadPlaybackRate(video, &rate)) return rate;
    id overlay = [owner respondsToSelector:@selector(activeVideoPlayerOverlay)] ? [owner activeVideoPlayerOverlay] : nil;
    if (YMReadPlaybackRate(overlay, &rate)) return rate;
    // Some Shorts versions expose no getter. Observe the existing setter hook
    // so automatic speed and manual selections stay in sync.
    NSNumber *lastRate = objc_getAssociatedObject(player, &YMShortsLastRateKey);
    return lastRate ? lastRate.floatValue : YMDefaultPlaybackRateForIndex(
        [[NSUserDefaults standardUserDefaults] integerForKey:@"YouModAutoSpeedIndex"]);
}

static id<YMShortsSpeedPlayback> YMShortsSpeedPlayer(UIViewController *controller) {
    if (![controller respondsToSelector:@selector(player)]) return nil;
    id player = [(id<YMShortsSpeedOwner>)controller player];
    if (![player respondsToSelector:@selector(setPlaybackRate:)]) return nil;

    if ([player respondsToSelector:@selector(isPlayingAd)] &&
        [(id<YMShortsSpeedPlayback>)player isPlayingAd]) return nil;
    return player;
}

static NSString *YMShortsSpeedVideoID(UIViewController *controller) {
    id<YMShortsSpeedOwner> owner = (id)controller;
    id videoID = [owner respondsToSelector:@selector(videoId)] ? [owner videoId] : nil;
    id<YMShortsSpeedOwner> player = [owner respondsToSelector:@selector(player)] ? [owner player] : nil;
    if (![videoID isKindOfClass:[NSString class]] || [videoID length] == 0) {
        videoID = [player respondsToSelector:@selector(currentVideoID)] ? [player currentVideoID] : nil;
    }
    return [videoID isKindOfClass:[NSString class]] ? videoID : nil;
}

static id YMShortsVideoObject(UIViewController *controller) {
    id<YMShortsSpeedOwner> owner = (id)controller;
    id video = [owner respondsToSelector:@selector(currentVideo)] ? [owner currentVideo] : nil;
    id<YMShortsSpeedOwner> player = [owner respondsToSelector:@selector(player)] ? [owner player] : nil;
    return video ?: ([player respondsToSelector:@selector(activeVideo)] ? [player activeVideo] : nil);
}

@interface YMShortsSpeedControl : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIViewController *controller;
@property (nonatomic, strong) UIView *gestureView;
@property (nonatomic, strong) UIPanGestureRecognizer *panGesture;
@property (nonatomic, strong) UIView *hudView;
@property (nonatomic, strong) UILabel *hudLabel;
@property (nonatomic, strong) UISelectionFeedbackGenerator *feedback;
@property (nonatomic, weak) id activePlayer;
@property (nonatomic, weak) id activeVideo;
@property (nonatomic, copy) NSString *activeVideoID;
@property (nonatomic, assign) NSInteger startIndex;
@property (nonatomic, assign) NSInteger lastAppliedIndex;
@property (nonatomic, assign) NSUInteger hudToken;
@end

@implementation YMShortsSpeedControl

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer != self.panGesture) return YES;
    UIViewController *owner = self.controller;
    if (!owner.isViewLoaded || !owner.view.window ||
        ![[NSUserDefaults standardUserDefaults] boolForKey:ShortsSpeedButton]) {
        return NO;
    }
    id player = YMShortsSpeedPlayer(owner);
    if (!player || !YMShortsRateSignature(player)) return NO;

    CGPoint velocity = [self.panGesture velocityInView:self.gestureView];
    // Only claim predominantly vertical swipes so horizontal left-edge back swipes still work.
    return fabs(velocity.y) > fabs(velocity.x) * 1.2;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (gestureRecognizer != self.panGesture) return NO;
    if ([otherGestureRecognizer isKindOfClass:[UIScreenEdgePanGestureRecognizer class]]) return NO;
    // Prevent Shorts vertical scrolling while a vertical swipe starts in the left-edge zone.
    return [otherGestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]];
}

- (void)showHUDWithRate:(float)rate {
    self.hudToken++;
    self.hudLabel.text = [NSString stringWithFormat:@"%gx", rate];
    self.hudView.hidden = NO;
    [UIView animateWithDuration:0.12
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
                         self.hudView.alpha = 1.0;
                     }
                     completion:nil];
}

- (void)scheduleHUDHide {
    NSUInteger token = ++self.hudToken;
    __weak YMShortsSpeedControl *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        YMShortsSpeedControl *strongSelf = weakSelf;
        if (!strongSelf || strongSelf.hudToken != token) return;
        [UIView animateWithDuration:0.25
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
                             strongSelf.hudView.alpha = 0.0;
                         }
                         completion:^(BOOL __unused finished) {
                             if (strongSelf.hudToken == token) {
                                 strongSelf.hudView.hidden = YES;
                             }
                         }];
    });
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    UIViewController *owner = self.controller;
    if (!owner.isViewLoaded || !owner.view.window ||
        ![[NSUserDefaults standardUserDefaults] boolForKey:ShortsSpeedButton]) {
        [self scheduleHUDHide];
        return;
    }

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            id player = YMShortsSpeedPlayer(owner);
            if (!player || !YMShortsRateSignature(player)) return;
            self.activePlayer = player;
            self.activeVideo = YMShortsVideoObject(owner);
            self.activeVideoID = YMShortsSpeedVideoID(owner);
            float currentRate = YMShortsCurrentRate(player);
            self.startIndex = YMShortsNearestSpeedIndex(currentRate);
            self.lastAppliedIndex = self.startIndex;
            if (!self.feedback) {
                self.feedback = [[UISelectionFeedbackGenerator alloc] init];
            }
            [self.feedback prepare];
            [self showHUDWithRate:currentRate];
            break;
        }
        case UIGestureRecognizerStateChanged: {
            id currentPlayer = YMShortsSpeedPlayer(owner);
            NSString *currentID = YMShortsSpeedVideoID(owner);
            BOOL sameVideo = self.activeVideoID.length > 0
                ? [self.activeVideoID isEqualToString:currentID]
                : (self.activeVideo && self.activeVideo == YMShortsVideoObject(owner));
            if (!currentPlayer || currentPlayer != self.activePlayer || !sameVideo) return;

            CGPoint translation = [gesture translationInView:self.gestureView];
            NSInteger targetIndex = YMShortsSwipeTargetIndex(
                self.startIndex, translation.y, YMShortsSwipeStepPoints);
            if (targetIndex == self.lastAppliedIndex) return;

            NSArray<NSNumber *> *rates = YMShortsSwipeSpeedValues();
            float rate = rates[targetIndex].floatValue;
            if (YMApplyPlaybackRate(currentPlayer, rate)) {
                YMShortsRememberPlaybackRate(currentPlayer, rate);
                YMRememberLastPlaybackRate(rate);
                self.lastAppliedIndex = targetIndex;
                [self showHUDWithRate:rate];
                [self.feedback selectionChanged];
                [self.feedback prepare];
            }
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            self.activePlayer = nil;
            self.activeVideo = nil;
            self.activeVideoID = nil;
            [self scheduleHUDHide];
            break;
        }
        default:
            break;
    }
}

@end

void YMUpdateShortsSpeedButton(UIViewController *controller, NSString *title) {
    // Called from the reel's UI lifecycle and playback-time callback. Never
    // manipulate UIKit from a background playback callback or load an offscreen view.
    if (![NSThread isMainThread]) {
        __weak UIViewController *weakController = controller;
        dispatch_async(dispatch_get_main_queue(), ^{
            YMUpdateShortsSpeedButton(weakController, title);
        });
        return;
    }
    if (!controller.isViewLoaded) return;
    YMShortsSpeedControl *control = objc_getAssociatedObject(controller, &YMShortsSpeedControlKey);
    BOOL enabled = [[NSUserDefaults standardUserDefaults] boolForKey:ShortsSpeedButton];
    if (!enabled) {
        [control.gestureView removeFromSuperview];
        [control.hudView removeFromSuperview];
        objc_setAssociatedObject(controller, &YMShortsSpeedControlKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    UIView *view = controller.view;
    if (!control) {
        control = [YMShortsSpeedControl new];
        control.controller = controller;

        UIView *gestureView = [[UIView alloc] initWithFrame:CGRectZero];
        gestureView.backgroundColor = UIColor.clearColor;
        gestureView.userInteractionEnabled = YES;
        gestureView.accessibilityIdentifier = @"YouMod.Shorts.SpeedGesture";
        gestureView.accessibilityLabel = title;
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
            initWithTarget:control action:@selector(handlePan:)];
        pan.maximumNumberOfTouches = 1;
        pan.cancelsTouchesInView = YES;
        pan.delegate = control;
        [gestureView addGestureRecognizer:pan];
        control.gestureView = gestureView;
        control.panGesture = pan;

        UIView *hudView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 84, 38)];
        hudView.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.78];
        hudView.layer.cornerRadius = 19.0;
        hudView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
        hudView.layer.borderWidth = 0.5;
        hudView.userInteractionEnabled = NO;
        hudView.alpha = 0.0;
        hudView.hidden = YES;
        hudView.accessibilityIdentifier = @"YouMod.Shorts.SpeedHUD";

        UILabel *hudLabel = [[UILabel alloc] initWithFrame:hudView.bounds];
        hudLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        hudLabel.textAlignment = NSTextAlignmentCenter;
        hudLabel.textColor = UIColor.whiteColor;
        hudLabel.font = [UIFont monospacedDigitSystemFontOfSize:18 weight:UIFontWeightBold];
        [hudView addSubview:hudLabel];

        control.hudView = hudView;
        control.hudLabel = hudLabel;

        objc_setAssociatedObject(controller, &YMShortsSpeedControlKey, control, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    control.controller = controller;

    if (control.gestureView.superview != view) {
        [control.gestureView removeFromSuperview];
        [view addSubview:control.gestureView];
    }
    if (control.hudView.superview != view) {
        [control.hudView removeFromSuperview];
        [view addSubview:control.hudView];
    }

    UIEdgeInsets insets = view.safeAreaInsets;
    CGRect bounds = view.bounds;

    // Left-edge vertical strip avoiding top bar buttons and bottom channel/title area.
    CGFloat topMargin = insets.top + 88.0;
    CGFloat bottomMargin = insets.bottom + 200.0;
    CGFloat stripHeight = MAX(120.0, bounds.size.height - topMargin - bottomMargin);
    if (topMargin + stripHeight > bounds.size.height - insets.bottom) {
        topMargin = insets.top + 44.0;
        stripHeight = MAX(80.0, bounds.size.height - topMargin - insets.bottom);
    }
    CGRect stripFrame = CGRectMake(insets.left, topMargin, YMShortsSwipeStripWidth, stripHeight);
    if (!CGRectEqualToRect(control.gestureView.frame, stripFrame)) {
        control.gestureView.frame = stripFrame;
    }

    CGRect hudFrame = CGRectMake(
        floor((bounds.size.width - 84.0) * 0.5),
        insets.top + 92.0,
        84.0,
        38.0
    );
    if (!CGRectEqualToRect(control.hudView.frame, hudFrame)) {
        control.hudView.frame = hudFrame;
    }

    if (view.subviews.lastObject != control.hudView) {
        [view bringSubviewToFront:control.gestureView];
        [view bringSubviewToFront:control.hudView];
    }
}

void YMUpdateShortsSpeedFromView(UIView *view, NSString *title) {
    if (!view.window) return;
    Class reelClass = NSClassFromString(@"YTReelPlayerViewController");
    for (UIResponder *responder = view; responder; responder = responder.nextResponder) {
        if (reelClass && [responder isKindOfClass:reelClass]) {
            YMUpdateShortsSpeedButton((UIViewController *)responder, title);
            return;
        }
    }
}
