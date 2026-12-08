import CoreGraphics
import Foundation
// usage: window <pid>  ->  "<window id> x y w h" of that process's largest on-screen window (run by make.sh)
let pid = Int32(CommandLine.arguments[1])!
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
let mine = list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
if let w = mine.max(by: { (($0[kCGWindowBounds as String] as! [String: Double])["Width"]!) < (($1[kCGWindowBounds as String] as! [String: Double])["Width"]!) }) {
    let b = w[kCGWindowBounds as String] as! [String: Double]
    print(w[kCGWindowNumber as String]!, Int(b["X"]!), Int(b["Y"]!), Int(b["Width"]!), Int(b["Height"]!))
}
