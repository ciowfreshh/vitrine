#pragma once
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, SGMusicExperiment) {
    SGMusicPins, SGMusicQuotes, SGMusicSearch, SGMusicTapSync, SGMusicLoop, SGMusicTrim,
    SGMusicReplay, SGMusicQueue, SGMusicProfiles, SGMusicDuplicates, SGMusicLongSwipe, SGMusicCount
};
BOOL SGMusicHasMenu(void);
BOOL SGMusicActive(SGMusicExperiment feature);
UIMenu *SGMusicToolsMenu(void);
void SGMusicPlaybackStart(void);
NSArray<UIMenuElement *> *SGMusicPracticeItems(NSString *uri);
void SGMusicMessage(NSString *text);
void SGMusicPresent(UIViewController *page);
void SGMusicOpenMoment(NSString *track, NSInteger stamp);
void SGMusicLoopLine(NSString *track, NSInteger ms, BOOL end);
