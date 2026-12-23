.pragma library

var icons = {
    palette: "󰏘",
    general: "",
    brightness: "󰖨",
    volumeHigh: "",
    settings: "",
    shellZsh: "",
    refresh: "",
    fontSize: "",
    taskManager: "",
    memory: "",
    music: "",
    search: "",
    dashboard: "",
    hub: "",
    clock: "󰥔",
    volumeLow: "",
    volumeMedium: "",
    apps: "󰀻",
    font: "",
    video: "",
    wallpaper: "",
    edit: "󰏫",
    play: "",
    info: "",
    add: "",
    leaf: "",
    warning: "",
    shuffle: "",
    folder: "",
    menu: "",
    dropdown: "▾",
    caretUp: "",
    caretLeft: "",
    caretRight: "",
    bolt: "",
    bell: "",
    display: "",
    circle: "",
    terminal: "",
    bug: "",
    cube: "",
    spotify: "",
    bellOff: "",
    discord: "",
    balanced: "",
    browser: "",
    recordStop: "",
    temperature: "",
    window: "",
    cpu: "",
    layout: "",
    back: "",
    batteryFull: "󰁹",
    battery10: "󰁺",
    battery20: "󰁻",
    battery30: "󰁼",
    battery40: "󰁽",
    battery50: "󰁾",
    battery60: "󰁿",
    battery70: "󰂀",
    battery80: "󰂁",
    battery90: "󰂂",
    batteryCharging: "󰂅",
    batteryCharging20: "󰂆",
    batteryCharging30: "󰂇",
    batteryCharging40: "󰂈",
    batteryCharging60: "󰂉",
    batteryCharging80: "󰂊",
    batteryCharging90: "󰂋",
    batteryEmpty: "󰂎",
    bluetooth: "󰂯",
    storage: "",
    camera: "",
    check: "",
    previousFast: "",
    nextFast: "",
    clipboard: "",
    close: "",
    copy: "󰈢",
    backend: "",
    trash: "",
    eye: "󰈈",
    eyeOff: "󰈉",
    eyedropper: "",
    fish: "󰈺",
    textFile: "",
    gamepad: "",
    disk: "󰋊",
    headphones: "",
    history: "",
    keyboard: "󰌌",
    laptop: "",
    lock: "",
    logout: "",
    conversations: "",
    microphone: "",
    microphoneOff: "",
    displays: "",
    mouse: "󰍽",
    open: "",
    pause: "",
    phone: "",
    pin: "",
    power: "",
    rotateLeft: "󰑥",
    rotateRight: "󰑧",
    next: "",
    previous: "",
    suspend: "󰒲",
    colorMode: "",
    recall: "",
    volumeOff: "󰝟",
    moon: "󰤄",
    sun: "󰖨",
    wifi: "󰤨",
    windowRestore: "",
    windowMinimize: "󰖰",
    emoji: "󰱨",
    book: "",
    batteryCharging10: "󰢜",
    batteryCharging50: "󰢝",
    batteryCharging70: "󰢞",
    batteryChargingEmpty: "󰢟",
    batteryAlert: "󰂃",
    batteryCheck: "󱟢",
    batteryLock: "󱞜",
    batteryUnknown: "󰂑",
    powerPlug: "󰚥",
    gpu: "",
    hibernate: "",
    unpin: "󰐄",
    animation: "",
    wifiLow: "󰤟",
    wifiMedium: "󰤢",
    wifiHigh: "󰤥",
    wifiOff: "󰤭",
    dockbar: "󱂩",
    code: "󰨞",
    exit: "",
    logo: "󰮯",
    agent: "󱁷",
    flipHorizontal: "󱃧",
    flipVertical: "󱃨",
    timer: "󱎫",
    playCircle: "",
    spinner: "",
    send: "",
    stop: "",
    checkBox: "",
    uncheckedBox: "",
    radioOn: "",
    radioOff: "",
    resize: ""
}

var batteryLevelIcons = [
    icons.batteryEmpty, icons.battery10, icons.battery20, icons.battery30,
    icons.battery40, icons.battery50, icons.battery60, icons.battery70,
    icons.battery80, icons.battery90, icons.batteryFull
]

var batteryChargingIcons = [
    icons.batteryChargingEmpty, icons.batteryCharging10, icons.batteryCharging20, icons.batteryCharging30,
    icons.batteryCharging40, icons.batteryCharging50, icons.batteryCharging60, icons.batteryCharging70,
    icons.batteryCharging80, icons.batteryCharging90, icons.batteryCharging
]

