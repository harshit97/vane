import Foundation

/// Pure-Swift ISO/IEC 18004 QR Code matrix generator (Byte mode, Versions 1–20, EC levels L & M).
/// Zero CoreImage / AppKit dependency so Vane never eagerly links CoreImage.
public struct QRCodeMatrix: Sendable, Equatable {
    public let version: Int
    public let size: Int
    public let quietZone: Int
    public let modules: [Bool]

    public var totalSize: Int { size + quietZone * 2 }

    public init(version: Int, size: Int, quietZone: Int = 4, modules: [Bool]) {
        self.version = version
        self.size = size
        self.quietZone = quietZone
        self.modules = modules
    }

    public subscript(row: Int, col: Int) -> Bool {
        guard row >= 0, row < size, col >= 0, col < size else { return false }
        return modules[row * size + col]
    }

    /// Returns whether the module at `(row, col)` including the quiet zone border is dark.
    public func isDark(paddedRow row: Int, paddedCol col: Int) -> Bool {
        let r = row - quietZone
        let c = col - quietZone
        return self[r, c]
    }
}

public enum QRErrorCorrectionLevel: Sendable {
    case low     // ~7% recovery
    case medium  // ~15% recovery

    /// 2-bit format indicator per ISO/IEC 18004 Table 12.
    var formatBits: Int {
        switch self {
        case .low: return 0b01
        case .medium: return 0b00
        }
    }
}

public enum QRCodeGenerator {
    private struct BlockSpec {
        let ecPerBlock: Int
        let g1Blocks: Int
        let g1DataCW: Int
        let g2Blocks: Int
        let g2DataCW: Int

        var totalDataCodewords: Int {
            g1Blocks * g1DataCW + g2Blocks * g2DataCW
        }
    }

    // ISO/IEC 18004 Table 9 — RS block specs for Versions 1–20, EC level L.
    private static let blocksL: [BlockSpec] = [
        BlockSpec(ecPerBlock: 7,  g1Blocks: 1, g1DataCW: 19,  g2Blocks: 0, g2DataCW: 0),   // V1
        BlockSpec(ecPerBlock: 10, g1Blocks: 1, g1DataCW: 34,  g2Blocks: 0, g2DataCW: 0),   // V2
        BlockSpec(ecPerBlock: 15, g1Blocks: 1, g1DataCW: 55,  g2Blocks: 0, g2DataCW: 0),   // V3
        BlockSpec(ecPerBlock: 20, g1Blocks: 1, g1DataCW: 80,  g2Blocks: 0, g2DataCW: 0),   // V4
        BlockSpec(ecPerBlock: 26, g1Blocks: 1, g1DataCW: 108, g2Blocks: 0, g2DataCW: 0),   // V5
        BlockSpec(ecPerBlock: 18, g1Blocks: 2, g1DataCW: 68,  g2Blocks: 0, g2DataCW: 0),   // V6
        BlockSpec(ecPerBlock: 20, g1Blocks: 2, g1DataCW: 78,  g2Blocks: 0, g2DataCW: 0),   // V7
        BlockSpec(ecPerBlock: 24, g1Blocks: 2, g1DataCW: 97,  g2Blocks: 0, g2DataCW: 0),   // V8
        BlockSpec(ecPerBlock: 30, g1Blocks: 2, g1DataCW: 116, g2Blocks: 0, g2DataCW: 0),   // V9
        BlockSpec(ecPerBlock: 18, g1Blocks: 2, g1DataCW: 68,  g2Blocks: 2, g2DataCW: 69),  // V10
        BlockSpec(ecPerBlock: 20, g1Blocks: 4, g1DataCW: 81,  g2Blocks: 0, g2DataCW: 0),   // V11
        BlockSpec(ecPerBlock: 24, g1Blocks: 2, g1DataCW: 92,  g2Blocks: 2, g2DataCW: 93),  // V12
        BlockSpec(ecPerBlock: 26, g1Blocks: 4, g1DataCW: 107, g2Blocks: 0, g2DataCW: 0),   // V13
        BlockSpec(ecPerBlock: 30, g1Blocks: 3, g1DataCW: 115, g2Blocks: 1, g2DataCW: 116), // V14
        BlockSpec(ecPerBlock: 22, g1Blocks: 5, g1DataCW: 87,  g2Blocks: 1, g2DataCW: 88),  // V15
        BlockSpec(ecPerBlock: 24, g1Blocks: 5, g1DataCW: 98,  g2Blocks: 1, g2DataCW: 99),  // V16
        BlockSpec(ecPerBlock: 28, g1Blocks: 1, g1DataCW: 107, g2Blocks: 5, g2DataCW: 108), // V17
        BlockSpec(ecPerBlock: 30, g1Blocks: 5, g1DataCW: 120, g2Blocks: 1, g2DataCW: 121), // V18
        BlockSpec(ecPerBlock: 28, g1Blocks: 3, g1DataCW: 113, g2Blocks: 4, g2DataCW: 114), // V19
        BlockSpec(ecPerBlock: 28, g1Blocks: 3, g1DataCW: 107, g2Blocks: 5, g2DataCW: 108)  // V20
    ]

