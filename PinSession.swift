import AppKit
import ScreenCaptureKit

/// One source and its preview. Reconnect only to the window the user selected.
@MainActor
final class PinSession {
    let id: UUID
    let panel: Preview
    let target: WindowTarget
    let name: String
    private let filter: SCContentFilter
    private(set) var feed: Feed?
    private var connecting = false
    private var startError: Error?
    private var retry: Task<Void, Never>?
    private var lastRetry: TimeInterval?
    private var closed = false
    var keepLive: () -> Bool = { true }
    var onUserStop: (() -> Void)?

    private func streamCode(_ error: Error) -> SCStreamError.Code? {
        let failure = error as NSError
        guard failure.domain == SCStreamError.errorDomain else { return nil }
        return SCStreamError.Code(rawValue: failure.code)
    }

    init(id: UUID = UUID(), panel: Preview, target: WindowTarget, name: String, filter: SCContentFilter) {
        self.id = id
        self.panel = panel
        self.target = target
        self.name = name
        self.filter = filter
        panel.setTarget(target)
        panel.watch { [weak self] in self?.feed?.acceptsInput == true }
        panel.onReturn = { [weak self] in self?.feed?.refresh(force: true) }
        panel.onMissing = { [weak self] in
            guard let self, !self.closed, !self.connecting else { return }
            self.feed?.stop()
            self.feed = nil
            self.showRetry()
        }
    }

    func connect() async throws {
        guard !closed, !connecting, feed == nil else { throw CancellationError() }
        guard target.frame() != nil else { throw CaptureError.window }
        connecting = true
        startError = nil
        defer { connecting = false }
        let next = Feed(panel) { [weak self] in self?.interrupted($0) }
        next.keepLive = { [weak self] in self?.keepLive() == true }
        feed = next
        do {
            try await next.start(filter, area: nil)
            // A successful start can still leave an empty renderer. Only commit
            // a replacement after this stream has delivered a usable picture.
            for _ in 0..<100 {
                try Task.checkCancellation()
                guard !closed else { throw CancellationError() }
                if let startError { throw startError }
                if next.receivingFrames && panel.video.isReadyForDisplay && target.frame() != nil {
                    panel.interrupt(nil)
                    return
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw CaptureError.noPicture
        } catch {
            next.stop()
            feed = nil
            if !closed, let code = streamCode(startError ?? error), code == .userStopped || code == .userDeclined {
                close()
                onUserStop?()
                if code == .userStopped { throw CancellationError() }
            }
            throw error
        }
    }

    func refresh(force: Bool = false) {
        if let feed { feed.refresh(force: force) }
        else if force { reconnect() }
    }

    func interrupted(_ error: Error) {
        guard !closed, feed != nil else { return }
        if connecting { startError = error; return }
        feed?.stop()
        feed = nil
        let code = streamCode(error)
        if code == .userStopped || code == .userDeclined {
            close()
            onUserStop?()
            return
        }
        // Only retry transient errors, never a stop from macOS or the user.
        let now = ProcessInfo.processInfo.systemUptime
        if (code == .internalError || code == .failedApplicationConnectionInterrupted ||
            code == .failedApplicationConnectionInvalid),
           now - (lastRetry ?? -.infinity) >= 10, target.frame() != nil {
            lastRetry = now
            reconnect()
        } else {
            showRetry()
        }
    }

    private func showRetry() {
        if target.frame() == nil {
            panel.setTarget(nil)
            panel.interrupt("Closed · Reselect") { [weak self] in self?.panel.reselect() }
        } else {
            panel.interrupt("Stopped · Retry") { [weak self] in self?.reconnect() }
        }
    }

    private func reconnect() {
        guard !closed, retry == nil, feed == nil else { return }
        guard target.frame() != nil else { showRetry(); return }
        panel.interrupt("Reconnecting…")
        retry = Task { [weak self] in
            guard let self else { return }
            defer { retry = nil }
            do {
                try await Task.sleep(for: .milliseconds(350))
                try await connect()
            } catch {
                if !closed && !Task.isCancelled { showRetry() }
            }
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        retry?.cancel()
        feed?.stop()
        feed = nil
        panel.dismiss()
    }
}
