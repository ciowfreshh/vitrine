// The release pipeline verifies the R11 entry points in the stripped iPhone
// dylib. A string of a C function's name is not guaranteed to survive strip;
// keep a compact, read-only table of *real, typed link references* to the
// implementations. Each string is generated from its referenced symbol, so
// a missing implementation also fails the link. This is not a runtime hook.
#import "LocalFiles.h"
#import "LocalLyrics.h"
#import "SGLocalMetadata.h"

#define SG_R11_LOCAL_ENTRY_POINTS(X) \
    X(SGLocalFileArchiveExport) \
    X(SGLocalFileArchiveImport) \
    X(SGLocalFileShowDefaults) \
    X(SGLocalFilePickStaticArtwork) \
    X(SGImportLocalLyricsText) \
    X(SGLocalFileCanonicalURI) \
    X(SGLocalFileManage) \
    X(SGLocalWriteMetadata)

#define SG_R11_FIELD(name) struct { const char *label; __typeof__(&name) implementation; } name;
typedef struct { SG_R11_LOCAL_ENTRY_POINTS(SG_R11_FIELD) } SGLocalR11Contract;
#undef SG_R11_FIELD

// On Mach-O, used marks the table (and the relocations to the functions) as
// non-dead-strippable. The labels live in the ordinary C-string section.
#define SG_R11_BIND(name) .name = { #name, &name },
__attribute__((used)) static const SGLocalR11Contract sg_localR11Contract = {
    SG_R11_LOCAL_ENTRY_POINTS(SG_R11_BIND)
};
#undef SG_R11_BIND
#undef SG_R11_LOCAL_ENTRY_POINTS