    // ISO/IEC 18004 Table 9 — RS block specs for Versions 1–20, EC level M.
    private static let blocksM: [BlockSpec] = [
        BlockSpec(ecPerBlock: 10, g1Blocks: 1, g1DataCW: 16, g2Blocks: 0, g2DataCW: 0),   // V1
        BlockSpec(ecPerBlock: 16, g1Blocks: 1, g1DataCW: 28, g2Blocks: 0, g2DataCW: 0),   // V2
        BlockSpec(ecPerBlock: 26, g1Blocks: 1, g1DataCW: 44, g2Blocks: 0, g2DataCW: 0),   // V3
        BlockSpec(ecPerBlock: 18, g1Blocks: 2, g1DataCW: 32, g2Blocks: 0, g2DataCW: 0),   // V4
        BlockSpec(ecPerBlock: 24, g1Blocks: 2, g1DataCW: 43, g2Blocks: 0, g2DataCW: 0),   // V5
        BlockSpec(ecPerBlock: 16, g1Blocks: 4, g1DataCW: 27, g2Blocks: 0, g2DataCW: 0),   // V6
        BlockSpec(ecPerBlock: 18, g1Blocks: 4, g1DataCW: 31, g2Blocks: 0, g2DataCW: 0),   // V7
        BlockSpec(ecPerBlock: 22, g1Blocks: 2, g1DataCW: 38, g2Blocks: 2, g2DataCW: 39),  // V8
        BlockSpec(ecPerBlock: 22, g1Blocks: 3, g1DataCW: 36, g2Blocks: 2, g2DataCW: 37),  // V9
        BlockSpec(ecPerBlock: 26, g1Blocks: 4, g1DataCW: 43, g2Blocks: 1, g2DataCW: 44),  // V10
        BlockSpec(ecPerBlock: 30, g1Blocks: 1, g1DataCW: 50, g2Blocks: 4, g2DataCW: 51),  // V11
        BlockSpec(ecPerBlock: 22, g1Blocks: 6, g1DataCW: 36, g2Blocks: 2, g2DataCW: 37),  // V12
        BlockSpec(ecPerBlock: 22, g1Blocks: 8, g1DataCW: 37, g2Blocks: 1, g2DataCW: 38),  // V13
        BlockSpec(ecPerBlock: 24, g1Blocks: 4, g1DataCW: 40, g2Blocks: 5, g2DataCW: 41),  // V14
        BlockSpec(ecPerBlock: 24, g1Blocks: 5, g1DataCW: 41, g2Blocks: 5, g2DataCW: 42),  // V15
        BlockSpec(ecPerBlock: 28, g1Blocks: 7, g1DataCW: 45, g2Blocks: 3, g2DataCW: 46),  // V16
        BlockSpec(ecPerBlock: 28, g1Blocks: 10, g1DataCW: 46, g2Blocks: 1, g2DataCW: 47), // V17
        BlockSpec(ecPerBlock: 26, g1Blocks: 9, g1DataCW: 43, g2Blocks: 4, g2DataCW: 44),  // V18
        BlockSpec(ecPerBlock: 26, g1Blocks: 3, g1DataCW: 44, g2Blocks: 11, g2DataCW: 45), // V19
        BlockSpec(ecPerBlock: 26, g1Blocks: 3, g1DataCW: 41, g2Blocks: 13, g2DataCW: 42)  // V20
    ]

