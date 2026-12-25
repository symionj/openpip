import AppKit
let app=NSApplication.shared
app.setActivationPolicy(.regular)
Task { @MainActor in
let pid = Int32(CommandLine.arguments[1])!
func info()->[String:Any]? {
(CGWindowListCopyWindowInfo(.optionAll,0) as? [[String:Any]])?.first(where: { $0["kCGWindowOwnerPID"] as? Int32 == pid && $0["kCGWindowLayer"] as? Int == 0 && ["Ready","Clicked","a"].contains($0["kCGWindowName"] as? String ?? "") })
}
func output(){print(info()?["kCGWindowName"] ?? "?", NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)}
for _ in 0..<40 {if info()?["kCGWindowName"] as? String == "Ready" {break};try? await Task.sleep(for:.milliseconds(100))}
guard let id = info()?["kCGWindowNumber"] as? UInt32 else {exit(1)}
let target = WindowTarget(id:id,pid:pid)
let f = target.frame()!
let cover = NSWindow(contentRect:CGRect(x:f.minX,y:CGDisplayBounds(CGMainDisplayID()).height-f.maxY,width:f.width,height:f.height),styleMask:[.titled],backing:.buffered,defer:false)
cover.title="Pinlight • Testing a covered text field"
cover.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps:true)
func wait(_ sec:Double) async {try? await Task.sleep(for:.seconds(sec))}
await wait(0.45)
output()
do {
let preview = Preview(screen:NSScreen.main!,selection:CGRect(x:0,y:0,width:320,height:200),onClose:{},onReselect:{})
preview.setTarget(target)
preview.show()
await wait(0.35)
let panel = app.windows.first(where:{$0.title == "Live Preview"})!
let canvas = panel.contentView!
let point = CGPoint(x:canvas.bounds.midX,y:canvas.bounds.midY)
let e = NSEvent.mouseEvent(with:.leftMouseDown,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
panel.sendEvent(e)
await wait(0.35)
output()
print("focus",panel.canBecomeKey,app.isActive,panel.isVisible,app.keyWindow?.title ?? "none",target.focused(),panel.isKeyWindow,panel.firstResponder === canvas)
for down in [true,false] {
let key=NSEvent.keyEvent(with:down ? .keyDown:.keyUp,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,context:nil,characters:"a",charactersIgnoringModifiers:"a",isARepeat:false,keyCode:0)!
panel.sendEvent(key)
}
await wait(0.3)
output()
guard info()?["kCGWindowName"] as? String == "a" else {exit(2)}
cover.makeKeyAndOrderFront(nil)
await wait(0.12)
guard !panel.isKeyWindow else {exit(3)}
let next = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:cover.windowNumber,context:nil,characters:"b",charactersIgnoringModifiers:"b",isARepeat:false,keyCode:11)!
cover.sendEvent(next)
await wait(0.25)
guard info()?["kCGWindowName"] as? String == "a" else {exit(4)}
print("PASS: click, typing and focus release")
}
exit(0)
}
app.run()
