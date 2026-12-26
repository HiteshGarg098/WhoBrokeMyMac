import AppKit

enum NotchState: String { case asleep, surfacing, peek, open }

/// Where WhoBrokeMyMac sits on one screen. Screen coordinates, origin at the bottom left.
struct NotchLayout: Equatable {
    var screen: CGRect
    /// The hardware notch, or the pill drawn in its place.
    var notch: CGRect
    var isVirtual: Bool
    /// Room on each side of a real notch for the creature and cup shown while Keep awake is on.
    var wing: CGFloat = 0
    static let wingWidth: CGFloat = 30

    static let lip: CGFloat = 7, flare: CGFloat = 12

    init(screen: CGRect, topInset: CGFloat, left: CGRect?, right: CGRect?, forceVirtual: Bool = false) {
        self.screen = screen
        if !forceVirtual, topInset > 0, let left, let right, right.minX > left.maxX {
            notch = CGRect(x: left.maxX, y: screen.maxY - topInset, width: right.minX - left.maxX, height: topInset)
            isVirtual = false
        } else {
            notch = CGRect(x: screen.midX - 75, y: screen.maxY - 27, width: 150, height: 22)
            isVirtual = true
        }
    }

    @MainActor init(_ s: NSScreen, forceVirtual: Bool) {
        self.init(screen: s.frame, topInset: s.safeAreaInsets.top, left: s.auxiliaryTopLeftArea,
                  right: s.auxiliaryTopRightArea, forceVirtual: forceVirtual)
    }

    /// Stands in until a display is connected, for example on a Mac mini that starts without one.
    static let noScreen = NotchLayout(screen: CGRect(x: 0, y: 0, width: 1440, height: 900), topInset: 0, left: nil, right: nil)

    /// Blank space at the top that the hardware notch hides.
    var headroom: CGFloat { isVirtual ? 0 : notch.height }

    func size(_ state: NotchState) -> CGSize {
        let wide = screen.width - 40
        return switch state {
        case .asleep: CGSize(width: notch.width + (isVirtual ? 0 : wing * 2), height: notch.height + (isVirtual ? 0 : Self.lip))
        case .surfacing: CGSize(width: min(420, wide), height: headroom + 78)
        case .peek: CGSize(width: min(420, wide), height: headroom + 104)
        case .open: CGSize(width: min(680, wide), height: headroom + 506)
        }
    }

    /// The window: the visible shape plus the curves that flare out beside the notch.
    func frame(_ state: NotchState) -> CGRect {
        let s = size(state), top = isVirtual ? notch.maxY : screen.maxY, side = isVirtual ? 0 : Self.flare
        return CGRect(x: notch.midX - s.width / 2 - side, y: top - s.height, width: s.width + side * 2, height: s.height).integral
    }

    func corner(_ state: NotchState) -> CGFloat {
        switch state { case .asleep: isVirtual ? 11 : 10; case .open: 34; default: 26 }
    }
}