    // ISO/IEC 18004 Annex E — Alignment pattern center coordinates for Versions 1–20.
    private static let alignmentCenters: [[Int]] = [
        [],                    // V1
        [6, 18],               // V2
        [6, 22],               // V3
        [6, 26],               // V4
        [6, 30],               // V5
        [6, 34],               // V6
        [6, 22, 38],           // V7
        [6, 24, 42],           // V8
        [6, 26, 46],           // V9
        [6, 28, 50],           // V10
        [6, 30, 54],           // V11
        [6, 32, 58],           // V12
        [6, 34, 62],           // V13
        [6, 26, 46, 66],       // V14
        [6, 26, 48, 70],       // V15
        [6, 26, 50, 74],       // V16
        [6, 30, 54, 78],       // V17
        [6, 30, 56, 82],       // V18
        [6, 30, 58, 86],       // V19
        [6, 34, 62, 90]        // V20
    ]

    public static func generate(
        _ string: String,
        errorCorrection: QRErrorCorrectionLevel = .medium,
        quietZone: Int = 4
    ) -> QRCodeMatrix? {
        guard let data = string.data(using: .utf8) else { return nil }
        return generate(data: data, errorCorrection: errorCorrection, quietZone: quietZone)
    }

    public static func generate(
        data: Data,
        errorCorrection: QRErrorCorrectionLevel = .medium,
        quietZone: Int = 4
    ) -> QRCodeMatrix? {
        let bytes = [UInt8](data)
        let table = errorCorrection == .medium ? blocksM : blocksL

        // Select smallest version that fits Byte mode header + length + payload.
        var selectedVersion: Int?
        for v in 1...table.count {
            let countBits = v <= 9 ? 8 : 16
            let capacityBits = table[v - 1].totalDataCodewords * 8
            let neededBits = 4 + countBits + bytes.count * 8
            if neededBits <= capacityBits {
                selectedVersion = v
                break
            }
        }
        guard let version = selectedVersion else { return nil }
        let spec = table[version - 1]
        let size = version * 4 + 17

        // 1. Encode data codewords
        let dataCodewords = encodeByteMode(bytes: bytes, version: version, totalDataCW: spec.totalDataCodewords)

        // 2. Split into RS blocks, compute ECC, interleave
        let allCodewords = buildInterleavedCodewords(dataCodewords: dataCodewords, spec: spec)

        // 3. Place function patterns and track which modules are reserved
        var baseModules = [Bool](repeating: false, count: size * size)
        var isFunction = [Bool](repeating: false, count: size * size)
        placeFunctionPatterns(version: version, size: size, modules: &baseModules, isFunction: &isFunction)

        // 4. Place interleaved data + ECC bits in zigzag order
        placeCodewords(allCodewords, size: size, modules: &baseModules, isFunction: isFunction)

        // 5. Try all 8 mask patterns and select the one with the lowest ISO penalty score
        var bestMask = 0
        var bestScore = Int.max
        var bestModules = baseModules

        for mask in 0..<8 {
            var candidate = baseModules
            applyMask(mask, size: size, modules: &candidate, isFunction: isFunction)
            placeFormatInfo(ecLevel: errorCorrection, mask: mask, size: size, modules: &candidate)
            if version >= 7 {
                placeVersionInfo(version: version, size: size, modules: &candidate)
            }
            let score = penaltyScore(size: size, modules: candidate)
            if score < bestScore {
                bestScore = score
                bestMask = mask
                bestModules = candidate
            }
        }
        _ = bestMask

        return QRCodeMatrix(version: version, size: size, quietZone: quietZone, modules: bestModules)
    }

