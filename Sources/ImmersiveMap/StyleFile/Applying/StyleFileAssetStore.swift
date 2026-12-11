// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation

/// The files a style file carries, kept on disk for the readers that take
/// a file by its URL (the overview's archive is read by range, as any
/// PMTiles archive). A file is named by the SHA-256 of its bytes, so the
/// same asset of two style files is one file, a changed asset is another,
/// and the prepared tiles made from one are told from the other's by the
/// path. The directory is in the caches: the system may empty it while the
/// app is not running, and the next reading of the style file writes the
/// asset again.
enum StyleFileAssetStore {
    static let directoryName = "ImmersiveMapStyleAssets"

    /// The file of the bytes, written unless it is there already.
    static func store(_ bytes: [UInt8], baseDirectory: URL? = nil) throws -> URL {
        let base = baseDirectory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let directory = base.appendingPathComponent(directoryName, isDirectory: true)
        let name = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let url = directory.appendingPathComponent(name)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
        if size?.intValue == bytes.count {
            return url
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(bytes).write(to: url, options: .atomic)
        return url
    }
}
