import AppKit
import ScreenCaptureKit
import AVFoundation

struct Region {
    let screen: NSScreen
    let box: CGRect
    let fixed: Bool

    static func topLeft(_ box: CGRect, in frame: CGRect) -> CGRect {
        CGRect(x: box.minX - frame.minX, y: frame.maxY - box.maxY, width: box.width, height: box.height)
    }
    static func crop(_ box: CGRect, in window: CGRect) -> CGRect {
        CGRect(x: (box.minX-window.minX)/window.width, y: (box.minY-window.minY)/window.height,
               width: box.width/window.width, height: box.height/window.height)
    }
    func source(_ content: SCShareableContent) throws -> (SCContentFilter, CGRect, CGRect?, String, WindowTarget?) {
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw CaptureError.display }
        let local = Self.topLeft(box, in: screen.frame)
        let global = local.offsetBy(dx: display.frame.minX, dy: display.frame.minY)
        let own = ProcessInfo.processInfo.processIdentifier
        if !fixed, let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements], kCGNullWindowID) as? [[String:Any]] {
            for item in list {
                guard item[kCGWindowOwnerPID as String] as? Int32 != own,
                      item[kCGWindowLayer as String] as? Int == 0,
                      let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                      let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                      frame.intersects(global) else { continue }
                if frame.contains(global),
                   let window = content.windows.first(where: { $0.windowID == item[kCGWindowNumber as String] as? UInt32 }) {
                    // Use the same WindowServer bounds as mouse input. SCWindow's
                    // frame can include a small alignment inset at either edge.
                    return (SCContentFilter(desktopIndependentWindow: window), Self.crop(global, in: frame), nil,
                            window.owningApplication?.applicationName ?? "Window", window.owningApplication.map { WindowTarget(id: window.windowID, pid: $0.processID) })
                }
                break
            }
        }
        let excluded = content.applications.filter { $0.processID == own }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        return (filter, CGRect(x:0,y:0,width:1,height:1), local, "Screen area", nil)
    }
}

extension CapturedWindow {
    static func read(_ sample: CMSampleBuffer) -> CapturedWindow? {
        guard let image = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.contentRect] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: raw as CFDictionary),
              !rect.isEmpty, let scale = info[.scaleFactor] as? CGFloat, scale > 0 else { return nil }
        // contentRect is in display points. The buffer dimensions are in pixels.
        let normalized = rect.applying(CGAffineTransform(
            scaleX: scale / CGFloat(CVPixelBufferGetWidth(image)),
            y: scale / CGFloat(CVPixelBufferGetHeight(image))
        )).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !normalized.isEmpty else { return nil }
        let size: CGSize
        if let bounds = info[.screenRect] as? NSDictionary,
           let screen = CGRect(dictionaryRepresentation: bounds as CFDictionary), !screen.isEmpty {
            size = screen.size
        } else if let factor = info[.contentScale] as? CGFloat, factor > 0 {
            size = CGSize(width: rect.width / factor, height: rect.height / factor)
        } else { return nil }
        return CapturedWindow(content: normalized, size: size)
    }
}

enum CaptureError: LocalizedError {
    case display, window, noPicture
    var errorDescription: String? {
        switch self {
        case .display: return "That display is no longer available. Select an area again."
        case .window: return "Draw the box inside one open window."
        case .noPicture: return "No picture arrived. Keep the window open and try again."
        }
    }
}