    // MARK: - Bitstream Encoding

    private static func encodeByteMode(bytes: [UInt8], version: Int, totalDataCW: Int) -> [UInt8] {
        var bits: [Bool] = []
        bits.reserveCapacity(totalDataCW * 8)

        func appendBits(_ value: Int, count: Int) {
            for i in stride(from: count - 1, through: 0, by: -1) {
                bits.append(((value >> i) & 1) == 1)
            }
        }

        // Byte mode indicator: 0100
        appendBits(0b0100, count: 4)
        // Character count indicator
        appendBits(bytes.count, count: version <= 9 ? 8 : 16)
        // Payload bytes
        for b in bytes {
            appendBits(Int(b), count: 8)
        }
        // Terminator (up to 4 zero bits)
        let capacityBits = totalDataCW * 8
        let terminatorLen = min(4, capacityBits - bits.count)
        appendBits(0, count: terminatorLen)
        // Pad to byte boundary
        while bits.count % 8 != 0 {
            bits.append(false)
        }

        var codewords: [UInt8] = []
        codewords.reserveCapacity(totalDataCW)
        for i in stride(from: 0, to: bits.count, by: 8) {
            var byte: UInt8 = 0
            for j in 0..<8 {
                byte = (byte << 1) | (bits[i + j] ? 1 : 0)
            }
            codewords.append(byte)
        }
        // Pad bytes: alternating 0xEC, 0x11
        var padToggle = false
        while codewords.count < totalDataCW {
            codewords.append(padToggle ? 0x11 : 0xEC)
            padToggle.toggle()
        }
        return codewords
    }

    // MARK: - Reed-Solomon ECC over GF(256) (poly 0x11D)

    private static let gfTables: (exp: [UInt8], log: [Int]) = {
        var exp = [UInt8](repeating: 0, count: 512)
        var log = [Int](repeating: 0, count: 256)
        var x = 1
        for i in 0..<255 {
            exp[i] = UInt8(x)
            exp[i + 255] = UInt8(x)
            log[x] = i
            x <<= 1
            if (x & 0x100) != 0 {
                x ^= 0x11D
            }
        }
        return (exp, log)
    }()

    private static func gfMul(_ a: UInt8, _ b: UInt8) -> UInt8 {
        if a == 0 || b == 0 { return 0 }
        return gfTables.exp[gfTables.log[Int(a)] + gfTables.log[Int(b)]]
    }

    private static func rsGeneratorPoly(degree: Int) -> [UInt8] {
        var poly: [UInt8] = [1]
        for i in 0..<degree {
            let factor: UInt8 = gfTables.exp[i]
            var next = [UInt8](repeating: 0, count: poly.count + 1)
            for j in 0..<poly.count {
                next[j] ^= poly[j]
                next[j + 1] ^= gfMul(poly[j], factor)
            }
            poly = next
        }
        return poly
    }

    private static func rsComputeECC(data: [UInt8], degree: Int) -> [UInt8] {
        let gen = rsGeneratorPoly(degree: degree)
        var rem = [UInt8](repeating: 0, count: degree)
        for byte in data {
            let factor = byte ^ rem[0]
            rem.removeFirst()
            rem.append(0)
            if factor != 0 {
                for j in 0..<degree {
                    rem[j] ^= gfMul(gen[j + 1], factor)
                }
            }
        }
        return rem
    }

