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
                   let window = content.windows.first(where: { $0.windowID == item[kCGWindowNumber as String] as? UInt32 }),
                   window.frame.contains(global) {
                    return (SCContentFilter(desktopIndependentWindow: window), Self.crop(global, in: window.frame), nil,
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

enum CaptureError: LocalizedError {
    case display
    var errorDescription: String? { "That display is no longer available. Select an area again." }
}

// Frame state is isolated on queue. Stream and activity lifecycle use the main actor.
final class Feed: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let renderer: AVSampleBufferVideoRenderer
    private let failure: (Error) -> Void
    private let queue = DispatchQueue(label: "Pinlight.frames", qos: .userInteractive)
    private var paused = false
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
        clockLock.withLock { ProcessInfo.processInfo.systemUptime - lastUpdate < 1.5 }
    }
    // When an app becomes inactive the stream can go idle. Ask for a fresh
    // sample from the exact same filter, never from the desktop underneath.
    @MainActor private func recoverFrame() async {
        guard let stream, let filter, let configuration, !receivingFrames else { return }
        let started = ProcessInfo.processInfo.systemUptime
        guard let sample = try? await SCScreenshotManager.captureSampleBuffer(contentFilter:filter,configuration:configuration),
              sample.isValid, sample.imageBuffer != nil, self.stream === stream, !Task.isCancelled else {return}
        queue.sync {
            guard !self.stopped, !self.paused, self.lastFrame < started else {return}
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
    init(_ video: AVSampleBufferDisplayLayer, failure: @escaping (Error) -> Void) {
        renderer = video.sampleBufferRenderer
        self.failure = failure
    }
    func pause(_ value: Bool) {
        queue.async {
            self.paused = value
            if !value, let frame = self.latest {
                self.latest = nil
                self.display(frame)
            }
        }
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
        let size = area?.size ?? filter.contentRect.size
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
        if let stream { stream.stopCapture(completionHandler: nil) }
        stream = nil
        filter = nil
        configuration = nil
        recovery?.cancel()
        refreshTask?.cancel()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        queue.async { self.stopped = true; self.latest = nil }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.failure(error) }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !stopped, sample.isValid, sample.imageBuffer != nil,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary:false) as? [[SCStreamFrameInfo:Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue else { return }
        lastFrame = ProcessInfo.processInfo.systemUptime
        clockLock.withLock { lastUpdate = lastFrame }
        if paused { latest = sample; return }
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
                    guard !self.stopped, !self.paused, let pending = self.latest else {return}
                    if !self.renderer.isReadyForMoreMediaData { self.renderer.flush() }
                    self.display(pending)
                }
            }
            return
        }
        latest = nil

        if let entry = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary:true) as? [NSMutableDictionary])?.first {
            entry[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        renderer.enqueue(sample)
    }
}
