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

// A valid idle stream can go quiet. The existing three-second snapshot
// check confirms the same window without requiring motion inside the crop.
struct CaptureHealth {
    private var confirmed: TimeInterval?
    private var blocked = false

    mutating func update(_ status: SCFrameStatus, at now: TimeInterval) {
        switch status {
        case .complete:
            confirmed = now
            blocked = false
        case .idle:
            if !blocked && confirmed != nil { confirmed = now }
        case .blank, .suspended, .stopped:
            confirmed = nil
            blocked = true
        default: break
        }
    }

    mutating func snapshot(at now: TimeInterval) {
        if !blocked && confirmed != nil { confirmed = now }
    }

    func usable(at now: TimeInterval) -> Bool {
        guard let confirmed else { return false }
        return now - confirmed < 7
    }
}

// Frame state is isolated on queue. Stream and activity lifecycle use the main actor.
final class Feed: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let renderer: AVSampleBufferVideoRenderer
    @MainActor private weak var preview: Preview?
    // Keep only the newest incoming image until the next watch check.
    // A minimized panel may have no displayed image to read back.
    private var watchImage: CVPixelBuffer?
    private var sampling = true
    private let selection: CGSize
    private let crop: CGRect
    private var lastCapture: CapturedWindow?
    private let failure: (Error) -> Void
    private let queue = DispatchQueue(label: "openpip.frames", qos: .userInteractive)
    private var latest: (sample: CMSampleBuffer, snapshot: Bool)?
    private var stream: SCStream?
    private var filter: SCContentFilter?
    private var activity: NSObjectProtocol?
    private var refreshTask: Task<Void,Never>?
    private var lastFrame = 0.0
    private var configuration: SCStreamConfiguration?
    private var recovery: Task<Void,Never>?
    private let clockLock = NSLock()
    private var lastUpdate = 0.0
    private var health = CaptureHealth()
    var acceptsInput: Bool {
        clockLock.withLock { health.usable(at: ProcessInfo.processInfo.systemUptime) }
    }
    var receivingFrames: Bool {
        clockLock.withLock { lastUpdate > 0 && ProcessInfo.processInfo.systemUptime - lastUpdate < 1.5 }
    }
    // When an app becomes inactive the stream can go idle. Ask for a fresh
    // sample from the exact same filter, never from the desktop underneath.
    @MainActor var keepLive: () -> Bool = { true }
    @MainActor private var recovering = false
    @MainActor private func recoverFrame(minimumIdle: Double = 1.5) async {
        guard let stream, let filter, let configuration, !recovering else { return }
        let idle = clockLock.withLock { ProcessInfo.processInfo.systemUptime - lastUpdate }
        guard idle >= minimumIdle else { return }
        recovering = true
        defer { recovering = false }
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
            self.display(sample, snapshot: true)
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
        selection = preview.selectionSize
        crop = preview.selectedCrop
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
        // Chrome can attach its full-screen toolbar above the target window.
        // Keep the image within the same bounds used to deliver pointer events.
        if area == nil { config.includeChildWindows = false }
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
        activity = ProcessInfo.processInfo.beginActivity(options:[.userInitiatedAllowingIdleSystemSleep],reason:"Rendering a live openpip preview")
        try await session.startCapture()
        guard stream != nil else {try? await session.stopCapture();return}
        configuration = config
        recovery = Task { [weak self] in
            // Use the same window for every app, including native Mac apps.
            // Let regular frames win. Only poll quickly during user input.
            var lastCheck = ProcessInfo.processInfo.systemUptime
            var lastWatch = lastCheck
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastWatch >= 0.4 {
                    lastWatch = now
                    self.checkChanges()
                }
                let fast = self.preview?.recentlyInteracted == true
                let away = self.preview?.sourceAway == true
                let live = (fast || away) && self.keepLive()
                let interval = live ? (fast ? 0.09 : 0.5) : 3.0
                guard now - lastCheck >= interval else { continue }
                lastCheck = now
                await self.recoverFrame(minimumIdle: live ? (fast ? 0.065 : 0.35) : 1.5)
            }
        }
    }
    @MainActor func setWatching(_ enabled: Bool) {
        queue.async { [weak self] in
            self?.sampling = enabled
            self?.watchImage = nil
        }
        if enabled { refresh(force: true) }
    }

    @MainActor private func checkChanges() {
        guard let preview else { return }
        let enabled = preview.watching
        queue.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.sampling = enabled
            let image = self.watchImage
            self.watchImage = nil
            guard enabled else { return }
            let layout = PreviewLayout(bounds: CGRect(origin: .zero, size: self.selection),
                                       selection: self.selection, crop: self.crop, capture: self.lastCapture)
            let pixels = image.flatMap {
                PictureActivity.pixels($0, video: layout.video, viewport: layout.viewport.size)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.stream != nil, self.acceptsInput else { return }
                self.preview?.observe(pixels)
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
        queue.sync { stopped = true; latest = nil; watchImage = nil }
        clockLock.withLock { lastUpdate = 0; health = CaptureHealth() }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let id = ObjectIdentifier(stream)
        DispatchQueue.main.async { [weak self] in
            guard let self, let active = self.stream, ObjectIdentifier(active) == id else { return }
            self.failure(error)
        }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !stopped, sample.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary:false) as? [[SCStreamFrameInfo:Any]])?.first,
              let raw = info[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard status == .complete else {
            if status == .blank || status == .suspended || status == .stopped { latest = nil; watchImage = nil }
            clockLock.withLock { health.update(status, at: now) }
            return
        }
        guard sample.imageBuffer != nil else { return }
        lastFrame = now
        display(sample, snapshot: false)
    }
    private func display(_ sample: CMSampleBuffer, snapshot: Bool) {
        if sampling { watchImage = sample.imageBuffer }
        if renderer.requiresFlushToResumeDecoding || renderer.status == .failed { renderer.flush() }
        guard renderer.isReadyForMoreMediaData else {
            latest = (sample, snapshot)
            if !retryPending {
                retryPending = true
                queue.asyncAfter(deadline:.now()+0.08) { [weak self] in
                    guard let self else {return}
                    self.retryPending = false
                    guard !self.stopped, let pending = self.latest else {return}
                    if !self.renderer.isReadyForMoreMediaData { self.renderer.flush() }
                    self.display(pending.sample, snapshot: pending.snapshot)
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
        clockLock.withLock {
            if snapshot { health.snapshot(at: ProcessInfo.processInfo.systemUptime) }
            else {
                lastUpdate = lastFrame
                health.update(.complete, at: lastFrame)
            }
        }
    }
}
