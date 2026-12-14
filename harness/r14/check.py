from pathlib import Path
import re
root = Path("tweak/Sources")
def read(path):
    return (root/path).read_text()
player = "Redesigned/Player/"
lang = dict(re.findall(r'^    "((?:[^"\\]|\\.)*)", "(.*)",$',read("Core/Languages/vi.m"), re.M))
assert lang["Advanced Features"] == "Tính năng nâng cao"
assert lang["Information"] == "Thông tin"
assert lang["Connect"] == "Kết nối"
assert "84 có lời gốc" in (lang["Scanned %lu tracks · %lu originals · %lu translated · %lu missing lyrics · %lu errors."].replace("%lu","%d") % (84,84,0,0,0))
for key in ["Glass opacity","Choose lyrics below","Credits and licenses","Welcome to Synatify", "No ads","Start listening","Hide unavailable animated artwork","Keep menu open","Share lyrics with"]:
    assert key in lang and key != lang[key]
about = read("App/About/AboutSettings.m")
for marker in ["Tuan Pham Van", "discord.gg/synalol", "instagram.com/sexybabymoney", "SGSigningExpiryRow()", "SGLicensesPage()"]:
    assert marker in about
assert "https://t.me/tuanphamvan" in read("Settings/SGPageStyle.m")
assert 'SGRPlayerAppleMiniConnectIn' in read(player+'PlayerFooter.x')
compact = read(player+'PlayerFooter.x').split('static void standInForConnect(')[1].split('glyph = standIn(')[0]
assert 'writeCompactSymbol' in compact and 'addSubview:' not in compact
assert 'sg_answers[uri] != NSNull.null' in read("Shared/AnimatedArtwork/MotionSources.m")
assert 'SGREffectiveBackground()' in read(player+'PlayerField.x')
share = read(player+'SGRShareLyrics.x').split('static void shareLyrics(')[1]
assert 'SGSpotifyURIRoute' in share and 'SGLyricsSpotifyHas(track) == 0' not in share
assert 'SGRShowLyricCard' in share and 'SGMode(key) == SGSourcePersonal' in share
card = read(player+'SGRCard.m')
assert '[_uri hasPrefix:@"spotify:track:"]' in card and 'identifier.length == 22' in card
assert '[_selection containsIndex:' in card and '_selection.count < 6' in card
assert 'SGRNowPlayingArtwork(&uri' in card and 'SGSetInt(' not in card
print("PASS R14 bilingual UI, links, compact route, motion miss, real Spotify URI, local cards")