// Map UPower device state + percentage (0..100) to a distinct Material battery glyph.
function batteryIcon(capacity, state) {
    var hasPct = typeof capacity === "number" && isFinite(capacity)
    var pct = hasPct ? Math.max(0, Math.min(100, capacity)) : 0
    var idx = Math.max(0, Math.min(10, Math.round(pct / 10)))
    if (state === 1) return batteryChargingIcons[idx]
    if (state === 4) return icons.batteryCheck
    if (state === 5) return icons.powerPlug
    if (state === 3 || ((state === 2 || state === 6) && hasPct && pct <= 10)) return icons.batteryAlert
    if (state === 0 && !hasPct) return icons.batteryUnknown
    return batteryLevelIcons[idx]
}

function batteryStateLabel(state) {
    if (state === 1) return "Charging"
    if (state === 2) return "Discharging"
    if (state === 3) return "Empty"
    if (state === 4) return "Full"
    if (state === 5) return "Plugged in"
    if (state === 6) return "Pending"
    return ""
}

// HakuMenu

// Shared Task Manager category and action glyphs.
var taskManagerIcons = { menu: icons.menu, overview: icons.taskManager, cpu: icons.cpu, memory: icons.memory, gpu: icons.gpu, disk: icons.disk, network: icons.wifi, pin: icons.pin, open: icons.open, recall: icons.recall, trash: icons.trash }

// Static hakuMenuModes presentation entries.
var hakuMenuModes = [
    { key: "general", icon: icons.general, label: "General" },
    { key: "drun", icon: icons.apps, label: "Apps" },
    { key: "theme", icon: icons.palette, label: "Theme" }
]

// Hikai-only shell controls remain separate from editable custom actions.
var hakuMenuGeneralItems = [
    { id: "static-wifi", label: "Wifi", icon: icons.wifi, action: "settings", settingsCategory: "Wi-Fi" },
    { id: "static-bluetooth", label: "Bluetooth", icon: icons.bluetooth, action: "settings", settingsCategory: "Bluetooth" },
    { id: "static-disk-manager", label: "Disk Manager", icon: icons.disk, command: ["gparted"] },
    { id: "static-storage-manager", label: "Storage Manager", icon: icons.storage, command: ["kitty", "--class", "ncdu", "-e", "sudo", "ncdu", "/"] },
    { id: "static-audio-control", label: "Audio Control", icon: icons.volumeHigh, action: "settings", settingsCategory: "Sound" },
    { id: "static-shell-switcher", label: "Change Shell", icon: icons.terminal, action: "shellSwitcher", command: ["shell_switcher.sh", "--global"] },
    { id: "static-task-manager", label: "Task Manager", icon: icons.taskManager, action: "taskManager" },
    { id: "static-settings", label: "Settings", icon: icons.settings, action: "settings" }
]

// Shared explicit status-edge targets use the existing layout transaction.
var statusBarLayouts = [{value: "topbar", label: "Topbar"}, {value: "leftbar", label: "Leftbar"}, {value: "taskbar", label: "Taskbar"}]

// Static hakuMenuThemeItems presentation entries.
var hakuMenuThemeItems = [
    { label: "Change Theme", icon: icons.palette, action: "Change Theme", toggle: false, showState: false, statePath: "", stateKind: "bool" },
    { label: "Change Wallpaper", icon: icons.wallpaper, action: "Change Wallpaper", toggle: false, showState: false, statePath: "", stateKind: "bool" },
    { label: "Cava Underbar", icon: icons.music, action: "Cava Underbar", toggle: true, showState: true, stateKey: "stateCavaEnabled", stateKind: "bool" },
    { label: "Cava Dynamic Position", icon: icons.music, action: "Cava Dynamic Position", toggle: true, showState: true, stateKey: "stateCavaDynamicPosition", stateKind: "bool" },
    { label: "Cava Color Mode", icon: icons.music, action: "Cava Color Mode", toggle: true, showState: true, stateKey: "stateCavaColorMode", stateKind: "cavaColor" },
    { label: "Desktop Icons", icon: icons.display, action: "Desktop Icons", toggle: true, showState: true, stateKey: "stateDesktopIconsEnabled", stateKind: "bool" },
    { label: "Dockbar", icon: icons.dockbar, action: "Dockbar", toggle: true, showState: true, chromeKey: "dockbar" },
    { label: "Auto Random Wallpaper", icon: icons.shuffle, action: "Auto Random Wallpaper", toggle: true, showState: true, stateKey: "randomWallpaper", stateKind: "bool" },
    { label: "Dark / Light Mode", icon: icons.colorMode, action: "colorMode", toggle: true, showState: true, stateKind: "colorMode" },
    { label: "Shell Layout", icon: icons.menu, action: "layout", shellLayoutSwitch: true },
    { label: "Cava Position", icon: icons.music, action: "cavaPosition", cavaPositionSwitch: true },
    { label: "Shell Backend", icon: icons.backend, action: "Shell Backend", toggle: false, showState: false, stateKey: "stateShellBackend", stateKind: "backend", backendSwitch: true }
]

