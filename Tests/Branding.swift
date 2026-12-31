import Foundation
#if canImport(ImageIO) && canImport(Darwin)
import Darwin
import ImageIO
import UniformTypeIdentifiers
import zlib

extension Smoke {
    @MainActor
    static func organizationBranding(base: URL) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("Library/Application Support/MyMac")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        defer { try? fm.removeItem(at: root) }

        let catalogURL = directory.appendingPathComponent(RuntimeFile.catalog.rawValue)
        let logoURL = directory.appendingPathComponent(RuntimeFile.organizationLogo.rawValue)
        let catalog = """
        {"schema":1,"support":{"mailbox":"a@example.invalid"},
         "targets":[{"appName":"Fictional App","bundleID":"org.example.app",
         "expectedPath":"/Applications/Fictional App.app","approvedVersion":"7"}]}
        """
        let logoA = png(width: 2, height: 1)
        let logoB = png(width: 3, height: 2)
        let singlePixel = png(width: 1, height: 1)
        var interlacedHeader = Data(singlePixel[16..<29])
        interlacedHeader[12] = 1
        let interlaced = singlePixel.prefix(8) + pngChunk(kind: "IHDR", data: interlacedHeader) + singlePixel.dropFirst(33)
        precondition(OrganizationLogo.decode(interlaced)?.image.width == 1)
        let legacy = RuntimeInputs(catalog: .bytes(Data(catalog.utf8)), knowledgeBase: .absent, snapshot: .absent,
                                   organizationLogo: .bytes(logoA))
        func resolve(includeLegacy: Bool = true) -> RuntimeConfiguration {
            RuntimeConfiguration.load(root: root, reader: .init(owner: getuid()), base: base) { includeLegacy ? legacy : nil }
        }
        func write(_ data: Data, to url: URL) throws {
            try data.write(to: url, options: .atomic)
            precondition(chmod(url.path, 0o644) == 0)
        }
        func assertIgnored() {
            let current = resolve()
            precondition(current.mode == .managed && current.organizationLogo == nil && current.organizationLogoInvalid)
            precondition(current.catalog.support?.recipient == "a@example.invalid")
            precondition(current.catalog.targets.first?.approvedVersion == "7")
            precondition(current.notices().contains("The organization logo could not be loaded."))
        }

        try write(logoA, to: logoURL)
        precondition(resolve().mode == .error && resolve().organizationLogo == nil)
        try write(Data(catalog.utf8), to: catalogURL)
        let brandedA = resolve()
        precondition(brandedA.mode == .managed && brandedA.organizationLogo?.image.width == 2 && !brandedA.organizationLogoInvalid)
        precondition(brandedA.catalog.targets.first?.approvedVersion == "7")
        try fm.removeItem(at: logoURL)
        let unbranded = resolve()
        precondition(unbranded.organizationLogo == nil && !unbranded.organizationLogoInvalid && unbranded.notices().isEmpty)
        precondition(unbranded.matches(brandedA))

        let translucent = png(width: 1, height: 1, alpha: 0.5)
        let alphaBytes = OrganizationLogo.decode(translucent)?.image.dataProvider?.data
        precondition(alphaBytes != nil && (127...128).contains(CFDataGetBytePtr(alphaBytes)[3]))
        let metadata = pngChunk(kind: "zTXt", data: Data("Ignored\0\0invalid compressed metadata".utf8))
        let withMetadata = translucent.prefix(33) + metadata + translucent.dropFirst(33)
        precondition(alphaBytes == OrganizationLogo.decode(withMetadata)?.image.dataProvider?.data)
        let unsupportedProfile = pngChunk(kind: "iCCP", data: Data("Unsupported profile".utf8))
        precondition(OrganizationLogo.decode(logoA.prefix(33) + unsupportedProfile + logoA.dropFirst(33)) == nil)
        let unknownCritical = pngChunk(kind: "VxYZ", data: Data())
        precondition(OrganizationLogo.decode(logoA.prefix(33) + unknownCritical + logoA.dropFirst(33)) == nil)
        var corrupt = logoA
        corrupt[29] ^= 1
        // A valid animation control chunk with both frames declared is rejected even if a decoder exposes only the fallback.
        let animation = insertAnimationControl(into: logoA)
        let multiframe = png(width: 2, height: 2, frames: 2)
        precondition(CGImageSourceGetCount(CGImageSourceCreateWithData(multiframe as CFData, nil)!) == 2)
        let idat = logoA.range(of: Data("IDAT".utf8))!
        let length = logoA[(idat.lowerBound - 4)..<idat.lowerBound].reduce(0) { $0 * 256 + Int($1) }
        let invalidPixels = logoA.prefix(idat.lowerBound - 4)
            + pngChunk(kind: "IDAT", data: Data([0, 0, 0, 0]))
            + logoA.dropFirst(idat.upperBound + length + 4)
        for (fixture, invalid) in [Data(), Data(logoA.dropLast()), corrupt, invalidPixels, animation, multiframe, png(width: 1025, height: 1),
                        png(width: 1, height: 1025), png(width: 2, height: 1, type: .jpeg),
                        Data(repeating: 0, count: RuntimeFile.organizationLogo.limit + 1), logoA + Data([0])].enumerated() {
            precondition(OrganizationLogo.decode(invalid) == nil, "Invalid artwork fixture \(fixture) decoded")
            try write(invalid, to: logoURL)
            assertIgnored()
        }
        try write(logoA, to: logoURL)
        for mode: mode_t in [0o664, 0o646, 0o600] {
            precondition(chmod(logoURL.path, mode) == 0)
            assertIgnored()
        }
        precondition(chmod(logoURL.path, 0o644) == 0)
        let acl = Process()
        acl.executableURL = URL(fileURLWithPath: "/bin/chmod")
        acl.arguments = ["+a", "everyone allow write", logoURL.path]
        try acl.run()
        acl.waitUntilExit()
        precondition(acl.terminationStatus == 0)
        assertIgnored()
        try fm.removeItem(at: logoURL)
        let linkTarget = root.appendingPathComponent("fixture.png")
        try write(logoA, to: linkTarget)
        try fm.createSymbolicLink(at: logoURL, withDestinationURL: linkTarget)
        assertIgnored()
        try fm.removeItem(at: logoURL)
        precondition(mkfifo(logoURL.path, 0o644) == 0)
        assertIgnored()
        try fm.removeItem(at: logoURL)

