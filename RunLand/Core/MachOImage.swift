import Foundation
import MachO

nonisolated enum MachOImage {

    private static let fatMagic: UInt32 = 0xCAFE_BABE
    private static let fatCigam: UInt32 = 0xBEBA_FECA
    private static let machoMagic64: UInt32 = 0xFEED_FACF

    private static let catalystMinOS: UInt32 = 0x000B_0000
    private static let catalystSDK: UInt32 = 0x000E_0000

    private static let swiftRPathPrefix = "@rpath/libswift"
    private static let iosSupportSwiftDir = "/System/iOSSupport/usr/lib/swift/"

    static func isMachO(magic data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let m = readU32(data, at: 0, bigEndian: false)
        let mb = readU32(data, at: 0, bigEndian: true)
        return m == machoMagic64 || mb == fatMagic || m == fatMagic
    }

    static func thinArm64(from input: Data, name: String) throws -> Data {
        let data = Data(input)
        guard data.count >= 8 else {
            throw ConvertError.corruptedMachO(binaryName: name, reason: "文件过小")
        }

        let leMagic = readU32(data, at: 0, bigEndian: false)
        if leMagic == machoMagic64 {
            return data
        }

        let beMagic = readU32(data, at: 0, bigEndian: true)
        guard beMagic == fatMagic else {
            throw ConvertError.unsupportedArchitecture(binaryName: name)
        }

        let nfat = readU32(data, at: 4, bigEndian: true)
        var cursor = 8
        let armType = UInt32(bitPattern: CPU_TYPE_ARM64)
        for _ in 0..<nfat {
            guard cursor + 20 <= data.count else {
                throw ConvertError.corruptedMachO(binaryName: name, reason: "fat 头越界")
            }
            let cpuType = readU32(data, at: cursor, bigEndian: true)
            let offset = readU32(data, at: cursor + 8, bigEndian: true)
            let size = readU32(data, at: cursor + 12, bigEndian: true)
            if cpuType == armType {
                let start = Int(offset)
                let end = start + Int(size)
                guard start >= 0, end <= data.count, start < end else {
                    throw ConvertError.corruptedMachO(binaryName: name, reason: "arm64 切片越界")
                }
                return Data(data[start..<end])
            }
            cursor += 20
        }
        throw ConvertError.unsupportedArchitecture(binaryName: name)
    }

    static func isEncrypted(_ thin: Data, name: String) throws -> Bool {
        let commands = try parseLoadCommands(thin, name: name)
        for cmd in commands where cmd.cmd == UInt32(LC_ENCRYPTION_INFO_64) {
            guard cmd.body.count >= 20 else { continue }
            let cryptid = readU32(cmd.body, at: 16, bigEndian: false)
            return cryptid != 0
        }
        return false
    }

    static func convertToCatalyst(_ thin: Data, name: String) throws -> Data {
        let data = Data(thin)
        guard readU32(data, at: 0, bigEndian: false) == machoMagic64 else {
            throw ConvertError.unsupportedArchitecture(binaryName: name)
        }

        let headerSize = 32
        let sizeofcmds = readU32(data, at: 20, bigEndian: false)
        let lcRegionEnd = headerSize + Int(sizeofcmds)
        guard lcRegionEnd <= data.count else {
            throw ConvertError.corruptedMachO(binaryName: name, reason: "load command 区越界")
        }

        let commands = try parseLoadCommands(data, name: name)
        let firstSectionOffset = try firstSectionFileOffset(
            commands: commands,
            fallback: lcRegionEnd,
            name: name)

        var newCommands: [Data] = []
        var didStampPlatform = false

        for command in commands {
            switch command.cmd {
            case UInt32(LC_BUILD_VERSION),
                UInt32(LC_VERSION_MIN_IPHONEOS),
                UInt32(LC_VERSION_MIN_MACOSX):
                if didStampPlatform { continue }
                newCommands.append(makeBuildVersionCommand())
                didStampPlatform = true

            case UInt32(LC_LOAD_DYLIB), UInt32(LC_LOAD_WEAK_DYLIB):
                if let rewritten = rewriteSwiftDylibIfNeeded(command) {
                    newCommands.append(rewritten)
                } else {
                    newCommands.append(command.body)
                }

            default:
                newCommands.append(command.body)
            }
        }

        if !didStampPlatform {
            newCommands.append(makeBuildVersionCommand())
        }

        let newBlob = newCommands.reduce(into: Data()) { $0.append($1) }
        let newSizeofcmds = newBlob.count
        guard headerSize + newSizeofcmds <= firstSectionOffset else {
            throw ConvertError.corruptedMachO(
                binaryName: name,
                reason: "改写后的 load command 超出可用空间（缺少 header padding）"
            )
        }

        var output = Data()
        output.append(data[0..<headerSize])
        output.append(newBlob)
        let padCount = firstSectionOffset - (headerSize + newSizeofcmds)
        if padCount > 0 { output.append(Data(count: padCount)) }
        output.append(data[firstSectionOffset..<data.count])

        writeU32(&output, at: 16, value: UInt32(newCommands.count))
        writeU32(&output, at: 20, value: UInt32(newSizeofcmds))

        guard output.count == data.count else {
            throw ConvertError.corruptedMachO(binaryName: name, reason: "改写后文件长度发生变化")
        }
        return output
    }

    private struct LoadCommandView {
        let cmd: UInt32
        let cmdsize: Int
        let body: Data
    }

    private static func parseLoadCommands(_ data: Data, name: String) throws -> [LoadCommandView] {
        let headerSize = 32
        guard data.count >= headerSize + 8 else {
            throw ConvertError.corruptedMachO(binaryName: name, reason: "缺少 Mach-O 头")
        }
        let ncmds = readU32(data, at: 16, bigEndian: false)
        let sizeofcmds = Int(readU32(data, at: 20, bigEndian: false))
        let end = headerSize + sizeofcmds
        guard end <= data.count else {
            throw ConvertError.corruptedMachO(binaryName: name, reason: "load command 区越界")
        }

        var result: [LoadCommandView] = []
        var offset = headerSize
        for index in 0..<ncmds {
            guard offset + 8 <= end else {
                throw ConvertError.corruptedMachO(
                    binaryName: name,
                    reason: "load command #\(index) 越界")
            }
            let cmd = readU32(data, at: offset, bigEndian: false)
            let cmdsize = Int(readU32(data, at: offset + 4, bigEndian: false))
            guard cmdsize >= 8, offset + cmdsize <= end else {
                throw ConvertError.corruptedMachO(
                    binaryName: name,
                    reason: "load command #\(index) 大小非法")
            }
            let body = Data(data[offset..<offset + cmdsize])
            result.append(LoadCommandView(cmd: cmd, cmdsize: cmdsize, body: body))
            offset += cmdsize
        }
        return result
    }

    private static func firstSectionFileOffset(
        commands: [LoadCommandView],
        fallback: Int,
        name: String
    ) throws -> Int {
        var minOffset = Int.max
        for command in commands where command.cmd == UInt32(LC_SEGMENT_64) {
            let body = command.body
            guard body.count >= 72 else { continue }
            let nsects = readU32(body, at: 64, bigEndian: false)
            let segFileOff = readU64(body, at: 40, bigEndian: false)
            let segFileSize = readU64(body, at: 48, bigEndian: false)
            if segFileSize > 0, segFileOff > 0 {
                minOffset = min(minOffset, Int(segFileOff))
            }
            var sectionOffset = 72
            for _ in 0..<nsects {
                guard sectionOffset + 64 <= body.count else { break }
                let secFileOffset = readU32(body, at: sectionOffset + 48, bigEndian: false)
                let secSize = readU64(body, at: sectionOffset + 40, bigEndian: false)
                if secSize > 0, secFileOffset > 0 {
                    minOffset = min(minOffset, Int(secFileOffset))
                }
                sectionOffset += 80
            }
        }
        return minOffset == Int.max ? fallback : minOffset
    }

    private static func makeBuildVersionCommand() -> Data {
        var d = Data()
        appendU32(&d, UInt32(LC_BUILD_VERSION))
        appendU32(&d, 24)
        appendU32(&d, UInt32(bitPattern: PLATFORM_MACCATALYST))
        appendU32(&d, catalystMinOS)
        appendU32(&d, catalystSDK)
        appendU32(&d, 0)
        return d
    }

    private static func rewriteSwiftDylibIfNeeded(_ command: LoadCommandView) -> Data? {
        let body = command.body
        guard body.count >= 24 else { return nil }
        let nameOffset = Int(readU32(body, at: 8, bigEndian: false))
        guard nameOffset >= 12, nameOffset < body.count else { return nil }
        let nameBytes = body[(body.startIndex + nameOffset)...]
        let original = cString(from: Data(nameBytes))
        guard original.hasPrefix(swiftRPathPrefix) else { return nil }

        let basename = (original as NSString).lastPathComponent
        let newPath = iosSupportSwiftDir + basename

        let timestamp = readU32(body, at: 12, bigEndian: false)
        let currentVersion = readU32(body, at: 16, bigEndian: false)
        let compatVersion = readU32(body, at: 20, bigEndian: false)

        var pathData = Data(newPath.utf8)
        pathData.append(0)
        let unaligned = 24 + pathData.count
        let aligned = (unaligned + 7) & ~7
        let padding = aligned - unaligned

        var out = Data()
        appendU32(&out, command.cmd)
        appendU32(&out, UInt32(aligned))
        appendU32(&out, 24)
        appendU32(&out, timestamp)
        appendU32(&out, currentVersion)
        appendU32(&out, compatVersion)
        out.append(pathData)
        if padding > 0 { out.append(Data(count: padding)) }
        return out
    }

    private static func readU32(_ data: Data, at offset: Int, bigEndian: Bool) -> UInt32 {
        let base = data.startIndex + offset
        let b0 = UInt32(data[base])
        let b1 = UInt32(data[base + 1])
        let b2 = UInt32(data[base + 2])
        let b3 = UInt32(data[base + 3])
        return bigEndian
            ? (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
            : (b3 << 24) | (b2 << 16) | (b1 << 8) | b0
    }

    private static func readU64(_ data: Data, at offset: Int, bigEndian: Bool) -> UInt64 {
        let lo = UInt64(readU32(data, at: offset, bigEndian: bigEndian))
        let hi = UInt64(readU32(data, at: offset + 4, bigEndian: bigEndian))
        return bigEndian ? (lo << 32) | hi : (hi << 32) | lo
    }

    private static func writeU32(_ data: inout Data, at offset: Int, value: UInt32) {
        let base = data.startIndex + offset
        data[base] = UInt8(value & 0xFF)
        data[base + 1] = UInt8((value >> 8) & 0xFF)
        data[base + 2] = UInt8((value >> 16) & 0xFF)
        data[base + 3] = UInt8((value >> 24) & 0xFF)
    }

    private static func appendU32(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }

    private static func cString(from data: Data) -> String {
        if let nul = data.firstIndex(of: 0) {
            return String(decoding: data[data.startIndex..<nul], as: UTF8.self)
        }
        return String(decoding: data, as: UTF8.self)
    }
}
