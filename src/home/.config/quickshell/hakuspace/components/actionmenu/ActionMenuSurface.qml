import QtQuick
import QtQuick.Effects
import "../../services"

Item {
    id: root

    property real screenWidth: 1920
    property real screenHeight: 1080
    property string flow: "record"

    // Lifecycle phase: closed | opening | ready | morphing-forward | morphing-back | closing
    property string phase: "closed"

    // Motion parameters for open / close
    readonly property string configuredAnimationStyle: ShellSettingsStore.actionLayerAnimation
    property string transitionStyle: configuredAnimationStyle
    readonly property real transitionProgress: Math.max(0.0, Math.min(1.0, openProgress * (1.0 - closeProgress)))
    readonly property bool transitionEffectActive: (phase === "opening" || phase === "closing")
        && (transitionStyle === "unfold" || transitionStyle === "blur")
    readonly property real _openStartScale: transitionStyle === "scale" ? 0.90
        : (transitionStyle === "unfold" || transitionStyle === "blur") ? 0.96 : 1.0
    readonly property real _openStartTranslateY: transitionStyle === "scale" ? 16.0
        : transitionStyle === "slide" ? -44.0 : 0.0
    readonly property real _closeEndScale: transitionStyle === "scale" ? 0.90
        : (transitionStyle === "unfold" || transitionStyle === "blur") ? 0.96 : 1.0
    readonly property real _closeEndTranslateY: transitionStyle === "scale" ? 16.0
        : transitionStyle === "slide" ? -44.0 : 0.0
    property real openProgress: 0.0
    property real openOpacity: 0.0
    property real openScale: 0.90
    property real openTranslateY: 0.0
    property real closeProgress: 0.0
    property real closeOpacity: 1.0
    property real closeScale: 1.0
    property real closeTranslateY: 0.0

    // Geometry profiles
    property string currentProfile: "option"
    property real surfaceWidth: Theme.actionLayerOptionMinWidth
    property real surfaceHeight: Theme.actionLayerOptionMinHeight

    // Navigation Stack
    // Array of objects: { pageUrl: string, pageItem: Item, seedGeom: var, profile: string }
    property var navStack: []
    readonly property bool canGoBack: navStack.length > 1

    signal requestClose()
    signal closeAnimationFinished()

    // Stable screen-centered coordinate anchor
    readonly property real centerX: screenWidth / 2
    readonly property real centerY: screenHeight / 2
    readonly property real surfaceScreenX: centerX - surfaceWidth / 2
    readonly property real surfaceScreenY: centerY - surfaceHeight / 2

    // Morph interpolation variables
    property real morphProgress: 0.0
    property real morphBackProgress: 0.0

    onMorphProgressChanged: {
        if (root.phase === "morphing-forward") {
            root.updateForwardMorphFrame(root.morphProgress);
        }
    }

    onMorphBackProgressChanged: {
        if (root.phase === "morphing-back") {
            root.updateBackMorphFrame(root.morphBackProgress);
        }
    }

    property real morphStartW: 540
    property real morphStartH: 420
    property real morphTargetW: 540
    property real morphTargetH: 420
    property real morphStartScreenX: 0
    property real morphStartScreenY: 0
    property real morphTargetScreenX: 0
    property real morphTargetScreenY: 0

    property real morphSeedScreenX: 0
    property real morphSeedScreenY: 0
    property real morphSeedWidth: 200
    property real morphSeedHeight: 40
    property real morphSeedRadius: Theme.radius

    property real maskScreenX: 0
    property real maskScreenY: 0
    property real maskWidth: 0
    property real maskHeight: 0
    property real maskRadius: 0

    readonly property real maskLocalX: maskScreenX - surfaceScreenX
    readonly property real maskLocalY: maskScreenY - surfaceScreenY

    readonly property real childLocalX: (phase === "morphing-forward" ? morphTargetScreenX : morphStartScreenX) - surfaceScreenX
    readonly property real childLocalY: (phase === "morphing-forward" ? morphTargetScreenY : morphStartScreenY) - surfaceScreenY

    readonly property real parentLocalX: (phase === "morphing-forward" ? morphStartScreenX : morphTargetScreenX) - surfaceScreenX
    readonly property real parentLocalY: (phase === "morphing-forward" ? morphStartScreenY : morphTargetScreenY) - surfaceScreenY

    property real morphParentOpacity: 1.0

    // Track pointer motion across the whole window so reappearing rows cannot steal selection.
    property point lastPointerPosition: Qt.point(0, 0)
    property bool pointerPositionValid: false
    HoverHandler {
        parent: root.parent
        onPointChanged: {
            var position = point.scenePosition
            var moved = root.pointerPositionValid && Math.hypot(position.x - root.lastPointerPosition.x,
                position.y - root.lastPointerPosition.y) >= Interaction.pointerModeThreshold
            if (!root.pointerPositionValid || moved || root.phase !== "ready") {
                root.lastPointerPosition = position
                root.pointerPositionValid = true
            }
            if (moved && root.phase === "ready") Qt.callLater(root.selectHoveredItem)
        }
    }

    // Wait for all hover states to settle before selecting the row under a moving pointer.
    function selectHoveredItem() {
        if (root && root.phase === "ready" && root.navStack.length)
            root.navStack[root.navStack.length - 1].pageItem.pointerSelectionMoved()
    }

    // Temporary references during morph
    property var activeMorphChild: null
    property var activeMorphParent: null

    // Resolves width and height boundaries for a geometry profile name.
    function getProfileSize(profile) {
        var w = Theme.actionLayerOptionMinWidth;
        var h = Theme.actionLayerOptionMinHeight;
        switch (profile) {
        case "option":
            w = Math.min(Math.max(screenWidth * Theme.actionLayerOptionWidthRatio, Theme.actionLayerOptionMinWidth), Theme.actionLayerOptionMaxWidth);
            h = Math.min(Math.max(screenHeight * Theme.actionLayerOptionHeightRatio, Theme.actionLayerOptionMinHeight), Theme.actionLayerOptionMaxHeight);
            break;
        case "emoji":
            w = Math.min(Math.max(screenWidth * Theme.actionLayerEmojiWidthRatio, Theme.actionLayerEmojiMinWidth), Theme.actionLayerEmojiMaxWidth);
            h = Math.min(Math.max(screenHeight * Theme.actionLayerEmojiHeightRatio, Theme.actionLayerEmojiMinHeight), Theme.actionLayerEmojiMaxHeight);
            break;
        case "exitReport":
            w = Math.min(Math.max(screenWidth * Theme.actionLayerExitWidthRatio, Theme.actionLayerExitMinWidth), Theme.actionLayerExitMaxWidth);
            h = Math.min(Math.max(screenHeight * Theme.actionLayerExitHeightRatio, Theme.actionLayerExitMinHeight), Theme.actionLayerExitMaxHeight);
            break;
        case "powerHorizontal":
            w = Math.min(Math.max(screenWidth * Theme.actionLayerPowerWidthRatio, Theme.actionLayerPowerMinWidth), Theme.actionLayerPowerMaxWidth);
            h = Theme.actionLayerPowerHeight;
            break;
        case "powerVertical":
            w = Theme.actionLayerPowerVerticalWidth;
            h = Theme.actionLayerPowerVerticalHeight;
            break;
        default:
            w = Math.min(Math.max(screenWidth * Theme.actionLayerOptionWidthRatio, Theme.actionLayerOptionMinWidth), Theme.actionLayerOptionMaxWidth);
            h = Math.min(Math.max(screenHeight * Theme.actionLayerOptionHeightRatio, Theme.actionLayerOptionMinHeight), Theme.actionLayerOptionMaxHeight);
            break;
        }
        var maxFitW = Math.max(240, screenWidth - 48);
        var maxFitH = Math.max(160, screenHeight - 48);
        return { width: Math.round(Math.min(w, maxFitW)), height: Math.round(Math.min(h, maxFitH)) };
    }

    // Maps flow ID string to QML component page path.
    function pageUrlForFlow(flowId) {
        switch (flowId) {
        case "record":
        case "recordSelect": return "pages/RecordPage.qml";
        case "displayShare":
        case "display_share": return "pages/DisplaySharePage.qml";
        case "power": return "pages/PowerPage.qml";
        case "exit": return "pages/ExitPage.qml";
        case "theme": return "pages/ThemePage.qml";
        case "clipboard": return "pages/ClipboardPage.qml";
        case "shortcut": return "pages/ShortcutPage.qml";
        case "niriAnimation":
        case "niri_animation": return "pages/NiriAnimationPage.qml";
        case "shell":
        case "shellSwitcher": return "pages/ShellPage.qml";
        case "backend":
        case "shellBackend": return "pages/BackendPage.qml";
        case "emoji": return "pages/EmojiPage.qml";
        default: return "pages/RecordPage.qml";
        }
    }

    // Returns default geometry profile for a given flow ID.
    function defaultProfileForFlow(flowId) {
        switch (flowId) {
        case "power": return "powerHorizontal";
        case "exit": return "exitReport";
        case "theme": return "option";
        case "record":
        case "recordSelect": return "option";
        case "displayShare":
        case "display_share": return "option";
        case "clipboard": return "option";
        case "niriAnimation":
        case "niri_animation": return "option";
        case "shell":
        case "shellSwitcher": return "option";
        case "backend":
        case "shellBackend": return (typeof ShellHealth !== "undefined" && ShellHealth.degraded) ? "exitReport" : "option";
        case "emoji": return "emoji";
        default: return "option";
        }
    }

    // Cleans up all pushed navigation stack pages.
    function clearStack() {
        for (var i = 0; i < root.navStack.length; i++) {
            if (root.navStack[i].pageItem) {
                root.navStack[i].pageItem.destroy();
            }
        }
        root.navStack = [];
        root.activeMorphChild = null;
        root.activeMorphParent = null;
    }

    // Connects back, close, and pushSubmenu signals on dynamic page instances.
    function connectPageSignals(item) {
        if (!item) return;
        item.selectionPillShown = Qt.binding(function() {
            return root.phase === "opening" || root.phase === "ready" || root.phase === "closing";
        });
        if (item.requestBack !== undefined) {
            item.requestBack.connect(root.popPage);
        }
        if (item.requestClose !== undefined) {
            item.requestClose.connect(root.requestClose);
        }
        if (item.pushSubmenu !== undefined) {
            item.pushSubmenu.connect(root.pushPage);
        }
    }

    // Triggers default action on active top-of-stack page.
    function activateCurrent() {
        if (root.phase !== "ready" || root.navStack.length === 0) return;
        var topEntry = root.navStack[root.navStack.length - 1];
        if (topEntry && topEntry.pageItem && topEntry.pageItem.activateCurrent) {
            topEntry.pageItem.activateCurrent();
        }
    }

    // Forwards scroll-previous event to active page.
    function scrollPrevious() {
        if (root.phase !== "ready" || root.navStack.length === 0) return;
        var topEntry = root.navStack[root.navStack.length - 1];
        if (topEntry && topEntry.pageItem && topEntry.pageItem.scrollPrevious) {
            topEntry.pageItem.scrollPrevious();
        }
    }

    // Forwards scroll-next event to active page.
    function scrollNext() {
        if (root.phase !== "ready" || root.navStack.length === 0) return;
        var topEntry = root.navStack[root.navStack.length - 1];
        if (topEntry && topEntry.pageItem && topEntry.pageItem.scrollNext) {
            topEntry.pageItem.scrollNext();
        }
    }

    // Initializes initial flow page and starts configured opening animation.
    function beginOpenAnimation() {
        if (closeAnim.running) closeAnim.stop();
        openAnim.stop();
        morphForwardAnim.stop();
        morphBackAnim.stop();
        root.transitionStyle = root.configuredAnimationStyle;
        root.phase = "opening";

        clearStack();

        var initialUrl = pageUrlForFlow(root.flow);
        var initialProf = defaultProfileForFlow(root.flow);
        var size = getProfileSize(initialProf);

        root.currentProfile = initialProf;
        root.surfaceWidth = size.width;
        root.surfaceHeight = size.height;

        var comp = Qt.createComponent(initialUrl);
        if (comp.status === Component.Ready) {
            var initProps = {
                canGoBack: false,
                selectionPillShown: true
            };
            if (root.flow === "recordSelect") {
                initProps.captureTarget = "portal";
            }
            var page = comp.createObject(pageStackHost, initProps);
            if (page) {
                page.anchors.fill = pageStackHost;
                connectPageSignals(page);
                page.visible = true;
                page.opacity = 1.0;
                root.navStack = [{
                    pageUrl: initialUrl,
                    pageItem: page,
                    profile: initialProf,
                    seedGeom: null
                }];
            }
        } else if (comp.status === Component.Error) {
            console.error("ActionMenuSurface: failed to load " + initialUrl + ": " + comp.errorString());
            root.requestClose();
        }

        morphCarrier.active = false;
        childRevealEffect.visible = false;

        root.phase = "opening";
        root.openProgress = 0.0;
        root.openOpacity = 0.0;
        root.openScale = root._openStartScale;
        root.openTranslateY = root._openStartTranslateY;
        root.closeProgress = 0.0;
        root.closeOpacity = 1.0;
        root.closeScale = 1.0;
        root.closeTranslateY = 0.0;

        openAnim.restart();
    }

    // Starts action layer closing animation and resets morph states.
    function beginCloseAnimation() {
        if (root.phase === "closed" || root.phase === "closing") return;
        if (root.phase === "ready") root.transitionStyle = root.configuredAnimationStyle;
        if (openAnim.running) openAnim.stop();
        if (morphForwardAnim.running) { morphForwardAnim.stop(); finishForwardMorph(); }
        if (morphBackAnim.running) { morphBackAnim.stop(); finishBackMorph(); }

        morphCarrier.active = false;
        childRevealEffect.visible = false;
        root.closeProgress = 0.0;
        root.closeOpacity = 1.0;
        root.closeScale = 1.0;
        root.closeTranslateY = 0.0;
        root.phase = "closing";
        closeAnim.restart();
    }

    // Cancels active closing animation and restores ready phase.
    function cancelCloseAnimation() {
        if (root.phase !== "closing") return;
        closeAnim.stop();
        root.closeProgress = 0.0;
        root.closeOpacity = 1.0;
        root.closeScale = 1.0;
        root.closeTranslateY = 0.0;
        root.openProgress = 1.0;
        root.openOpacity = 1.0;
        root.openScale = 1.0;
        root.openTranslateY = 0.0;
        root.phase = "ready";
    }

    // Pushes submenu page onto stack and initiates button-to-surface forward morph.
    function pushPage(pageUrl, pageProps, seedGeom, profile) {
        if (root.phase !== "ready" || root.navStack.length === 0) return;

        var currentTop = root.navStack[root.navStack.length - 1];
        var parentItem = currentTop.pageItem;

        var nextProf = profile || "option";
        var parentSize = getProfileSize(currentTop.profile);
        var nextSize = getProfileSize(nextProf);

        var comp = Qt.createComponent(pageUrl);
        if (comp.status !== Component.Ready) {
            console.error("ActionMenuSurface: cannot load " + pageUrl + ": " + comp.errorString());
            return;
        }

        var childProps = Object.assign({}, pageProps || {}, {
            canGoBack: true,
            selectionPillShown: false
        });
        var childItem = comp.createObject(morphChildHost, childProps);
        if (!childItem) {
            console.error("ActionMenuSurface: failed to create child page object for " + pageUrl);
            return;
        }
        connectPageSignals(childItem);
        root.phase = "morphing-forward";

        var newEntry = {
            pageUrl: pageUrl,
            pageItem: childItem,
            seedGeom: seedGeom,
            profile: nextProf
        };
        root.navStack = root.navStack.concat([newEntry]);

        root.activeMorphChild = childItem;
        root.activeMorphParent = parentItem;

        // Configure stable geometry coordinates
        root.morphStartW = parentSize.width;
        root.morphStartH = parentSize.height;
        root.morphTargetW = nextSize.width;
        root.morphTargetH = nextSize.height;
        root.morphStartScreenX = root.centerX - parentSize.width / 2;
        root.morphStartScreenY = root.centerY - parentSize.height / 2;
        root.morphTargetScreenX = root.centerX - nextSize.width / 2;
        root.morphTargetScreenY = root.centerY - nextSize.height / 2;

        var seed = seedGeom || {
            screenX: root.centerX - 100,
            screenY: root.centerY - 20,
            x: Math.round(parentSize.width / 2 - 100),
            y: Math.round(parentSize.height / 2 - 20),
            width: 200,
            height: 40,
            radius: Theme.radius,
            color: Theme.accent,
            icon: "",
            label: ""
        };

        root.morphSeedScreenX = (seed.screenX !== undefined) ? seed.screenX : (root.morphStartScreenX + (seed.x || 0));
        root.morphSeedScreenY = (seed.screenY !== undefined) ? seed.screenY : (root.morphStartScreenY + (seed.y || 0));
        root.morphSeedWidth = seed.width || 200;
        root.morphSeedHeight = seed.height || 40;
        root.morphSeedRadius = seed.radius || Theme.radius;

        // Position child inside morphChildHost at native target geometry
        childItem.anchors.fill = undefined;
        childItem.x = Qt.binding(function() { return root.childLocalX; });
        childItem.y = Qt.binding(function() { return root.childLocalY; });
        childItem.width = nextSize.width;
        childItem.height = nextSize.height;
        childItem.visible = true;
        childItem.opacity = 1.0;

        morphChildHost.visible = true;

        // Position parent inside pageStackHost
        parentItem.anchors.fill = undefined;
        parentItem.x = Qt.binding(function() { return root.parentLocalX; });
        parentItem.y = Qt.binding(function() { return root.parentLocalY; });
        parentItem.width = parentSize.width;
        parentItem.height = parentSize.height;
        parentItem.visible = true;
        parentItem.opacity = Qt.binding(function() { return root.morphParentOpacity; });

        // Enable morph layers
        morphCarrier.active = true;
        childRevealEffect.visible = true;

        root.morphProgress = 0.0;
        root.updateForwardMorphFrame(0.0);
        morphForwardAnim.restart();
    }

    // Updates geometry, mask bounds, colors, and opacity on each forward morph frame.
    function updateForwardMorphFrame(progress) {
        root.morphProgress = progress;

        // Synchronous surface size update
        root.surfaceWidth = Math.round(root.morphStartW + (root.morphTargetW - root.morphStartW) * progress);
        root.surfaceHeight = Math.round(root.morphStartH + (root.morphTargetH - root.morphStartH) * progress);

        // Screen mask geometry interpolation
        root.maskScreenX = root.morphSeedScreenX + (root.morphTargetScreenX - root.morphSeedScreenX) * progress;
        root.maskScreenY = root.morphSeedScreenY + (root.morphTargetScreenY - root.morphSeedScreenY) * progress;
        root.maskWidth = Math.max(1, root.morphSeedWidth + (root.morphTargetW - root.morphSeedWidth) * progress);
        root.maskHeight = Math.max(1, root.morphSeedHeight + (root.morphTargetH - root.morphSeedHeight) * progress);
        root.maskRadius = Math.max(0, root.morphSeedRadius + (Theme.largeRadius - root.morphSeedRadius) * progress);

        root.morphParentOpacity = Math.max(0.0, 1.0 - progress * 2.2);
    }

    // Finalizes forward morph transition, settling active focus on child page.
    function finishForwardMorph() {
        var childItem = root.activeMorphChild;
        var parentItem = root.activeMorphParent;

        childRevealEffect.visible = false;
        morphCarrier.active = false;

        if (childItem) {
            childItem.anchors.fill = undefined;
            childItem.parent = pageStackHost;
            childItem.x = 0;
            childItem.y = 0;
            childItem.anchors.fill = pageStackHost;
            childItem.visible = true;
            childItem.opacity = 1.0;
        }

        if (parentItem) {
            parentItem.anchors.fill = undefined;
            parentItem.visible = false;
            parentItem.opacity = 1.0;
            parentItem.x = 0;
            parentItem.y = 0;
            parentItem.anchors.fill = pageStackHost;
        }

        var topEntry = root.navStack[root.navStack.length - 1];
        if (topEntry) {
            root.currentProfile = topEntry.profile;
            var finalSize = getProfileSize(topEntry.profile);
            root.surfaceWidth = finalSize.width;
            root.surfaceHeight = finalSize.height;
        }

        root.activeMorphChild = null;
        root.activeMorphParent = null;
        root.phase = "ready";

        if (childItem && childItem.forceActiveFocus) {
            childItem.forceActiveFocus();
        }
    }

    // Pops top page from navigation stack and initiates reverse morph back to originating button.
    function popPage() {
        if (root.phase !== "ready") return;
        if (root.navStack.length <= 1) {
            root.requestClose();
            return;
        }
        root.phase = "morphing-back";

        var childEntry = root.navStack[root.navStack.length - 1];
        var parentEntry = root.navStack[root.navStack.length - 2];
        var childItem = childEntry.pageItem;
        var parentItem = parentEntry.pageItem;

        var childSize = getProfileSize(childEntry.profile);
        var parentSize = getProfileSize(parentEntry.profile);

        root.activeMorphChild = childItem;
        root.activeMorphParent = parentItem;

        root.morphStartW = childSize.width;
        root.morphStartH = childSize.height;
        root.morphTargetW = parentSize.width;
        root.morphTargetH = parentSize.height;
        root.morphStartScreenX = root.centerX - childSize.width / 2;
        root.morphStartScreenY = root.centerY - childSize.height / 2;
        root.morphTargetScreenX = root.centerX - parentSize.width / 2;
        root.morphTargetScreenY = root.centerY - parentSize.height / 2;

        var seed = childEntry.seedGeom || {
            screenX: root.centerX - 100,
            screenY: root.centerY - 20,
            x: Math.round(parentSize.width / 2 - 100),
            y: Math.round(parentSize.height / 2 - 20),
            width: 200,
            height: 40,
            radius: Theme.radius,
            color: Theme.accent,
            icon: "",
            label: ""
        };

        root.morphSeedScreenX = (seed.screenX !== undefined) ? seed.screenX : (root.morphTargetScreenX + (seed.x || 0));
        root.morphSeedScreenY = (seed.screenY !== undefined) ? seed.screenY : (root.morphTargetScreenY + (seed.y || 0));
        root.morphSeedWidth = seed.width || 200;
        root.morphSeedHeight = seed.height || 40;
        root.morphSeedRadius = seed.radius || Theme.radius;

        // Move child to morphChildHost at its native geometry
        childItem.anchors.fill = undefined;
        childItem.parent = morphChildHost;
        childItem.x = Qt.binding(function() { return root.childLocalX; });
        childItem.y = Qt.binding(function() { return root.childLocalY; });
        childItem.width = childSize.width;
        childItem.height = childSize.height;
        childItem.visible = true;
        childItem.opacity = 1.0;

        morphChildHost.visible = true;

        // Position parent in pageStackHost, initially faded
        parentItem.anchors.fill = undefined;
        parentItem.x = Qt.binding(function() { return root.parentLocalX; });
        parentItem.y = Qt.binding(function() { return root.parentLocalY; });
        parentItem.width = parentSize.width;
        parentItem.height = parentSize.height;
        parentItem.visible = true;
        parentItem.opacity = Qt.binding(function() { return root.morphParentOpacity; });

        morphCarrier.active = true;
        childRevealEffect.visible = true;

        root.morphBackProgress = 0.0;
        root.updateBackMorphFrame(0.0);
        morphBackAnim.restart();
    }

    // Updates geometry, mask bounds, colors, and opacity on each reverse morph frame.
    function updateBackMorphFrame(progress) {
        root.morphBackProgress = progress;

        // Synchronous surface size update from child size to parent size
        root.surfaceWidth = Math.round(root.morphStartW + (root.morphTargetW - root.morphStartW) * progress);
        root.surfaceHeight = Math.round(root.morphStartH + (root.morphTargetH - root.morphStartH) * progress);

        // Screen mask shrinks from full child surface back to seed button
        root.maskScreenX = root.morphStartScreenX + (root.morphSeedScreenX - root.morphStartScreenX) * progress;
        root.maskScreenY = root.morphStartScreenY + (root.morphSeedScreenY - root.morphStartScreenY) * progress;
        root.maskWidth = Math.max(1, root.morphStartW + (root.morphSeedWidth - root.morphStartW) * progress);
        root.maskHeight = Math.max(1, root.morphStartH + (root.morphSeedHeight - root.morphStartH) * progress);
        root.maskRadius = Math.max(0, Theme.largeRadius + (root.morphSeedRadius - Theme.largeRadius) * progress);

        root.morphParentOpacity = Math.min(1.0, progress * 2.0);
    }

    // Finalizes reverse morph transition, cleaning up child page and restoring parent active focus.
    function finishBackMorph() {
        var childItem = root.activeMorphChild;
        var parentItem = root.activeMorphParent;

        childRevealEffect.visible = false;
        morphCarrier.active = false;

        // Child object is destroyed ONLY after reverse morph finishes
        if (childItem) {
            childItem.destroy();
        }

        root.navStack = root.navStack.slice(0, root.navStack.length - 1);

        if (parentItem) {
            parentItem.anchors.fill = undefined;
            parentItem.x = 0;
            parentItem.y = 0;
            parentItem.anchors.fill = pageStackHost;
            parentItem.visible = true;
            parentItem.opacity = 1.0;
        }

        var topEntry = root.navStack[root.navStack.length - 1];
        if (topEntry) {
            root.currentProfile = topEntry.profile;
            var finalSize = getProfileSize(topEntry.profile);
            root.surfaceWidth = finalSize.width;
            root.surfaceHeight = finalSize.height;
        }

        root.activeMorphChild = null;
        root.activeMorphParent = null;
        root.phase = "ready";

        if (parentItem && parentItem.forceActiveFocus) {
            parentItem.forceActiveFocus();
        }
    }

    onVisibleChanged: {
        if (visible && (phase === "closed" || phase === "closing")) {
            beginOpenAnimation();
        } else if (!visible && phase !== "closed") {
            phase = "closed";
        }
    }

    // A demand-loaded surface can start visible without a visibility change.
    Component.onCompleted: if (visible && phase === "closed") beginOpenAnimation()

    onFlowChanged: {
        if (visible && phase !== "closed" && phase !== "closing") {
            beginOpenAnimation();
        }
    }

    width: surfaceWidth
    height: surfaceHeight
    scale: openScale * closeScale
    opacity: openOpacity * closeOpacity
    transform: Translate { y: root.openTranslateY + root.closeTranslateY }

    // Universal Escape key routing across all pages
    Keys.onEscapePressed: event => {
        if (root.phase !== "ready") {
            event.accepted = true;
            return;
        }
        if (root.canGoBack) {
            root.popPage();
        } else {
            root.requestClose();
        }
        event.accepted = true;
    }

    // Main surface background & container
    Rectangle {
        id: surfaceRect
        anchors.fill: parent
        visible: true
        radius: Theme.largeRadius
        color: Theme.surface
        border.width: 0
        clip: true

        // Match the static ink texture used by Settings.
        Item {
            anchors.fill: parent
            opacity: 0.025
            Repeater {
                model: Math.floor(surfaceRect.height / 28)
                Rectangle { required property int index; y: (index + 1) * 28; width: surfaceRect.width; height: 1; color: Theme.fg }
            }
            Repeater {
                model: Math.floor(surfaceRect.width / 28)
                Rectangle { required property int index; x: (index + 1) * 28; width: 1; height: surfaceRect.height; color: Theme.fg }
            }
        }

        // Permanent Page Stack Host (Layer 1, parent lives here underneath)
        Item {
            id: pageStackHost
            anchors.fill: parent
            z: 1
            clip: true
        }

        // Morph Carrier (Layer 2, expanding/shrinking button shell)
        ActionMenuMorphProxy {
            id: morphCarrier
            z: 2
            active: false
            morphX: root.maskLocalX
            morphY: root.maskLocalY
            morphWidth: root.maskWidth
            morphHeight: root.maskHeight
            morphRadius: root.maskRadius
            opacity: root.phase === "morphing-forward" ? Math.min(1, root.morphProgress * 3)
                : Math.min(1, (1 - root.morphBackProgress) * 3)
        }

        // Offscreen host for child page during morph
        Item {
            id: morphChildHost
            anchors.fill: parent
            visible: true
            clip: true
        }

        // Texture capture source with hideSource: true to prevent raw-painting on surface
        ShaderEffectSource {
            id: childCaptureSource
            anchors.fill: parent
            sourceItem: morphChildHost
            hideSource: true
            live: true
            visible: false
        }

        // Hardware-accelerated Child Content Reveal (Layer 3)
        MultiEffect {
            id: childRevealEffect
            anchors.fill: parent
            source: childCaptureSource
            visible: false
            z: 3
            opacity: root.phase === "morphing-forward" ? Math.max(0, (root.morphProgress - 0.2) / 0.8)
                : 1 - root.morphBackProgress
            maskEnabled: true
            maskSource: childRevealMaskItem
            maskThresholdMin: 0.5
            maskSpreadAtMin: 0.025
            maskThresholdMax: 1.0
            maskSpreadAtMax: 0.0
        }

        // Guard to block navigation/activation during transitions
        Item {
            id: transitionGuard
            anchors.fill: parent
            z: 999
            visible: root.phase !== "ready"
            focus: root.phase !== "ready"

            Keys.onPressed: event => {
                event.accepted = true;
            }

            MouseArea {
                anchors.fill: parent
                enabled: root.phase !== "ready"
                acceptedButtons: Qt.AllButtons
                hoverEnabled: false
                onPressed: mouse => mouse.accepted = true
                onClicked: mouse => mouse.accepted = true
            }

            WheelHandler {
                enabled: root.phase !== "ready"
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: event => event.accepted = true
            }
        }

        // Offscreen mask for child reveal MultiEffect
        Item {
            id: childRevealMaskItem
            anchors.fill: parent
            visible: false
            layer.enabled: true

            Rectangle {
                x: root.maskLocalX
                y: root.maskLocalY
                width: Math.max(1, root.maskWidth)
                height: Math.max(1, root.maskHeight)
                radius: Math.max(0, root.maskRadius)
                color: "white"
            }
        }
    }

    // Offscreen rounded mask used when Rounded Clip Unfold opens or closes.
    Item {
        id: transitionMaskItem
        anchors.fill: parent
        visible: false
        layer.enabled: true

        Rectangle {
            anchors.centerIn: parent
            readonly property real progress: root.transitionProgress
            readonly property real minWidth: Math.max(Theme.largeRadius * 2, root.surfaceWidth * 0.24)
            readonly property real minHeight: Math.max(Theme.largeRadius * 2, root.surfaceHeight * 0.14)
            width: Math.max(1, minWidth + (root.surfaceWidth - minWidth) * progress)
            height: Math.max(1, minHeight + (root.surfaceHeight - minHeight) * progress)
            radius: Math.min(width / 2, height / 2, Theme.largeRadius)
            color: "white"
        }
    }

    // Transition shader source active for Unfold or Blur.
    ShaderEffectSource {
        id: transitionCaptureSource
        anchors.fill: parent
        sourceItem: surfaceRect
        hideSource: root.transitionEffectActive
        live: true
        visible: false
    }

    MultiEffect {
        id: transitionEffect
        anchors.fill: parent
        source: transitionCaptureSource
        visible: root.transitionEffectActive
        z: 10
        maskEnabled: root.transitionStyle === "unfold"
        maskSource: root.transitionStyle === "unfold" ? transitionMaskItem : null
        maskThresholdMin: 0.5
        maskSpreadAtMin: 0.025
        maskThresholdMax: 1.0
        maskSpreadAtMax: 0.0
        blurEnabled: root.transitionStyle === "blur"
        blurMax: 36
        blur: root.transitionStyle === "blur" ? Math.max(0.0, Math.min(1.0, 1.0 - root.transitionProgress)) : 0.0
        autoPaddingEnabled: root.transitionStyle === "blur"
    }

    // Opening animation driven by the configured Shell action-layer transition style.
    ParallelAnimation {
        id: openAnim
        NumberAnimation {
            target: root
            property: "openProgress"
            from: 0.0
            to: 1.0
            duration: HAnimation.actionLayerEntranceDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.transitionStyle === "unfold"
                ? [0.22, 0.68, 0.22, 1.0, 1, 1]
                : HAnimation.actionLayerOpenCurve
        }
        NumberAnimation {
            target: root
            property: "openOpacity"
            from: 0.0
            to: 1.0
            duration: root.transitionStyle === "fade" || root.transitionStyle === "blur"
                ? HAnimation.actionLayerEntranceDuration
                : root.transitionStyle === "unfold"
                    ? Math.round(HAnimation.actionLayerEntranceDuration * 0.35)
                    : Math.round(HAnimation.actionLayerEntranceDuration * 0.72)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: HAnimation.actionLayerContentCurve
        }
        NumberAnimation {
            target: root
            property: "openScale"
            from: root._openStartScale
            to: 1.0
            duration: HAnimation.actionLayerEntranceDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.transitionStyle === "unfold"
                ? [0.22, 0.68, 0.22, 1.0, 1, 1]
                : HAnimation.actionLayerOpenCurve
        }
        NumberAnimation {
            target: root
            property: "openTranslateY"
            from: root._openStartTranslateY
            to: 0.0
            duration: HAnimation.actionLayerEntranceDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: HAnimation.actionLayerOpenCurve
        }
        onFinished: {
            root.openProgress = 1.0;
            root.openOpacity = 1.0;
            root.openScale = 1.0;
            root.openTranslateY = 0.0;
            root.phase = "ready";
            var topEntry = root.navStack[root.navStack.length - 1];
            if (topEntry && topEntry.pageItem && topEntry.pageItem.forceActiveFocus) {
                topEntry.pageItem.forceActiveFocus();
            }
        }
    }

    // Closing animation symmetric to the active transition style.
    ParallelAnimation {
        id: closeAnim
        NumberAnimation {
            target: root
            property: "closeProgress"
            from: 0.0
            to: 1.0
            duration: root.transitionStyle === "unfold" ? HAnimation.actionLayerEntranceDuration : HAnimation.actionLayerCloseDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.transitionStyle === "unfold"
                ? [0.35, 0.0, 0.25, 1.0, 1, 1]
                : HAnimation.actionLayerCloseCurve
        }
        NumberAnimation {
            target: root
            property: "closeOpacity"
            from: 1.0
            to: 0.0
            duration: root.transitionStyle === "unfold" ? HAnimation.actionLayerEntranceDuration : HAnimation.actionLayerCloseDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.transitionStyle === "unfold"
                ? [0.55, 0.0, 0.85, 0.35, 1, 1]
                : HAnimation.actionLayerCloseCurve
        }
        NumberAnimation {
            target: root
            property: "closeScale"
            from: 1.0
            to: root._closeEndScale
            duration: root.transitionStyle === "unfold" ? HAnimation.actionLayerEntranceDuration : HAnimation.actionLayerCloseDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.transitionStyle === "unfold"
                ? [0.35, 0.0, 0.25, 1.0, 1, 1]
                : HAnimation.actionLayerCloseCurve
        }
        NumberAnimation {
            target: root
            property: "closeTranslateY"
            from: 0.0
            to: root._closeEndTranslateY
            duration: HAnimation.actionLayerCloseDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: HAnimation.actionLayerCloseCurve
        }
        onFinished: {
            root.closeTranslateY = 0.0;
            root.phase = "closed";
            clearStack();
            root.closeAnimationFinished();
        }
    }

    // Forward morph animation: drives single progress value with synchronized frame updates
    NumberAnimation {
        id: morphForwardAnim
        target: root
        property: "morphProgress"
        from: 0.0
        to: 1.0
        duration: HAnimation.actionLayerMorphDuration
        easing.type: Easing.BezierSpline
        easing.bezierCurve: HAnimation.actionLayerMorphCurve
        onFinished: {
            root.finishForwardMorph();
        }
    }

    // Reverse morph animation: drives single back progress value with synchronized frame updates
    NumberAnimation {
        id: morphBackAnim
        target: root
        property: "morphBackProgress"
        from: 0.0
        to: 1.0
        duration: HAnimation.actionLayerMorphDuration
        easing.type: Easing.BezierSpline
        easing.bezierCurve: HAnimation.actionLayerMorphCurve
        onFinished: {
            root.finishBackMorph();
        }
    }
}
