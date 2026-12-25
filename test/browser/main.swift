import AppKit
import ScreenCaptureKit
import AVFoundation
MainActor.assumeIsolated {
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
let pid = Int32(CommandLine.arguments[1])!
guard let browser = NSRunningApplication(processIdentifier:pid) else {exit(2)}
_ = browser.activate(options:[])
for _ in 0..<100 {
 if browser.isActive && !BrowserTab.windows(pid).isEmpty {break}
 try await Task.sleep(for:.milliseconds(100))
}
try await Task.sleep(for:.milliseconds(700))
print("test active", browser.isActive, BrowserTab.windows(pid))
do {
let tab = try await BrowserTab.detach(browser)
print("detached",tab.window,BrowserTab.windows(pid))
let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:false)
guard let w = content.windows.first(where:{$0.windowID == tab.window}) else {exit(5)}
print("fixture",w.title ?? "missing")
let panel = Preview(screen:NSScreen.main!,selection:CGRect(x:20,y:20,width:320,height:200),onClose:{},onReselect:{})
panel.setCrop(CGRect(x:0.4,y:0.45,width:0.2,height:0.2))
let pin = PinSession(panel:panel, target:WindowTarget(id:w.windowID,pid:pid), name:"Tab",
                     filter:SCContentFilter(desktopIndependentWindow:w))
try await pin.connect()
panel.show()
try await Task.sleep(for:.milliseconds(450))
tab.returnToPreviousWindow()
pin.refresh()
let context = CIContext()
var colors = Set<String>()
for index in 0..<30 {
    if index >= 12 && colors.count == 2 {break}
    try await Task.sleep(for:.milliseconds(260))
    if index == 5 {pin.refresh(force:true)}
    guard let buffer = panel.video.sampleBufferRenderer.displayedPixelBuffer() else {continue}
    let image = CIImage(cvPixelBuffer:buffer)
    guard let img = context.createCGImage(image,from:CGRect(x:image.extent.midX,y:image.extent.midY,width:1,height:1)) else {continue}
    let color = NSBitmapImageRep(cgImage:img).colorAt(x:0,y:0)!.usingColorSpace(.sRGB)!
    print(index,color,panel.video.sampleBufferRenderer.status.rawValue)
    if color.redComponent > 0.8 && color.greenComponent < 0.65 { colors.insert("red") }
    if color.greenComponent > 0.8 && color.redComponent < 0.75 { colors.insert("green") }
}
print("background updates",colors)
pin.close()
guard colors.count == 2 else {exit(7)}
try await Task.sleep(for:.milliseconds(400))
print("restored", BrowserTab.windows(pid))
exit(BrowserTab.windows(pid).first == tab.window ? 4:0)
} catch {print(error);exit(3)}
}
app.run()
}
