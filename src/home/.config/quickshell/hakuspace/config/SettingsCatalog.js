.pragma library

// Presentation metadata leaves persistence and validation with the existing stores.
var categories = ["Wi-Fi", "Bluetooth", "Sound", "Display", "Power & Session", "Look", "Ecosystem", "Wallpaper", "Shell", "WM", "Capture", "Agent", "Advanced", "About"]
var categoryGroups = [
    {label: "Connectivity", items: ["Wi-Fi", "Bluetooth"]},
    {label: "System", items: ["Sound", "Display", "Power & Session"]},
    {label: "Personalization", items: ["Look", "Ecosystem", "Wallpaper", "Shell", "WM"]},
    {label: "Tools", items: ["Capture", "Agent", "Advanced", "About"]}
]
var general = [
    {key: "family", id: "font-family", store: "theme", category: "General", label: "Font family", summary: "Choose a monospace font for HakuSpace.", control: "choice", restartPolicy: "live", synonyms: "typeface typography"},
    {key: "size", id: "font-size", store: "theme", category: "General", label: "Font size", summary: "Adjust the text size used by HakuSpace.", control: "number", min: 8, max: 32, step: 1, unit: "px", restartPolicy: "live", synonyms: "text typography"},
    {key: "WELCOME_MSG", category: "General", label: "Welcome message", summary: "Show a welcome message when your desktop starts.", control: "switch", restartPolicy: "next-session"},
    {key: "NIGHT_LIGHT_TEMPERATURE", category: "General", label: "Night light warmth", summary: "Lower temperatures give the screen a warmer tint when Night Light is on.", control: "number", min: 1000, max: 6500, step: 100, unit: "K", synonyms: "display temperature blue light"},
    {key: "SCREENSHOT_DIR", category: "General", label: "Screenshot folder", summary: "Save new screenshots in this folder.", control: "path"},
    {key: "WALL_DIR", category: "Wallpaper", label: "Image wallpaper folder", summary: "Find image wallpapers in this folder.", control: "path"},
    {key: "WALL_MPV_DIR", category: "Wallpaper", label: "Video wallpaper folder", summary: "Find video wallpapers in this folder.", control: "path"},
    {key: "WALL_INTERVAL", category: "Wallpaper", label: "Change wallpaper every", summary: "Delay for script-driven wallpaper rotation; Hikai does not start rotation automatically.", control: "number", min: 1, max: 86400, step: 1, unit: "s"},
    {key: "ACCENT_COLOR_BASED_ON_WALLPAPER", category: "Appearance", label: "Accent from wallpaper", summary: "Use a color from your wallpaper for highlights.", control: "switch"},
    {key: "ACCENT_COLOR_MODE", category: "Appearance", label: "Wallpaper accent color", summary: "Choose which color becomes your highlight.", control: "choice", options: [{value: "vivid", label: "Vivid"}, {value: "dominant", label: "Dominant"}, {value: "brightest", label: "Brightest"}, {value: "saturated", label: "Saturated"}]},
    {key: "AWWW_OPTS", category: "Wallpaper", label: "Wallpaper transition options", summary: "Customize awww arguments for image wallpapers.", control: "text"},
    {key: "SCREENREC_SAVE_DIR", category: "Recording", label: "Recording folder", summary: "Save screen recordings in this folder.", control: "path"},
    {key: "REC_COMMAND", category: "Recording", label: "Recorder command", summary: "Customize gpu-screen-recorder command path.", control: "text"},
    {key: "REC_OPTS", category: "Recording", label: "Recording options", summary: "Customize additional gpu-screen-recorder options.", control: "text"},
    {key: "HAKU_CLOCK_FONT_SIZE", category: "Appearance", label: "Widget clock size", summary: "Clock font size for the Haku widget.", control: "number", min: 1, max: 256, step: 1},
    {key: "HAKU_GENERAL_FONT_SIZE", category: "Appearance", label: "Widget text size", summary: "Text font size for the Haku widget.", control: "number", min: 1, max: 256, step: 1},
    {key: "HAKU_TERMINAL_FONT_SIZE", category: "Appearance", label: "Widget terminal size", summary: "Terminal font size for the Haku widget.", control: "number", min: 1, max: 256, step: 1},
    {key: "RAM_THRESHOLD_MB", category: "Session", label: "RAM warning threshold", summary: "Flag apps using at least this much RAM in the exit dialog.", control: "number", min: 0, max: 2048, step: 1, unit: "MB"},
    {key: "EXIT_APP_LIST_USER", category: "Session", label: "Apps to close on exit", summary: "Ask these applications to close before ending your desktop session (avoid zombie processes).", control: "list", entryLabel: "Application name"}
].map(function(item) {
    return Object.assign({id: item.key, store: "general", restartPolicy: "next-action", summary: "", synonyms: ""}, item)
})
// Canonical defaults match the distributed setting.sh template.
var generalDefaults = {
    family: "monospace", size: 14, WELCOME_MSG: true, NIGHT_LIGHT_TEMPERATURE: 4000,
    SCREENSHOT_DIR: "$HOME/Pictures/Screenshots", WALL_DIR: "$HOME/Pictures/Wallpapers",
    WALL_MPV_DIR: "$HOME/Videos/Wallpapers", WALL_INTERVAL: 300,
    ACCENT_COLOR_BASED_ON_WALLPAPER: true, ACCENT_COLOR_MODE: "vivid",
    AWWW_OPTS: "--transition-type random --transition-step 90 --transition-fps 60",
    SCREENREC_SAVE_DIR: "$HOME/Videos", REC_COMMAND: "gpu-screen-recorder", REC_OPTS: "-f 60",
    HAKU_CLOCK_FONT_SIZE: 10, HAKU_GENERAL_FONT_SIZE: 11, HAKU_TERMINAL_FONT_SIZE: 14,
    RAM_THRESHOLD_MB: 300, EXIT_APP_LIST_USER: []
}
general = general.map(function(item) {
    var category = ({General: "Look", Appearance: "Look", Recording: "Capture", Session: "Power & Session"})[item.category] || item.category
    if (item.key === "WELCOME_MSG") category = "Shell"
    if (item.key === "NIGHT_LIGHT_TEMPERATURE") category = "Display"
    if (item.key === "SCREENSHOT_DIR") category = "Capture"
    if (["AWWW_OPTS", "REC_OPTS"].includes(item.key)) category = "Advanced"
    return Object.assign(item, {category: category, provider: item.store, group: item.key === "WELCOME_MSG" ? "Startup" : category,
        defaultValue: generalDefaults[item.key], persistMode: "auto", effectMode: item.store === "theme" ? "live" : item.restartPolicy,
        dependsOn: item.key === "ACCENT_COLOR_MODE" ? [{id: "ACCENT_COLOR_BASED_ON_WALLPAPER", equals: true, behavior: "disable"}] : [],
        availability: {shell: ["hikai", "classic"], wm: ["hyprland", "niri", "mango"]},
        keywords: item.synonyms.split(" "), resettable: true, unit: item.unit || (item.control === "number" ? "px" : "")})
})
// Shell and Wallpaper descriptors point directly into their existing store snapshots.
var preferences = [
    {"id": "colorMode", "provider": "shell", "section": "appearance", "key": "colorMode", "category": "Look", "group": "Theme", "label": "Theme Mode", "summary": "Use a dark or light appearance for shell panels and controls.", "defaultValue": "dark", "control": "choice", "options": [{"value": "dark", "label": "Dark"}, {"value": "light", "label": "Light"}]},
    {"id": "surface", "provider": "shell", "section": "appearance", "key": "surfaceTone", "category": "Look", "group": "Theme", "label": "Surface tone", "summary": "Choose the background tone used by shell panels.", "defaultValue": "dark", "control": "choice", "options": [{"value": "ink", "label": "Ink / Pure white"}, {"value": "dark", "label": "Dark / White"}, {"value": "soft", "label": "Soft / Gray white"}]},
    {"id": "shell.appearance.workareaEdgeEmphasis", "provider": "shell", "section": "appearance", "key": "workareaEdgeEmphasis", "category": "Look", "group": "Theme", "label": "Shell edge border & shadow", "summary": "Draw a subtle border and drop shadow where the shell meets the workarea.", "defaultValue": true, "control": "switch"},
    {"id": "shell.appearance.visualEcosystem", "provider": "shell", "section": "appearance", "key": "visualEcosystem", "category": "Ecosystem", "group": "Visual Ecosystem", "label": "Visual ecosystem", "summary": "Auto-sync HakuSpace themes.", "keywords": ["gtk", "icons", "cursor", "theme", "ecosystem", "auto"], "defaultValue": true, "control": "switch"},
    {"id": "shell.appearance.visualEcosystemGtk", "provider": "shell", "section": "appearance", "key": "visualEcosystemGtk", "category": "Ecosystem", "group": "Visual Ecosystem", "label": "GTK", "summary": "Sync Hikaide GTK.", "keywords": ["gtk", "theme", "ecosystem", "hikaide"], "defaultValue": true, "control": "switch", "dependsOn": [{"id": "shell.appearance.visualEcosystem", "equals": true, "behavior": "collapse"}]},
    {"id": "shell.appearance.visualEcosystemIcons", "provider": "shell", "section": "appearance", "key": "visualEcosystemIcons", "category": "Ecosystem", "group": "Visual Ecosystem", "label": "Icons", "summary": "Sync Hikaide-Symbols & accent.", "keywords": ["icons", "icon", "theme", "ecosystem", "hikaide", "accent"], "defaultValue": true, "control": "switch", "dependsOn": [{"id": "shell.appearance.visualEcosystem", "equals": true, "behavior": "collapse"}]},
    {"id": "shell.appearance.visualEcosystemCursor", "provider": "shell", "section": "appearance", "key": "visualEcosystemCursor", "category": "Ecosystem", "group": "Visual Ecosystem", "label": "Cursor", "summary": "Sync Haku cursor.", "keywords": ["cursor", "mouse", "pointer", "theme", "ecosystem", "haku"], "defaultValue": true, "control": "switch", "dependsOn": [{"id": "shell.appearance.visualEcosystem", "equals": true, "behavior": "collapse"}]},
    {"id": "shell.appearance.hyprbarFollowColorMode", "provider": "shell", "section": "appearance", "key": "hyprbarFollowColorMode", "category": "WM", "group": "Hyprbar", "label": "Follow theme mode", "summary": "Match Hyprbar colors to the active light or dark theme mode.", "keywords": ["hyprbar", "hyprbars", "titlebar", "theme", "light", "dark", "color", "mode"], "defaultValue": true, "control": "switch"},
    {"id": "shell.appearance.hyprbarColorMode", "provider": "shell", "section": "appearance", "key": "hyprbarColorMode", "category": "WM", "group": "Hyprbar", "label": "Hyprbar color mode", "summary": "Choose dark or light colors for Hyprbar when not following theme mode.", "keywords": ["hyprbar", "hyprbars", "titlebar", "theme", "light", "dark", "color", "mode"], "defaultValue": "dark", "control": "choice", "options": [{"value": "dark", "label": "Dark"}, {"value": "light", "label": "Light"}], "dependsOn": [{"id": "shell.appearance.hyprbarFollowColorMode", "equals": false, "behavior": "collapse"}]},
    {"id": "system.appearance.gtkTheme", "provider": "system-appearance", "key": "gtkTheme", "category": "Ecosystem", "group": "GTK & Icons", "label": "GTK theme", "summary": "", "keywords": ["gtk", "theme", "nwg-look", "appearance", "manual"], "control": "choice", "resettable": false, "defaultValue": ""},
    {"id": "system.appearance.iconTheme", "provider": "system-appearance", "key": "iconTheme", "category": "Ecosystem", "group": "GTK & Icons", "label": "Icon theme", "summary": "", "keywords": ["icons", "icon", "theme", "nwg-look", "appearance", "manual"], "control": "choice", "resettable": false, "defaultValue": ""},
    {"id": "system.appearance.cursorTheme", "provider": "system-appearance", "key": "cursorTheme", "category": "Ecosystem", "group": "GTK & Icons", "label": "Cursor theme", "summary": "", "keywords": ["cursor", "mouse", "pointer", "theme", "nwg-look", "appearance", "manual"], "control": "choice", "resettable": false, "defaultValue": ""},
    {"id": "system.appearance.cursorSize", "provider": "system-appearance", "key": "cursorSize", "category": "Ecosystem", "group": "GTK & Icons", "label": "Cursor size", "summary": "", "keywords": ["cursor", "mouse", "pointer", "size", "nwg-look"], "defaultValue": 24, "control": "number", "min": 16, "max": 64, "step": 4, "unit": "px", "resettable": true},
    {"id": "theme.accent", "provider": "theme-accent", "category": "Look", "group": "Theme", "label": "Accent color", "summary": "Pick a preset accent color, enter a hex value, or sample from screen. Disables wallpaper accent automatically.", "keywords": ["accent", "color", "hex", "highlight", "picker", "palette"], "control": "accent", "resettable": false, "defaultValue": ""},
    {"id": "radius", "provider": "shell", "section": "appearance", "key": "baseRadius", "category": "Look", "group": "Shape", "label": "Shell radius", "summary": "Round the corners of shell panels and controls.", "defaultValue": 12, "control": "number", "min": 0, "max": 24, "unit": "px"},
    {"id": "shell.roundedScreen.radius", "provider": "shell", "section": "roundedScreen", "key": "radius", "category": "Look", "group": "Rounded Screen", "label": "Screen corner radius", "summary": "Round the outer corners of the desktop frame.", "defaultValue": 20, "control": "number", "min": 0, "max": 24, "unit": "px"},
    {"id": "shell.roundedScreen.borderThickness", "provider": "shell", "section": "roundedScreen", "key": "borderThickness", "category": "Look", "group": "Rounded Screen", "label": "Screen border", "summary": "Set the width of the border around the desktop.", "defaultValue": 4, "control": "number", "min": 0, "max": 6, "unit": "px"},
    {"id": "shell.chrome.barVisibilityMode", "provider": "shell", "section": "chrome", "key": "barVisibilityMode", "category": "Shell", "group": "Layout", "label": "Shell visibility", "summary": "Keep the active shell bar visible or reveal it when the pointer approaches the screen edge.", "defaultValue": "always", "control": "choice", "options": [{"value": "always", "label": "Always visible"}, {"value": "autohide", "label": "Auto hide"}]},
    {"id": "shell.topbar.workspaces", "provider": "shell", "section": "topbar", "key": "workspaces", "category": "Shell", "group": "Top Bar", "label": "Workspaces", "summary": "Show workspace indicators on the status bar.", "defaultValue": true, "control": "switch"},
    {"id": "shell.topbar.windowTitle", "provider": "shell", "section": "topbar", "key": "windowTitle", "category": "Shell", "group": "Top Bar", "label": "Window title", "summary": "Show the title of the focused window on the status bar.", "defaultValue": true, "control": "switch"},
    {"id": "shell.topbar.center", "provider": "shell", "section": "topbar", "key": "center", "category": "Shell", "group": "Top Bar", "label": "Center module", "summary": "Show media and system information in the center of Top Bar.", "defaultValue": true, "control": "switch"},
    {"id": "shell.topbar.centerPromptEnabled", "provider": "shell", "section": "topbar", "key": "centerPromptEnabled", "category": "Shell", "group": "Top Bar", "label": "Center periodic messages", "summary": "Periodically show a greeting, encouragement, or sarcastic remark in the center module.", "defaultValue": true, "control": "switch", "dependsOn": [{"id": "shell.topbar.center", "equals": true, "behavior": "disable"}]},
    {"id": "shell.topbar.centerPromptList", "provider": "shell", "section": "topbar", "key": "centerPromptList", "category": "Shell", "group": "Top Bar", "label": "Periodic message list", "summary": "Messages randomly picked for the center module.", "defaultValue": ["Chào ngày mới! Uống ngụm nước rồi chiến tiếp.", "Cố lên, bug rồi cũng sẽ tự đầu hàng thôi.", "Chúc bạn hôm nay code mượt, không đụng conflict.", "Lại lướt tab nữa à? Quay lại làm việc đi.", "Nghỉ mắt 20 giây đi, màn hình không chạy mất đâu."], "control": "list", "entryLabel": "Message", "dependsOn": [{"id": "shell.topbar.center", "equals": true, "behavior": "disable"}, {"id": "shell.topbar.centerPromptEnabled", "equals": true, "behavior": "collapse"}]},
    {"id": "shell.topbar.cava", "provider": "shell", "section": "topbar", "key": "cava", "category": "Shell", "group": "Top Bar", "label": "Cava", "summary": "Show the audio visualizer beside the center module.", "defaultValue": true, "control": "switch"},
    {"id": "shell.topbar.cavaStyle", "provider": "shell", "section": "topbar", "key": "cavaStyle", "category": "Shell", "group": "Top Bar", "label": "Cava style", "summary": "Choose the visualizer wave style: box, pill, or fluid.", "defaultValue": "box", "control": "choice", "options": [{"value": "box", "label": "Box"}, {"value": "pill", "label": "Pill"}, {"value": "fluid", "label": "Fluid"}], "dependsOn": [{"id": "shell.topbar.cava", "equals": true, "behavior": "collapse"}]},
    {"id": "shell.topbar.tray", "provider": "shell", "section": "topbar", "key": "tray", "category": "Shell", "group": "Top Bar", "label": "System tray", "summary": "Show application tray icons on the status bar.", "defaultValue": true, "control": "switch"},
    {"id": "shell.topbar.quickControls", "provider": "shell", "section": "topbar", "key": "quickControls", "category": "Shell", "group": "Top Bar", "label": "Quick controls", "summary": "Show shortcuts for appearance, audio and battery controls.", "defaultValue": true, "control": "switch"},
    {"id": "shell.topbar.drawerOptions", "provider": "shell", "section": "topbar", "key": "drawerOptions", "category": "Shell", "group": "Top Bar", "label": "Drawer options", "summary": "Show the expandable options drawer for power profile, wallpaper workspace and screen recorder.", "defaultValue": true, "control": "switch"},
    {"id": "shell.topbar.clock", "provider": "shell", "section": "topbar", "key": "clock", "category": "Shell", "group": "Top Bar", "label": "Clock", "summary": "Show the date and time on the status bar.", "defaultValue": true, "control": "switch"},
    {"id": "shell.topbar.notifications", "provider": "shell", "section": "topbar", "key": "notifications", "category": "Shell", "group": "Top Bar", "label": "Notifications", "summary": "Show the notification indicator and notification center button.", "defaultValue": true, "control": "switch"},
    {"id": "shell.chrome.notificationPopupPosition", "provider": "shell", "section": "chrome", "key": "notificationPopupPosition", "category": "Shell", "group": "Notifications", "label": "Popup position", "summary": "Show notification popups at the top center or attached to the Notification Center.", "defaultValue": "center", "control": "choice", "options": [{"value": "center", "label": "Top center"}, {"value": "anchor", "label": "Notification Center"}]},
    {"id": "shell.chrome.navigationOpenTrigger", "provider": "shell", "section": "chrome", "key": "navigationOpenTrigger", "category": "Shell", "group": "Navigation", "label": "Logo trigger", "summary": "Open Navigation on logo hover or scale on hover and open on click.", "defaultValue": "hover", "control": "choice", "options": [{"value": "hover", "label": "Hover"}, {"value": "click", "label": "Hover + Click"}]},
    {"id": "shell.chrome.hakuMenuOpenTrigger", "provider": "shell", "section": "chrome", "key": "hakuMenuOpenTrigger", "category": "Shell", "group": "HakuMenu", "label": "Top edge trigger", "summary": "Open HakuMenu on top edge hover or require a click while hovering.", "defaultValue": "hover", "control": "choice", "options": [{"value": "hover", "label": "Hover"}, {"value": "click", "label": "Hover + Click"}]},
    {"id": "shell.chrome.agentOpenTrigger", "provider": "shell", "section": "chrome", "key": "agentOpenTrigger", "category": "Agent", "group": "Trigger", "label": "Bottom edge trigger", "summary": "Open Agent after hovering the bottom edge for 2 seconds, or require a click while hovering.", "keywords": ["agent", "tensey", "hover", "click", "trigger", "bottom"], "defaultValue": "hover", "control": "choice", "options": [{"value": "hover", "label": "Hover (2s)"}, {"value": "click", "label": "Hover + Click"}]},
    {"id": "agent.repo.repoPath", "provider": "agent", "section": "repo", "key": "repoPath", "category": "Agent", "group": "Repository", "label": "Tensey repository path", "summary": "Isolated clone directory used by HakuSpace to execute and update Tensey.", "keywords": ["agent", "tensey", "repo", "git", "clone", "path", "move"], "defaultValue": "~/.local/share/hakuspace/tensey", "control": "path", "resettable": false},
    {"id": "agent.env.storageDir", "provider": "agent", "section": "env", "key": "storageDir", "category": "Agent", "group": "LLM Storage", "label": "LLM storage path", "summary": "Directory containing Tensey GGUF models and llama.cpp (TENSEY_STORAGE_DIR). Leave empty to follow Tensey default.", "keywords": ["agent", "tensey", "llm", "models", "gguf", "storage", "path", "env"], "defaultValue": "", "control": "path", "allowEmpty": true},
    {"id": "agent.env.llamaServer", "provider": "agent", "section": "env", "key": "llamaServer", "category": "Agent", "group": "LLM Storage", "label": "llama-server binary path", "summary": "Optional explicit llama-server executable (TENSEY_LLAMA_SERVER). Leave empty to auto-detect.", "keywords": ["agent", "tensey", "llama", "llama-server", "binary", "path", "env"], "defaultValue": "", "control": "text"},
    {"id": "agent.env.model", "provider": "agent", "section": "env", "key": "model", "category": "Agent", "group": "Defaults", "label": "Default model", "summary": "Default Tensey model saved in ~/.config/tensey/.env (TENSEY_MODEL).", "keywords": ["agent", "tensey", "model", "fast", "balanced", "power", "default", "env"], "defaultValue": "balanced", "control": "choice", "options": [{"value": "fast", "label": "Fast"}, {"value": "balanced", "label": "Balanced"}, {"value": "power", "label": "Power"}]},
    {"id": "agent.env.level", "provider": "agent", "section": "env", "key": "level", "category": "Agent", "group": "Defaults", "label": "Default reasoning level", "summary": "Default context/step budget persisted in ~/.config/tensey/.env (TENSEY_LEVEL).", "keywords": ["agent", "tensey", "level", "low", "medium", "high", "reasoning", "env"], "defaultValue": "medium", "control": "choice", "options": [{"value": "low", "label": "Low"}, {"value": "medium", "label": "Medium"}, {"value": "high", "label": "High"}]},
    {"id": "agent.env.port", "provider": "agent", "section": "env", "key": "port", "category": "Agent", "group": "Server & Hardware Guard", "label": "Server port", "summary": "Local TCP port (1024–65535) used by Tensey's llama-server (TENSEY_PORT).", "keywords": ["agent", "tensey", "port", "server", "llama", "env"], "defaultValue": 8089, "control": "integer", "min": 1024, "max": 65535, "step": 1, "unit": ""},
    {"id": "agent.env.maxTempC", "provider": "agent", "section": "env", "key": "maxTempC", "category": "Agent", "group": "Server & Hardware Guard", "label": "Max CPU temperature", "summary": "Pause local inference when CPU temperature exceeds this limit (TENSEY_MAX_TEMP_C).", "keywords": ["agent", "tensey", "temp", "temperature", "thermal", "guard", "env"], "defaultValue": 82, "control": "number", "min": 50, "max": 100, "step": 1, "unit": "°C"},
    {"id": "agent.env.minAvailRamMb", "provider": "agent", "section": "env", "key": "minAvailRamMb", "category": "Agent", "group": "Server & Hardware Guard", "label": "Minimum available RAM", "summary": "Require at least this much free RAM before starting local inference (TENSEY_MIN_AVAIL_RAM_MB).", "keywords": ["agent", "tensey", "ram", "memory", "guard", "env"], "defaultValue": 3072, "control": "number", "min": 512, "max": 65536, "step": 256, "unit": "MB"},
    {"id": "agent.env.threads", "provider": "agent", "section": "env", "key": "threads", "category": "Agent", "group": "Server & Hardware Guard", "label": "CPU threads", "summary": "Override llama-server thread count (TENSEY_THREADS). Set 0 for automatic detection.", "keywords": ["agent", "tensey", "threads", "cpu", "env"], "defaultValue": 0, "control": "number", "min": 0, "max": 128, "step": 1, "unit": ""},
    {"id": "agent.env.gpuLayers", "provider": "agent", "section": "env", "key": "gpuLayers", "category": "Agent", "group": "GPU Offload", "label": "Default GPU layers", "summary": "0 uses CPU only. Positive values request GPU offload, and 99 requests full offload. Requires an up-to-date Tensey and a GPU-capable llama-server selected under LLM Storage.", "keywords": ["vulkan", "cpu", "TENSEY_GPU_LAYERS"], "defaultValue": "0", "control": "text", "nonNegativeInteger": true},
    {"id": "agent.env.fastGpuLayers", "provider": "agent", "section": "env", "key": "fastGpuLayers", "category": "Agent", "group": "GPU Offload", "label": "Fast GPU layers", "summary": "Clear the field to inherit the default. Enter 0 to keep Fast CPU-only.", "keywords": ["vulkan", "TENSEY_FAST_GPU_LAYERS"], "defaultValue": null, "control": "text", "nonNegativeInteger": true, "allowUnset": true, "placeholder": "Inherit default"},
    {"id": "agent.env.balancedGpuLayers", "provider": "agent", "section": "env", "key": "balancedGpuLayers", "category": "Agent", "group": "GPU Offload", "label": "Balanced GPU layers", "summary": "Clear the field to inherit the default. Enter 0 to keep Balanced CPU-only.", "keywords": ["vulkan", "TENSEY_BALANCED_GPU_LAYERS"], "defaultValue": null, "control": "text", "nonNegativeInteger": true, "allowUnset": true, "placeholder": "Inherit default"},
    {"id": "agent.env.powerGpuLayers", "provider": "agent", "section": "env", "key": "powerGpuLayers", "category": "Agent", "group": "GPU Offload", "label": "Power GPU layers", "summary": "Clear the field to inherit the default. Enter 0 to keep Power CPU-only.", "keywords": ["vulkan", "TENSEY_POWER_GPU_LAYERS"], "defaultValue": null, "control": "text", "nonNegativeInteger": true, "allowUnset": true, "placeholder": "Inherit default"},
    {"id": "shell.chrome.hakuMenuHoverScale", "provider": "shell", "section": "chrome", "key": "hakuMenuHoverScale", "category": "Shell", "group": "HakuMenu", "label": "Hover scale", "summary": "Choose how much rows and controls enlarge when hovered in HakuMenu.", "defaultValue": "1.05", "control": "choice", "options": [{"value": "1.00", "label": "1.00"}, {"value": "1.05", "label": "1.05"}, {"value": "1.10", "label": "1.10"}]},
    {"id": "shell.chrome.hakuMenuTabStyle", "provider": "shell", "section": "chrome", "key": "hakuMenuTabStyle", "category": "Shell", "group": "HakuMenu", "label": "Tab style", "summary": "Choose how the Menu, Hub, and Performance tabs appear at the top of HakuMenu.", "defaultValue": "underline", "control": "choice", "options": [{"value": "underline", "label": "Underline"}, {"value": "pill", "label": "Pill"}]},
    {"id": "shell.chrome.hakuMenuAnimation", "provider": "shell", "section": "chrome", "key": "hakuMenuAnimation", "category": "Shell", "group": "HakuMenu", "label": "Open and close animation", "summary": "Choose whether HakuMenu expands from the center, slides vertically, or reveals smoothly like the Agent layer.", "defaultValue": "expand", "control": "choice", "options": [{"value": "expand", "label": "Expand"}, {"value": "slide", "label": "Slide"}, {"value": "reveal", "label": "Reveal"}]},
    {"id": "shell.chrome.actionLayerAnimation", "provider": "shell", "section": "chrome", "key": "actionLayerAnimation", "category": "Shell", "group": "Action Layer", "label": "Open and close animation", "summary": "Choose the transition style used when opening and closing Action Menu and Shutdown layers.", "defaultValue": "scale", "control": "choice", "options": [{"value": "scale", "label": "Scale"}, {"value": "fade", "label": "Fade"}, {"value": "unfold", "label": "Rounded Clip Unfold"}, {"value": "blur", "label": "Blur"}, {"value": "slide", "label": "Slide"}]},
    {"id": "shell.dock.iconSize", "provider": "shell", "section": "dock", "key": "iconSize", "category": "Shell", "group": "App Bar", "label": "Icon size", "summary": "Set the app icon size in Taskbar and Dockbar.", "defaultValue": 36, "control": "number", "min": 24, "max": 72, "step": 4, "unit": "px"},
    {"id": "shell.dock.hoverLift", "provider": "shell", "section": "dock", "key": "hoverLift", "category": "Shell", "group": "App Bar", "label": "Hover lift", "summary": "Raise app icons by this distance when hovered.", "defaultValue": 14, "control": "number", "min": 0, "max": 48, "step": 1, "unit": "px"},
    {"id": "shell.dock.hoverScale", "provider": "shell", "section": "dock", "key": "hoverScale", "category": "Shell", "group": "App Bar", "label": "Hover scale", "summary": "Enlarge app icons by this percentage when hovered.", "defaultValue": 0, "control": "number", "min": 0, "max": 100, "step": 1, "unit": "%"},
    {"id": "shell.dock.showTrash", "provider": "shell", "section": "dock", "key": "showTrash", "category": "Shell", "group": "App Bar", "label": "Show Trash", "summary": "Show the Trash shortcut beside app icons.", "defaultValue": true, "control": "switch"},
    {"id": "shell.dock.showDevices", "provider": "shell", "section": "dock", "key": "showDevices", "category": "Shell", "group": "App Bar", "label": "Show mounted devices", "summary": "Show shortcuts to mounted storage devices beside app icons.", "defaultValue": true, "control": "switch"},
    {"id": "shell.dock.visibilityMode", "provider": "shell", "section": "dock", "key": "visibilityMode", "category": "Shell", "group": "Dockbar", "label": "Dockbar visibility", "summary": "Keep Dockbar visible or reveal it when the pointer approaches.", "defaultValue": "autohide", "control": "choice", "options": [{"value": "autohide", "label": "Auto hide"}, {"value": "always", "label": "Always visible"}], "dependsOn": [{"id": "layout", "oneOf": ["topbar", "leftbar"], "behavior": "disable", "action": "layout"}]},
    {"id": "shell.dock.exclusiveSpace", "provider": "shell", "section": "dock", "key": "exclusiveSpace", "category": "Shell", "group": "Dockbar", "label": "Reserve screen space", "summary": "Reserve space for Dockbar so windows do not cover it.", "defaultValue": false, "control": "switch", "dependsOn": [{"id": "layout", "oneOf": ["topbar", "leftbar"], "behavior": "disable", "action": "layout"}]},
    {"id": "shell.sound.enabled", "provider": "shell", "section": "sound", "key": "enabled", "category": "Sound", "group": "Sound Effects", "label": "Sound effects", "summary": "Play futuristic audio feedback for shell interactions and system events.", "keywords": ["audio", "sfx", "sound", "mute"], "defaultValue": true, "control": "switch"},
    {"id": "shell.sound.volume", "provider": "shell", "section": "sound", "key": "volume", "category": "Sound", "group": "Sound Effects", "label": "Volume", "summary": "Adjust the master volume for Hikai sound effects.", "keywords": ["audio", "sfx", "sound", "loudness"], "defaultValue": 70, "control": "number", "min": 0, "max": 100, "step": 5, "unit": "%", "dependsOn": [{"id": "shell.sound.enabled", "equals": true, "behavior": "collapse"}]},
    {"id": "shell.sound.system", "provider": "shell", "section": "sound", "key": "system", "category": "Sound", "group": "Sound Effects", "label": "System & alerts", "summary": "Notifications, focus timer, lock screen, screen recorder, power profile and OSD feedback.", "keywords": ["audio", "sfx", "notifications", "lock"], "defaultValue": true, "control": "switch", "dependsOn": [{"id": "shell.sound.enabled", "equals": true, "behavior": "collapse"}]},
    {"id": "shell.sound.panels", "provider": "shell", "section": "sound", "key": "panels", "category": "Sound", "group": "Sound Effects", "label": "Drawers & navigation", "summary": "Status bar drawers, Dashboard/Sidebar handoff and switching tabs.", "keywords": ["audio", "sfx", "drawer", "tab", "dashboard", "sidebar"], "defaultValue": true, "control": "switch", "dependsOn": [{"id": "shell.sound.enabled", "equals": true, "behavior": "collapse"}]},
    {"id": "shell.sound.controls", "provider": "shell", "section": "sound", "key": "controls", "category": "Sound", "group": "Sound Effects", "label": "Buttons & controls", "summary": "Button clicks, switches and slider ticks.", "keywords": ["audio", "sfx", "click", "button"], "defaultValue": true, "control": "switch", "dependsOn": [{"id": "shell.sound.enabled", "equals": true, "behavior": "collapse"}]},
    {"id": "shell.sound.hover", "provider": "shell", "section": "sound", "key": "hover", "category": "Sound", "group": "Sound Effects", "label": "Hover feedback", "summary": "Subtle tactile sound when hovering status bar modules and interactive buttons.", "keywords": ["audio", "sfx", "hover"], "defaultValue": true, "control": "switch", "dependsOn": [{"id": "shell.sound.enabled", "equals": true, "behavior": "collapse"}]},
    {"id": "idle-enabled", "provider": "shell", "section": "idle", "key": "enabled", "category": "Power & Session", "group": "Idle policy", "label": "Idle management", "summary": "Run the dim, lock, screen-off and suspend sequence after inactivity.", "defaultValue": true, "control": "switch"},
    {"id": "idle-dimEnabled", "provider": "shell", "section": "idle", "key": "dimEnabled", "category": "Power & Session", "group": "Idle policy", "label": "Screen dim", "summary": "Lower screen brightness after the dim interval.", "defaultValue": true, "control": "switch"},
    {"id": "idle-dimTimeout", "provider": "shell", "section": "idle", "key": "dimTimeout", "category": "Power & Session", "group": "Idle policy", "label": "Dim after", "summary": "Wait this long after activity stops before dimming the screen.", "defaultValue": 300, "control": "duration", "min": 10, "max": 86400, "step": 10, "unit": "s", "dependsOn": [{"id": "idle-dimEnabled", "equals": true, "behavior": "disable"}]},
    {"id": "idle-dimPercent", "provider": "shell", "section": "idle", "key": "dimPercent", "category": "Power & Session", "group": "Idle policy", "label": "Dim brightness", "summary": "Lower screen brightness to this percentage while idle.", "defaultValue": 10, "control": "number", "min": 1, "max": 100, "step": 1, "unit": "%"},
    {"id": "idle-lockEnabled", "provider": "shell", "section": "idle", "key": "lockEnabled", "category": "Power & Session", "group": "Idle policy", "label": "Lock session", "summary": "Lock the session at the lock milestone in the idle sequence.", "defaultValue": true, "control": "switch"},
    {"id": "idle-lockTimeout", "provider": "shell", "section": "idle", "key": "lockTimeout", "category": "Power & Session", "group": "Idle policy", "label": "Lock after dim", "summary": "Wait this long after the dim stage before locking the session.", "defaultValue": 30, "control": "duration", "min": 10, "max": 86400, "step": 10, "unit": "s", "dependsOn": [{"id": "idle-lockEnabled", "equals": true, "behavior": "disable"}]},
    {"id": "idle-displayOffEnabled", "provider": "shell", "section": "idle", "key": "displayOffEnabled", "category": "Power & Session", "group": "Idle policy", "label": "Turn displays off", "summary": "Turn the displays off at the screen-off milestone.", "defaultValue": true, "control": "switch"},
    {"id": "idle-displayOffTimeout", "provider": "shell", "section": "idle", "key": "displayOffTimeout", "category": "Power & Session", "group": "Idle policy", "label": "Screen off after lock", "summary": "Wait this long after the lock stage before turning displays off.", "defaultValue": 30, "control": "duration", "min": 10, "max": 86400, "step": 10, "unit": "s", "dependsOn": [{"id": "idle-displayOffEnabled", "equals": true, "behavior": "disable"}]},
    {"id": "idle-suspendEnabled", "provider": "shell", "section": "idle", "key": "suspendEnabled", "category": "Power & Session", "group": "Idle policy", "label": "Suspend", "keywords": ["sleep"],  "summary": "Suspend the computer at the final idle milestone.", "defaultValue": true, "control": "switch"},
    {"id": "idle-suspendTimeout", "provider": "shell", "section": "idle", "key": "suspendTimeout", "category": "Power & Session", "group": "Idle policy", "label": "Suspend after screen off", "keywords": ["sleep"],  "summary": "Wait this long after the screen-off stage before suspending.", "defaultValue": 300, "control": "duration", "min": 10, "max": 86400, "step": 10, "unit": "s", "dependsOn": [{"id": "idle-suspendEnabled", "equals": true, "behavior": "disable"}]},
    {"id": "idle-respectAppInhibitors", "provider": "shell", "section": "idle", "key": "respectAppInhibitors", "category": "Power & Session", "group": "Idle policy", "label": "Respect application inhibitors", "summary": "Let applications delay idle actions while they request to stay awake.", "defaultValue": true, "control": "switch"},
    {"id": "idle-inhibitOnAudio", "provider": "shell", "section": "idle", "key": "inhibitOnAudio", "keywords": ["audio playback", "music"],  "category": "Power & Session", "group": "Idle policy", "label": "Keep awake while audio is playing", "summary": "Pause the idle countdown while audio is playing.", "defaultValue": true, "control": "switch"},
    {"id": "wallpaper.playback.profile", "provider": "wallpaper", "section": "playback", "key": "profile", "category": "Wallpaper", "group": "Video playback", "label": "Video quality", "summary": "Choose the quality and resource use of prepared video wallpapers.", "defaultValue": "screen", "control": "choice", "options": [{"value": "low-memory", "label": "Save memory"}, {"value": "screen", "label": "Match screen"}, {"value": "original", "label": "Original quality"}]},
    {"id": "wallpaper.playback.hardwareDecode", "provider": "wallpaper", "section": "playback", "key": "hardwareDecode", "category": "Wallpaper", "group": "Video playback", "label": "Video decoder", "summary": "Choose how wallpaper videos are decoded. Restart Hikai to apply.", "defaultValue": "auto", "control": "choice", "effectMode": "restart-hikai", "options": [{"value": "auto", "label": "Automatic"}, {"value": "prefer", "label": "Prefer hardware"}, {"value": "software", "label": "Software"}]},
    {"id": "wallpaper.playback.pauseWhenFullscreen", "provider": "wallpaper", "section": "playback", "key": "pauseWhenFullscreen", "category": "Wallpaper", "group": "Video playback", "label": "Pause over fullscreen windows", "summary": "Pause video wallpaper while a fullscreen window covers the screen.", "defaultValue": true, "control": "switch"},
    {"id": "wallpaper.playback.unloadWhenHidden", "provider": "wallpaper", "section": "playback", "key": "unloadWhenHidden", "category": "Wallpaper", "group": "Video playback", "label": "Free memory when hidden", "summary": "Release the video player after the wallpaper has been hidden for a while.", "defaultValue": true, "control": "switch"},
    {"id": "wallpaper.playback.unloadDelaySec", "provider": "wallpaper", "section": "playback", "key": "unloadDelaySec", "category": "Wallpaper", "group": "Video playback", "label": "Free hidden video after", "summary": "Wait this long before releasing the hidden video player.", "defaultValue": 20, "control": "duration", "min": 1, "max": 600, "step": 1, "unit": "s", "dependsOn": [{"id": "wallpaper.playback.unloadWhenHidden", "equals": true, "behavior": "disable"}]},
    {"id": "wallpaper.playback.loop", "provider": "wallpaper", "section": "playback", "key": "loop", "category": "Wallpaper", "group": "Video playback", "label": "Loop video", "summary": "Replay the wallpaper video when it ends.", "defaultValue": true, "control": "switch"},
    {"id": "wallpaper.proxy.buildPolicy", "provider": "wallpaper", "section": "proxy", "key": "buildPolicy", "category": "Wallpaper", "group": "Video preparation", "label": "Prepare videos", "summary": "Choose when video wallpapers are prepared for playback.", "defaultValue": "on-select", "control": "choice", "options": [{"value": "on-select", "label": "When selected"}, {"value": "background", "label": "In background"}, {"value": "manual", "label": "Only when I ask"}]},
    {"id": "wallpaper.proxy.maxCacheMiB", "provider": "wallpaper", "section": "proxy", "key": "maxCacheMiB", "category": "Wallpaper", "group": "Video preparation", "label": "Cache limit", "summary": "Set the disk-space budget for the wallpaper cache.", "defaultValue": 4096, "control": "number", "min": 64, "max": 65536, "step": 64, "unit": "MiB"},
    {"id": "wallpaper.browser.filter", "provider": "wallpaper", "section": "browser", "key": "filter", "category": "Wallpaper", "group": "Browser", "label": "Default filter", "summary": "Choose whether the wallpaper browser starts with images or videos.", "defaultValue": "static", "control": "choice", "options": [{"value": "static", "label": "Images"}, {"value": "video", "label": "Videos"}]},
    {"id": "wallpaper.browser.sort", "provider": "wallpaper", "section": "browser", "key": "sort", "category": "Wallpaper", "group": "Browser", "label": "Sort order", "summary": "Sort wallpapers by name or by their most recent modification time.", "defaultValue": "name", "control": "choice", "options": [{"value": "name", "label": "Name A–Z"}, {"value": "name-desc", "label": "Name Z–A"}, {"value": "newest", "label": "Newest first"}]},
    {"id": "wallpaper.browser.showMetadata", "provider": "wallpaper", "section": "browser", "key": "showMetadata", "category": "Wallpaper", "group": "Browser", "label": "Show source metadata", "summary": "Show source media details in the wallpaper browser.", "defaultValue": true, "control": "switch"}
].map(function(item) {
    return Object.assign({store: item.provider, persistMode: "auto", effectMode: "live", dependsOn: [],
        availability: {shell: ["hikai"], wm: ["hyprland", "niri", "mango"]}, keywords: [], resettable: true, summary: ""}, item)
})
// Runtime requests retain their state files and use explicit controller targets.
var runtime = [
    {id: "layout", key: "layout", label: "Shell layout", summary: "Choose a top or left status bar with optional Dockbar, or a bottom Taskbar.", group: "Layout", control: "choice", defaultValue: "topbar", options: [{value: "topbar", label: "Top Bar"}, {value: "leftbar", label: "Left Bar"}, {value: "taskbar", label: "Taskbar"}]},
    {id: "dockbar", key: "dockbar", label: "Enable Dockbar", summary: "Show a separate app dock with a top or left status bar.", group: "Dockbar", control: "switch", defaultValue: false, dependsOn: [{id: "layout", oneOf: ["topbar", "leftbar"], behavior: "disable", action: "layout"}]},
    {id: "cava", key: "cava", label: "Cava Underbar", summary: "Show an audio visualizer along the desktop edge.", group: "Cava Underbar", control: "switch", defaultValue: false},
    {id: "cava-color", key: "cavaColor", label: "Color mode", summary: "Draw the visualizer with the surface color or the accent color.", group: "Cava Underbar", control: "choice", defaultValue: "accent", options: [{value: "surface", label: "Surface"}, {value: "accent", label: "Accent"}]},
    {id: "cava-dynamic", key: "cavaDynamic", label: "Dynamic position", summary: "Follow the active bar when choosing the visualizer edge.", group: "Cava Underbar", control: "switch", defaultValue: false},
    {id: "cava-position", key: "cavaPosition", label: "Fixed position", summary: "Choose a fixed screen edge for the audio visualizer.", group: "Cava Underbar", control: "choice", defaultValue: "top", options: [{value: "top", label: "Top"}, {value: "bottom", label: "Bottom"}, {value: "left", label: "Left"}, {value: "right", label: "Right"}], dependsOn: [{id: "cava", equals: true, behavior: "collapse"}, {id: "cava-dynamic", equals: false, behavior: "hide"}]},
    {id: "cava-height", key: "cavaHeight", label: "Layer height", summary: "Set the height of the desktop audio visualizer.", group: "Cava Underbar", control: "number", defaultValue: 72, min: 32, max: 300, step: 1, unit: "px"},
    {id: "idle-keep-awake", key: "keepAwake", keywords: ["caffeine"],  category: "Power & Session", label: "Keep Awake", summary: "Prevent automatic dimming, locking, screen-off and suspend.", group: "Keep Awake", control: "switch", defaultValue: false, resettable: false}
].map(function(item) {
    return Object.assign({provider: "runtime-state", store: "runtime-state", category: "Shell", persistMode: "auto", effectMode: "live",
        dependsOn: item.key.indexOf("cava") === 0 && item.key !== "cava" ? [{id: "cava", equals: true, behavior: "collapse"}] : [],
        availability: {shell: ["hikai"], wm: ["hyprland", "niri", "mango"]}, keywords: [], summary: "", resettable: true}, item)
})
var sections = []
// Feature switches lead the provider-backed options within each group.
var descriptors = runtime.concat(preferences, general)
// Resolve one stable identifier for rendering and search.
function descriptor(id) { return descriptors.find(function(item) { return item.id === id }) }
// Build a navigable breadcrumb without coupling metadata to a toolkit.
function breadcrumb(item) { return [item.category, item.group, item.label].filter(function(value, index, values) { return values.indexOf(value) === index }).join(" › ") }
// Search every preference, key and breadcrumb in the single catalog.
function search(query) {
    if (!query.trim()) return []
    var words = query.trim().toLowerCase().split(/\s+/)
    return descriptors.filter(function(item) {
        var text = [breadcrumb(item), item.summary, item.synonyms || "", item.key, item.keywords.join(" ")].join(" ").toLowerCase()
        return words.every(function(word) { return text.indexOf(word) >= 0 })
    })
}
// Resolve visibility independently from the provider's business validation.
function dependencyState(item, read) {
    var state = {visible: true, enabled: true, reason: "", action: ""}
    for (var rule of item.dependsOn) {
        if (rule.oneOf ? rule.oneOf.includes(read(rule.id)) : read(rule.id) === rule.equals) continue
        if (rule.behavior === "hide" || rule.behavior === "collapse") state.visible = false
        else { state.enabled = false; state.reason = rule.reason || (rule.action === "layout" ? "Available with Top Bar or Left Bar layout" : "Enable " + (descriptor(rule.id) || {label: rule.id}).label + " first"); state.action = rule.action || "" }
    }
    return state
}
// Canonicalize home paths only for equality and presentation.
function equal(item, left, right, home) {
    if (item.control === "path") {
        if (item.allowEmpty && (!left || !right)) return String(left || "") === String(right || "")
        return folderPath(left, home) === folderPath(right, home)
    }
    return JSON.stringify(left) === JSON.stringify(right)
}