    private static func buildInterleavedCodewords(dataCodewords: [UInt8], spec: BlockSpec) -> [UInt8] {
        var dataBlocks: [[UInt8]] = []
        var ecBlocks: [[UInt8]] = []
        var offset = 0

        for _ in 0..<spec.g1Blocks {
            let slice = Array(dataCodewords[offset..<(offset + spec.g1DataCW)])
            offset += spec.g1DataCW
            dataBlocks.append(slice)
            ecBlocks.append(rsComputeECC(data: slice, degree: spec.ecPerBlock))
        }
        for _ in 0..<spec.g2Blocks {
            let slice = Array(dataCodewords[offset..<(offset + spec.g2DataCW)])
            offset += spec.g2DataCW
            dataBlocks.append(slice)
            ecBlocks.append(rsComputeECC(data: slice, degree: spec.ecPerBlock))
        }

        let maxDataLen = max(spec.g1DataCW, spec.g2DataCW)
        var result: [UInt8] = []
        result.reserveCapacity(dataCodewords.count + ecBlocks.count * spec.ecPerBlock)

        for i in 0..<maxDataLen {
            for block in dataBlocks where i < block.count {
                result.append(block[i])
            }
        }
        for i in 0..<spec.ecPerBlock {
            for block in ecBlocks {
                result.append(block[i])
            }
        }
        return result
    }

    // MARK: - Matrix Placement

    private static func setFunction(_ r: Int, _ c: Int, _ dark: Bool, size: Int, modules: inout [Bool], isFunction: inout [Bool]) {
        guard r >= 0, r < size, c >= 0, c < size else { return }
        modules[r * size + c] = dark
        isFunction[r * size + c] = true
    }

    private static func placeFinder(top: Int, left: Int, size: Int, modules: inout [Bool], isFunction: inout [Bool]) {
        for dr in -1...7 {
            for dc in -1...7 {
                let r = top + dr
                let c = left + dc
                guard r >= 0, r < size, c >= 0, c < size else { continue }
                let inOuter = (0...6).contains(dr) && (0...6).contains(dc)
                let dark: Bool
                if !inOuter {
                    dark = false // separator
                } else {
                    let dist = max(abs(dr - 3), abs(dc - 3))
                    dark = (dist != 2)
                }
                setFunction(r, c, dark, size: size, modules: &modules, isFunction: &isFunction)
            }
        }
    }

    private static func placeAlignment(centerR: Int, centerC: Int, size: Int, modules: inout [Bool], isFunction: inout [Bool]) {
        for dr in -2...2 {
            for dc in -2...2 {
                let dist = max(abs(dr), abs(dc))
                let dark = (dist != 1)
                setFunction(centerR + dr, centerC + dc, dark, size: size, modules: &modules, isFunction: &isFunction)
            }
        }
    }

    private static func placeFunctionPatterns(version: Int, size: Int, modules: inout [Bool], isFunction: inout [Bool]) {
        // Timing patterns
        for i in 0..<size {
            let dark = (i % 2 == 0)
            setFunction(6, i, dark, size: size, modules: &modules, isFunction: &isFunction)
            setFunction(i, 6, dark, size: size, modules: &modules, isFunction: &isFunction)
        }

        // 3 Finder patterns + separators
        placeFinder(top: 0, left: 0, size: size, modules: &modules, isFunction: &isFunction)
        placeFinder(top: 0, left: size - 7, size: size, modules: &modules, isFunction: &isFunction)
        placeFinder(top: size - 7, left: 0, size: size, modules: &modules, isFunction: &isFunction)

        // Alignment patterns (skip corners occupied by finders)
        let centers = alignmentCenters[version - 1]
        let last = centers.count - 1
        for (ri, cr) in centers.enumerated() {
            for (ci, cc) in centers.enumerated() {
                if (ri == 0 && ci == 0) || (ri == 0 && ci == last) || (ri == last && ci == 0) {
                    continue
                }
                placeAlignment(centerR: cr, centerC: cc, size: size, modules: &modules, isFunction: &isFunction)
            }
        }

        // Dark module
        setFunction(4 * version + 9, 8, true, size: size, modules: &modules, isFunction: &isFunction)

        // Reserve format info strips
        for i in 0...8 {
            if i != 6 {
                isFunction[8 * size + i] = true
                isFunction[i * size + 8] = true
            }
        }
        for i in 0..<8 {
            isFunction[8 * size + (size - 1 - i)] = true
        }
        for i in 0..<7 {
            isFunction[(size - 1 - i) * size + 8] = true
        }

        // Reserve version info blocks (V7+)
        if version >= 7 {
            for i in 0..<6 {
                for j in 0..<3 {
                    isFunction[i * size + (size - 11 + j)] = true
                    isFunction[(size - 11 + j) * size + i] = true
                }
            }
        }
    }

