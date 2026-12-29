pragma Singleton
import QtQuick
import "UiCatalog.js" as UiCatalog

QtObject {
    // Fallback accentSeed before generated theme overrides.
    readonly property string defaultAccentSeed: "#ffffff"

    // Fallback accentDark before generated theme overrides.
    readonly property color defaultAccentDark: "#ffffff"

    // Fallback accentLight before generated theme overrides.
    readonly property color defaultAccentLight: "#414141"

    // Fallback border before generated theme overrides.
    readonly property string defaultBorder: "transparent"

    // Fallback borderWidth before generated theme overrides.
    readonly property int defaultBorderWidth: 0

    // Workarea edge emphasis (border and shadow where shell chrome meets workarea).
    readonly property int workareaBorderWidth: 2
    readonly property color workareaBorderColorDark: "#333333"
    readonly property color workareaBorderColorLight: "#dddddd"
    readonly property color workareaShadowColorDark: "#000000"
    readonly property color workareaShadowColorLight: "#000000"
    readonly property real workareaShadowDarkOpacity: 0.42
    readonly property real workareaShadowLightOpacity: 0.18
    readonly property real workareaShadowDepth: 14
    readonly property real workareaShadowBlur: 0.55
    readonly property int workareaShadowMargin: 16

    // Shared tooltip policy tokens (workarea status-bar flare vs in-layer floating bubble).
    readonly property int tooltipShowDelayMs: 400
    readonly property int tooltipGraceDelayMs: 120
    readonly property int tooltipWarmDelayMs: 300
    readonly property int workareaTooltipAreaHeight: 220
    readonly property int workareaTooltipMaxWidth: 500
    readonly property int workareaTooltipPaddingX: 22
    readonly property int workareaTooltipPaddingY: 12
    readonly property int workareaTooltipMenuPaddingY: 8
    readonly property int floatingTooltipMaxWidth: 400
    readonly property int floatingTooltipMinWidth: 48
    readonly property int floatingTooltipPaddingX: 12
    readonly property int floatingTooltipPaddingY: 8
    readonly property int floatingTooltipOffset: 6
    readonly property int floatingTooltipBorderWidth: 2
    readonly property real floatingTooltipBorderDarkOpacity: 0.14
    readonly property real floatingTooltipBorderLightOpacity: 0.12

    // Shared dropdown indicator policy tokens.
    readonly property string dropdownArrowIcon: UiCatalog.icons.dropdown
    readonly property int dropdownArrowSizeDelta: 4

    // Fallback gap before generated theme overrides.
    readonly property int defaultGap: 4

    // Fallback pad before generated theme overrides.
    readonly property int defaultPad: 10

    // Fallback font before generated theme overrides.
    readonly property string defaultFont: "sans-serif"

    // Fallback fontSize before generated theme overrides.
    readonly property int defaultFontSize: 14

    // Light palette surfaceInk color.
    readonly property color surfaceInkLight: "#ffffff"

    // Dark palette surfaceInk color.
    readonly property color surfaceInkDark: "#000000"

    // Light palette surfaceSoft color.
    readonly property color surfaceSoftLight: "#d6d6d6"

    // Dark palette surfaceSoft color.
    readonly property color surfaceSoftDark: "#171717"

    // Light palette surfaceSlate color.
    readonly property color surfaceSlateLight: "#bebebe"

    // Dark palette surfaceSlate color.
    readonly property color surfaceSlateDark: "#232323"

    // Light palette surfaceDark color.
    readonly property color surfaceDefaultLight: "#eeeeee"

    // Dark palette surfaceDark color.
    readonly property color surfaceDefaultDark: "#0b0b0b"

    // Light palette onAccent color.
    readonly property color onAccentLight: "#ffffff"

    // Dark palette onAccent color.
    readonly property color onAccentDark: "#000000"

    // Light palette fgMuted color.
    readonly property color fgMutedLight: "#99000000"

    // Dark palette fgMuted color.
    readonly property color fgMutedDark: "#80ffffff"

    // Light palette hoverInk color.
    readonly property color hoverInkLight: "#e9e9e9"

    // Dark palette hoverInk color.
    readonly property color hoverInkDark: "#202020"

    // Light palette hoverSoft color.
    readonly property color hoverSoftLight: "#c0c0c0"

    // Dark palette hoverSoft color.
    readonly property color hoverSoftDark: "#333333"

    // Light palette hoverSlate color.
    readonly property color hoverSlateLight: "#a8a8a8"

    // Dark palette hoverSlate color.
    readonly property color hoverSlateDark: "#3b3b3b"

    // Light palette hoverDark color.
    readonly property color hoverDefaultLight: "#d7d7d7"

    // Dark palette hoverDark color.
    readonly property color hoverDefaultDark: "#2b2b2b"

    // Light palette overlayInk color.
    readonly property color overlayInkLight: "#000000"

    // Dark palette overlayInk color.
    readonly property color overlayInkDark: "#ffffff"

    // Light palette guideNavigation color.
    readonly property color guideNavigationLight: "#285786"

    // Dark palette guideNavigation color.
    readonly property color guideNavigationDark: "#8bb9e8"

    // Light palette guideActions color.
    readonly property color guideActionsLight: "#3d6536"

    // Dark palette guideActions color.
    readonly property color guideActionsDark: "#a7c4a0"

    // Light palette guideEditing color.
    readonly property color guideEditingLight: "#694581"

    // Dark palette guideEditing color.
    readonly property color guideEditingDark: "#c6aedb"

    // Light palette guideReading color.
    readonly property color guideReadingLight: "#70501f"

    // Dark palette guideReading color.
    readonly property color guideReadingDark: "#d9bd8c"

    // Light palette danger color.
    readonly property color dangerLight: "#b32020"

    // Dark palette danger color.
    readonly property color dangerDark: "#ff6b6b"

    // Light palette dangerFill color.
    readonly property color dangerFillLight: "#b32020"

    // Dark palette dangerFill color.
    readonly property color dangerFillDark: "#e05555"

    // Light palette warning color.
    readonly property color warningLight: "#805600"

    // Dark palette warning color.
    readonly property color warningDark: "#ffaa00"

    // Light palette success color.
    readonly property color successLight: "#356329"

    // Dark palette success color.
    readonly property color successDark: "#98c379"

    // Light palette info color.
    readonly property color infoLight: "#285786"

    // Dark palette info color.
    readonly property color infoDark: "#8bb9e8"

    // Foreground colors rendered on top of solid semantic status fills.
    readonly property color dangerOnFillLight: "#ffffff"
    readonly property color dangerOnFillDark: "#000000"
    readonly property color warningOnFillLight: "#ffffff"
    readonly property color warningOnFillDark: "#000000"
    readonly property color successOnFillLight: "#ffffff"
    readonly property color successOnFillDark: "#000000"
    readonly property color infoOnFillLight: "#ffffff"
    readonly property color infoOnFillDark: "#000000"

    // Semantic surface, border, and status tint opacities.
    readonly property real surfaceQuietOpacity: 0.05
    readonly property real surfaceControlOpacity: 0.08
    readonly property real surfaceCardOpacity: 0.38
    readonly property real surfaceCardHighlightOpacity: 0.62
    readonly property real borderSubtleLightOpacity: 0.12
    readonly property real borderSubtleDarkOpacity: 0.14
    readonly property real statusBgLightOpacity: 0.12
    readonly property real statusBgDarkOpacity: 0.16

    // Shared control sizing, border, and interaction defaults.
    readonly property int compactControlHeight: 28
    readonly property int iconXsDelta: 2
    readonly property int iconSmDelta: 4
    readonly property int iconMdDelta: 6
    readonly property int iconLgDelta: 10
    readonly property int iconXlDelta: 14
    readonly property int minControlBorderWidth: 2
    readonly property int defaultControlBorderWidth: 2
    readonly property int borderWidthHairline: 2
    readonly property real controlHoverScaleDelta: 0.05
    readonly property real controlHoverScaleDeltaStrong: 0.10
    readonly property real controlPressScaleDelta: 0.03
    readonly property real disabledOpacity: 0.50

    // Light palette workspaceDot color.
    readonly property color workspaceDotLight: "#a0a0a0"

    // Dark palette workspaceDot color.
    readonly property color workspaceDotDark: "#424242"

    // Light palette description text.
    readonly property color fgDescriptionLight: "#595959"

    // Opacity for onAccentMuted.
    readonly property real onAccentMutedOpacity: 0.7

    // Opacity for fgDim.
    readonly property real fgDimOpacity: 0.8

    // Opacity for scrollbarIdle.
    readonly property real scrollbarIdleOpacity: 0.4

    // Opacity for scrollbarHover.
    readonly property real scrollbarHoverOpacity: 0.7

    // Scale factor from the runtime base radius.
    readonly property real radiusFactor: 1.0

    // Scale factor from the runtime base radius.
    readonly property real largeRadiusFactor: 4 / 3

    // Scale factor from the runtime base radius.
    readonly property real hugRadiusFactor: 7 / 3

    // Scale factor from the runtime base radius.
    readonly property real giantRadiusFactor: 4.0

    // Shared shellTransitionBlack token.
    readonly property color shellTransitionBlack: "#000000"

    // Shared spaceXs token.
    readonly property int spaceXs: 6

    // Shared spaceSm token.
    readonly property int spaceSm: 10

    // Shared spaceMd token.
    readonly property int spaceMd: 16

    // Shared spaceLg token.
    readonly property int spaceLg: 22

    // Shared spaceXl token.
    readonly property int spaceXl: 32

    // Shared panelPadding token.
    readonly property int panelPadding: 28

    // Shared cardPadding token.
    readonly property int cardPadding: 22

    // Shared controlHeight token.
    readonly property int controlHeight: 38

    // Shared comfortableControlHeight token.
    readonly property int comfortableControlHeight: 44

    // Shared sectionGap token.
    readonly property int sectionGap: 28

    // TopBar layout geometry.
    readonly property int topBarTopPadding: 4
    readonly property int topBarBottomPadding: 4
    readonly property real topBarMinContentHeight: 30
    readonly property real topBarFontHeightFactor: 2.3

    // Level OSD layout geometry.
    readonly property int levelOsdPadding: 8
    readonly property real levelOsdMinWidth: 240
    readonly property real levelOsdFontWidthFactor: 22
    readonly property real levelOsdMinHeight: 36
    readonly property real levelOsdFontHeightFactor: 2.4

    // Dock & Taskbar layout geometry.
    readonly property int dockIconBaselineOffset: 17
    readonly property real taskbarFontHeightFactor: 1.8

    // HakuMenu layout geometry (top, bottom, left, right padding and screen-size ratios).
    readonly property int hakuMenuTopPadding: 30
    readonly property int hakuMenuBottomPadding: 30
    readonly property int hakuMenuLeftPadding: 30
    readonly property int hakuMenuRightPadding: 30
    readonly property real hakuMenuWidthRatio: 0.40
    readonly property real hakuMenuGeneralWidthRatio: 0.38
    readonly property real hakuMenuThemeWidthRatio: 0.49
    readonly property real hakuMenuMaxWidthRatio: 0.42
    readonly property real hakuMenuHeightRatio: 0.42
    readonly property real hakuMenuThemeHeightRatio: 0.48
    readonly property real controlCenterWidthRatio: 0.45
    readonly property real controlCenterHeightRatio: 0.39
    readonly property real taskManagerMiniWidthRatio: 0.43
    readonly property real taskManagerMiniHeightRatio: 0.398
    readonly property real taskManagerMiniLeftColumnRatio: 0.34
    readonly property real taskMetricPillHeightFactor: 3.7
    readonly property int taskMetricPillPaddingX: 24
    readonly property real taskMetricPillIconFactor: 2.35
    readonly property real taskMetricPillValueFactor: 1.4
    readonly property real hakuMenuMinWidth: 680
    readonly property real hakuMenuMinHeight: 450

    // Dashboard layout geometry.
    readonly property real dashboardWidth: 960
    readonly property real dashboardHeight: 540

    // Action Layer layout geometry, spacing, and icon proportions.
    readonly property int actionLayerPadding: 32
    readonly property int actionLayerSectionSpacing: 20
    readonly property int actionLayerListSpacing: 8
    readonly property int actionLayerButtonHeight: 54
    readonly property int actionLayerButtonPaddingX: 20
    readonly property int actionLayerButtonSpacing: 16
    readonly property int actionLayerIconOffset: 8
    readonly property int actionLayerHeaderIconOffset: 10
    readonly property real actionLayerOptionWidthRatio: 0.48
    readonly property real actionLayerOptionMinWidth: 560
    readonly property real actionLayerOptionMaxWidth: 880
    readonly property real actionLayerOptionHeightRatio: 0.50
    readonly property real actionLayerOptionMinHeight: 440
    readonly property real actionLayerOptionMaxHeight: 640
    readonly property real actionLayerEmojiWidthRatio: 0.50
    readonly property real actionLayerEmojiMinWidth: 640
    readonly property real actionLayerEmojiMaxWidth: 820
    readonly property real actionLayerEmojiHeightRatio: 0.64
    readonly property real actionLayerEmojiMinHeight: 580
    readonly property real actionLayerEmojiMaxHeight: 740
    readonly property real actionLayerExitWidthRatio: 0.56
    readonly property real actionLayerExitMinWidth: 640
    readonly property real actionLayerExitMaxWidth: 980
    readonly property real actionLayerExitHeightRatio: 0.64
    readonly property real actionLayerExitMinHeight: 500
    readonly property real actionLayerExitMaxHeight: 800
    readonly property int actionLayerExitHeaderHeight: 38
    readonly property int actionLayerExitRowHeight: 48
    readonly property int actionLayerExitButtonMinWidth: 196
    readonly property real actionLayerPowerWidthRatio: 0.78
    readonly property real actionLayerPowerMinWidth: 820
    readonly property real actionLayerPowerMaxWidth: 1200
    readonly property real actionLayerPowerHeight: 210
    readonly property real actionLayerPowerVerticalWidth: 180
    readonly property real actionLayerPowerVerticalHeight: 540
    readonly property int actionLayerPowerSpacing: 16
    readonly property int actionLayerPowerTileSpacing: 10
    readonly property real actionLayerPowerIconFactor: 3.1

    // Agent layer bottom-edge trigger and panel layout geometry.
    readonly property real agentTriggerWidthRatio: 0.20
    readonly property int agentTriggerHeight: 4
    readonly property real agentPanelWidthRatio: 0.504
    readonly property real agentPanelHeightRatio: 0.55
    readonly property real agentPanelMinWidth: 540
    readonly property real agentPanelMinHeight: 380
    // Window titlebar traffic-light button colors (Kitty Gruvbox palette).
    readonly property color windowCloseColorDark: "#fb4934"
    readonly property color windowMinimizeColorDark: "#fabd2f"
    readonly property color windowMaximizeColorDark: "#b8bb26"
    readonly property color windowCloseColorLight: "#9d0006"
    readonly property color windowMinimizeColorLight: "#b57614"
    readonly property color windowMaximizeColorLight: "#79740e"
}