// Classic-only desktop configs and internal receipts are omitted from Hikai's editor list.
var hikaiExcludedConfigFiles = ["config/hypridle.conf", "config/hyprlock.conf", "config/rounded-screen.conf"]
var hikaiExcludedConfigPrefixes = ["config/waybar/", "config/rofi/"]
var configMetaById = {
    "wm/hyprland-custom.lua": {title: "Hyprland", icon: ""},
    "wm/niri-custom.kdl": {title: "Niri", icon: ""},
    "wm/mango-custom.conf": {title: "MangoWM", icon: ""},
    "config/cava-layer": {title: "Cava Underbar", icon: "󰝚"},
    "config/desktop-icons.conf": {title: "Desktop Icons", icon: ""},
    "config/hakumenu-general.json": {title: "HakuMenu General", icon: ""},
    "config/kitty.conf": {title: "Kitty", icon: ""},
    "config/shell.fish": {title: "Fish Shell", icon: "󰆍"},
    "config/taskbar-pin-apps": {title: "Pinned Apps", icon: "󰐃"}
}

function isHikaiConfigFile(file) {
    var id = file && file.id ? String(file.id) : ""
    if (!id) return false
    if (id.split("/").some(function(part) { return part.indexOf(".") === 0 })) return false
    if (hikaiExcludedConfigFiles.indexOf(id) >= 0) return false
    return !hikaiExcludedConfigPrefixes.some(function(prefix) { return id.indexOf(prefix) === 0 })
}