    private static func placeCodewords(_ codewords: [UInt8], size: Int, modules: inout [Bool], isFunction: [Bool]) {
        var bitIndex = 0
        let totalBits = codewords.count * 8
        var right = size - 1
        var upward = true

        while right >= 1 {
            if right == 6 { right -= 1 } // skip vertical timing column
            let rowSeq = upward
                ? stride(from: size - 1, through: 0, by: -1)
                : stride(from: 0, through: size - 1, by: 1)
            for row in rowSeq {
                for dx in 0..<2 {
                    let col = right - dx
                    let idx = row * size + col
                    if !isFunction[idx] {
                        var dark = false
                        if bitIndex < totalBits {
                            let byte = codewords[bitIndex >> 3]
                            let shift = 7 - (bitIndex & 7)
                            dark = ((byte >> shift) & 1) == 1
                        }
                        modules[idx] = dark
                        bitIndex += 1
                    }
                }
            }
            right -= 2
            upward.toggle()
        }
    }

    // MARK: - Masking, Format & Version Info

    private static func maskCondition(_ mask: Int, row r: Int, col c: Int) -> Bool {
        switch mask {
        case 0: return (r + c) % 2 == 0
        case 1: return r % 2 == 0
        case 2: return c % 3 == 0
        case 3: return (r + c) % 3 == 0
        case 4: return ((r / 2) + (c / 3)) % 2 == 0
        case 5: return ((r * c) % 2) + ((r * c) % 3) == 0
        case 6: return (((r * c) % 2) + ((r * c) % 3)) % 2 == 0
        case 7: return (((r + c) % 2) + ((r * c) % 3)) % 2 == 0
        default: return false
        }
    }

    private static func applyMask(_ mask: Int, size: Int, modules: inout [Bool], isFunction: [Bool]) {
        for r in 0..<size {
            for c in 0..<size {
                let idx = r * size + c
                if !isFunction[idx] && maskCondition(mask, row: r, col: c) {
                    modules[idx].toggle()
                }
            }
        }
    }

    private static func placeFormatInfo(ecLevel: QRErrorCorrectionLevel, mask: Int, size: Int, modules: inout [Bool]) {
        let data = (ecLevel.formatBits << 3) | mask
        var rem = data
        for _ in 0..<10 {
            rem = (rem << 1) ^ (((rem >> 9) & 1) != 0 ? 0x537 : 0)
        }
        let bits = ((data << 10) | rem) ^ 0x5412

        // Copy 1: around top-left finder (ISO/IEC 18004 Figure 25: MSB bit 14 at (8,0) -> LSB bit 0 at (0,8))
        for i in 0...5 {
            modules[i * size + 8] = ((bits >> i) & 1) == 1
        }
        modules[7 * size + 8] = ((bits >> 6) & 1) == 1
        modules[8 * size + 8] = ((bits >> 7) & 1) == 1
        modules[8 * size + 7] = ((bits >> 8) & 1) == 1
        for i in 9..<15 {
            modules[8 * size + (14 - i)] = ((bits >> i) & 1) == 1
        }

        // Copy 2: top-right row (bits 0..7 right-to-left) & bottom-left column (bits 8..14 bottom-to-top)
        for i in 0..<8 {
            modules[8 * size + (size - 1 - i)] = ((bits >> i) & 1) == 1
        }
        for i in 8..<15 {
            modules[(size - 15 + i) * size + 8] = ((bits >> i) & 1) == 1
        }
    }

