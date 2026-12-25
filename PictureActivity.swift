import AVFoundation

// Compare rendered pictures on request without saving frames. Static content is still interactive.
enum PictureActivity {
    static func sample(_ buffer: CVPixelBuffer, video: CGRect, viewport: CGSize) -> UInt64? {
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
        var value: UInt64 = 1
        for row in 0..<36 {
            let v = viewport.height * (CGFloat(row) + 0.5) / 36
            let y = max(0, min(h - 1, Int(CGFloat(h) * (video.maxY - v) / video.height)))
            let pixels = base.advanced(by: y * stride)
            for column in 0..<64 {
                let u = viewport.width * (CGFloat(column) + 0.5) / 64
                let x = max(0, min(w - 1, Int(CGFloat(w) * (u - video.minX) / video.width)))
                let pixel: UInt64
                if planar {
                    let luma = pixels.load(fromByteOffset: x, as: UInt8.self)
                    let uv = chroma?.loadUnaligned(fromByteOffset: (y/2) * chromaStride + (x/2)*2, as: UInt16.self) ?? 0
                    pixel = UInt64(luma) | (UInt64(uv) << 8)
                } else {
                    pixel = UInt64(pixels.loadUnaligned(fromByteOffset: x*4, as: UInt32.self))
                }
                value = (value &* 16777619) ^ pixel
            }
        }
        return value
    }
}
