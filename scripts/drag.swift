// 自動テスト用。本物のマウスと同じように、ある点から別の点へドラッグする。引数は x1 y1 x2 y2（画面の左上が原点）。同じ点ならダブルクリックする。最後に scroll を付けると、その場でホイールを 3 目盛り下へ回す。press を付けると、1 点目から 2 点目へ動かして 1 回押す。
import CoreGraphics
import Foundation

let n = CommandLine.arguments.dropFirst().compactMap(Double.init)
let (from, to) = (CGPoint(x: n[0], y: n[1]), CGPoint(x: n[2], y: n[3]))
func post(_ type: CGEventType, _ at: CGPoint, _ clicks: Int64 = 1) {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)
    event?.setIntegerValueField(.mouseEventClickState, value: clicks)
    event?.post(tap: .cghidEventTap)
    usleep(30_000)
}
post(.mouseMoved, from)
usleep(300_000)
if CommandLine.arguments.last == "scroll" {
    for _ in 1...3 {
        CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
        usleep(200_000)
    }
    exit(0)
}
if CommandLine.arguments.last == "press" {
    for i in 1...10 {
        let t = Double(i) / 10
        post(.mouseMoved, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
    }
    usleep(300_000)
    post(.leftMouseDown, to)
    post(.leftMouseUp, to)
    exit(0)
}
if from == to {
    for clicks in 1...2 {
        post(.leftMouseDown, from, Int64(clicks))
        post(.leftMouseUp, from, Int64(clicks))
        usleep(60_000)
    }
    exit(0)
}
post(.leftMouseDown, from)
usleep(200_000)
for i in 1...30 {
    let t = Double(i) / 30
    post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
}
usleep(500_000)
post(.leftMouseDragged, to)
post(.leftMouseUp, to)
