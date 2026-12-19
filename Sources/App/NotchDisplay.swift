import AppKit
import VibeScrollCore

/// Whether this Mac has a notch to draw in, and where it is.
///
/// The notch is the only place vibeScroll draws. With no notched display
/// connected — the lid closed on an external monitor, or a Mac without one —
/// there is no island, and the menu bar icon is the way in. This type owns
/// that one fact about the hardware and tells the controller when it changes.
@MainActor
final class NotchDisplay: ObservableObject {
    static let shared = NotchDisplay()

    private static let hidesInFullscreenKey = "vibescroll.notchHidesInFullscreen"

    /// Off by default: the island stays over full-screen apps unless asked.
    @Published var hidesInFullscreen: Bool =
        UserDefaults.standard.bool(forKey: hidesInFullscreenKey)
    {
        didSet {
            UserDefaults.standard.set(hidesInFullscreen, forKey: Self.hidesInFullscreenKey)
            NotchWindowController.shared.applySpaceBehaviour()
        }
    }

    /// The notched display, when one is connected.
    @Published private(set) var notch: NotchScreen?

    var notchAvailable: Bool { notch != nil }

    private var observer: NSObjectProtocol?

    func start() {
        notch = NotchScreen.current()
        // Lid closed, lid opened, a display plugged in: the one moment the
        // answer to "is there a notch" can change. Nothing polls.
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { NotchDisplay.shared.screensChanged() }
        }
    }

    private func screensChanged() {
        let next = NotchScreen.current()
        guard next != notch else { return }
        let hadNotch = notchAvailable
        notch = next
        NotchWindowController.shared.relayout()
        if notchAvailable != hadNotch { CardController.shared.notchAvailabilityChanged() }
    }
}

/// Where the notch is, and how big.
struct NotchScreen: Equatable {
    let displayID: CGDirectDisplayID
    /// The whole screen, in global coordinates.
    let frame: CGRect
    let notchWidth: Double
    let notchHeight: Double
    /// The notch's centre line, in global x. The camera sits at the middle of
    /// the built-in display, but measured rather than assumed.
    let notchMidX: Double

    /// The first screen with a camera housing. `safeAreaInsets.top` is only
    /// non-zero on a notched display; the two auxiliary areas are the menu bar
    /// either side of it, so the notch is what they leave between them.
    static func current() -> NotchScreen? {
        for screen in NSScreen.screens where screen.safeAreaInsets.top > 0 {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                    as? NSNumber else { continue }
            var width = NotchLayout.fallbackNotchWidth
            var midX = Double(screen.frame.midX)
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                let measured = Double(screen.frame.width - left.width - right.width)
                if measured > 40 {
                    width = measured
                    midX = Double(screen.frame.minX + left.width) + measured / 2
                }
            }
            return NotchScreen(displayID: CGDirectDisplayID(number.uint32Value),
                               frame: screen.frame,
                               notchWidth: width,
                               notchHeight: Double(screen.safeAreaInsets.top),
                               notchMidX: midX)
        }
        return nil
    }
}
