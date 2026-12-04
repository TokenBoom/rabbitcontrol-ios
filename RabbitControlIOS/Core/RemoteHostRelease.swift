import Foundation

/// The core selects the peer's architecture and verifies its package against this release.
nonisolated struct RemoteHostRelease: Sendable {
    let manifest: String
    let checksums: String

    private struct Metadata: Decodable {
        struct Asset: Decodable {
            let name: String
            let digest: String?
        }
        let tag_name: String
        let assets: [Asset]
    }

    static func latest(session: URLSession = .shared) async throws -> Self {
        let endpoint = URL(string: "https://api.github.com/repos/TokenBoom/rabbitcontrol-macos/releases/latest")!
        let manifest = try await text(from: endpoint, limit: 2 * 1024 * 1024, session: session)
        let metadata = try JSONDecoder().decode(Metadata.self, from: Data(manifest.utf8))
        let tag = metadata.tag_name
        guard !tag.isEmpty, tag.range(of: #"^[vV]?[0-9]+(?:\.[0-9]+)+(?:[-+][A-Za-z0-9.-]+)?$"#, options: .regularExpression) != nil else {
            throw URLError(.cannotParseResponse)
        }
        let packages = metadata.assets.filter { $0.name.hasSuffix(".dmg") }
        let digests = packages.compactMap { asset -> String? in
            guard let digest = asset.digest, digest.hasPrefix("sha256:") else { return nil }
            let hex = String(digest.dropFirst(7))
            guard hex.utf8.count == 64, hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  asset.name.range(of: #"^[a-zA-Z0-9._-]+$"#, options: .regularExpression) != nil else { return nil }
            return "\(hex)  \(asset.name)"
        }
        if !packages.isEmpty && digests.count == packages.count {
            return Self(manifest: manifest, checksums: digests.joined(separator: "\n"))
        }
        let root = URL(string: "https://github.com/TokenBoom/rabbitcontrol-macos/releases/download/")!
        let sums = try await text(from: root.appendingPathComponent(tag).appendingPathComponent("SHA256SUMS.txt"), limit: 256 * 1024, session: session)
        return Self(manifest: manifest, checksums: sums)
    }

    private static func text(from url: URL, limit: Int, session: URLSession) async throws -> String {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("RabbitControl-iOS", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.expectedContentLength <= Int64(limit) else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        guard let text = String(data: data, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
        return text
    }
}
