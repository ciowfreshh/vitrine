#pragma once
#import <UIKit/UIKit.h>
#define SGRemakeWiFiKey @"spotifyglass.synatify.playback.wifi"
void SGRemakeStart(void);
void SGRemakeCheck(void);
BOOL SGRemakeOnline(void);
BOOL SGRemakeAutoNetwork(void);
NSString *SGRemakeStatus(NSString *track);
void SGRemakeReport(NSString *track, NSError *error);
BOOL SGRemakeLocked(NSString *track, NSString *language);
void SGRemakeVersions(NSString *track, NSString *language);
void SGRemakePrompts(void);
void SGRemakeBackupSettings(void);
void SGRemakeScheduleBackup(void);
