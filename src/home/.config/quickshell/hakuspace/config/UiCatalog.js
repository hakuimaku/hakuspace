.pragma library

// HakuMenu

// Shared Task Manager category and action glyphs.
var taskManagerIcons = { menu: "", overview: "", cpu: "", memory: "", gpu: "󰢮", disk: "󰋊", network: "󰖩", pin: "󰐃", open: "󰏌", recall: "󰕌", trash: "󰆴" }

// Static hakuMenuModes presentation entries.
var hakuMenuModes = [
    { key: "general", icon: "", label: "General" },
    { key: "drun", icon: "", label: "Apps" },
    { key: "theme", icon: "", label: "Theme" }
]

// Hikai-only shell controls remain separate from editable custom actions.
var hakuMenuGeneralItems = [
    { id: "static-wifi", label: "Wifi", icon: "󰖩", action: "settings", settingsCategory: "Wi-Fi" },
    { id: "static-bluetooth", label: "Bluetooth", icon: "󰂯", action: "settings", settingsCategory: "Bluetooth" },
    { id: "static-disk-manager", label: "Disk Manager", icon: "󰋊", command: ["gparted"] },
    { id: "static-storage-manager", label: "Storage Manager", icon: "󰃢", command: ["kitty", "--class", "ncdu", "-e", "sudo", "ncdu", "/"] },
    { id: "static-audio-control", label: "Audio Control", icon: "", action: "settings", settingsCategory: "Sound" },
    { id: "static-shell-switcher", label: "Change Shell", icon: "", action: "shellSwitcher", command: ["shell_switcher.sh", "--global"] },
    { id: "static-task-manager", label: "Task Manager", icon: "", action: "taskManager" },
    { id: "static-settings", label: "Settings", icon: "", action: "settings" }
]

// Shared explicit status-edge targets use the existing layout transaction.
var statusBarLayouts = [{value: "topbar", label: "Topbar"}, {value: "leftbar", label: "Leftbar"}, {value: "taskbar", label: "Taskbar"}]

// Static hakuMenuThemeItems presentation entries.
var hakuMenuThemeItems = [
    { label: "Change Theme", icon: "", action: "Change Theme", toggle: false, showState: false, statePath: "", stateKind: "bool" },
    { label: "Change Wallpaper", icon: "󰏜", action: "Change Wallpaper", toggle: false, showState: false, statePath: "", stateKind: "bool" },
    { label: "Cava Underbar", icon: "󰝚", action: "Cava Underbar", toggle: true, showState: true, stateKey: "stateCavaEnabled", stateKind: "bool" },
    { label: "Cava Dynamic Position", icon: "󰝚", action: "Cava Dynamic Position", toggle: true, showState: true, stateKey: "stateCavaDynamicPosition", stateKind: "bool" },
    { label: "Cava Color Mode", icon: "󰝚", action: "Cava Color Mode", toggle: true, showState: true, stateKey: "stateCavaColorMode", stateKind: "cavaColor" },
    { label: "Desktop Icons", icon: "", action: "Desktop Icons", toggle: true, showState: true, stateKey: "stateDesktopIconsEnabled", stateKind: "bool" },
    { label: "Dockbar", icon: "󰧨", action: "Dockbar", toggle: true, showState: true, chromeKey: "dockbar" },
    { label: "Auto Random Wallpaper", icon: "", action: "Auto Random Wallpaper", toggle: true, showState: true, stateKey: "randomWallpaper", stateKind: "bool" },
    { label: "Dark / Light Mode", icon: "󰔎", action: "colorMode", toggle: true, showState: true, stateKind: "colorMode" },
    { label: "Shell Layout", icon: "󰍜", action: "layout", shellLayoutSwitch: true },
    { label: "Cava Position", icon: "󰝚", action: "cavaPosition", cavaPositionSwitch: true },
    { label: "Shell Backend", icon: "󰆧", action: "Shell Backend", toggle: false, showState: false, stateKey: "stateShellBackend", stateKind: "backend", backendSwitch: true }
]

// Action Menu

// Static actionMenuThemeItems presentation entries.
var actionMenuThemeItems = [
    {
        id: "font",
        icon: "",
        label: "Font family",
        secondaryKey: "fontFamily",
        page: "pages/ThemeFontPage.qml"
    },
    {
        id: "size",
        icon: "",
        label: "Font size",
        secondaryKey: "fontSize", secondarySuffix: " px",
        page: "pages/ThemeFontSizePage.qml"
    },
    {
        id: "accent",
        icon: "",
        label: "Accent color",
        secondaryKey: "accent",
        page: "pages/ThemeAccentPage.qml"
    },
    {
        id: "niriAnimation",
        icon: "󰤕",
        label: "Niri Animation",
        secondary: "Window transitions",
        page: "pages/NiriAnimationPage.qml"
    }
]

