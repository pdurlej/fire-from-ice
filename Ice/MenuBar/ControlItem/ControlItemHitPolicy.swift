//
//  ControlItemHitPolicy.swift
//  Ice
//

import CoreGraphics

/// Decides whether a click landed on one of Ice's own control items, which
/// handle the click themselves.
enum ControlItemHitPolicy {
    /// - Parameters:
    ///   - isAddedToMenuBar: Whether the item is currently in the menu bar. A
    ///     removed item keeps its last window frame, so the frame alone would
    ///     block clicks on what is now empty space.
    ///   - isExpanded: Whether the item is a section divider stretched to push
    ///     a hidden section off screen. Its frame then covers empty menu bar
    ///     space, which show-on-click must still handle.
    static func isHit(
        location: CGPoint,
        frame: CGRect?,
        isAddedToMenuBar: Bool,
        isExpanded: Bool
    ) -> Bool {
        guard isAddedToMenuBar, !isExpanded, let frame else {
            return false
        }
        return frame.contains(location)
    }
}