function configFileTitle(fileId) {
    var parts = String(fileId || "").split("/")
    var name = (parts.pop() || "").replace(/(.+)\.[^.]+$/, "$1").replace(/-custom$/, "")
    var aliases = {"cava-layer": "Cava Underbar", "cava-underbar": "Cava Underbar", "mango": "MangoWM", "taskbar-pin-apps": "Pinned Apps", "hakumenu-general": "HakuMenu General"}
    var label = name === "config" && parts.length > 1 ? parts.pop() : name
    return aliases[label] || label.split(/[-_]+/).map(function(word) { return word.charAt(0).toUpperCase() + word.slice(1) }).join(" ")
}

function configFileOption(file) {
    var id = file && file.id ? String(file.id) : ""
    var meta = configMetaById[id]
    var isWm = id.indexOf("wm/") === 0
    return {
        value: id,
        label: meta ? meta.title : configFileTitle(id),
        subtitle: id,
        icon: meta ? meta.icon : (isWm ? "" : "󰏫"),
        group: isWm ? "WM" : "Config"
    }
}

// Keep Hikai-relevant configuration files grouped by WM first (active compositor at top), then config.
function configFiles(files, wm) {
    var active = "wm/" + ({hyprland: "hyprland-custom.lua", niri: "niri-custom.kdl", mango: "mango-custom.conf"}[wm] || "")
    var groupRank = function(file) { return String(file && file.id || "").indexOf("wm/") === 0 ? 0 : 1 }
    return files.filter(isHikaiConfigFile).sort(function(a, b) {
        if (a.id === active) return -1
        if (b.id === active) return 1
        var rankDiff = groupRank(a) - groupRank(b)
        return rankDiff !== 0 ? rankDiff : a.id.localeCompare(b.id)
    })
}

