// 自動テスト用。本物のマウスと同じように、ある点から別の点へドラッグする。引数は x1 y1 x2 y2（画面の左上が原点）。
import CoreGraphics
import Foundation

let n = CommandLine.arguments.dropFirst().compactMap(Double.init)
let (from, to) = (CGPoint(x: n[0], y: n[1]), CGPoint(x: n[2], y: n[3]))
func post(_ type: CGEventType, _ at: CGPoint) {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)
    event?.setIntegerValueField(.mouseEventClickState, value: 1)
    event?.post(tap: .cghidEventTap)
    usleep(30_000)
}
post(.mouseMoved, from)
usleep(300_000)
post(.leftMouseDown, from)
usleep(200_000)
for i in 1...30 {
    let t = Double(i) / 30
    post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
}
usleep(500_000)
post(.leftMouseDragged, to)
post(.leftMouseUp, to)
