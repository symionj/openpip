import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let target = WindowTarget(id:UInt32(try String(contentsOfFile:"test/receiver/id",encoding:.utf8))!,pid:Int32(CommandLine.arguments[1])!)
let f = target.frame()!
let p = CGPoint(x:f.minX+23,y:f.minY+60)
target.click(at:p,count:1)
target.send(CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:12,wheel2:0,wheel3:0)!,at:p)