// Expand the supported home prefixes without evaluating arbitrary shell text.
function folderPath(value, home) {
    var path = String(value || home)
    for (var prefix of ["~", "$HOME", "${HOME}"]) {
        if (path === prefix || path.indexOf(prefix + "/") === 0) return home + path.substring(prefix.length)
    }
    return path
}

// Stage editing is specialized; the catalog remains the source of reset and search metadata.
preferences.forEach(function(item) { if (item.section === "idle" && /^(dim|lock|displayOff|suspend)(Enabled|Timeout)$/.test(item.key)) item.group = "Idle timeline" })

// Wallpaper rotation uses the same readable duration editor as idle intervals.
general.forEach(function(item) { if (item.key === "WALL_INTERVAL") item.control = "duration" })

// Group names follow the navigation hierarchy rather than storage boundaries.
general.forEach(function(item) {
    if (["ACCENT_COLOR_BASED_ON_WALLPAPER", "ACCENT_COLOR_MODE"].includes(item.key)) item.group = "Theme"
    else if (item.category === "Look") item.group = "Typography"
    else if (item.key === "NIGHT_LIGHT_TEMPERATURE") item.group = "Night Light"
    else if (item.category === "Power & Session") item.group = "Session Exit"
    else if (item.category === "Wallpaper") item.group = "Folders & rotation"
    else if (["SCREENSHOT_DIR", "SCREENREC_SAVE_DIR"].includes(item.key)) item.group = "Folders"
    else if (item.category === "Capture") item.group = "Recorder"
    else if (item.category === "Advanced") item.group = "Extra arguments"
})
// Theme Mode leads Look, followed by visual ecosystem, accent color, wallpaper accent and surface tone.
var lookOrder = ["colorMode", "theme.accent", "ACCENT_COLOR_BASED_ON_WALLPAPER", "ACCENT_COLOR_MODE", "surface"]
// Preserve declared row order even on JavaScript engines with an unstable sort.
var declaredOrder = descriptors.map(function(item) { return item.id })
descriptors.sort(function(a, b) {
    if (a.category !== b.category) return categories.indexOf(a.category) - categories.indexOf(b.category)
    var priority = a.category === "Look" ? (lookOrder.includes(a.id) ? lookOrder.indexOf(a.id) : 99) - (lookOrder.includes(b.id) ? lookOrder.indexOf(b.id) : 99) : 0
    return priority || declaredOrder.indexOf(a.id) - declaredOrder.indexOf(b.id)
})
// Order presentation groups independently of provider dispatch.
function groups(category) {
    var names = descriptors.filter(function(d) { return d.category === category }).map(function(d) { return d.group }).filter(function(v, i, a) { return a.indexOf(v) === i })
    var preferred = ({Look: ["Theme", "Shape", "Rounded Screen", "Typography"], Ecosystem: ["Visual Ecosystem", "GTK & Icons"], Sound: ["Sound Effects"], Display: ["Night Light"], Shell: ["Layout", "Top Bar", "Notifications", "Navigation", "HakuMenu", "Action Layer", "App Bar", "Dockbar", "Cava Underbar", "Startup"], Agent: ["Trigger", "Repository", "LLM Storage", "Defaults", "GPU Offload", "Server & Hardware Guard"], Wallpaper: ["Folders & rotation", "Video playback", "Video preparation", "Browser"], "Power & Session": ["Keep Awake", "Idle timeline", "Idle policy", "Session Exit"], Capture: ["Folders", "Recorder"]})[category] || names
    return preferred.filter(function(name) { return names.includes(name) }).concat(names.filter(function(name) { return !preferred.includes(name) }))
}

