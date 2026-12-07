// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

package struct VectorTileLabelGlyphCoverage: Sendable {
    static let legacyAtlasForTests = VectorTileLabelGlyphCoverage(
        supportedScalars: Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!@#$%^&*()_+-=[]{}|;:'\\\",./<>?"
            .unicodeScalars
            .map(\.value))
            .union(Set(UInt32(0x0400)...UInt32(0x04FF)))
    )

    /// A source that draws whatever it is given: one that sets text with
    /// the system's fonts, which fall back from face to face.
    package static let everything = VectorTileLabelGlyphCoverage(supportedScalars: nil)

    /// Nil for every scalar.
    private let supportedScalars: Set<UInt32>?

    package init(supportedScalars: Set<UInt32>?) {
        self.supportedScalars = supportedScalars
    }

    package func canRender(_ text: String) -> Bool {
        guard let supportedScalars else {
            return true
        }
        return text.unicodeScalars.allSatisfy {
            supportedScalars.contains($0.value) || CharacterSet.whitespacesAndNewlines.contains($0)
        }
    }
}
