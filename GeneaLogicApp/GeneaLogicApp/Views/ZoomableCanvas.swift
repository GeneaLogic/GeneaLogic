//
//  ZoomableCanvas.swift
//  GeneaLogicApp
//
//  A pannable, zoomable host for a fixed-size SwiftUI drawing (the family tree).
//

import AppKit
import SwiftUI

/// Hosts fixed-size SwiftUI content inside a magnifying `NSScrollView` — pinch or
/// trackpad-magnify to zoom, scroll to pan.
///
/// This is a **variation** on `ZoomableImageView` (the slice-30 file preview), not a
/// copy, and the difference is the whole point: there the document view autoresizes
/// to fill the clip view so `magnification == 1` means fit-to-window. Here the
/// content has an intrinsic size — the tree is as wide as it is — so the document
/// view takes that exact frame and does **not** autoresize; the scroll view then
/// scrolls it, which is what a tree bigger than the window needs.
///
/// **The trap this deliberately avoids:** wrapping the content in a SwiftUI
/// `ScrollView` *and* putting it in an `NSScrollView` gives two scrollers fighting
/// over the same gesture. The `NSScrollView` owns both scrolling and zoom; the
/// hosted content is a plain, unscrolled view.
///
/// **The other trap:** `NSHostingView` starts a *fresh* SwiftUI environment — it does
/// not inherit the one this representable sits in (the same hazard as a `.sheet`
/// attached outside an `.environment(model)` injection). Anything the content reads
/// from the environment must therefore be injected into `content` by the caller.
struct ZoomableCanvas<Content: View>: NSViewRepresentable {
    /// The intrinsic size of the drawing, in points.
    let contentSize: CGSize
    let minMagnification: CGFloat
    let maxMagnification: CGFloat
    /// A zoom asked for from the keyboard (slice 89b): View ▸ Zoom In, Zoom Out, Actual
    /// Size. Applied once per `serial`, so a redraw doesn't repeat it.
    var zoom: ZoomRequest = ZoomRequest(step: .actualSize, serial: 0)
    @ViewBuilder var content: Content

    final class Coordinator {
        var appliedZoom: Int
        /// Keeps the zoom's accessibility value current after a pinch.
        var magnifyObserver: NSObjectProtocol?
        init(appliedZoom: Int) { self.appliedZoom = appliedZoom }
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.magnifyObserver.map(NotificationCenter.default.removeObserver)
    }

    /// The zoom as VoiceOver reads it, on the scroll area: "125%" (slice 89b). Also what
    /// a UI test reads, since a card's frame reaches accessibility at its unzoomed size.
    static func zoomDescription(_ magnification: CGFloat) -> String {
        "\(Int((magnification * 100).rounded()))%"
    }

    /// Starts from the request already made: the canvas is rebuilt whenever the tree
    /// comes back from an empty state, and a request it never saw is not one to replay.
    func makeCoordinator() -> Coordinator { Coordinator(appliedZoom: zoom.serial) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = CenteringScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = minMagnification
        scrollView.maxMagnification = maxMagnification
        scrollView.drawsBackground = false
        scrollView.setAccessibilityIdentifier("ZoomableCanvas")
        scrollView.setAccessibilityValue(Self.zoomDescription(scrollView.magnification))
        context.coordinator.magnifyObserver = NotificationCenter.default.addObserver(
            forName: NSScrollView.didEndLiveMagnifyNotification, object: scrollView,
            queue: .main
        ) { [weak scrollView] _ in
            MainActor.assumeIsolated {
                guard let scrollView else { return }
                scrollView.setAccessibilityValue(Self.zoomDescription(scrollView.magnification))
            }
        }

        let hosting = NSHostingView(rootView: content)
        hosting.frame = CGRect(origin: .zero, size: contentSize)
        scrollView.documentView = hosting
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let hosting = scrollView.documentView as? NSHostingView<Content> else { return }
        hosting.rootView = content
        if hosting.frame.size != contentSize {
            hosting.frame = CGRect(origin: .zero, size: contentSize)
        }
        if zoom.serial != context.coordinator.appliedZoom {
            context.coordinator.appliedZoom = zoom.serial
            let target = min(
                max(zoom.magnification(from: scrollView.magnification), minMagnification),
                maxMagnification)
            let visible = scrollView.contentView.bounds
            // Not animated: a second ⌘+ during an animation would step from where the
            // first had got to, not from where it was going.
            scrollView.setMagnification(
                target, centeredAt: CGPoint(x: visible.midX, y: visible.midY))
            scrollView.setAccessibilityValue(Self.zoomDescription(target))
        }
    }
}

/// An `NSScrollView` that centres its document view while it is smaller than the
/// visible area, so a small tree sits in the middle of the pane instead of pinned to
/// the top-left corner.
private final class CenteringScrollView: NSScrollView {
    override func layout() {
        super.layout()
        guard let document = documentView else { return }
        let visible = contentView.bounds.size
        let size = document.frame.size
        var origin = document.frame.origin
        // Reset to the origin once the drawing outgrows the viewport: keeping a
        // previously-centred offset would leave the document's coordinate space
        // permanently shifted after a zoom-in or a window resize.
        origin.x = size.width < visible.width ? (visible.width - size.width) / 2 : 0
        origin.y = size.height < visible.height ? (visible.height - size.height) / 2 : 0
        if document.frame.origin != origin {
            document.setFrameOrigin(origin)
        }
    }
}

/// One keyboard zoom step for a `ZoomableCanvas` (slice 89b).
struct ZoomRequest: Equatable {
    enum Step { case `in`, out, actualSize }
    let step: Step
    /// Distinguishes two requests for the same step.
    let serial: Int

    /// The magnification after this step from `current`: a quarter in or out, as
    /// Preview's keys roughly go, or back to 1.
    func magnification(from current: CGFloat) -> CGFloat {
        switch step {
        case .in: current * 1.25
        case .out: current / 1.25
        case .actualSize: 1
        }
    }
}