// Map each status bar module to its preview zone and supported shell layouts.
var statusBarModules = [
    {key: "", label: "Logo / Navigation", icon: "󰮯", weight: 1, zone: "leading", layouts: ["topbar", "leftbar", "taskbar"]},
    {key: "workspaces", icon: "● ● ▰", weight: 2, zone: "leading", layouts: ["topbar", "leftbar", "taskbar"]},
    {key: "windowTitle", icon: " …", weight: 2, zone: "leading", layouts: ["topbar", "leftbar", "taskbar"]},
    {key: "cava", icon: "▁▃▆▂", weight: 2, zone: "center", layouts: ["topbar"]},
    {key: "center", icon: " …", weight: 2, zone: "center", layouts: ["topbar"]},
    {key: "tray", icon: "󰤨  󰂯", weight: 2, zone: "trailing", layouts: ["topbar", "leftbar", "taskbar"]},
    {key: "quickControls", icon: "     󰁹", weight: 3, zone: "trailing", layouts: ["topbar", "leftbar", "taskbar"]},
    {key: "drawerOptions", icon: "", weight: 1, zone: "trailing", layouts: ["topbar", "leftbar", "taskbar"]},
    {key: "clock", icon: "07:10", weight: 2, zone: "trailing", layouts: ["topbar", "leftbar", "taskbar"]},
    {key: "notifications", icon: "", weight: 1, zone: "trailing", layouts: ["topbar", "leftbar", "taskbar"]}
]

function barPreviewZones(layout) {
    var active = layout || "topbar"
    return ["leading", "center", "trailing"].map(function(zone) {
        return statusBarModules.filter(function(m) {
            return m.zone === zone && m.layouts.includes(active)
        })
    }).filter(function(group) { return group.length > 0 })
}

// Derive layout availability directly from the shared module table.
var layoutLabels = {topbar: "Top Bar", leftbar: "Left Bar", taskbar: "Taskbar"}
statusBarModules.forEach(function(mod) {
    if (!mod.key || mod.layouts.length >= 3) return
    var item = descriptor("shell.topbar." + mod.key)
    if (!item) return
    var names = mod.layouts.map(function(l) { return layoutLabels[l] || l }).join(" or ")
    item.dependsOn.push({id: "layout", oneOf: mod.layouts.slice(), behavior: "disable", reason: "Available with " + names + " layout"})
})
