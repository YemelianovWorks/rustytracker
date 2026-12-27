import CoreMotion
import SwiftUI

/// How the phone was turned lately, as the gyroscope feels it. What lies deeper
/// in the panel seems to move with it.
@MainActor
@Observable
final class Tilt {
    static let shared = Tilt()

    /// From -1 to 1, to the right and down: where deep things seem to go.
    private(set) var lean = CGSize.zero

    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var turn = Turn()
    @ObservationIgnored private var last: TimeInterval?

    /// Simulators have no gyroscope; "0.8,-0.5" stands in for one there.
    static let fixedKey = "RUSTYTRACKER_TILT"

    func start() {
        if let fixed = getenv(Self.fixedKey) {
            let parts = String(cString: fixed).split(separator: ",").compactMap { Double($0) }
            if parts.count == 2 { lean = CGSize(width: parts[0], height: parts[1]) }
            return
        }
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        last = nil
        manager.deviceMotionUpdateInterval = 1 / 60
        manager.startDeviceMotionUpdates(to: .main) { motion, _ in
            guard let motion else { return }
            let (rate, time) = (motion.rotationRate, motion.timestamp)
            let (x, y) = (rate.x, rate.y)
            MainActor.assumeIsolated { Tilt.shared.moved(x, y, at: time) }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        turn = Turn()
        lean = .zero
    }

    private func moved(_ x: Double, _ y: Double, at time: TimeInterval) {
        defer { last = time }
        guard let last else { return }
        turn.move(x: x, y: y, for: min(time - last, 0.1))
        let scene = UIApplication.shared.connectedScenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
        let new = Turn.onScreen(turn.lean, scene?.interfaceOrientation ?? .portrait)
        // Steps too small to see are not worth drawing everything again.
        if new != lean { lean = new }
    }
}

/// Adds up turns, and forgets them slowly, so that however the phone is held
/// becomes the middle.
struct Turn {
    /// In radians, about the axes of the phone.
    private var x = 0.0, y = 0.0
    /// Seconds until most of a turn is forgotten.
    private static let memory = 2.5
    /// Radians that show most of the depth.
    private static let reach = 0.35
    private static let steps = 48.0

    mutating func move(x rateX: Double, y rateY: Double, for time: Double) {
        let kept = exp(-time / Self.memory)
        x = x * kept + rateX * time
        y = y * kept + rateY * time
    }

    /// To the right and down on a phone held upright. The eye moves the other
    /// way than the phone turns, and deep things follow the eye.
    var lean: CGSize {
        func part(_ angle: Double) -> Double { (tanh(-angle / Self.reach) * Self.steps).rounded() / Self.steps }
        return CGSize(width: part(y), height: part(x))
    }

    static func onScreen(_ lean: CGSize, _ orientation: UIInterfaceOrientation) -> CGSize {
        switch orientation {
        // The top of the phone is on the left.
        case .landscapeRight: CGSize(width: lean.height, height: -lean.width)
        case .landscapeLeft: CGSize(width: -lean.height, height: lean.width)
        case .portraitUpsideDown: CGSize(width: -lean.width, height: -lean.height)
        default: lean
        }
    }
}

/// What moves by itself. Until the user chooses, Reduce Motion decides.
enum Motion {
    static let tiltKey = "followsTilt", flickerKey = "lampsFlicker"
}

/// Follows the gyroscope while the app is used, unless the user wants less motion.
struct FollowsTilt: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @AppStorage(Motion.tiltKey) private var follows: Bool?

    func body(content: Content) -> some View {
        content.onChange(of: phase == .active && (follows ?? !reducesMotion), initial: true) { _, follows in
            if follows { Tilt.shared.start() } else { Tilt.shared.stop() }
        }
    }
}

/// Lies some points below the panel.
private struct Sunken: ViewModifier {
    let depth: CGFloat
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        let lean = Tilt.shared.lean
        // Lamps must stay on whole pixels.
        content.offset(x: (lean.width * depth * scale).rounded() / scale, y: (lean.height * depth * scale).rounded() / scale)
    }
}

extension View {
    func sunken(_ depth: CGFloat = Recess.display) -> some View { modifier(Sunken(depth: depth)) }
}

/// The walls of a recess, seen from the side, and the reflection on its glass,
/// which moves against what is behind it.
struct Recess: View {
    var depth = Self.display
    var shines = true

    /// How deep displays are, in points.
    static let display: CGFloat = 2
    static let tube: CGFloat = 3.5

    var body: some View {
        let lean = Tilt.shared.lean
        GeometryReader { area in
            Rectangle().colorEffect(ShaderLibrary.default.recess(.float2(area.size), .float2(lean.width, lean.height), .float(depth), .float(shines ? 1 : 0)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
