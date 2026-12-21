import Foundation

/// Fișierele PocketDesk: folderul Documents, vizibil și în aplicația Fișiere de pe iPhone.
enum FileStore {
    static let root = URL.documentsDirectory.standardizedFileURL.resolvingSymlinksInPath()
    static let downloads = "Descărcări"

    /// nil dacă drumul iese din folderul aplicației.
    static func url(_ path: String) -> URL? {
        let target = root.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        return target.path == root.path || target.path.hasPrefix(root.path + "/") ? target : nil
    }

    static func listing(_ path: String) -> [String: Any]? {
        guard let folder = url(path) else { return nil }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                 options: .skipsHiddenFiles)) ?? []
        let entries = urls.map { url -> (Bool, String, [String: Any]) in
            let values = try? url.resourceValues(forKeys: keys)
            let isFolder = values?.isDirectory ?? false, name = url.lastPathComponent
            return (isFolder, name, [
                "name": name, "dir": isFolder, "path": path.isEmpty ? name : path + "/" + name,
                "size": Int64(values?.fileSize ?? 0).formatted(.byteCount(style: .file)),
                "date": (values?.contentModificationDate ?? .now).formatted(
                    .dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "ro_RO"))),
            ])
        }
        let sorted = entries.sorted {
            $0.0 != $1.0 ? $0.0 : $0.1.localizedStandardCompare($1.1) == .orderedAscending
        }
        return ["path": path, "parent": (path as NSString).deletingLastPathComponent, "items": sorted.map(\.2)]
    }

    /// Un nume liber în folder: „raport.pdf”, „raport 2.pdf”...
    static func freeURL(_ name: String, in folder: URL) -> URL {
        let clean = (name as NSString).lastPathComponent.replacingOccurrences(of: "/", with: "-")
        let safe = clean.isEmpty || clean.hasPrefix(".") ? "fișier" + clean : clean
        let base = (safe as NSString).deletingPathExtension, ext = (safe as NSString).pathExtension
        var candidate = folder.appendingPathComponent(safe), number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")
            number += 1
        }
        return candidate
    }

    static func downloadTarget(_ name: String) -> URL? {
        guard let folder = url(downloads) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return freeURL(name, in: folder)
    }
}