// Frame state is isolated on queue. Stream and activity lifecycle use the main actor.
final class Feed: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let renderer: AVSampleBufferVideoRenderer
    @MainActor private weak var preview: Preview?
    private var lastCapture: CapturedWindow?
    private let failure: (Error) -> Void
    private let queue = DispatchQueue(label: "Pinlight.frames", qos: .userInteractive)
    private var latest: CMSampleBuffer?
    private var stream: SCStream?
    private var filter: SCContentFilter?
    private var activity: NSObjectProtocol?
    private var refreshTask: Task<Void,Never>?
    private var lastFrame = 0.0
    private var configuration: SCStreamConfiguration?
    private var recovery: Task<Void,Never>?
    private let clockLock = NSLock()
    private var lastUpdate = 0.0
    var receivingFrames: Bool {
        clockLock.withLock { lastUpdate > 0 && ProcessInfo.processInfo.systemUptime - lastUpdate < 1.5 }
    }
    // When an app becomes inactive the stream can go idle. Ask for a fresh
    // sample from the exact same filter, never from the desktop underneath.
    @MainActor private func recoverFrame() async {
        guard let stream, let filter, let configuration, !receivingFrames else { return }
        let started = ProcessInfo.processInfo.systemUptime
        guard let sample = try? await SCScreenshotManager.captureSampleBuffer(contentFilter:filter,configuration:configuration),
              sample.isValid, sample.imageBuffer != nil, self.stream === stream, !Task.isCancelled else {return}
        // A Space transition may yield a blank or suspended sample. Keep the
        // last valid image on screen while waiting for the window to resume.
        if let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]])?.first,
           let status = info[.status] as? Int, status != SCFrameStatus.complete.rawValue { return }
        queue.sync {
            guard !self.stopped, self.lastFrame < started else {return}
            self.display(sample)
        }
    }
    private var retryPending = false
    private var stopped = false

    @MainActor func refresh(force: Bool = false) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            if !force { try? await Task.sleep(for:.milliseconds(700)) }
            guard !Task.isCancelled, let self, let stream, let filter else {return}
            let stale = await withCheckedContinuation { reply in
                self.queue.async {
                    let stale = ProcessInfo.processInfo.systemUptime - self.lastFrame > 0.6
                    reply.resume(returning: stale || force)
                }
            }
            guard stale, !Task.isCancelled, self.stream === stream else {return}
            // Refresh the same source, even when a new window covers the original.
            try? await stream.updateContentFilter(filter)
            try? await Task.sleep(for:.milliseconds(300))
            if !Task.isCancelled { await self.recoverFrame() }
        }
    }
    @MainActor init(_ preview: Preview, failure: @escaping (Error) -> Void) {
        renderer = preview.video.sampleBufferRenderer
        self.preview = preview
        self.failure = failure
    }
    @MainActor func start(_ filter: SCContentFilter, area: CGRect?) async throws {
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.capturesAudio = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 6
        config.ignoreShadowsSingleWindow = true
        config.ignoreGlobalClipSingleWindow = true
        config.scalesToFit = true
        if let area { config.sourceRect = area }
        // A window that's still opening can report an empty filter rect.
        // Use the same bounds as the pointer instead of starting a 2x2 stream.
        let size = area?.size ?? preview?.sourceSize ?? filter.contentRect.size
        guard size.width > 0, size.height > 0 else { throw CaptureError.display }
        let scale = min(CGFloat(filter.pointPixelScale), 4096/max(1,size.width,size.height))
        config.width = max(2, Int((size.width*scale/2).rounded())*2)
        config.height = max(2, Int((size.height*scale/2).rounded())*2)
        let session = SCStream(filter: filter, configuration: config, delegate: self)
        try session.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        stream = session
        self.filter = filter
        activity = ProcessInfo.processInfo.beginActivity(options:[.userInitiatedAllowingIdleSystemSleep],reason:"Rendering a live Pinlight preview")
        try await session.startCapture()
        guard stream != nil else {try? await session.stopCapture();return}
        configuration = config
        recovery = Task { [weak self] in
            while !Task.isCancelled && self != nil {
                try? await Task.sleep(for:.seconds(3))
                guard !Task.isCancelled else {return}
                await self?.recoverFrame()
            }
        }
    }
    @MainActor func stop() {
        let previous = stream
        stream = nil
        previous?.stopCapture(completionHandler: nil)
        filter = nil
        configuration = nil
        recovery?.cancel()
        refreshTask?.cancel()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        queue.sync { stopped = true; latest = nil }
        clockLock.withLock { lastUpdate = 0 }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let id = ObjectIdentifier(stream)
        DispatchQueue.main.async { [weak self] in
            guard let self, let active = self.stream, ObjectIdentifier(active) == id else { return }
            self.failure(error)
        }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !stopped, sample.isValid, sample.imageBuffer != nil,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary:false) as? [[SCStreamFrameInfo:Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue else { return }
        lastFrame = ProcessInfo.processInfo.systemUptime
        display(sample)
    }
    private func display(_ sample: CMSampleBuffer) {
        if renderer.requiresFlushToResumeDecoding || renderer.status == .failed { renderer.flush() }
        guard renderer.isReadyForMoreMediaData else {
            latest = sample
            if !retryPending {
                retryPending = true
                queue.asyncAfter(deadline:.now()+0.08) { [weak self] in
                    guard let self else {return}
                    self.retryPending = false
                    guard !self.stopped, let pending = self.latest else {return}
                    if !self.renderer.isReadyForMoreMediaData { self.renderer.flush() }
                    self.display(pending)
                }
            }
            return
        }
        latest = nil
        if let capture = CapturedWindow.read(sample), capture != lastCapture {
            lastCapture = capture
            DispatchQueue.main.async { [weak self] in
                guard let self, self.stream != nil else { return }
                self.preview?.setCapture(capture)
            }
        }
        if let entry = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary:true) as? [NSMutableDictionary])?.first {
            entry[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        renderer.enqueue(sample)
        // A recovery screenshot or a repeated queued frame must not extend
        // the live stream's freshness beyond the last real delivery.
        clockLock.withLock { lastUpdate = lastFrame }
    }
}
