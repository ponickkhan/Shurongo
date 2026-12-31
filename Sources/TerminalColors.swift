#if canImport(SwiftTerm)
import SwiftTerm

// Both the workspace terminal and Studio's embedded shells use the same ANSI contrast.
extension SwiftTerm.TerminalView {
    func applyShurongoANSI(light: Bool) {
        let ansi = light
            ? [0x181e2a,0xb01e33,0x14634f,0x805123,0x354da0,0x872357,0x016377,0x585460,
               0x676371,0xb62d3d,0x126849,0x885011,0x244dae,0x933769,0x006c79,0x322e37]
            : [0x292b28,0xff8275,0xa6d499,0xedc278,0x94bded,0xe2a6ca,0x7fd1c5,0xe6e5da,
               0x999b90,0xff9e94,0xb8e3ae,0xffdb97,0xadcfff,0xefbbdc,0x9ae4d8,0xfffdf6]
        installColors(ansi.map { rgb in
            SwiftTerm.Color(red:UInt16(rgb>>16)*257,green:UInt16((rgb>>8)&255)*257,blue:UInt16(rgb&255)*257)
        })
    }
}
#endif
