#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Player.h"
#import "SGRRouteIcons.h"
#import <AVFoundation/AVFoundation.h>

static NSString *const kSaved=@"spotifyglass.redesign.player.savedRouteIcons";
static NSArray<NSString *> *icons(void) {
    return @[@"airplayaudio",@"airpods",@"airpodspro",@"airpodsmax",@"headphones",@"earbuds",@"earbuds.case",
             @"hifispeaker.fill",@"hifispeaker.2.fill",@"homepod.fill",@"iphone",@"ipad",@"laptopcomputer",
             @"tv",@"car.fill",@"cable.connector",@"bluetooth"];
}
static NSArray<NSString *> *names(void) {
    return @[@"AirPlay",@"AirPods",@"AirPods Pro",@"AirPods Max",@"Over-ear headphones",@"In-ear headphones",@"Earbuds case",
             @"Speaker",@"Two speakers",@"HomePod",@"iPhone",@"iPad",@"Computer",@"TV",@"Car",@"Cable",@"Bluetooth"];
}
static AVAudioSessionPortDescription *port(void) { return AVAudioSession.sharedInstance.currentRoute.outputs.firstObject; }
static NSString *routeID(void) {
    NSArray *outputs=AVAudioSession.sharedInstance.currentRoute.outputs;
    if (outputs.count != 1) return nil;
    return port().UID;
}
static NSDictionary *saved(void) { return [NSUserDefaults.standardUserDefaults dictionaryForKey:kSaved] ?: @{}; }
NSString *SGRRouteIconOverride(void) {
    NSString *uid=routeID();
    if (!uid.length) return nil;
    NSDictionary *record=saved()[uid];
    NSString *symbol=[record isKindOfClass:NSDictionary.class]?record[@"symbol"]:nil;
    return [icons() containsObject:symbol?:@""]?symbol:nil;
}
NSString *SGRRouteIconGuess(void) {
    AVAudioSessionPortDescription *output=port();
    NSString *name=output.portName.lowercaseString;
    if ([name containsString:@"airpods max"]) return @"airpodsmax";
    if ([name containsString:@"airpods pro"]) return @"airpodspro";
    if ([name containsString:@"airpods"]) return @"airpods";
    if ([name containsString:@"homepod"]) return @"homepod.fill";
    if ([output.portType isEqual:AVAudioSessionPortHeadphones]) return @"headphones";
    return nil;
}
static void setIcon(NSString *uid,NSString *name,NSString *symbol) {
    if (!uid.length) return;
    NSMutableDictionary *map=[saved() mutableCopy];
    if (symbol.length) map[uid]=@{@"name":name?:@"Bluetooth",@"symbol":symbol};
    else [map removeObjectForKey:uid];
    if (![map isEqual:saved()]) [NSUserDefaults.standardUserDefaults setObject:map forKey:kSaved];
    SGRPlayerRefreshConnect();
}
static void choose(NSString *uid,NSString *name) {
    UIViewController *host=SGTopController(); if (!uid.length || !host) return;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:name message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Automatic") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){setIcon(uid,name,nil);}]];
    NSArray *symbols=icons(), *labels=names();
    for (NSUInteger i=0;i<symbols.count;i++) {
        NSString *symbol=symbols[i], *label=labels[i];
        if (![UIImage systemImageNamed:symbol]) continue;
        [a addAction:[UIAlertAction actionWithTitle:SGL(label) style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action){setIcon(uid,name,symbol);}]];
    }
    [a addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(a);[host presentViewController:a animated:YES completion:nil];
}
UIViewController *SGRRouteIconsPage(void) {
    NSMutableArray *rows=[NSMutableArray array];
    NSString *uid=routeID(), *name=port().portName;
    if (uid.length) [rows addObject:SGStatActionRow(name?:SGL(@"Current device"),SGL(@"Current device"),^NSString *{
        NSString *symbol=SGRRouteIconOverride(); NSUInteger index=symbol?[icons() indexOfObject:symbol]:NSNotFound;
        return index==NSNotFound?SGL(@"Automatic"):SGL(names()[index]);
    },^{choose(uid,name);})];
    NSDictionary *map=saved();
    for (NSString *key in [map.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        if ([key isEqual:uid]) continue;
        NSDictionary *item=map[key]; if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *label=item[@"name"]; if (![label isKindOfClass:NSString.class]) continue;
        [rows addObject:SGActionRow(label,SGL(@"Remembered device"),^{choose(key,label);})];
    }
    if (!rows.count) [rows addObject:SGStatRow(@"No devices saved",^NSString *{return @"";})];
    return [[SGModPage alloc] initWithTitle:SGL(@"Saved device icons") intro:nil sections:@[SGSection(nil,rows)] footer:SGL(@"The icon is remembered separately for each audio route.")];
}
