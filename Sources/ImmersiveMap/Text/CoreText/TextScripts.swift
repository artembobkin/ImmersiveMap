// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// What the layout needs to know of a script to set it, by the scalar: a
/// few ranges of the Unicode blocks, not a table of every script.
package enum TextScripts {
    /// A script whose letters join or stack into the shape of a word:
    /// Arabic and the scripts written like it, the scripts of India and
    /// those descended from them. A word of such a script is drawn as one
    /// piece: moved apart or turned letter by letter it falls to pieces.
    package static func joinsLetters(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0600...0x08FF,   // Arabic, Syriac, Thaana, N'Ko and their supplements
             0x0900...0x0DFF,   // Devanagari to Sinhala
             0x0F00...0x0FFF,   // Tibetan
             0x1000...0x109F,   // Myanmar
             0x1780...0x17FF,   // Khmer
             0x1800...0x18AF,   // Mongolian
             0xFB50...0xFDFF,   // Arabic presentation forms A
             0xFE70...0xFEFF:   // Arabic presentation forms B
            return true
        default:
            return false
        }
    }

    /// A script written without spaces between its words, whose lines
    /// break inside what looks like one word: Chinese, Japanese, Thai,
    /// Lao, Khmer, Myanmar.
    package static func writesWithoutSpaces(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0E00...0x0EFF,     // Thai, Lao
             0x1000...0x109F,     // Myanmar
             0x1780...0x17FF,     // Khmer
             0x2E80...0x303F,     // CJK radicals, symbols and punctuation
             0x3040...0x30FF,     // Hiragana, Katakana
             0x3400...0x4DBF,     // CJK extension A
             0x4E00...0x9FFF,     // CJK unified ideographs
             0xF900...0xFAFF,     // CJK compatibility ideographs
             0xFF00...0xFFEF,     // Fullwidth forms
             0x20000...0x323AF:   // CJK extensions B and on
            return true
        default:
            return false
        }
    }
}
