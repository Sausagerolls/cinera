import Foundation

/// Compares language codes from Jellyfin ("eng", "ger"), AVFoundation
/// ("en", "en-GB") and settings, whatever form they're in.
public enum Languages {
    public static func same(_ a: String?, _ b: String?) -> Bool {
        guard let a = normalise(a), let b = normalise(b) else { return false }
        return a == b
    }

    /// ISO 639-2 (three letters), e.g. "en-GB" → "eng", "ger" → "deu".
    public static func normalise(_ code: String?) -> String? {
        guard var c = code?.lowercased().trimmingCharacters(in: .whitespaces), !c.isEmpty, c != "und" else { return nil }
        if let dash = c.firstIndex(where: { $0 == "-" || $0 == "_" }) { c = String(c[..<dash]) }
        let bibliographic = ["ger": "deu", "fre": "fra", "dut": "nld", "chi": "zho", "cze": "ces", "gre": "ell",
                             "per": "fas", "rum": "ron", "slo": "slk", "ice": "isl", "arm": "hye", "geo": "kat",
                             "mac": "mkd", "may": "msa", "alb": "sqi", "bur": "mya", "baq": "eus", "wel": "cym", "tib": "bod"]
        if let t = bibliographic[c] { return t }
        if c.count == 2, let three = Locale.Language(identifier: c).languageCode?.identifier(.alpha3) { return three }
        return c
    }
}
