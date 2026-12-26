// Metadata-only operations through TagLib, no decoder or encoder.
#include "SGLocalTagIO.hpp"
#include <taglib/fileref.h>
#include <taglib/tag.h>
#include <taglib/tfile.h>
#include <taglib/tvariant.h>
#include <taglib/tpropertymap.h>
#include <taglib/audioproperties.h>
namespace SGLocalTagIO {
static TagLib::String utf8(const std::string &s) { return TagLib::String(s, TagLib::String::UTF8); }
static bool valid(const TagLib::FileRef &f) {
    return !f.isNull() && f.file() && f.file()->isValid() && f.tag() && f.audioProperties();
}
static bool readTags(TagLib::FileRef &f, Tags &out) {
    if (!valid(f)) return false;
    out = Tags{};
    out.title = f.tag()->title().to8Bit(true);
    out.artist = f.tag()->artist().to8Bit(true);
    out.album = f.tag()->album().to8Bit(true);
    out.durationMs = f.audioProperties()->lengthInMilliseconds();
    out.sampleRate = f.audioProperties()->sampleRate();
    out.channels = f.audioProperties()->channels();
    auto pictures = f.complexProperties("PICTURE");
    for (const auto &picture : pictures) {
        auto raw = picture.value("data").toByteVector();
        if (raw.isEmpty()) continue;
        if (out.cover.empty() || picture.value("pictureType").toString() == "Front Cover")
            out.cover.assign(raw.begin(), raw.end());
        if (picture.value("pictureType").toString() == "Front Cover") break;
    }
    return out.durationMs > 0 && out.sampleRate > 0 && out.channels > 0;
}
bool read(const char *path, Tags &out) {
    try { TagLib::FileRef f(path, true, TagLib::AudioProperties::Average); return readTags(f, out); }
    catch (...) { return false; }
}
bool write(const char *path, const Tags &wanted, CoverMode artwork) {
    try {
        Tags before;
        {
            TagLib::FileRef f(path, true, TagLib::AudioProperties::Average);
            if (!readTags(f, before) || wanted.title.empty()) return false;
            f.tag()->setTitle(utf8(wanted.title)); f.tag()->setArtist(utf8(wanted.artist)); f.tag()->setAlbum(utf8(wanted.album));
            if (artwork != CoverMode::Keep) {
                TagLib::List<TagLib::VariantMap> pictures;
                if (artwork == CoverMode::Replace) {
                    if (wanted.cover.empty() || wanted.cover.size() > 12 * 1024 * 1024) return false;
                    TagLib::ByteVector data(reinterpret_cast<const char *>(wanted.cover.data()), static_cast<unsigned int>(wanted.cover.size()));
                    pictures.append({{"data", data}, {"pictureType", "Front Cover"}, {"mimeType", "image/jpeg"}});
                }
                if (!f.setComplexProperties("PICTURE", pictures)) return false;
            }
            if (!f.save()) return false;
        }
        Tags after;
        if (!read(path, after)) return false;
        if (after.title != wanted.title || after.artist != wanted.artist || after.album != wanted.album ||
            after.durationMs != before.durationMs || after.sampleRate != before.sampleRate || after.channels != before.channels) return false;
        if (artwork == CoverMode::Replace && after.cover != wanted.cover) return false;
        if (artwork == CoverMode::Remove && !after.cover.empty()) return false;
        if (artwork == CoverMode::Keep && after.cover != before.cover) return false;
        return true;
    } catch (...) { return false; }
}
}
