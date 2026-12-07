import PondKit
import SwiftUI

/// The pond, redrawn twelve times a second while it is on screen; one still frame with Reduce
/// Motion. The scene (PondKit) does the drawing; this only asks it for frames.
struct PondCanvas: View {
    let scene: PondScene
    /// The pond feels the pointer below this many points from its top: the koi shy from a quick
    /// pass and come to look at one that rests. Nil leaves the pointer out of it.
    var pointerBelow: CGFloat? = nil
    /// Called after each frame, for whoever owns the scene to look at what changed.
    var onFrame: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var probe = PointerProbe.Box()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: reduceMotion)) { timeline in
            let _ = pointerBelow.map { top in scene.pointer = probe.location.flatMap { $0.y >= top ? $0 : nil } }
            if let image = scene.frame(at: timeline.date) {
                let _ = onFrame?()
                Image(decorative: image, scale: scene.config.scale)
                    .interpolation(.none)
            }
        }
        .frame(width: scene.config.size.width, height: scene.config.size.height)
        .background { if pointerBelow != nil { PointerProbe(box: probe) } }
    }
}

/// Finds the pointer in a view's own coordinates, asked once a frame. The island's panel never
/// becomes key, and the pond wants the pointer even while it is still, so this reads where the
/// pointer is rather than waiting to be told that it moved.
private struct PointerProbe: NSViewRepresentable {
    @MainActor
    final class Box {
        weak var view: NSView?

        /// The pointer, from the view's top-left corner, or nil when it is outside the view.
        var location: CGPoint? {
            guard let view, let window = view.window else { return nil }
            let point = view.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            guard view.bounds.contains(point) else { return nil }
            return CGPoint(x: point.x, y: view.isFlipped ? point.y : view.bounds.height - point.y)
        }
    }

    let box: Box

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        box.view = view
    }
}

/// The Koi pond page, where the island opens when nothing is going on: the pond fills the open
/// island, behind the notch row, and dissolves into the island's black under the tabs, with the
/// time and the date over it. The pointer stirs the water and the koi mind it; clicking drops
/// food, and they come for it.
struct PondPageView: View {
    /// The open island.
    let size: CGSize
    let notchHeight: CGFloat

    var body: some View {
        if let scene = PondStore.page(size: size, notchHeight: notchHeight) {
            ZStack {
                PondCanvas(scene: scene, pointerBelow: notchHeight)
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { scene.feed(at: $0) }
                    .accessibilityElement()
                    .accessibilityLabel(Text("Koi pond"))
                    .accessibilityHint(Text("Click the water to feed the koi"))
                // Centred in the pond below the notch row.
                PondClock()
                    .padding(.top, notchHeight)
            }
        }
    }
}

/// Now and then, while nothing else is beside the notch: two short wings of pond, and one koi
/// crossing from one to the other, out of sight under the camera on the way.
struct KoiPassWings: View {
    let notchSize: CGSize
    let wingWidth: CGFloat
    /// The koi has crossed, or the wings were taken away.
    let onFinished: () -> Void

    @State private var pass: KoiPass?

    var body: some View {
        ZStack {
            if let pass {
                PondCanvas(scene: pass.scene) {
                    if pass.isOver { DispatchQueue.main.async { finish() } }
                }
            }
        }
        .frame(width: notchSize.width + 2 * wingWidth, height: notchSize.height)
        .accessibilityHidden(true)
        .onAppear {
            pass = KoiPass(size: CGSize(width: notchSize.width + 2 * wingWidth, height: notchSize.height))
        }
        .onDisappear(perform: finish)
    }

    private func finish() {
        guard pass?.finished == false else { return }
        pass?.finished = true
        onFinished()
    }
}

/// One koi crossing the closed island's wings.
@MainActor
private final class KoiPass {
    let scene: PondScene
    let fish: PondScene.Koi
    var finished = false

    /// Each pass goes the other way from the last and brings the next koi.
    private static var count = 0

    init?(size: CGSize) {
        // The middle of the art, so each wing is open water with a pad's tip at its far end.
        let cropWidth: CGFloat = 0.72, cropHeight = cropWidth * 2.5 * size.height / size.width
        guard let scene = PondScene(config: .init(size: size,
                                                  crop: CGRect(x: 0.14, y: 0.5 - cropHeight / 2, width: cropWidth, height: cropHeight),
                                                  koiLines: false)) else { return nil }
        let n = Self.count
        Self.count += 1
        let direction: Float = n % 2 == 0 ? 1 : -1, speed: Float = 30
        // Its nose starts a little outside, so it arrives as the wings finish opening.
        let start = 4 + speed * 0.35
        fish = PondScene.Koi(kind: KoiKind.allCases[n % KoiKind.allCases.count], length: 58,
                             x: direction > 0 ? -start : Float(size.width) + start, y: Float(size.height) / 2,
                             heading: direction > 0 ? 0 : .pi, speed: speed, swim: .pass(direction: direction),
                             girth: 1.25, seed: Int32(77 + n * 13))
        scene.add(fish)
        self.scene = scene
    }

    var isOver: Bool { !finished && fish.hasCrossed(width: Float(scene.config.size.width)) }
}

/// The pond page's scene, kept while Topsail runs, so the koi are where you left them.
@MainActor
enum PondStore {
    private static var scene: PondScene?

    static func page(size: CGSize, notchHeight: CGFloat) -> PondScene? {
        if let scene, scene.config.size == size { return scene }
        let below = size.height - notchHeight
        guard let scene = PondScene(config: .init(
            size: size,
            fade: notchHeight * 0.3...notchHeight + 40,
            bounds: CGRect(x: 14, y: notchHeight + 40, width: size.width - 28, height: below - 50),
            fireflies: 4
        )) else { return nil }
        // Three koi, the largest about a quarter of the pond long.
        let w = Float(size.width), top = Float(notchHeight), h = Float(below), length = min(w * 0.225, h * 0.66)
        scene.add(.init(kind: .kohaku, length: length, x: w * 0.5, y: top + h * 0.47, heading: -0.2, speed: 30, seed: 31))
        scene.add(.init(kind: .showa, length: length * 0.89, x: w * 0.72, y: top + h * 0.78, heading: 2.8, speed: 28, seed: 48))
        scene.add(.init(kind: .beni, length: length * 0.79, x: w * 0.25, y: top + h * 0.73, heading: 0.4, speed: 32, seed: 65))
        self.scene = scene
        return scene
    }
}
