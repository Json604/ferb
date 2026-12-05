import AppKit
import SwiftUI
import XCTest
@testable import FERBNotch
import FerbKit

/// FERB's pointer drawn offscreen over a stand-in light and dark app, as PNGs for the owner's review: at rest
/// (breathing), mid-glide frames and one onion-skin of a whole glide, clicking, typing, a key to a window, a scroll,
/// two tasks at once and Reduce Motion. By hand only: runs when FERB_CURSOR_SHOTS names a folder (never his screen).
@MainActor
final class CursorShotsTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 10_000)
    private let size = CGSize(width: 560, height: 340)

    private func state(_ kind: String, at target: CGPoint, from: CGPoint? = nil, label: String? = "Booking a table",
                       resting: Bool = false, wholeWindow: Bool = false, acts: Int = 2) -> PointerState {
        let from = from ?? target
        let glide = CursorGlide(from: from, to: target, start: t0, duration: CursorGlide.duration(from: from, to: target))
        return PointerState(target: target, kind: kind, lastSeen: t0, label: label, display: 1, acts: acts,
                            resting: resting, wholeWindow: wholeWindow, glide: glide,
                            shownAt: t0.addingTimeInterval(-60), endedAt: nil)
    }

    /// A plain stand-in app window: a toolbar, a few rows, a text field and a button.
    private struct Backdrop: View {
        let dark: Bool
        var body: some View {
            let bg = dark ? Color(white: 0.13) : Color(white: 0.98)
            let bar = dark ? Color(white: 0.19) : Color(white: 0.92)
            let line = dark ? Color(white: 0.28) : Color(white: 0.84)
            let ink = dark ? Color(white: 0.85) : Color(white: 0.2)
            ZStack(alignment: .topLeading) {
                bg
                bar.frame(height: 38)
                HStack(spacing: 7) {
                    ForEach(0..<3) { _ in Circle().fill(line).frame(width: 11, height: 11) }
                    Text("Reservations").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink).padding(.leading, 8)
                }
                .padding(.leading, 14).padding(.top, 12)
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(0..<4) { i in
                        RoundedRectangle(cornerRadius: 3).fill(line).frame(width: [300, 240, 330, 200][i], height: 9)
                    }
                    RoundedRectangle(cornerRadius: 6).strokeBorder(line, lineWidth: 1)
                        .background(RoundedRectangle(cornerRadius: 6).fill(bg))
                        .frame(width: 260, height: 28)
                        .overlay(alignment: .leading) {
                            Text("Name").font(.system(size: 12)).foregroundStyle(ink.opacity(0.4)).padding(.leading, 9)
                        }
                    RoundedRectangle(cornerRadius: 7).fill(Color.accentColor).frame(width: 92, height: 28)
                        .overlay(Text("Book").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white))
                }
                .padding(.leading, 28).padding(.top, 64)
            }
        }
    }

    private func draw(_ name: String, dark: Bool, pointers: [String: PointerState], at now: Date,
                      reduceMotion: Bool = false, ghosts: [(PointerState, Date, Double)] = []) throws {
        let scene = ZStack(alignment: .topLeading) {
            Backdrop(dark: dark)
            ForEach(Array(ghosts.enumerated()), id: \.offset) { _, g in
                CursorScene(pointers: ["g": g.0], now: g.1, reduceMotion: reduceMotion).opacity(g.2)
            }
            CursorScene(pointers: pointers, now: now, reduceMotion: reduceMotion)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: scene)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        XCTAssertEqual(image.width, Int(size.width * 2))
        guard let dir = ProcessInfo.processInfo.environment["FERB_CURSOR_SHOTS"], !dir.isEmpty else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }

    // decision: APP-588
    func testThePointerDrawsInEveryState() throws {
        let button = CGPoint(x: 74, y: 202)          // "Book"
        let field = CGPoint(x: 40, y: 170)           // the Name field's leading edge
        for dark in [false, true] {
            let tone = dark ? "dark" : "light"
            // at rest: breathing, drawn at its brightest and its softest
            var rest = state("click", at: button, resting: true)
            rest.lastSeen = t0.addingTimeInterval(1)
            try draw("cursor-rest-glow-high-\(tone).png", dark: dark, pointers: ["t1": rest],
                     at: rest.lastSeen.addingTimeInterval(1.4))
            try draw("cursor-rest-glow-low-\(tone).png", dark: dark, pointers: ["t1": rest],
                     at: rest.lastSeen.addingTimeInterval(2.8))
            // clicking: the ripple early and late
            let click = state("click", at: button)
            try draw("cursor-click-early-\(tone).png", dark: dark, pointers: ["t1": click], at: t0.addingTimeInterval(0.12))
            try draw("cursor-click-late-\(tone).png", dark: dark, pointers: ["t1": click], at: t0.addingTimeInterval(0.45))
            // typing into the field
            try draw("cursor-typing-\(tone).png", dark: dark, pointers: ["t1": state("type", at: field)],
                     at: t0.addingTimeInterval(0.2))
            // a key to the app's window (its element's place unknown): the window's centre, a keycap and a soft pulse
            try draw("cursor-key-window-\(tone).png", dark: dark,
                     pointers: ["t1": state("press", at: CGPoint(x: 280, y: 170), wholeWindow: true)],
                     at: t0.addingTimeInterval(0.25))
            try draw("cursor-scroll-\(tone).png", dark: dark,
                     pointers: ["t1": state("scroll", at: CGPoint(x: 330, y: 110))], at: t0.addingTimeInterval(0.2))
            // two tasks at once
            var other = state("type", at: CGPoint(x: 420, y: 260), label: "Renewing the permit", resting: true)
            other.lastSeen = t0.addingTimeInterval(-3)
            try draw("cursor-two-tasks-\(tone).png", dark: dark,
                     pointers: ["t1": state("click", at: button, resting: true), "t2": other], at: t0.addingTimeInterval(2))
            // a glide from the field to the far corner: an onion-skin of the whole path, then single frames
            let glide = state("click", at: CGPoint(x: 470, y: 290), from: CGPoint(x: 60, y: 90))
            let ghosts = stride(from: 0.0, to: 1.0, by: 0.125).map { f in
                (glide, t0.addingTimeInterval(glide.glide.duration * f), 0.25 + 0.5 * f)
            }
            try draw("cursor-glide-path-\(tone).png", dark: dark, pointers: ["t1": glide],
                     at: glide.glide.arrival.addingTimeInterval(0.1), ghosts: ghosts)
            if !dark {
                for (i, f) in [0.0, 0.15, 0.3, 0.45, 0.6, 0.75, 0.9, 1.0].enumerated() {
                    try draw("cursor-glide-frame-\(i)-light.png", dark: false, pointers: ["t1": glide],
                             at: t0.addingTimeInterval(glide.glide.duration * f))
                }
            }
            // Reduce Motion: the click's ring keeps its size and fades; the glow is steady
            try draw("cursor-reduce-motion-click-\(tone).png", dark: dark, pointers: ["t1": click],
                     at: t0.addingTimeInterval(0.2), reduceMotion: true)
        }
    }
}
