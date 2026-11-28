import Foundation

public enum ValidationError: Error, Equatable, Sendable, LocalizedError {
    case emptyName
    case nameTooLong(max: Int)
    case invalidAccentColor(String)
    case emptyTarget
    case invalidURL(String)
    case unsupportedURLScheme(String)

    public var errorDescription: String? {
        switch self {
        case .emptyName:
            "A name is required."
        case .nameTooLong(let max):
            "Names can be at most \(max) characters long."
        case .invalidAccentColor(let value):
            "“\(value)” is not a valid color. Use the form #RRGGBB."
        case .emptyTarget:
            "Enter a web address."
        case .invalidURL(let value):
            "“\(value)” is not a valid web address."
        case .unsupportedURLScheme(let scheme):
            "Context opens only web addresses (http and https), not “\(scheme):” links."
        }
    }
}

/// Validation for `#RRGGBB` accent colors.
public enum HexColor {
    public static func isValid(_ value: String) -> Bool {
        value.count == 7 && value.first == "#" && value.dropFirst().allSatisfy(\.isHexDigit)
    }
}

/// Validation for URL resources. URLs and imported targets are untrusted
/// input (§12), so v1 accepts only http and https.
public enum WebURL {
    public static let allowedSchemes: Set<String> = ["http", "https"]

    /// Parses user input such as "example.com/page" or "https://example.com".
    public static func parse(_ input: String) throws -> URL {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ValidationError.emptyTarget }

        let candidate: String
        if let scheme = explicitScheme(in: trimmed) {
            guard allowedSchemes.contains(scheme) else { throw ValidationError.unsupportedURLScheme(scheme) }
            candidate = trimmed
        } else {
            candidate = "https://" + trimmed
        }
        guard let url = URL(string: candidate) else { throw ValidationError.invalidURL(trimmed) }
        return try validate(url)
    }

    /// Checks an already-constructed URL, for example one read from an import.
    @discardableResult
    public static func validate(_ url: URL) throws -> URL {
        guard let scheme = url.scheme?.lowercased(), allowedSchemes.contains(scheme) else {
            throw ValidationError.unsupportedURLScheme(url.scheme ?? "")
        }
        guard let host = url.host(), !host.isEmpty else {
            throw ValidationError.invalidURL(url.absoluteString)
        }
        return url
    }

    /// The scheme when the input names one ("mailto:x", "https://x"), or nil
    /// for inputs like "example.com" and "localhost:3000".
    static func explicitScheme(in input: String) -> String? {
        guard let colon = input.firstIndex(of: ":") else { return nil }
        let scheme = input[..<colon]
        guard let first = scheme.first, first.isLetter,
              scheme.allSatisfy({ $0.isLetter || $0.isNumber || "+-.".contains($0) })
        else { return nil }
        let rest = input[input.index(after: colon)...]
        if rest.hasPrefix("//") { return scheme.lowercased() }
        if let next = rest.first, next.isNumber { return nil } // host:port
        return scheme.lowercased()
    }
}