        let state = RuntimeConfigurationState()
        state.finishReload(brandedA, generation: state.beginReload())
        let policyA = state.revision
        precondition(state.visibleOrganizationLogo?.image.width == 2)
        try write(logoB, to: logoURL)
        state.finishReload(resolve(), generation: state.beginReload())
        precondition(state.visibleOrganizationLogo?.image.width == 3 && state.revision == policyA)
        let stale = state.beginReload()
        precondition(state.visibleOrganizationLogo == nil)
        let current = state.beginReload()
        state.finishReload(brandedA, generation: stale)
        precondition(state.loading && state.visibleOrganizationLogo == nil)
        try write(Data(catalog.replacingOccurrences(of: "a@example.invalid", with: "b@example.invalid").utf8), to: catalogURL)
        state.finishReload(resolve(), generation: current)
        precondition(state.visibleOrganizationLogo?.image.width == 3 && state.revision != policyA)
        precondition(state.configuration?.catalog.support?.recipient == "b@example.invalid")
        state.finishReload(brandedA, generation: stale)
        precondition(state.visibleOrganizationLogo?.image.width == 3)

        precondition(chmod(directory.path, 0o775) == 0)
        precondition(resolve().mode == .error && resolve().organizationLogo == nil)
        precondition(chmod(directory.path, 0o755) == 0)
        try fm.removeItem(at: directory)
        let personal = resolve(includeLegacy: false)
        let fallback = resolve()
        precondition(personal.mode == .personal && personal.organizationLogo == nil)
        precondition(fallback.mode == .legacy && fallback.organizationLogo == nil)
        state.finishReload(personal, generation: state.beginReload())
        precondition(state.visibleOrganizationLogo == nil)
        print("PASS: Trusted optional PNG, invalid artwork isolation, external-only branding, and reload identity.")
    }

    private static func png(width: Int, height: Int, type: UTType = .png, frames: Int = 1, alpha: Double = 1) -> Data {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil)!
        if frames > 1 {
            CGImageDestinationSetProperties(destination, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
        }
        for frame in 0..<frames {
            context.setFillColor(red: 0.25 + Double(frame) / 4, green: 0.55, blue: 0.41, alpha: alpha)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let properties = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.1]] as CFDictionary
            CGImageDestinationAddImage(destination, context.makeImage()!, frames > 1 ? properties : nil)
        }
        precondition(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private static func insertAnimationControl(into png: Data) -> Data {
        png.prefix(33) + pngChunk(kind: "acTL", data: Data([0, 0, 0, 2, 0, 0, 0, 0])) + png.dropFirst(33)
    }

    private static func pngChunk(kind: String, data: Data) -> Data {
        let payload = Data(kind.utf8) + data
        var size = UInt32(data.count).bigEndian
        var crc = payload.withUnsafeBytes { bytes in
            UInt32(crc32(0, bytes.bindMemory(to: UInt8.self).baseAddress, uInt(bytes.count))).bigEndian
        }
        var chunk = withUnsafeBytes(of: &size) { Data($0) } + payload
        withUnsafeBytes(of: &crc) { chunk.append(contentsOf: $0) }
        return chunk
    }
}
#endif