// Action Menu

// Static actionMenuThemeItems presentation entries.
var actionMenuThemeItems = [
    {
        id: "font",
        icon: icons.font,
        label: "Font family",
        secondaryKey: "fontFamily",
        page: "pages/ThemeFontPage.qml"
    },
    {
        id: "size",
        icon: icons.fontSize,
        label: "Font size",
        secondaryKey: "fontSize", secondarySuffix: " px",
        page: "pages/ThemeFontSizePage.qml"
    },
    {
        id: "accent",
        icon: icons.palette,
        label: "Accent color",
        secondaryKey: "accent",
        page: "pages/ThemeAccentPage.qml"
    },
    {
        id: "niriAnimation",
        icon: icons.animation,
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
    return [{ isPicker: true, label: "Pick Color", secondary: "[Press Enter]", icon: icons.eyedropper, hex: "" }].concat(
        palette.map(function(entry) {
            return { isPicker: false, label: entry[0], secondary: "#" + entry[1], icon: icons.circle, hex: "#" + entry[1] }
        }))
}

var accentPresets = accentPresetsForMode(false)

// Offered font sizes in their visual order.
var fontSizePresets = [10, 12, 14, 16, 18]

// Power menu actions in their display order.
var actionMenuPowerActions = [
    { id: "suspend", icon: icons.suspend, label: "Suspend", danger: false },
    { id: "reboot", icon: icons.refresh, label: "Reboot", danger: true },
    { id: "poweroff", icon: icons.power, label: "Poweroff", danger: true },
    { id: "hibernate", icon: icons.hibernate, label: "Hibernate", danger: false },
    { id: "lock", icon: icons.lock, label: "Lock", danger: false },
    { id: "logout", icon: icons.logout, label: "Logout", danger: false }
]

// Recording modes resolved by the existing recording handlers.
var actionMenuRecordModes = [
    {
        id: "system-audio",
        icon: icons.video,
        label: "Only Sound",
        secondary: "Screen + System Audio",
        isSubmenu: false
    },
    {
        id: "mic-system",
        icon: icons.microphone,
        label: "Micro and Sound",
        secondary: "Screen + Mic + System",
        isSubmenu: true
    },
    {
        id: "no-audio",
        icon: icons.volumeOff,
        label: "No Sound",
        secondary: "Video Only",
        isSubmenu: false
    }
]

// Wired display projection modes resolved by display_share_ctl.py.
var actionMenuDisplayShareModes = [
    {
        id: "pc-only",
        icon: icons.laptop,
        label: "PC Screen Only",
        secondary: "Primary display only"
    },
    {
        id: "duplicate",
        icon: icons.displays,
        label: "Duplicate",
        secondary: "Mirror primary display"
    },
    {
        id: "extend",
        icon: icons.display,
        label: "Extend",
        secondary: "Extend across displays"
    },
    {
        id: "second-only",
        icon: icons.display,
        label: "Second Screen Only",
        secondary: "External display only"
    }
]

// Shell backends in their display order.
var actionMenuShellBackends = [
    {
        id: "classic",
        icon: icons.display,
        label: "Classic",
        secondary: "Waybar · Rofi · SwayNC"
    },
    {
        id: "hikai",
        icon: icons.backend,
        label: "Hikai",
        secondary: "Quickshell"
    }
]

// Sidebar

// Utility rail tools in their display order.
var sidebarTools = [
    { key: "clipboard", icon: icons.clipboard, label: "Clipboard" },
    { key: "tempNote", icon: icons.edit, label: "Temp Note" },
    { key: "taskManager", icon: icons.taskManager, label: "Task Manager" }
]

// Hub top-grid actions; availability and state remain runtime-owned.
var controlCenterActions = [
    { key: "wifi", icon: icons.wifi, label: "Wi-Fi", toggle: true },
    { key: "wifiExpand", icon: icons.dropdown, label: "Wi-Fi networks", toggle: false },
    { key: "bluetooth", icon: icons.bluetooth, label: "Bluetooth", toggle: true },
    { key: "bluetoothExpand", icon: icons.dropdown, label: "Bluetooth devices", toggle: false },
    { key: "dnd", icon: icons.bellOff, label: "DND", toggle: true },
    { key: "idleInhibit", icon: icons.eye, label: "Keep Awake", toggle: true },
    { key: "nightLight", icon: icons.moon, label: "Night Light", toggle: true },
    { key: "dockbar", icon: icons.dockbar, label: "Dockbar", toggle: true },
    { key: "wallpaper", icon: icons.wallpaper, label: "Wallpaper", toggle: false }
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
