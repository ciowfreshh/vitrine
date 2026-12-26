// Local files: the tracks Spotify plays from the Files app, under either look. Their URI carries their
// tags, spotify:local:<artist>:<album>:<title>:<seconds>, each part form encoded ("+" for a space), and
// Spotify's core reads them from the file once, when it scans it.
//
//     LocalFiles.m       the URI read back into names, and the edits the user made, kept by the mod
//     LocalFileInfo.x    the edits applied: the player's track metadata, the cover's image request and
//                        the system's now playing artwork
//     EditInfoMenu.x     Edit info in the player's ⋯ menu while a local file plays, and its editor
//     LocalLyrics.h      the user's own .lrc files, linked to a local file or matched by its names
//     LocalCover.m       the file's own cover, found where Spotify's player shows a placeholder
//
// Direct edits to owned files use SGLocalMetadata; the URI overlay remains for the currently cached Spotify track.
//
// Lyrics: Spotify never asks spclient for a local file's lyrics, so the lyrics engine keeps them under
// SGLocalFileLyricsKey and asks the sources by the names here (Shared/Lyrics/KaraokeSource.x).
#import <UIKit/UIKit.h>
@class SPTPlayerTrack;
#ifdef __cplusplus
extern "C" {
#endif

// URI -> {title, artist, album, cover (a file name in SGLocalFileCoversDirectory), number}.
#define SGKeySquareLocalCover @"spotifyglass.synatify.cover.square"
UIImage *SGLocalCoverForDisplay(UIImage *image, NSString *uri);
void SGLocalRefreshCover(void);
NSInteger SGLocalCoverChoice(NSString *uri);
void SGLocalSetCoverChoice(NSString *uri, NSInteger choice);
#define SGKeyLocalFileEdits @"spotifyglass.localFiles.edits"
#define SGKeyLocalFileRenameDefault @"spotifyglass.localFiles.renameDefault"
#define SGKeyLocalFileDirectEditor @"spotifyglass.localFiles.directEditor"

// A local file's URI, or a lyrics key made from one.
BOOL SGLocalFileIs(NSString *uri);
// What the lyrics engine keeps a local file under: its URI, and once its names are edited the edit's
// number after a "#", so a rename reads as a new track and its lyrics are looked up again under the new
// names. A new cover alone keeps the key. Posting SGLocalFileEditsDidChangeNotification is what has the
// lyrics engine ask for the new key while the file plays.
// nil for anything but a local file.
NSString *SGLocalFileLyricsKey(NSString *uri);
// The names a local file goes by, the user's edits over its own tags: title, artist, album (each
// present only when not empty) and seconds. Takes a URI or a lyrics key; nil for anything else.
NSDictionary<NSString *, id> *SGLocalFileInfo(NSString *uri);
// The file's own names, as its URI carries them, with no edit over them.
NSDictionary<NSString *, id> *SGLocalFileTags(NSString *uri);

// The user's edit of a local file, nil when there is none. Safe from any thread.
NSDictionary<NSString *, id> *SGLocalFileEditFor(NSString *uri);
// Every edit by URI. Each store replaces the table with another object and none changes it in place, so a
// result worked out from one table stays right while the same table is handed out. Safe from any thread.
NSDictionary<NSString *, NSDictionary *> *SGLocalFileEditsTable(void);
BOOL SGHasLocalFileEdits(void);
// Stores the names (an empty or missing one, or one the file already has, falls back to the file's
// own) and a new cover, made by SGLocalFileCoverData, when `cover` is set; `keepCover` NO drops the stored one. The file's own names
// with no cover remove the edit. Main thread.
void SGLocalFileSaveEdit(NSString *uri, NSDictionary<NSString *, NSString *> *names, NSData *cover, BOOL keepCover);
// A picture as a cover is stored, a JPEG no larger than the player needs; nil when it cannot be made. It reads and
// scales a picture of any size: off the main thread.
NSData *SGLocalFileCoverData(UIImage *image);
// Where the stored covers are, and the one an edit names; nil when it names none.
NSString *SGLocalFileCoversDirectory(void);
NSString *SGLocalFileCoverPath(NSDictionary<NSString *, id> *edit);
// A stored cover as the image address Spotify's loader takes for a local file, spotify:localfileimage:
// and the path percent escaped, ":" too, since the loader splits the address on it; and back, nil for
// an address that is not one of these covers.
NSString *SGLocalFileCoverURL(NSString *path);
NSString *SGLocalFileCoverInURL(NSString *url);
// Posted on the main thread after an edit is stored or forgotten, object the URI.
extern NSNotificationName const SGLocalFileEditsDidChangeNotification;

void SGLocalFilePresentEditor(UIViewController *presenter, NSString *uri);
void SGLocalFileManage(UIViewController *presenter);

// LocalCover.m: the file's own cover for a local track whose player shows Spotify's placeholder, from the
// image fields of its metadata or the system's now playing artwork; nil for any other track, for one with a
// cover picked in Edit info, and until one is found. Main thread.
UIImage *SGLocalFileFallbackCover(SPTPlayerTrack *track);

// User-owned Files imports, stored locally, never uploaded.
void SGLocalFileImportAudio(UIViewController *presenter);
void SGLocalFilePickVideo(UIViewController *presenter, NSString *uri, void (^changed)(void));
NSURL *SGLocalFileVideoURL(NSString *uri);
#define SGLocalFileVideoDidChangeNotification @"spotifyglass.localFiles.videoDidChange"

NSString *SGLocalFileCanonicalURI(NSDictionary *tags);
NSString *SGLocalFilePersistentURI(NSString *uri);
BOOL SGLocalFileBindIdentity(NSString *currentURI, NSString *canonicalURI);
BOOL SGLocalFileAttachVideo(NSString *uri,NSURL *source);
void SGLocalFileArchiveExport(UIViewController *presenter);
void SGLocalFileArchiveImport(UIViewController *presenter);
NSURL *SGLocalFileStaticArtworkURL(NSString *uri);
BOOL SGLocalFileAttachStaticArtwork(NSString *uri,UIImage *image);
NSString *SGLocalFileArtworkDraft(NSString *uri);
void SGLocalFileArtworkFinish(NSString *draft,NSString *uri,BOOL commit);
void SGLocalFilePickArtwork(UIViewController *presenter,NSString *uri,void(^changed)(void));
void SGLocalFilePickStaticArtwork(UIViewController *presenter,NSString *uri,void(^changed)(void));
void SGLocalFileReuseVideo(NSString *uri,NSString *sourceURI);
NSURL *SGLocalDefaultsApplyToAudio(NSURL *file,BOOL isNew);
void SGLocalFileShowDefaults(UIViewController *presenter);
#ifdef __cplusplus
}
#endif
