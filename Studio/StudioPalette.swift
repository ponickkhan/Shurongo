import SwiftUI

extension SwiftUI.Color {
    init(rgb: Int) { self.init(rgb) }
    init(_ x:Int) {self.init(.sRGB,red:Double(x>>16)/255,green:Double(x>>8&255)/255,blue:Double(x&255)/255)}
}

// One Studio can be visible at a time. Share the host's resolved colors with
// sheets and AppKit-hosted outline rows, which live outside the root view tree.
public struct StudioPalette: Equatable {
    let light, carbon: Bool
    let canvas, bar, rail, panel, subtle, highlight, text, quiet, link: Int

    public init(light: Bool, carbon: Bool = false, canvas: Int, bar: Int, rail: Int, panel: Int, subtle: Int,
                highlight: Int, text: Int, quiet: Int, link: Int) {
        self.light = light
        self.carbon = carbon
        self.canvas = canvas
        self.bar = bar
        self.rail = rail
        self.panel = panel
        self.subtle = subtle
        self.highlight = highlight
        self.text = text
        self.quiet = quiet
        self.link = link
    }

    @Observable fileprivate final class Selection {
        var colors = StudioPalette(light: false, carbon: true, canvas: 0x101216, bar: 0x0c0e11, rail: 0x0b0d10,
                                   panel: 0x17191e, subtle: 0x1a1d23, highlight: 0x262b33,
                                   text: 0xf0f2f5, quiet: 0x9ca5b3, link: 0xa3c7ff)
    }
    private static let selection = Selection()
    static var current: StudioPalette { selection.colors }

    @MainActor public func apply() {
        if self != Self.current { Self.selection.colors = self }
    }
}

var paper: Color { Color(StudioPalette.current.canvas) }
var side: Color { Color(StudioPalette.current.rail) }
var studioBar: Color { Color(StudioPalette.current.bar) }
var studioPanel: Color { Color(StudioPalette.current.panel) }
var subtle: Color { Color(StudioPalette.current.subtle) }
var studioHighlight: Color { Color(StudioPalette.current.highlight) }
var ink: Color { Color(StudioPalette.current.text) }
var muted: Color { Color(StudioPalette.current.quiet) }
var edge: Color { ink.opacity(StudioPalette.current.light ? 0.12 : 0.10) }
var blue: Color { Color(StudioPalette.current.link) }
var teal: Color { Color(StudioPalette.current.light ? 0x116849 : 0x80d9b5) }
var coral: Color { Color(StudioPalette.current.light ? 0xb1273e : 0xf08e8e) }
var gold: Color { Color(StudioPalette.current.light ? 0x874504 : 0xf3bc73) }
