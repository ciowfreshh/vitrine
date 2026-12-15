from pathlib import Path
import re
src=Path('tweak/Sources')
def read(name): return (src/name).read_text()
vi=dict(re.findall(r'^    "((?:[^"\\]|\\.)*)", "(.*)",$',read('Core/Languages/vi.m'),re.M))
lab=read('Shared/MusicTools/SGMusicTools.m')
features=re.findall(r'@\[@"([a-z]+)", @"([^"]+)", @"([^"]+)", @"[^"]+"\]',lab)
assert len(features)==11 and len({k for k,_,_ in features})==11
for key in [x for _,t,s in features for x in (t,s)] + ['Square local covers','Experimental features','Swipe left','Swipe right','Add HEX color','Swipe color','Custom song swipes','Translation sweep']:
    assert vi[key] and vi[key]!=key,key
assert 'SGFlag(flag(i),NO)' in lab and 'dispatch_once(&once' in lab and 'if (!SGMusicHasMenu()) return nil;' in lab
assert 'SGMusicActive(SGMusicTapSync)' in read('Shared/LyricsSources/SGPersonalPages.m')
swipe=read('Redesigned/Playlist/SGRSwipe.m')
assert 'if (!SGFlag(enabledKey, NO))' in swipe and '[_track isEqual:song(cell)]' in swipe
assert 'SGMusicActive(SGMusicLongSwipe)' in swipe and 'SGKaraokePlayingTrack(' not in swipe
lines=read('Shared/Lyrics/KaraokeLines.m')
assert 'backing->_translation =' in lines and '_backingTranslation' not in lines
assert '_translation && line.timing == SGKaraokeTimingWords' in lines and '[_backing showTime:ms]' in lines
assert 'if (!SGLocalTagIO::read(url.fileSystemRepresentation,t)) return recoverAudio(url);' in read('Shared/LocalFiles/SGLocalMetadata.mm')
assert 'SGLocalCoverForDisplay(cover, uri)' in read('Shared/LocalFiles/LocalFileInfo.x')
assert 'SGLocalCoverForDisplay' not in read('Shared/LocalFiles/SGLocalMetadata.mm')
assert 'sg_routeIsLocalAccessory || isRemoteConnectTarget()' in read('Redesigned/Player/PlayerFooter.x')
assert 'feed.tracking || feed.dragging || feed.decelerating' in read('Redesigned/Home/HomeHeader.x')
assert 'SGFlag(SGRKeyAlbumHideTrackArtists, NO)' in read('Redesigned/Album/AlbumRows.x')
print("PASS R15 language keys, launch gating, stable song identity, backing pair, cover and route contracts")

assert '#define SGSynatifyBuildLabel @"Synatify R15"' in read('Core/SGRelease.h')
for f in ['App/About/AboutSettings.m','App/Onboarding/WhatsNew.m','Shared/Sing/Sing.x']:
    assert 'SGSynatifyBuildLabel' in read(f) and 'Synatify R14' not in read(f),f
for key in re.findall(r'SGL\(@"([^"]+)"\)',read('App/Onboarding/WhatsNew.m').split('changes = SGUpdateChangesIn')[0]):
    assert key in vi and vi[key] != key, key
print('PASS R15 release notes and shared build label')

stage=read('Redesigned/Lyrics/SGRKaraokeView.m')
assert 'style.translationOnCue = !_plain' in stage
assert stage.count('SGKaraokeCueTops(')==2 and 'view.translationShown = translated;' in stage
assert 'right < 0 && style.translationOnCue' in lines and '[self placeCues]' in lines
assert 'Show translation on cue' in vi and vi['Show translation on cue']!='Show translation on cue'
print('PASS separate translation, backing and untimed display paths')
