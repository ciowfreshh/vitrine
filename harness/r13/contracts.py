from pathlib import Path
import re
root=Path('tweak/Sources')
def src(path):
    return (root/path).read_text(encoding='utf-8')
art=src('Shared/LocalFiles/LocalFileInfo.x').split('@implementation SGLocalFileNowPlaying')[1].split('@end')[0]
assert 'SGLocalFileStaticArtworkURL' not in art and 'SGLocalFileCoverPath' in art
motion=src('Shared/AnimatedArtwork/MotionSources.m')
assert motion.index('SGLocalFileVideoURL(') < motion.index('SGStaticMotionFile(')
menu=src('Redesigned/Player/PlayerMenu.m')
assert 'UIMenuOptionsSingleSelection' in menu and 'index <= SGRPlayerBackgroundPhoto' in menu
assert menu.index('off.key = SGLyricsOffKey') < menu.index('add.key = @"syna.add"')
share=src('Redesigned/Player/SGRShareLyrics.x').split('static void shareLyrics(')[1]
assert share.index('SGSourcePersonal') < share.index('SGSpotifyURIRoute(') and 'kDonorTrack' not in src('Shared/LyricsSources/LyricsHook.x')
footer=src('Redesigned/Player/PlayerFooter.x')
mini=footer.split('void SGRPlayerAppleMiniConnectIn')[1].split('}')[0]
assert 'standInForConnect' in mini and 'SGBelowiOS26' not in mini and 'isRemoteConnectTarget()' in footer
walk=src('Shared/LyricsSources/LyricsSources.m')
assert 'walk.epoch == sg_policyEpoch' in walk and 'SGTimingOrder()' in walk.split('static NSString *cacheOrder')[1].split('}')[0]
assert 'SGLocalFilePersistentURI' in src('Shared/LyricsSources/LyricsPick.m')
sing=src('Shared/Sing/SingSettings.m').split('units.choiceFooter = ')[1].split('units.chosen')[0]
text=''.join(re.findall(r'@"([^"]+)"',sing))
assert len(text)>200 and '"'+text+'", "Karaoke ' in src('Core/Languages/vi.m')
print("PASS R13 cover/motion, player submenu, share guard, route, cache, identity and Vietnamese footer contracts")

bar=src('Redesigned/NowPlayingBar/NowPlayingBar.x')
gate=bar.split('static void styleNowPlayingBar(')[1].split('// The interactive opening')[0]
assert 'container.viewIfLoaded' in gate and 'container.view;' not in gate
assert gate.index('sg_stylingBar ||') < gate.index('UISceneActivationStateForegroundActive') < gate.index('sg_stylingBar = YES') < gate.index('applyBarStyle(container)') < gate.index('sg_stylingBar = NO')
assert 'UISceneDidActivateNotification object:nil queue:nil' in bar
assert bar.index('if (CGRectIsNull(frame)) return;',bar.index('static void applyBarStyle(')) < bar.index('SGRPlayerAppleMiniConnectIn(bar);')
assert mini.index('objc_getAssociatedObject(bar, &kPending)') < mini.index('dispatch_async(dispatch_get_main_queue()') < mini.index('UISceneActivationStateForegroundActive') < mini.index('standInForConnect')
assert 'objc_setAssociatedObject(live, &kPending, nil' in footer
assert 'SGRPlayerAppleMiniConnectIn(weakBar)' in footer
print("PASS R13 HF1 visible scene, no forced parent load, re-entry and deferred glyph contracts")