function accentPresetsForMode(isLight) {
    var palette = isLight ? [
        ["Ink Black", "18181B"],
        ["Graphite", "4B5563"],
        ["Cobalt", "2556A6"],
        ["Deep Teal", "0F766E"],
        ["Forest", "257A4B"],
        ["Olive", "4D6B2A"],
        ["Ochre", "B4690E"],
        ["Terracotta", "C2412D"],
        ["Crimson", "B8293D"],
        ["Berry Rose", "BE2B62"],
        ["Plum", "7E3AF2"],
        ["Royal Indigo", "4338CA"]
    ] : [
        ["White (Ink)", "FFFFFF"],
        ["Silver", "BFC9D1"],
        ["Slate Blue", "7FA2E0"],
        ["Teal", "6EC6C1"],
        ["Mint", "8FD19E"],
        ["Sage", "B5C99A"],
        ["Amber", "F2C14E"],
        ["Peach", "FF9E80"],
        ["Coral Red", "F27474"],
        ["Rose", "F48FB1"],
        ["Lavender", "D6A2E8"],
        ["Indigo", "A694F5"]
    ]
    return [{ isPicker: true, label: "Pick Color", secondary: "[Press Enter]", icon: "󰈊", hex: "" }].concat(
        palette.map(function(entry) {
            return { isPicker: false, label: entry[0], secondary: "#" + entry[1], icon: "", hex: "#" + entry[1] }
        }))
}

var accentPresets = accentPresetsForMode(false)

// Offered font sizes in their visual order.
var fontSizePresets = [10, 12, 14, 16, 18]

// Power menu actions in their display order.
var actionMenuPowerActions = [
    { id: "suspend", icon: "󰒲", label: "Suspend", danger: false },
    { id: "reboot", icon: "", label: "Reboot", danger: true },
    { id: "poweroff", icon: "⏻", label: "Poweroff", danger: true },
    { id: "hibernate", icon: "󰤄", label: "Hibernate", danger: false },
    { id: "lock", icon: "󱅞", label: "Lock", danger: false },
    { id: "logout", icon: "󰗽", label: "Logout", danger: false }
]

// Recording modes resolved by the existing recording handlers.
var actionMenuRecordModes = [
    {
        id: "system-audio",
        icon: "󰕧",
        label: "Only Sound",
        secondary: "Screen + System Audio",
        isSubmenu: false
    },
    {
        id: "mic-system",
        icon: "󰍬",
        label: "Micro and Sound",
        secondary: "Screen + Mic + System",
        isSubmenu: true
    },
    {
        id: "no-audio",
        icon: "󰕭",
        label: "No Sound",
        secondary: "Video Only",
        isSubmenu: false
    }
]

// Wired display projection modes resolved by display_share_ctl.py.
var actionMenuDisplayShareModes = [
    {
        id: "pc-only",
        icon: "󰌢",
        label: "PC Screen Only",
        secondary: "Primary display only"
    },
    {
        id: "duplicate",
        icon: "󰍺",
        label: "Duplicate",
        secondary: "Mirror primary display"
    },
    {
        id: "extend",
        icon: "󰍹",
        label: "Extend",
        secondary: "Extend across displays"
    },
    {
        id: "second-only",
        icon: "󰹑",
        label: "Second Screen Only",
        secondary: "External display only"
    }
]

// Shell backends in their display order.
var actionMenuShellBackends = [
    {
        id: "classic",
        icon: "󰍹",
        label: "Classic",
        secondary: "Waybar · Rofi · SwayNC"
    },
    {
        id: "hikai",
        icon: "󰆧",
        label: "Hikai",
        secondary: "Quickshell"
    }
]

// Sidebar

// Utility rail tools in their display order.
var sidebarTools = [
    { key: "clipboard", icon: "󰅌", label: "Clipboard" },
    { key: "tempNote", icon: "󰏫", label: "Temp Note" },
    { key: "taskManager", icon: "", label: "Task Manager" }
]

// Hub top-grid actions; availability and state remain runtime-owned.
var controlCenterActions = [
    { key: "wifi", icon: "󰤨", label: "Wi-Fi", toggle: true },
    { key: "wifiExpand", icon: "▾", label: "Wi-Fi networks", toggle: false },
    { key: "bluetooth", icon: "󰂯", label: "Bluetooth", toggle: true },
    { key: "bluetoothExpand", icon: "󰍝", label: "Bluetooth devices", toggle: false },
    { key: "dnd", icon: "", label: "DND", toggle: true },
    { key: "idleInhibit", icon: "󰈈", label: "Keep Awake", toggle: true },
    { key: "nightLight", icon: "󰖔", label: "Night Light", toggle: true },
    { key: "dockbar", icon: "󰐃", label: "Dockbar", toggle: true },
    { key: "wallpaper", icon: "", label: "Wallpaper", toggle: false }
]

// Dashboard

// Widget identity and titles; QML retains implementation components.
var dashboardWidgets = [
    {
        key: "calendar",
        title: "Calendar"
    },
    {
        key: "devices",
        title: "Audio Mixer"
    },
    {
        key: "bio",
        title: "Bio"
    }
]

// Wallpaper

// Wallpaper media kinds in their tab order.
var wallpaperKinds = [
    {id: "static", name: "Images"},
    {id: "video", name: "Lively"}
]

// Video quality labels and preset identifiers.
var wallpaperVideoProfiles = [
    {label: "720p", shortLabel: "720p", description: "Save memory: 720p / 24 fps", value: "low-memory"},
    {label: "Screen", shortLabel: "Fit", description: "Match screen quality", value: "screen"},
    {label: "Original", shortLabel: "Full", description: "Original video quality", value: "original"}
]
