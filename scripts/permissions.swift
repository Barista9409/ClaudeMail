// 試験に要る許可（画面の収録と、マウスの操作）があるかを確かめる。なければ、macOS に尋ねさせて止まる。
// --check を付けると、尋ねずに、あるかどうかだけを返す。
import ApplicationServices
import CoreGraphics
import Foundation

if CommandLine.arguments.contains("--check") { exit(CGPreflightScreenCaptureAccess() && AXIsProcessTrusted() ? 0 : 1) }
let screen = CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
let mouse = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
guard screen, mouse else {
    print("""
    許可がまだ足りません。「システム設定」→「プライバシーとセキュリティ」で、いま使っているアプリ（ターミナルなど）をオンにしてください。
    \(screen ? "済" : "未")　画面収録とシステムオーディオ録音
    \(mouse ? "済" : "未")　アクセシビリティ
    オンにしても進まないときは、そのアプリをいちど終了して開き直し、もう一度実行してください。
    """)
    exit(1)
}
