import CryptoKit
import Foundation
import zlib

/// Acquires the Intel Mac CoreADI image from Apple's original iTunes installer.
/// Only the required package range is fetched. The Apple binary is never bundled.
enum MacSigningLibrary {
    private static let installer = URL(string: "https://secure-appldnld.apple.com/itunes12/041-56365-20210413-79A5AC6D-6B0A-46EC-B399-5A381183E3BE/iTunes12.8.3.dmg")!
    private static let packageOffset = 184_678_769
    private static let packageLength = 3_471_595
    private static let packageDigest = "8a6c068c95036326eb2d2885fa60912ed0f7229d0939ae92934a70a3bb6cf025"
    private static let libraryDigest = "2eafc3c79c7f41a8afbfbeaaf23ee5dab5ad5bda55ec8e54dbc0ddf1d20ce630"
    private static let libraryPath = "System/Library/PrivateFrameworks/CoreADI.framework/Versions/A/CoreADI"
    private static let decompressionLimit = 64 * 1024 * 1024

    static func load(in directory: URL, session: URLSession) async throws -> URL {
        let file = directory.appendingPathComponent("CoreADI.x86_64")
        if let cached = try? Data(contentsOf: file), digest(cached) == libraryDigest { return file }

        var request = URLRequest(url: installer, timeoutInterval: 60)
        let end = packageOffset + packageLength - 1
        request.setValue("bytes=\(packageOffset)-\(end)", forHTTPHeaderField: "Range")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 206,
              http.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(packageOffset)-\(end)/") == true else {
            throw MacSigningError.libraryDownload
        }
        var package = Data(capacity: packageLength)
        for try await byte in bytes {
            guard package.count < packageLength else { throw MacSigningError.invalidLibrary }
            package.append(byte)
        }
        let library = try extract(package: package)
        try library.write(to: file, options: .atomic)
        return file
    }

    static func extract(package: Data) throws -> Data {
        guard package.count == packageLength, digest(package) == packageDigest else {
            throw MacSigningError.invalidLibrary
        }
        let archive = try gunzip(package)
        let fatLibrary = try readCoreADI(from: archive)
        let library = try intelSlice(from: fatLibrary)
        guard digest(library) == libraryDigest else { throw MacSigningError.invalidLibrary }
        return library
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func gunzip(_ source: Data) throws -> Data {
        var stream = z_stream()
        let initialized = inflateInit2_(&stream, 31, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initialized == Z_OK else { throw MacSigningError.invalidLibrary }
        defer { inflateEnd(&stream) }
        return try source.withUnsafeBytes { raw in
            guard let input = raw.bindMemory(to: UInt8.self).baseAddress else {
                throw MacSigningError.invalidLibrary
            }
            stream.next_in = UnsafeMutablePointer(mutating: input)
            stream.avail_in = UInt32(raw.count)
            var output = Data()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            let capacity = buffer.count
            while true {
                let result = buffer.withUnsafeMutableBufferPointer { bytes in
                    stream.next_out = bytes.baseAddress
                    stream.avail_out = UInt32(capacity)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let count = capacity - Int(stream.avail_out)
                guard output.count + count <= decompressionLimit else { throw MacSigningError.invalidLibrary }
                output.append(contentsOf: buffer.prefix(count))
                if result == Z_STREAM_END { return output }
                guard result == Z_OK, count != 0 else { throw MacSigningError.invalidLibrary }
            }
        }
    }

    private static func readCoreADI(from archive: Data) throws -> Data {
        var offset = 0
        while offset + 76 <= archive.count {
            guard archive[offset..<(offset + 6)].elementsEqual("070707".utf8),
                  let nameSize = Int(String(decoding: archive[(offset + 59)..<(offset + 65)], as: UTF8.self), radix: 8),
                  let size = Int(String(decoding: archive[(offset + 65)..<(offset + 76)], as: UTF8.self), radix: 8),
                  nameSize > 0, size >= 0 else { throw MacSigningError.invalidLibrary }
            let nameStart = offset + 76
            let dataStart = nameStart + nameSize
            guard dataStart <= archive.count, size <= archive.count - dataStart else {
                throw MacSigningError.invalidLibrary
            }
            let name = String(decoding: archive[nameStart..<(dataStart - 1)], as: UTF8.self)
            if name == "TRAILER!!!" { break }
            if size > 0, name == libraryPath || name == "./" + libraryPath {
                return archive.subdata(in: dataStart..<(dataStart + size))
            }
            offset = dataStart + size
        }
        throw MacSigningError.invalidLibrary
    }

    private static func intelSlice(from library: Data) throws -> Data {
        guard library.count >= 8, bigEndianWord(library, at: 0) == 0xcafebabe else {
            throw MacSigningError.invalidLibrary
        }
        let count = Int(bigEndianWord(library, at: 4))
        guard count <= (library.count - 8) / 20 else { throw MacSigningError.invalidLibrary }
        for index in 0..<count {
            let entry = 8 + index * 20
            guard bigEndianWord(library, at: entry) == 0x01000007 else { continue }
            let offset = Int(bigEndianWord(library, at: entry + 8))
            let size = Int(bigEndianWord(library, at: entry + 12))
            guard offset <= library.count, size <= library.count - offset else {
                throw MacSigningError.invalidLibrary
            }
            return library.subdata(in: offset..<(offset + size))
        }
        throw MacSigningError.invalidLibrary
    }

    private static func bigEndianWord(_ data: Data, at offset: Int) -> UInt32 {
        data[offset..<(offset + 4)].reduce(0) { ($0 << 8) | UInt32($1) }
    }
}
