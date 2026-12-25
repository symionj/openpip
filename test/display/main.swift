import AppKit
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
let pid=Int32(CommandLine.arguments[1])!
guard let info=(CGWindowListCopyWindowInfo(.optionAll,0) as? [[String:Any]])?.first(where:{ $0["kCGWindowOwnerPID"] as? Int32 == pid && $0["kCGWindowName"] as? String == "Ready" }),let id=info["kCGWindowNumber"] as? UInt32 else {exit(2)}
let t=WindowTarget(id:id,pid:pid)
let before = t.frame()
let layout = NSScreen.screens.map{$0.frame}
var clicked = false
guard let stage=WindowStage(t) else {exit(3)}
let success=await stage.start()
print("stage",success,t.frame() as Any,t.onDesktop,CGDisplayBounds(CGMainDisplayID()))
if success,let f=t.frame(){
 t.click(at:CGPoint(x:f.midX,y:f.midY),count:1)
 try? await Task.sleep(for:.milliseconds(400))
 clicked = (CGWindowListCopyWindowInfo(.optionIncludingWindow,id) as? [[String:Any]])?.first?["kCGWindowName"] as? String == "Clicked"
}
await stage.restore()
print("restored",t.frame() as Any,NSScreen.screens.map{$0.frame})
guard success, clicked, before == t.frame(), layout == NSScreen.screens.map({$0.frame}) else {exit(4)}
print("PASS: virtual display, background click, window and screen restoration")
exit(0)
}
app.run()
