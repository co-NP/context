import Foundation

/// Finds moved files and folders inside a folder the user chooses (§11.2).
///
/// An item last seen at `/Users/old/Documents/Paper/draft.tex` is matched
/// under a chosen folder by the longest trailing part of its old path that
/// exists there: `<folder>/Documents/Paper/draft.tex`, then
/// `<folder>/Paper/draft.tex`, then `<folder>/draft.tex`. If the chosen
/// folder has the same name as a folder in the old path, it stands in for
/// that folder, so choosing `.../Paper` also finds `.../Paper/draft.tex`.
public enum RelinkMatcher {
    public static func match(lastKnownPath: String, isFolder: Bool, in folder: URL) -> URL? {
        let components = URL(fileURLWithPath: lastKnownPath).pathComponents.filter { $0 != "/" }
        guard !components.isEmpty else { return nil }

        for count in stride(from: components.count, through: 1, by: -1) {
            let suffix = Array(components.suffix(count))

            let nested = suffix.reduce(folder) { $0.appendingPathComponent($1) }
            if exists(nested, isFolder: isFolder) { return nested }

            if folder.lastPathComponent == suffix[0] {
                let standIn = suffix.dropFirst().reduce(folder) { $0.appendingPathComponent($1) }
                if exists(standIn, isFolder: isFolder) { return standIn }
            }
        }
        return nil
    }

    private static func exists(_ url: URL, isFolder: Bool) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return false }
        return isDirectory.boolValue == isFolder
    }
}
