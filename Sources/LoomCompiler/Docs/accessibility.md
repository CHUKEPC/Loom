# Accessibility

What VoiceOver reads and does: labels, values, roles, custom actions and rows. Read it before you ship a screen with controls whose meaning is not their visible text.

[Rules](#rules) · [Modifiers](#modifiers) · [VoiceOver for rows](#voiceover-for-rows)

## Rules

1. Label every control whose meaning is not its visible text: toggles, sliders, text fields and image-only buttons.
2. A tappable view is one VoiceOver element. Its label is its first text, the other texts are its value, and Press runs its `onTap`.
3. Give a value that changes (a slider, a progress bar) an `accessibilityValue` in words.
4. Actions that need a gesture (swipe actions, reorder, a menu) need a VoiceOver path too: `onMenu` is "show menu", `.reveal` and `.onMove` add their own actions, anything else takes `accessibilityAction`.
5. `accessibility(role: "none")` hides decoration from VoiceOver.

```loom
state alerts = true
state volume = 40

VStack(spacing: 12) {
    HStack { Text("Alerts"); Spacer(); Toggle(isOn: $alerts).accessibilityLabel("Alerts") }
    Slider(value: $volume, min: 0, max: 100).accessibilityLabel("Volume").accessibilityValue("\(round(volume)) percent")
    Button { Image("trash") }.onTap { emit("delete") }.accessibilityLabel("Delete")
}.padding(16)
```

## Modifiers

### accessibility

`accessibility("label", role:, value:, help:, selected:, unclippedFrame:)` (also `accessibilityLabel`, `label`; `accessibilityRole`, `accessibilityValue`, `accessibilityHelp`, `accessibilitySelected`)

Sets what VoiceOver reads. `role` is `"button"`, `"checkBox"`, `"radioButton"`, `"staticText"`, `"link"`, `"image"`, `"slider"`, `"levelIndicator"`, `"progressIndicator"`, `"group"`, `"groupWithChildren"` (a named group with its children), `"sensitive"` (text shown to accessibility only while VoiceOver runs, for secrets) or `"none"` (hides the view and its subtree).
`selected` exposes the selected state separately from the value.
An app-trusted element can set `unclippedFrame: true` (`accessibilityUnclippedFrame`) to report its whole frame while partly visible.

### accessibilityAction

`accessibilityAction("Name") { actions }` (`onAccessibilityAction`): a VoiceOver custom action. A list of names adds one action per name, and the block gets `action`, the index of the chosen name: `.accessibilityAction([l10n("Common.Previous"), l10n("Common.Next")]) { step(action == 0 ? -1 : 1) }`.

### onAccessibilityPress

`onAccessibilityPress { actions }` sets the default press action of an app-trusted element when it differs from `onTap`.

## VoiceOver for rows

A tappable view is one element: its label is the first text inside (or its own label), the other texts are its value, a descendant's `help:` is its help. It is a check box or radio button with a 0/1 value when it holds a `Toggle` or a view with that role, and `disabled(true)` reports it disabled. Press runs `onTap`, show menu runs `onMenu`.
Two rows with the same label get the preceding header as a prefix; trailing chevrons are dropped. A markdown text that is one link is a link; other links are its children. Movable rows get Move Up and Move Down actions.
