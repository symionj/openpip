import AppKit
import ScreenCaptureKit
import AVFoundation
class Receiver:NSView {
    var clicks = 0
    var scrolls = 0
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func mouseDown(with e:NSEvent) {print("click",e.locationInWindow); clicks += 1}
    override func scrollWheel(with e:NSEvent) {print("wheel",e.locationInWindow);scrolls += 1}
}
MainActor.assumeIsolated {
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
guard let s = NSScreen.main else {exit(1)}
let original = CGRect(x:200,y:200,width:300,height:150)
for a in [0.0,0.5,1.0] { for b in [0.0,0.5,1.0] where a != 0.5 || b != 0.5 {
let mouse = CGPoint(x:200+300*a,y:200+150*b)
let resized = Stretch(original,mouse)!.resized(CGPoint(x:mouse.x+200*(a-0.5),y:mouse.y+100*(b-0.5)),minWidth:100,screen:CGRect(x:0,y:0,width:800,height:600))
precondition(resized.width == 400 && resized.height == 200)
}}
print("8 resize tests passed")
let p = Picker()
var canceled = false
p.start {screen,_ in canceled = screen == nil }
p.cancel()
precondition(canceled)
precondition(NSImage(systemSymbolName:"pip",accessibilityDescription:nil) != nil)
let win = NSWindow(contentRect:CGRect(x:120,y:160,width:320,height:200), styleMask:[.borderless], backing:.buffered,defer:false)
win.backgroundColor = .systemTeal
let corner = Receiver(frame:CGRect(x:0,y:100,width:160,height:100))
corner.wantsLayer = true
corner.layer?.backgroundColor = NSColor.red.cgColor
win.contentView!.addSubview(corner)
win.orderFrontRegardless()
let box = CGRect(x:120,y:260,width:160,height:100)
let local = Region.topLeft(box,in:win.frame)
precondition(local.origin == .zero)
let crop = Region.crop(local,in:CGRect(origin:.zero,size:win.frame.size))
let panel = Preview(screen:s,selection:box,onClose:{},onReselect:{})
panel.setCrop(crop)
let sourceBefore = win.frame
let screensBefore = NSScreen.screens.map { $0.frame }
let previewWindow = NSApp.windows.first { $0.title == "Live Preview" }!
let frameBefore = previewWindow.frame
panel.show()
precondition(previewWindow.frame == frameBefore)
try? await Task.sleep(for:.milliseconds(350))
print("Layout",panel.video.frame,crop)
precondition(panel.video.frame.maxY == panel.video.superlayer!.bounds.maxY)
print("trust", AXIsProcessTrusted(),CGPreflightPostEventAccess())
_ = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.scrollWheel]) { e in print("monitor",e.windowNumber,e.locationInWindow);return e }
let fixture = WindowTarget(id:UInt32(win.windowNumber),pid:getpid())
if let f = fixture.frame() {
let point = WindowTarget.mapped(CGPoint(x:160,y:100),video:panel.video.frame,window:f)!
print(f,point)
fixture.click(at:point,count:1)
fixture.send(CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:12,wheel2:0,wheel3:0)!,at:point)
try await Task.sleep(for:.milliseconds(300))
print("received",corner.clicks,corner.scrolls)
}
let feed = Feed(panel.video) { print("failure",$0) }
do {
let content = try await SCShareableContent.currentProcess
guard let w = content.windows.first(where: { Int($0.windowID) == win.windowNumber }) else {print("own window unavailable");exit(2)}
try await feed.start(SCContentFilter(desktopIndependentWindow:w),area:nil)
try await Task.sleep(for:.milliseconds(700))
feed.pause(true)
corner.layer?.backgroundColor = NSColor(srgbRed:0,green:1,blue:0,alpha:1).cgColor
try await Task.sleep(for:.milliseconds(700))
print("rendering",panel.video.isReadyForDisplay, panel.video.sampleBufferRenderer.status.rawValue)
let after = try await SCShareableContent.currentProcess
let pv = NSApp.windows.first { $0.title == "Live Preview" }!
let sw = after.windows.first { Int($0.windowID) == pv.windowNumber }!
let conf = SCStreamConfiguration()
conf.ignoreShadowsSingleWindow = true
conf.width = 320
conf.height = 200
func checkColor() async throws -> NSColor {
let pic = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: sw), configuration:conf)
try NSBitmapImageRep(cgImage:pic).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"test/preview.png"))
let color = NSBitmapImageRep(cgImage:pic).colorAt(x:160,y:100)!.usingColorSpace(.sRGB)!
return color
}
let frozen = try await checkColor()
print("paused",frozen)
precondition(frozen.redComponent > frozen.greenComponent)
feed.pause(false)
try await Task.sleep(for:.milliseconds(300))
let color = try await checkColor()
print("resumed",color)
precondition(color.greenComponent > 0.8 && color.greenComponent > color.redComponent + 0.2)
feed.stop()
let rendered = panel.video.isReadyForDisplay
panel.dismiss()
precondition(previewWindow.frame == frameBefore)
try await Task.sleep(for:.milliseconds(220))
precondition(!previewWindow.isVisible && win.frame == sourceBefore)
precondition(NSScreen.screens.map { $0.frame } == screensBefore)
print("PASS: stable preview, source and screen layout")
exit(rendered ? 0 : 3)
} catch {print(error);exit(4)}
}
app.run()
}
