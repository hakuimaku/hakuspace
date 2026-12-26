# Hikai UI Kit

Import once in any component under `components/<feature>/`:

```qml
import "../ui" as UI
```

Use these primitives instead of hand-rolling `Rectangle` + `MouseArea` controls or importing another feature directory.

## Primitives

| Component | Variants / Tones | Key properties | Signals |
| --- | --- | --- | --- |
| `UI.Button` | `variant`: `tonal` (default), `accent`, `danger`, `ghost`, `pill`; `size`: `sm`, `md` (default), `lg` | `text`, `icon`, `iconSize`, `fontWeight`, `horizontalPadding`, `contentSpacing`, `iconOnly`, `hoverScale`, `tooltip`, `tooltipImmediate`, `reducedMotion`, `selected`, `enabled`, `bordered`, `borderWidth`, `borderColor`, `focusBorderColor` | `clicked()` (from `MorphButton`) |
| `UI.Dropdown` | `compact`, `compactTrigger`, `pill`, `opensAbove`, `searchable`, `popupFadeOnly` | `options` (`required`, accepts scalars or `{ value, label, subtitle, icon, group }`), `value`, `previewValue`, `placeholder`, `searchPlaceholder`, `centerTitle`, `optionTitleWidth`, `showTriggerSubtitle`, `hoverScale`, `popupWidth`, `popupParent` (falls back to ancestor `popupHost`), `shortcutTarget`, `loading`, `statusMessage`, `popupOpen`, `bordered`, `borderWidth`, `borderColor`, `focusBorderColor` | `chosen(value)`, `refreshRequested()` |
| `UI.Banner` | `tone`: `info` (default), `warning`, `danger`, `success`; `variant`: `inline` (default), `card` | `emphasized`, `icon`, `showIcon`, `title`, `message`, `actionText`, `dismissible`, `clickable`, `reducedMotion`, `hoverScale` (bounded to an 8px visual expansion cap), `bordered`, `borderWidth`, `borderColor`, default `extraContent` | `actionClicked()`, `dismissed()`, `clicked()` |
| `UI.SegmentedControl` | `compact`, `pill` | `options` (`required`), `value`, `hoverScale`, `shortcutTarget`, `bordered`, `borderWidth`, `borderColor` | `chosen(value)` |
| `UI.TextField` | `compact`, `pill` | `text`, `placeholderText`, `leadingIcon`, `leadingIconFontFamily`, `clearable`, `clearOnEscape`, `readOnly`, `echoMode`, `validator`, `maximumLength`, `accessibleName`, `shortcutTarget`, `inputFocused`, `inputItem`, `bordered`, `borderWidth`, `borderColor`, `focusBorderColor` | `accepted()`, `nextRequested()`, `escapeRequested()`, `cleared()` |
| `UI.SearchField` | extends `UI.TextField` | Pre-configured search icon, clearable behavior; follows `Theme.radiusMd` by default (`pill: false`, overridable) | Inherited from `UI.TextField` |
| `UI.Card` | `highlighted`, `bordered` | `title`, `subtitle`, `padding`, `contentSpacing`, `borderWidth`, `borderColor`, default `content` | - |
| `UI.Switch` | - | `text`, `checked`, `disabledOpacity`, `playSound`, `hoverScale`, `shortcutTarget`, `controlItem`, `borderWidth`, `borderColor`, `focusBorderColor` | `toggled(value)` |
| `UI.Slider` | - | `trackHeight`, `markerValue`, `markerHeight`, `trackColor`, `playSound`, `animateStepsWhilePressed`, `shortcutTarget` | From `Controls.Slider` |
| `UI.Tooltip` | - | Alias for `Base.FloatingTooltip` (`target`, `boundsItem`, `text`, `active`, `immediate`, `delayMs`, `placement`, `offset`, `horizontalAlignment`, `fadeDuration`, `enterDuration`, `exitDuration`) | - |
| `UI.ScrollBar` | - | Alias for `Motion.HScrollBar` (`reservedGutter`, `policy`) | - |
| `UI.Badge` | `tone`: `neutral` (default), `accent`, `info`, `warning`, `danger`, `success`; `emphasized`, `pill` (`true` by default) | `text`, `icon`, `horizontalPadding`, `verticalPadding`, `bordered`, `borderWidth`, `borderColor` | - |

