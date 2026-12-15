import Foundation

/// بيانات إضافية من get_vod_info / get_series_info (بس اللي يرسله السيرفر — ما نخترع شي)
struct DetailsExtra {
    var cast: [String] = []
    var directors: [String] = []
    var country = ""
    var released = ""
    var age = ""
    var allGenres = ""
    var quality = ""          // 4K / HD
    var video = ""            // "4K · HEVC"
    var channels = ""         // 5.1
    var language = ""
    var audio = ""
    init() {}
    init(_ info: [String: Any]) {
        func names(_ k: String) -> [String] {
            info.str(k).components(separatedBy: CharacterSet(charactersIn: ",،/"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        cast = Array((names("cast").isEmpty ? names("actors") : names("cast")).prefix(15))
        directors = Array(names("director").prefix(3))
        country = info.str("country").trimmingCharacters(in: .whitespaces)
        let rel = info.str("releasedate").isEmpty ? info.str("releaseDate") : info.str("releasedate")
        released = rel.trimmingCharacters(in: .whitespaces)
        let a = info.str("mpaa_rating").isEmpty ? info.str("age") : info.str("mpaa_rating")
        age = (a == "0" || a == "0+") ? "" : a.trimmingCharacters(in: .whitespaces)
        allGenres = names("genre").joined(separator: "، ")
        if let v = info["video"] as? [String: Any] {
            let w = v.int("width"), h = v.int("height")
            quality = w >= 3000 || h >= 2000 ? "4K" : (w >= 1200 || h >= 700 ? "HD" : (w > 0 ? "SD" : ""))
            let codec = v.str("codec_name").uppercased()
            video = [quality, w > 0 ? "\(w)×\(h)" : "", codec].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if let au = info["audio"] as? [String: Any] {
            let ch = au.int("channels")
            channels = ch >= 8 ? "7.1" : (ch >= 6 ? "5.1" : "")
            let codec = au.str("codec_name").uppercased()
            let tag = (au["tags"] as? [String: Any])?.str("language") ?? ""
            if !tag.isEmpty, tag != "und" {
                language = Locale.current.localizedString(forLanguageCode: tag) ?? tag
            }
            let chText = ch >= 8 ? "7.1" : (ch >= 6 ? "5.1" : (ch == 2 ? String(localized: "ستيريو") : ""))
            let spec = [codec, chText].filter { !$0.isEmpty }.joined(separator: " ")
            audio = [language, spec.isEmpty ? "" : "(\(spec))"].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }
}
