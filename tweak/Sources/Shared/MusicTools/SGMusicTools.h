#pragma once
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, SGMusicExperiment) {
    SGMusicPins, SGMusicQuotes, SGMusicSearch, SGMusicTapSync, SGMusicLoop, SGMusicTrim,
    SGMusicReplay, SGMusicQueue, SGMusicProfiles, SGMusicDuplicates, SGMusicLongSwipe, SGMusicCount
};
BOOL SGMusicHasMenu(void);
BOOL SGMusicActive(SGMusicExperiment feature);
UIViewController *SGMusicExperimentsPage(void);
UIMenu *SGMusicToolsMenu(void);
void SGMusicPlaybackStart(void);
NSArray<UIMenuElement *> *SGMusicPracticeItems(NSString *uri);
void SGMusicShowSearch(void);
void SGMusicCheckDuplicates(void);
void SGMusicMessage(NSString *text);
void SGMusicPresent(UIViewController *page);
void SGMusicOpenMoment(NSString *track, NSInteger stamp);
