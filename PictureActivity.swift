import AVFoundation

// Compare rendered pictures without saving frames to disk. Static content is still interactive.
enum PictureActivity {
    static func sample(_ buffer: CVPixelBuffer, video: CGRect, viewport: CGSize) -> UInt64? {
        pixels(buffer, video: video, viewport: viewport)?.reduce(UInt64(1)) {
            ($0 &* 16777619) ^ UInt64($1)
        }
    }

    static func pixels(_ buffer: CVPixelBuffer, video: CGRect, viewport: CGSize) -> [UInt32]? {
        // AVFoundation often presents a two-plane 420v buffer even for a BGRA source.
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let planar = format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
                     format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        guard (planar && CVPixelBufferGetPlaneCount(buffer) == 2) || format == kCVPixelFormatType_32BGRA,
              !video.isEmpty, viewport.width > 0, viewport.height > 0,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer)
        else { return nil }
        let chroma = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 1) : nil
        let chromaStride = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) : 0
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) : CVPixelBufferGetBytesPerRow(buffer)
        var samples = [UInt32]()
        samples.reserveCapacity(64 * 36)
        for row in 0..<36 {
            let v = viewport.height * (CGFloat(row) + 0.5) / 36
            let y = max(0, min(h - 1, Int(CGFloat(h) * (video.maxY - v) / video.height)))
            let pixels = base.advanced(by: y * stride)
            for column in 0..<64 {
                let u = viewport.width * (CGFloat(column) + 0.5) / 64
                let x = max(0, min(w - 1, Int(CGFloat(w) * (u - video.minX) / video.width)))
                let pixel: UInt32
                if planar {
                    let luma = pixels.load(fromByteOffset: x, as: UInt8.self)
                    let uv = chroma?.loadUnaligned(fromByteOffset: (y/2) * chromaStride + (x/2)*2, as: UInt16.self) ?? 0
                    pixel = UInt32(luma) | (UInt32(uv) << 8)
                } else {
                    pixel = pixels.loadUnaligned(fromByteOffset: x*4, as: UInt32.self)
                }
                samples.append(pixel)
            }
        }
        return samples
    }
}

// Sample every 400 ms. Wait for three quiet checks before marking a change.
// Sustained motion becomes the new baseline once playback stops.
struct ChangeWatch {
    private var baseline: [UInt32]?
    private var previous: [UInt32]?
    private var moving = 0
    private var quiet = 0
    private var continuous = false

    mutating func reset(to pixels: [UInt32]) {
        self = ChangeWatch()
        baseline = pixels
        previous = pixels
    }

    mutating func acknowledge() {
        if let previous { reset(to: previous) }
    }

    private func differs(_ a: [UInt32], _ b: [UInt32]) -> Bool {
        guard a.count == b.count else { return true }
        var changed = 0
        for i in a.indices where a[i] != b[i] {
            for shift in [0, 8, 16] {
                if abs(Int((a[i] >> shift) & 255) - Int((b[i] >> shift) & 255)) >= 16 {
                    changed += 1
                    if changed >= 5 { return true }
                    break
                }
            }
        }
        return false
    }

    // A healthy idle stream has no new image, so count it as a quiet check.
    mutating func check(_ pixels: [UInt32]?) -> Bool {
        guard let current = pixels ?? previous else { return false }
        defer { previous = current }
        guard let previous, let baseline else { baseline = current; return false }
        if differs(previous, current) {
            moving += 1
            quiet = 0
            if moving >= 4 { continuous = true }
            return false
        }
        guard moving > 0 else { return false }
        quiet += 1
        guard quiet >= 3 else { return false }
        let notify = !continuous && differs(baseline, current)
        self.baseline = current
        moving = 0
        continuous = false
        return notify
    }
}
