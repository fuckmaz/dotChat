import AppKit
import SwiftUI

/// Follow one physical gesture, never the inertial scroll that may follow it.
struct ReplySwipe {
    static let threshold: CGFloat = 56
    private(set) var distance: CGFloat = 0
    private var vertical: CGFloat = 0
    private(set) var tracking = false

    mutating func update(phase: NSEvent.Phase, dx: CGFloat, dy: CGFloat,
                         natural: Bool = true, momentum: Bool = false) -> Bool {
        if momentum || phase.contains(.cancelled) {
            self = Self()
            return false
        }
        if phase.contains(.began) {
            self = Self()
            tracking = true
        }
        guard tracking else { return false }
        // Keep a rightward finger motion consistent with either scrolling preference.
        distance += natural ? dx : -dx
        vertical += abs(dy)
        if distance < -6 || vertical > max(7, distance * 0.55) {
            self = Self()
            return false
        }
        if phase.contains(.ended) {
            let committed = distance >= Self.threshold
            self = Self()
            return committed
        }
        return false
    }
}

struct SwipeToReply: ViewModifier {
    let messageID: String
    let enabled: Bool
    let reply: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: reduceMotion ? 0 : progress * 24)
            .background(alignment: .leading) {
                if progress > 0 {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .foregroundStyle(progress >= 1 ? Color.accentColor : .secondary)
                        .opacity(progress)
                        .offset(x: reduceMotion ? -18 : 0)
                        .accessibilityHidden(true)
                }
            }
            .background(ReplySwipeSurface(messageID: enabled ? messageID : nil, progress: { value in
                guard progress != value else { return }
                if value == 0 && !reduceMotion {
                    withAnimation(.snappy(duration: 0.18)) { progress = 0 }
                } else {
                    progress = value
                }
            }, reply: reply))
    }
}

/// A passive hit region behind a bubble. A region with no message protects
/// horizontal scrollers (code and tables) inside that bubble.
struct ReplySwipeSurface: NSViewRepresentable {
    var messageID: String?
    var progress: (CGFloat) -> Void = { _ in }
    var reply: () -> Void = {}

    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ view: Region, context: Context) { view.surface = self }

    final class Region: NSView {
        var surface: ReplySwipeSurface?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { Router.shared.remove(self) }
            else { Router.shared.add(self) }
        }
    }

    /// One local monitor for all visible rows. Only the initial event needs a
    /// hit test. Return every event to AppKit so the native scroll view keeps
    /// its scroll phases, momentum and text-selection behavior.
    @MainActor final class Router {
        static let shared = Router()
        private let regions = NSHashTable<Region>.weakObjects()
        private var monitor: Any?
        private weak var active: Region?
        private var gesture = ReplySwipe()
        private var targetID: String?

        func add(_ region: Region) {
            regions.add(region)
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated {
                    if event.hasPreciseScrollingDeltas, let window = event.window, window.isKeyWindow,
                       window.attachedSheet == nil, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                        self?.route(in: window, at: event.locationInWindow, phase: event.phase,
                                    dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                                    natural: event.isDirectionInvertedFromDevice, momentum: !event.momentumPhase.isEmpty)
                    } else { self?.reset() }
                }
                return event
            }
        }

        func remove(_ region: Region) {
            if active === region { reset() }
            regions.remove(region)
            if regions.count == 0, let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func reset() {
            active?.surface?.progress(0)
            active = nil
            targetID = nil
            gesture = ReplySwipe()
        }

        func route(in window: NSWindow, at point: CGPoint, phase: NSEvent.Phase,
                   dx: CGFloat, dy: CGFloat, natural: Bool, momentum: Bool) {
            if phase.contains(.began) {
                reset()
                guard !momentum else { return }
                var hit: Region?
                for region in regions.allObjects where region.window === window && !region.isHiddenOrHasHiddenAncestor {
                    // SwiftUI can report the entire viewport as the visible rect.
                    guard region.bounds.intersection(region.visibleRect).contains(region.convert(point, from: nil)) else { continue }
                    guard region.surface?.messageID != nil else { return }
                    hit = region
                }
                active = hit
                targetID = hit?.surface?.messageID
            }
            guard let active else { return }
            guard active.window === window, let surface = active.surface, surface.messageID == targetID else {
                reset()
                return
            }
            let commit = gesture.update(phase: phase, dx: dx, dy: dy, natural: natural, momentum: momentum)
            if gesture.tracking {
                surface.progress(min(1, max(0, gesture.distance - 6) / (ReplySwipe.threshold - 6)))
            } else {
                reset()
                if commit { surface.reply() }
            }
        }
    }
}
