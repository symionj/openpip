import AppKit
class Receiver:NSView {
 override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
 override func mouseDown(with e:NSEvent) {print("click",e.locationInWindow)}
 override func scrollWheel(with e:NSEvent) {print("wheel",e.locationInWindow,e.scrollingDeltaY)}
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let win = NSWindow(contentRect:CGRect(x:120,y:160,width:320,height:200),styleMask:[.borderless],backing:.buffered,defer:false)
win.contentView = Receiver(frame:CGRect(x:0,y:0,width:320,height:200))
win.backgroundColor = .systemBlue
win.orderFrontRegardless()
_ = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.scrollWheel]) { e in print("monitor",e.windowNumber,e.locationInWindow,e.cgEvent!.location);return e }
try String(win.windowNumber).write(toFile:"test/receiver/id",atomically:true,encoding:.utf8)
DispatchQueue.main.asyncAfter(deadline:.now()+1.6){exit(0)}
app.run()
