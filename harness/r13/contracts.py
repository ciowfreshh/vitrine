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
