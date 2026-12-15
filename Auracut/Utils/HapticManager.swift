import UIKit

/// Centralized haptic feedback controller for timeline snap points, trims, and keyframe ticks.
@MainActor
public final class HapticManager {
    public static let shared = HapticManager()

    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let selectionGenerator = UISelectionFeedbackGenerator()
    private let notificationGenerator = UINotificationFeedbackGenerator()

    private init() {
        prepare()
    }

    public func prepare() {
        lightImpact.prepare()
        mediumImpact.prepare()
        selectionGenerator.prepare()
        notificationGenerator.prepare()
    }

    public func snapTick() {
        lightImpact.impactOccurred(intensity: 0.75)
        lightImpact.prepare()
    }

    public func clipAction() {
        mediumImpact.impactOccurred(intensity: 0.85)
        mediumImpact.prepare()
    }

    public func selectionChanged() {
        selectionGenerator.selectionChanged()
        selectionGenerator.prepare()
    }

    public func notifySuccess() {
        notificationGenerator.notificationOccurred(.success)
        notificationGenerator.prepare()
    }

    public func notifyWarning() {
        notificationGenerator.notificationOccurred(.warning)
        notificationGenerator.prepare()
    }

    public func notifyError() {
        notificationGenerator.notificationOccurred(.error)
        notificationGenerator.prepare()
    }
}
