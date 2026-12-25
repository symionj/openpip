import AppKit
import ScreenCaptureKit
import AVFoundation
MainActor.assumeIsolated {
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
let pid = Int32(CommandLine.arguments[1])!
guard let browser = NSRunningApplication(processIdentifier:pid) else {exit(2)}
for _ in 0..<50 {
 if browser.isActive && !BrowserTab.windows(pid).isEmpty {break}
 try await Task.sleep(for:.milliseconds(100))
}
try await Task.sleep(for:.milliseconds(700))
print("test active", browser.isActive, BrowserTab.windows(pid))
do {
let tab = try await BrowserTab.detach(browser)
print("detached",tab.window,BrowserTab.windows(pid))
let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
guard let w = content.windows.first(where:{$0.windowID == tab.window}) else {exit(5)}
print("fixture",w.title ?? "missing")
let panel = Preview(screen:NSScreen.main!,selection:CGRect(x:20,y:20,width:320,height:200),onClose:{},onPause:{_ in},onReselect:{})
panel.setCrop(CGRect(x:0.4,y:0.45,width:0.2,height:0.2))
panel.show()
let feed = Feed(panel.video) {print($0)}
try await feed.start(SCContentFilter(desktopIndependentWindow:w),area:nil)
try await Task.sleep(for:.milliseconds(450))
tab.returnToPreviousWindow()
feed.refresh()
let own = try await SCShareableContent.currentProcess
guard let sw = own.windows.first(where:{Int($0.windowID) == NSApp.windows.first(where:{$0.title == "Live Preview"})?.windowNumber}) else {exit(6)}
let conf = SCStreamConfiguration()
conf.ignoreShadowsSingleWindow = true
conf.width = 160;conf.height = 100
var colors = Set<String>()
for index in 0..<12 {
    try await Task.sleep(for:.milliseconds(260))
    if index == 5 {feed.refresh(force:true)}
    let img = try await SCScreenshotManager.captureImage(contentFilter:SCContentFilter(desktopIndependentWindow:sw),configuration:conf)
    let color = NSBitmapImageRep(cgImage:img).colorAt(x:80,y:50)!.usingColorSpace(.sRGB)!
    print(index,color,panel.video.sampleBufferRenderer.status.rawValue)
    if color.redComponent > 0.8 && color.greenComponent < 0.65 { colors.insert("red") }
    if color.greenComponent > 0.8 && color.redComponent < 0.75 { colors.insert("green") }
}
print("background updates",colors)
feed.stop()
guard colors.count == 2 else {exit(7)}
try await Task.sleep(for:.milliseconds(400))
print("restored", BrowserTab.windows(pid))
exit(BrowserTab.windows(pid).first == tab.window ? 4:0)
} catch {print(error);exit(3)}
}
app.run()
}
