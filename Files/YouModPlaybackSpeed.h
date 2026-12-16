#pragma once

#import <Foundation/Foundation.h>
#include <math.h>

#define ShortsSpeedButton @"YouModShortsSpeedButton"

// Shared with the existing extended playback-speed picker.
static inline NSArray<NSNumber *> *YMPlaybackSpeedValues(void) {
    return @[@0.25f, @0.5f, @0.75f, @1.0f, @1.25f, @1.5f, @1.75f,
             @2.0f, @2.5f, @3.0f, @5.0f, @7.5f, @10.0f];
}

// Append new modes so existing saved picker indexes retain their meaning.
static const NSInteger YMLastPlaybackSpeedIndex = 12;
static NSString *const YMLastPlaybackRateKey = @"YouModLastPlaybackRate";

static inline void YMRememberLastPlaybackRate(float rate) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults integerForKey:@"YouModAutoSpeedIndex"] == YMLastPlaybackSpeedIndex &&
        isfinite(rate) && rate > 0 && [defaults floatForKey:YMLastPlaybackRateKey] != rate) {
        [defaults setFloat:rate forKey:YMLastPlaybackRateKey];
    }
}

// Index zero disables automatic speed. Keep the mapping shared with Player.x.
static inline float YMDefaultPlaybackRateForIndex(NSInteger index) {
    if (index == YMLastPlaybackSpeedIndex) {
        float rate = [NSUserDefaults.standardUserDefaults floatForKey:YMLastPlaybackRateKey];
        return isfinite(rate) && rate > 0 ? rate : 1.0f;
    }
    NSArray<NSNumber *> *rates = @[@1.0f, @0.25f, @0.5f, @0.75f, @1.0f,
        @1.25f, @1.5f, @1.75f, @2.0f, @3.0f, @4.0f, @5.0f];
    return index > 0 && index < (NSInteger)rates.count ? rates[index].floatValue : 1.0f;
}

static inline float YMShortsToggleRate(float currentRate, NSInteger defaultIndex) {
    return fabsf(currentRate - 1.0f) < 0.01f ? YMDefaultPlaybackRateForIndex(defaultIndex) : 1.0f;
}

// Commonly used playback speeds for Shorts left-edge vertical swipe control.
static inline NSArray<NSNumber *> *YMShortsSwipeSpeedValues(void) {
    return @[@0.5f, @0.75f, @1.0f, @1.25f, @1.5f, @1.75f, @2.0f, @2.5f, @3.0f];
}

static inline NSInteger YMShortsNearestSpeedIndex(float rate) {
    NSArray<NSNumber *> *rates = YMShortsSwipeSpeedValues();
    NSInteger bestIndex = 2; // 1.0x
    float bestDiff = INFINITY;
    for (NSInteger i = 0; i < (NSInteger)rates.count; i++) {
        float diff = fabsf(rates[i].floatValue - rate);
        if (diff < bestDiff) {
            bestDiff = diff;
            bestIndex = i;
        }
    }
    return bestIndex;
}

static inline NSInteger YMShortsSwipeTargetIndex(NSInteger startIndex, double translationY, double stepPoints) {
    NSArray<NSNumber *> *rates = YMShortsSwipeSpeedValues();
    if (rates.count == 0 || stepPoints <= 0) return 0;
    // Swiping up (negative translationY) increases speed; swiping down decreases speed.
    NSInteger delta = (NSInteger)lround(-translationY / stepPoints);
    NSInteger target = startIndex + delta;
    if (target < 0) target = 0;
    if (target >= (NSInteger)rates.count) target = (NSInteger)rates.count - 1;
    return target;
}