> **Settings adapter**: Inside Settings pages, `components/settings/SettingsChoiceRow.qml` wraps `UI.Dropdown` with Settings keyboard-navigation metadata (`settingsNavItem`, `settingsNavOwnsVertical`/`Horizontal`, `triggerCenterTitle`).
> **Popup host resolution**: When `popupParent` is not set on `UI.Dropdown`, it walks up the parent chain looking for an ancestor exposing `popupHost` before falling back to the overlay root.

## Copy-paste examples

```qml
UI.Button {
    variant: "accent"
    size: "md"
    icon: "󰆓"
    text: "Save"
    tooltip: "Apply changes"
    onClicked: root.save()
}

UI.Dropdown {
    width: 240
    options: [
        { value: "dark", label: "Dark" },
        { value: "light", label: "Light" }
    ]
    value: root.mode
    searchable: true
    onChosen: value => root.setMode(value)
}

UI.Banner {
    width: parent.width
    tone: "warning"
    variant: "card"
    title: "Restart required"
    message: "Apply this change on next session."
    actionText: "Restart"
    dismissible: true
    onActionClicked: root.restart()
}

UI.Card {
    width: parent.width
    title: "Audio"
    subtitle: "Output preferences"
    UI.Switch {
        text: "Mute on lock"
        checked: root.muteOnLock
        onToggled: value => root.muteOnLock = value
    }
    UI.Slider {
        from: 0; to: 100; value: root.volume
    }
}
```

## Semantic tokens (`Theme.*`)

Defined in `config/Design.qml` and exposed through `services/Theme.qml` (reactive across dark/light mode):

- **Surfaces:** `Theme.surfaceQuiet`, `Theme.surfaceControl`, `Theme.surfaceControlHover` (no-brighten alias matching `Theme.surfaceControl` tint opacity), `Theme.surfaceCard`, `Theme.surfaceCardHighlight`, `Theme.surfaceElevated`
- **Borders:** `Theme.borderSubtle`, `Theme.borderFocus`, `Theme.controlBorderWidth` (`>= 2px`), `Theme.borderWidthHairline` (`>= 2px`)
- **Status:** `Theme.info`, `Theme.warning`, `Theme.danger`, `Theme.dangerFill`, `Theme.success`
- **Status backgrounds:** `Theme.infoBg`, `Theme.warningBg`, `Theme.dangerBg`, `Theme.successBg`
- **Status foregrounds (on filled surfaces):** `Theme.onInfoColor`, `Theme.onWarningColor`, `Theme.onDangerColor`, `Theme.onSuccessColor`
- **Typography & icons:** `Theme.fontXs`, `Theme.fontSm`, `Theme.fontMd`, `Theme.fontLg`, `Theme.fontTitle`, `Theme.iconXs`, `Theme.iconSm`, `Theme.iconMd`, `Theme.iconLg`, `Theme.iconXl`
- **Dropdown indicator:** `Theme.dropdownArrowIcon`, `Theme.dropdownArrowFontFamily`, `Theme.dropdownArrowPixelSize`
- **Radius:** `Theme.radiusSm`, `Theme.radiusMd`, `Theme.radiusLg`
- **Interaction & sizing:** `Theme.compactControlHeight`, `Theme.controlHeight`, `Theme.comfortableControlHeight`, `Theme.controlHoverScaleDelta` (`0.05` -> `1.05x`), `Theme.controlHoverScaleDeltaStrong` (`0.10` -> `1.10x`), `Theme.hoverScaleDelta(level)`, `Theme.controlPressScaleDelta`, `Theme.disabledOpacity`

## Conventions for `components/ui/`

- **Ink interaction rules:** Use solid surfaces with subtle tint and rare borders (`bordered: false` by default; focus/explicit borders use `>= 2px` via `Theme.controlBorderWidth`). Selected/active states fill with `Theme.accent` (or `Theme.dangerFill` for danger). Hover never brightens the background - use `hoverScale`: `"normal"` (`1.05x`), `"strong"` (`1.10x`), or `"none"` (`1.0x`), resolved through `Theme.hoverScaleDelta(level)`.
- Always alias Qt Quick Controls (`import QtQuick.Controls as Controls`) so `Button`, `Slider`, `Switch`, `TextField`, and `ScrollBar` never shadow UI Kit types. Reference sibling primitives with `import "." as UI`.
- Never name a custom property `on<Capital>` (for example, prefer `toneTextColor` over `onToneColor`) to avoid QML signal-handler collisions and broken bindings.
- Export every `.qml` file in `components/ui/qmldir`.
- After adding files under `src/home/.config/quickshell/hakuspace/`, run `bash scripts/link.sh quickshell`.
