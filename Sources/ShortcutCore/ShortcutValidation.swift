import Foundation

/// Pure shortcut assignment and Edit Mode modifier collision checks.
/// Extracted from `AppState` so the rules stay unit-testable in `ShortcutCoreTests`.
enum ShortcutValidation {
    /// Validates assigning `binding` to `role` against the other configured bindings
    /// and any active manual Edit Mode modifier (`nil` when Edit Mode is off or automatic).
    static func validateAssignment(_ binding: ShortcutBinding,
                                   for role: ShortcutRole,
                                   hold: ShortcutBinding,
                                   toggle: ShortcutBinding,
                                   copyAgain: ShortcutBinding,
                                   activeManualEditModeModifier: ShortcutModifiers?) -> String? {
        switch role {
        case .hold:
            if binding.conflicts(with: toggle) {
                return "Hold and tap shortcuts must be distinct."
            }
            if binding.conflicts(with: copyAgain) {
                return "This shortcut is already used by Paste Again."
            }
            return nil

        case .toggle:
            if binding.conflicts(with: hold) {
                return "Hold and tap shortcuts must be distinct."
            }
            if binding.conflicts(with: copyAgain) {
                return "This shortcut is already used by Paste Again."
            }
            return nil

        case .copyAgain:
            if binding.conflicts(with: hold) {
                return "Paste Again cannot share a shortcut with Hold to Talk."
            }
            if binding.conflicts(with: toggle) {
                return "Paste Again cannot share a shortcut with Tap to Toggle."
            }
            // Only collide with the Edit Mode extra modifier when manual Edit Mode is active;
            // in automatic mode or with Edit Mode off that picker is hidden and unused.
            if let manualModifier = activeManualEditModeModifier,
               !manualModifier.isEmpty,
               !effectiveModifiers(for: binding).isDisjoint(with: manualModifier) {
                return "Paste Again cannot share the Edit Mode modifier."
            }
            return nil
        }
    }

    /// Returns a collision description when a manual Edit Mode `modifier` overlaps
    /// an active shortcut binding.
    static func manualEditModeModifierCollision(for modifier: ShortcutModifiers,
                                                hold: ShortcutBinding,
                                                toggle: ShortcutBinding,
                                                copyAgain: ShortcutBinding) -> String? {
        guard !modifier.isEmpty else { return nil }
        func collisionMessage(_ binding: ShortcutBinding, noun: String) -> String? {
            let usedModifiers = effectiveModifiers(for: binding)
            guard !usedModifiers.isDisjoint(with: modifier) else { return nil }
            if binding.kind == .modifierKey && usedModifiers == modifier {
                return "That modifier is already \(noun)."
            }
            return "That modifier is already part of \(noun)."
        }

        if !hold.isDisabled, let message = collisionMessage(hold, noun: "the hold shortcut") {
            return message
        }
        if !toggle.isDisabled, let message = collisionMessage(toggle, noun: "the tap shortcut") {
            return message
        }
        if !copyAgain.isDisabled, let message = collisionMessage(copyAgain, noun: "the Paste Again shortcut") {
            return message
        }
        return nil
    }

    private static func effectiveModifiers(for binding: ShortcutBinding) -> ShortcutModifiers {
        guard !binding.isDisabled else { return [] }
        var modifiers = binding.modifiers
        if let exact = binding.exactModifierKeyCodes {
            modifiers.formUnion(ShortcutBinding.modifiers(for: exact))
        }
        if binding.kind == .modifierKey,
           let primaryModifier = ShortcutBinding.modifier(forKeyCode: binding.keyCode) {
            modifiers.insert(primaryModifier)
        }
        return modifiers
    }
}