    private static func placeVersionInfo(version: Int, size: Int, modules: inout [Bool]) {
        var rem = version
        for _ in 0..<12 {
            rem = (rem << 1) ^ (((rem >> 11) & 1) != 0 ? 0x1F25 : 0)
        }
        let bits = (version << 12) | rem
        for i in 0..<18 {
            let dark = ((bits >> i) & 1) == 1
            let a = size - 11 + (i % 3)
            let b = i / 3
            modules[a * size + b] = dark
            modules[b * size + a] = dark
        }
    }

    // MARK: - ISO/IEC 18004 Penalty Evaluation (N1–N4)

    private static func penaltyScore(size: Int, modules: [Bool]) -> Int {
        var penalty = 0

        // N1: 5+ consecutive same-color modules in rows & columns
        for r in 0..<size {
            var runColor = modules[r * size]
            var runLen = 1
            for c in 1..<size {
                let color = modules[r * size + c]
                if color == runColor {
                    runLen += 1
                } else {
                    if runLen >= 5 { penalty += 3 + (runLen - 5) }
                    runColor = color
                    runLen = 1
                }
            }
            if runLen >= 5 { penalty += 3 + (runLen - 5) }
        }
        for c in 0..<size {
            var runColor = modules[c]
            var runLen = 1
            for r in 1..<size {
                let color = modules[r * size + c]
                if color == runColor {
                    runLen += 1
                } else {
                    if runLen >= 5 { penalty += 3 + (runLen - 5) }
                    runColor = color
                    runLen = 1
                }
            }
            if runLen >= 5 { penalty += 3 + (runLen - 5) }
        }

        // N2: 2x2 solid blocks
        for r in 0..<(size - 1) {
            for c in 0..<(size - 1) {
                let v = modules[r * size + c]
                if modules[r * size + c + 1] == v &&
                    modules[(r + 1) * size + c] == v &&
                    modules[(r + 1) * size + c + 1] == v {
                    penalty += 3
                }
            }
        }

        // N3: finder-like 1:1:3:1:1 patterns with 4 light modules on either side
        func n3Count(_ line: [Bool]) -> Int {
            var count = 0
            guard line.count >= 11 else { return 0 }
            for i in 0...(line.count - 11) {
                if line[i] && !line[i + 1] && line[i + 2] && line[i + 3] && line[i + 4] && !line[i + 5] && line[i + 6] &&
                    !line[i + 7] && !line[i + 8] && !line[i + 9] && !line[i + 10] {
                    count += 1
                } else if !line[i] && !line[i + 1] && !line[i + 2] && !line[i + 3] &&
                    line[i + 4] && !line[i + 5] && line[i + 6] && line[i + 7] && line[i + 8] && !line[i + 9] && line[i + 10] {
                    count += 1
                }
            }
            return count
        }

        var line = [Bool](repeating: false, count: size)
        for r in 0..<size {
            for c in 0..<size { line[c] = modules[r * size + c] }
            penalty += n3Count(line) * 40
        }
        for c in 0..<size {
            for r in 0..<size { line[r] = modules[r * size + c] }
            penalty += n3Count(line) * 40
        }

        // N4: dark module balance
        var darkCount = 0
        for m in modules where m { darkCount += 1 }
        let total = size * size
        let k = abs(darkCount * 20 - total * 10) / total
        penalty += k * 10

        return penalty
    }
}
