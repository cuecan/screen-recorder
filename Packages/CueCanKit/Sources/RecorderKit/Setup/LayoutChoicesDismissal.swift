// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import CoreGraphics

/// Whether a click closes the setup element's Layout choices: any click that lands outside them does,
/// as a menu closes.
public enum LayoutChoicesDismissal {
    /// - Parameters:
    ///   - point: Where the click landed, in the element's window.
    ///   - well: The well holding the choices, in the same coordinates. Until it's known, nothing closes.
    ///   - layoutButton: The Layout button, which opens and closes the choices itself: closing them here
    ///     too would have the button open them again on the same click.
    public static func closes(clickAt point: CGPoint, well: CGRect?, layoutButton: CGRect?) -> Bool {
        guard let well else { return false }
        if well.contains(point) { return false }
        if let layoutButton, layoutButton.contains(point) { return false }
        return true
    }
}
