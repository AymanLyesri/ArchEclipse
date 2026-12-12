import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Io
import qs.theme
import qs.services
import qs.widgets.bar
import qs.widgets.bar.islands
import qs.widgets.launcher
import qs.widgets.notifications
import qs.widgets.shared

// Port of widgets/bar/Bar.tsx — the floating ArchEclipse bar pill.
PanelWindow {
    id: root

    // NOTE: `screen` is deliberately NOT redeclared — shadowing PanelWindow's own property
    // left every layer surface on one output (all bars stacked, reported 2026-10-16/17).
    readonly property string monitorName: {
        const hmon = Hyprland.monitorFor(screen);
        if (hmon && hmon.name)
            return hmon.name;
        // fallback: try to get monitor name from screen
        return screen?.name ?? "unknown";
    }
    // Side islands stretch the full monitor height like the old edge panels, so this must
    // use logical screen.height (DIPs) or fractional scaling pushes panels off-screen.
    readonly property int screenHeight: {
        if (screen && screen.height > 0)
            return screen.height;
        const hmon = Hyprland.monitorFor(screen);
        if (hmon && hmon.height > 0) {
            const scale = (hmon.scale && hmon.scale > 0) ? hmon.scale : 1.0;
            return Math.round(hmon.height / scale);
        }
        return 1080;
    }

    // --- window geometry / layer ---
    // Always a full-width strip: side pills are independent overlays, never exclusive zones.
    anchors {
        left: true
        right: true
        top: Settings.barOrientation
        bottom: !Settings.barOrientation
    }

    // Exclusive grab while search is open: bound to search membership, not resolved state —
    // the ~100ms resolve lag stole focus back from a freshly launched app.
    WlrLayershell.keyboardFocus: BarState.isOpenFor("search", root.monitorName) ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand
    // Reserve the band plus the floating margin, so the pill's own bottom edge still ends
    // above tiled windows instead of overlapping them.
    WlrLayershell.exclusiveZone: root.barHeight + root.barMargin * 2
    // Toast breakthrough: while toasts are up the window jumps to the Overlay layer (above
    // fullscreen), dropping back to Top when they clear; notifPill resolves below.
    WlrLayershell.layer: notifPill.hasContent ? WlrLayer.Overlay : WlrLayer.Top
    color: "transparent"
    aboveWindows: true

    // Tray popovers extend outside the pill and register here so the input mask covers them;
    // otherwise every click on them falls through to the window behind.
    property var trayPopupItem: null

    // Click-through everywhere but the pills and edge hot-zones: the window is a full-size
    // transparent surface and eats every click without a mask.
    mask: Region {
        item: pill
        // Workspace wave hang: the expanded strip's buttons hang BELOW the never-growing pill
        // and need their own region; nulled once fully down so the surface stays click-through.
        Region {
            item: {
                var it = currentPageLoader.item;
                return (it && it.stripExpanded) ? it.waveHitbox : null;
            }
        }
        Region {
            item: root.trayPopupItem
        }
        // Regions track item geometry even while hidden, so null the item when its pill is
        // closed — otherwise the full-height surface eats clicks across the hidden pill.
        Region {
            item: leftPanelPill.visible ? leftPanelPill : null
        }
        Region {
            item: rightPanelPill.visible ? rightPanelPill : null
        }
        // The two side pills (weather left, media + recording right) are
        // their own entries — the main pill's Region above never covers them.
        Region {
            item: leftSidePill.visible ? leftSidePill : null
        }
        Region {
            item: rightSidePill.visible ? rightSidePill : null
        }
        Region {
            item: mediaPill.visible ? mediaPill : null
        }
        Region {
            item: osdPill.visible ? osdPill : null
        }
        Region {
            item: notifPill.visible ? notifPill.hitbox : null
        }
        Region {
            item: leftHot
        }
        Region {
            item: rightHot
        }
        // Idle record-circle hover zone: it must enter the mask or the pointer passes through
        // and HoverHandler never fires; the band is pill-height so the rest stays clickable.
        Region {
            item: recHotZone
        }
        // Island dismiss catcher (click-outside): its bands are the window minus the
        // pill; nulled while inactive so the surface stays click-through.
        Region {
            item: islandDismiss.clickOutsideActive ? islandDismiss.catchArea : null
        }
    }

    readonly property int barHeight: 28
    // Floating margin: the pill sits this far from the screen edge instead of welding to it.
    readonly property int barMargin: Theme.barMargin
    // Vertical band the chained side pills fill: the bar height, or the side pill itself when
    // it is taller than the band (its own margins then go negative and it would spill).
    readonly property int sidePillBand: Math.max(root.barHeight, Theme.sidePillHeight)
    // Never snap the surface to content: it stays full monitor height — snapping reallocates
    // the layer buffer mid-glide and flashes the pill. Motion lives in the content; mask gates input.
    implicitHeight: root.screenHeight
    implicitWidth: pill.width

    // visibility: open islands pin the bar; otherwise an explicit hide
    // override (SUPER+ALT+BACKSPACE toggle, capture) wins, else visible.
    readonly property bool barVisible: {
        const localState = BarState.stateFor(root.monitorName);
        if (localState === "search" || localState === "control" || localState === "overview" || localState === "wallpaper" || BarState.isOpenFor("left", root.monitorName) || BarState.isOpenFor("right", root.monitorName))
            return true;
        const override = (BarState.barShown || {})[monitorName];
        return override !== undefined ? override : true;
    }

    // Workspace wave hang (px): the pillClip extends by this so hanging buttons render below
    // the still pill; 0 otherwise.
    readonly property real waveHang: {
        var it = currentPageLoader.item;
        return (it && it.stripExpanded && it.stripHang !== undefined) ? it.stripHang : 0;
    }

    // Animated waveHang that pushes pills docked below (OSD, toasts) out from under the
    // hanging buttons; never written imperatively, so the Behavior drives every change.
    property real waveHangPush: root.waveHang
    Behavior on waveHangPush {
        Anim {
            duration: Theme.anim.small
        }
    }

    // Hover: expand on enter, collapse 250ms after leave if the pointer is still off and no
    // popup is open. The wave hang sits outside pillHover, so the strip HoverHandler chains in.
    readonly property bool stripHovered: {
        var it = currentPageLoader.item;
        return it && it.stripHovered !== undefined ? it.stripHovered : false;
    }
    property bool hovered: pillHover.hovered || root.stripHovered
    // Documentation capture: expose the captured pill (side-pill shots must frame that one),
    // so image inspection walks its tree, not the bar strip's.
    readonly property var captureItem: BarState.isOpenFor("left", root.monitorName) && leftLoader.item ? leftLoader.item : (BarState.isOpenFor("right", root.monitorName) && rightLoader.item ? rightLoader.item : pill)
    function captureGeometry() {
        if (BarState.isOpenFor("left", root.monitorName))
            return root.sideCaptureGeometry(leftPanelPill, "left");
        if (BarState.isOpenFor("right", root.monitorName))
            return root.sideCaptureGeometry(rightPanelPill, "right");
        const p = pill.mapToItem(root.contentItem, 0, 0);
        return {
            visible: root.visible,
            displayed: stack.current,
            rect: {
                x: p.x,
                y: p.y,
                w: pill.width,
                h: pill.height
            }
        };
    }
    function sideCaptureGeometry(pillItem, name) {
        const g = pillItem.mapToItem(root.contentItem, 0, 0);
        return {
            visible: root.visible,
            displayed: name,
            rect: {
                x: g.x,
                y: g.y,
                w: pillItem.width,
                h: pillItem.height
            }
        };
    }
    Component.onDestruction: Registry.unregister("capture-bar-" + root.monitorName)
    Component.onCompleted: {
        Registry.register("capture-bar-" + root.monitorName, root);
    }

    // ---- shared island dismiss engine ----
    // Declared BEFORE stripRoot on purpose: at equal z the later sibling owns pointer input, so
    // the catcher sits UNDER the bar chrome: a click on a side pill (media, recording,
    // screenshot) or on a floater acts on that widget and leaves the launcher open. Clicks on
    // empty bar area never reach a widget, so click-outside-to-close keeps working.
    IslandDismiss {
        id: islandDismiss
        anchors.fill: parent
        monitorName: root.monitorName
        surface: pill
        surfaceHovered: pillHover.hovered
        hoverClose: ["wallpaper"]
        clickOutside: ["search"]
        // An open drop-down inside the wallpaper island (COLLECTION, provider) is its own
        // surface: hovering it takes the pointer off the pill, so hold the island while one
        // is up instead of reading that as a leave.
        popupCount: {
            var it = wallpaperCacheLoader.item;
            return (it && it.popupCount !== undefined) ? it.popupCount : 0;
        }
    }

    Item {
        id: stripRoot
        anchors.fill: parent

        // ---- the pill ----
        Item {
            id: pill
            // Pushed-center: islands dock to the edges and side pills chain off the main pill,
            // which centres in the remainder. `x` is rigid; leftPush/rightPush animate the pushes.
            property real leftPush: Settings.panelReserveFor("left") ? 0 : (leftPanelPill.flag ? 8 + leftPanelPill.width + 8 : 0)
            Behavior on leftPush {
                Anim {
                    type: Anim.DefaultSpatial
                }
            }
            property real rightPush: Settings.panelReserveFor("right") ? 0 : (rightPanelPill.flag ? rightPanelPill.width + 8 : 0)
            Behavior on rightPush {
                Anim {
                    type: Anim.DefaultSpatial
                }
            }
            property real pillX: {
                var rightStart = rightPush > 0 ? parent.width - 8 - rightPush : parent.width;
                var cx = leftPush + Math.max(0, (rightStart - leftPush - pill.width) / 2);
                // Floating: keep the margin even while an island pushes the pill sideways.
                return Math.max(root.barMargin, Math.min(cx, parent.width - pill.width - root.barMargin));
            }
            x: pillX
            // Floating: the pill never touches the wall, so it keeps barMargin at both ends of
            // the bar band instead of being pinned to the screen edge.
            y: Settings.barOrientation ? root.barMargin : parent.height - height - root.barMargin
            // Grows with content: 32 for normal states, tall when the
            // search island (input + launcher) is shown.
            height: pill.targetHeight
            // Height target as a property so the Behavior's enable gate has something to
            // re-evaluate against (same reason targetWidth exists for the width glide).
            readonly property real targetHeight: Math.max(root.barHeight, stack.height + stack.effPad * 2)
            // Shrink-only glide: ease down on close, track the unfolding content rigidly on
            // grow — gliding there chases a moving target and lags (verified via probe).
            Behavior on height {
                enabled: pill.height > pill.targetHeight && !stack.rigidDirect
                Anim {
                    type: Anim.DefaultSpatial
                }
            }
            // Bound to targetWidth + transition: a plain NumberAnimation keeps state changes
            // predictable (eases between widths instead of overshooting).
            width: targetWidth
            property bool widthAnimReady: false
            Component.onCompleted: widthAnimReady = true
            // Glide on state swaps, but track rigidly while DefaultBar animates the width: a
            // per-frame-retargeting Behavior never catches up and the edge trails the content.
            Behavior on width {
                enabled: pill.widthAnimReady && !stack.rigidApplied && !stack.rigidDirect
                Anim {
                    type: Anim.DefaultSpatial
                }
            }
            // Retry the suspension each frame — a request arriving mid-glide must wait for
            // convergence, never snap the edge to the target.
            onWidthChanged: stack.syncRigid()
            onTargetWidthChanged: stack.syncRigid()

            // Hover lives on the pill itself (stable container); hot-zone strips at the bar
            // ends must not trigger expand.
            HoverHandler {
                id: pillHover
            }

            // Width follows the stack content while the island wipe masks the grow and `clip` cuts spill.
            // DefaultBar keeps breathing room between strokes and row, but never lands under a stroke.
            readonly property real meterSlack: stack.showsDefault ? 2 * (pillMeter.corner + 2) : 0
            property real targetWidth: Math.max(stack.width + stack.effPad * 2 + pill.meterSlack, 100)
            // Floating pill: ONE normal-corner rectangle. The concave screen-edge flares were
            // the shape that welded the body to the wall, so it had to stay pinned there and
            // snapped between the wall and its content; a plain rect has neither.
            Rectangle {
                id: pillBg
                anchors.fill: parent
                radius: Theme.radius
                color: Theme.surface
            }
            // CPU/RAM/GPU strokes inside each body end; DefaultBar publishes the chrome curve
            // so they fade with the bar as quick settings takes the pill over.
            PillBorderMeter {
                id: pillMeter
                x: -pillMeter.flare
                bodyWidth: pill.width
                bodyHeight: pill.height
                // Floating: no screen-edge flare to trace, so the strokes wrap the pill's own
                // rounded ends instead (see PillPath.strokeRoundEnd).
                flare: 0
                corner: Theme.radius
                topBar: Settings.barOrientation
                monitorName: root.monitorName
                visible: stack.showsDefault
                opacity: {
                    var page = currentPageLoader.item;
                    return (page && page["chromeOpacity"] !== undefined) ? page.chromeOpacity : 1;
                }
            }
            // Content clip: extends past the pill on the side the wave hangs (down on a top
            // bar, up on a bottom one) so hanging buttons are not clipped away, and stays
            // tight for width glides otherwise.
            Item {
                id: pillClip
                anchors.left: parent.left
                anchors.right: parent.right
                height: pill.height + root.waveHang
                // No vertical anchors: a live orientation flip leaves the ternary
                // top/bottom pair both attached (undefined never detaches an anchor
                // line), which kills this height binding — frozen at the flip-time
                // size, a collapsed flip later cuts the opened panel to 35px.
                y: Settings.barOrientation ? 0 : pill.height - height
                clip: true

                // ---- state stack (one beat) ----
                // Content swaps the frame the state resolves while the pill width glides under it.
                Item {
                    id: stack
                    // Per-state inset: default 4, islands islandPad (8). The DefaultBar states
                    // keep 4, else effPad 4->8 makes the bar visibly grow when one opens.
                    property bool showsDefault: stack.current === "default" || stack.current === "volume" || stack.current === "brightness" || stack.current === "player" || stack.current === "recording" || stack.current === "network" || stack.current === "control"
                    property int effPad: stack.showsDefault ? Theme.barMargin : Theme.islandPad
                    // Docked to the bar edge, never centered (centering drifts while the height
                    // glides); the edge margin is effPad so the surround matches the sizing exactly.
                    // Plain y, no vertical anchors — same live-flip kill as pillClip's comment.
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: Settings.barOrientation ? stack.effPad : parent.height - height - stack.effPad

                    // Size from implicit* only — never .height/.width/childrenRect.
                    // Those depend on stack's assigned size and create binding loops.
                    property real activeWidth: {
                        if (stack.current === "wallpaper" && wallpaperCacheLoader.item)
                            return wallpaperCacheLoader.item.implicitWidth || 0;
                        var it = currentPageLoader.item;
                        return it ? (it.implicitWidth || 0) : 0;
                    }

                    onActiveWidthChanged: {
                        if (activeWidth > 0) {
                            stack.width = activeWidth;
                        }
                    }

                    property real activeHeight: {
                        if (stack.current === "wallpaper" && wallpaperCacheLoader.item)
                            return wallpaperCacheLoader.item.implicitHeight || 0;
                        var hit = currentPageLoader.item;
                        return hit ? (hit.implicitHeight || 0) : 0;
                    }

                    onActiveHeightChanged: {
                        if (activeHeight > 0) {
                            stack.height = activeHeight;
                        }
                    }

                    // Latch: the heavy wallpaper island is created once (primed at boot) and kept
                    // alive across closes, so decodes, aspect caches, scroll and tab state survive.
                    property bool wallpaperPrimed: true

                    // The state shown on this monitor. Never guard swaps behind a Connections
                    // signal vs `displayed`: the binding updates first and the guard exits forever.
                    property string displayed: BarState.stateFor(root.monitorName)

                    // Requested while DefaultBar animates the pill width: `rigidApplied` suspends
                    // the glide only once the pill converged (suspending mid-glide snaps the edge).
                    property bool rigidWidth: false
                    property bool rigidApplied: false
                    // Direct rigid tracking: suspends both pill Behaviors immediately for a caller
                    // whose own animation moves the targets every frame — no convergence wait.
                    property bool rigidDirect: false
                    function syncRigid() {
                        if (!stack.rigidWidth) {
                            stack.rigidApplied = false;
                            return;
                        }
                        if (!stack.rigidApplied && Math.abs(pill.width - pill.targetWidth) <= 1)
                            stack.rigidApplied = true;
                    }
                    onRigidWidthChanged: stack.syncRigid()

                    // The live item for a shown state (cached wallpaper via
                    // its Loader, transient islands via currentPageLoader).

                    property string current: stack.displayed
                    // control renders defaultPage (DefaultBar hosts quick settings in its own
                    // pill); volume/brightness/recording/player map there too — no swap churn.
                    onCurrentChanged: {
                        // Leaving default mid-slider-glide: the old page is about to be torn
                        // down, so the pill goes back to easing for the swap itself.
                        stack.rigidWidth = false;
                        // Prime the wallpaper cache on first open; the Loader
                        // stays active from then on (created once, kept alive).
                        var firstLoad = false;
                        if (current === "wallpaper" && !stack.wallpaperPrimed) {
                            stack.wallpaperPrimed = true;
                            firstLoad = true;
                        }
                        // Reopen unfolds from 0 (exit fold, or the silent reset below), so one
                        // assignment suffices: a 0->1 replay in one tick self-cancels the Behavior.
                        var wisl = current === "wallpaper" ? wallpaperCacheLoader.item : null;
                        if (wisl && !firstLoad && wisl["expand"] !== undefined)
                            wisl.expand = 1;
                        // Fold-skipping switches hide a cached island with expand still 1 — reset
                        // silently while hidden so the next reopen unfolds from 0.
                        if (current !== "wallpaper" && wallpaperCacheLoader.item && wallpaperCacheLoader.item["expand"] !== undefined)
                            wallpaperCacheLoader.item.expand = 0;
                    }
                    readonly property string previous: ""

                    // Wallpaper island created at boot in the background, then visibility-toggled
                    // so decodes, caches and scroll survive; async so the prime never janks frame 1.
                    Loader {
                        id: wallpaperCacheLoader
                        active: stack.wallpaperPrimed
                        visible: stack.current === "wallpaper"
                        asynchronous: true
                        sourceComponent: wallpaperPage
                        onLoaded: {
                            if (item && item["monitorName"] !== undefined)
                                item.monitorName = root.monitorName;
                            // The boot prime builds hidden with expand 1; fold silently while
                            // hidden so the first open unfolds 0 -> 1 visibly.
                            if (stack.current !== "wallpaper" && item && item["expand"] !== undefined)
                                item.expand = 0;
                        }
                    }

                    Loader {
                        id: currentPageLoader
                        // Transient states only: left/right live in their panels, recording in
                        // the right pill, wallpaper in the cached Loader — an empty page here.
                        sourceComponent: {
                            switch (stack.current) {
                            case "default":
                                return defaultPage;
                            case "volume":
                                // Volume shows in the bottom OSD pill, so the main stack keeps
                                // default content and a pulse never hijacks the bar.
                                return defaultPage;
                            case "brightness":
                                // Same as volume above.
                                return defaultPage;
                            case "recording":
                                // Recording lives in the right side pill; the main stack keeps
                                // default content so the bar is never hijacked.
                                return defaultPage;
                            case "player":
                                // Player lives in the bottom media pill; the main stack keeps
                                // default content so a track change never hijacks the bar.
                                return defaultPage;
                            case "weather":
                                return weatherPage;
                            case "network":
                                // Network lives in the left side pill; the main stack keeps default
                                // content so the bar is never hijacked.
                                return defaultPage;
                            case "search":
                                return searchPage;
                            case "system":
                                return systemPage;
                            case "control":
                                // Quick settings live in DefaultBar's center pill (ControlCard), so
                                // the page never swaps and the band is never hijacked.
                                return defaultPage;
                            case "overview":
                                return overviewPage;
                            case "wallpaper":
                                return emptyPage;
                            default:
                                return defaultPage;
                            }
                        }
                        // Probe pass-through for per-state bodies.
                        onLoaded: {
                            if (item && item["monitorName"] !== undefined)
                                item.monitorName = root.monitorName;
                            if (item && item["screenHeight"] !== undefined)
                                item.screenHeight = root.screenHeight;
                            // DefaultBar suspends the pill's width glide while its
                            // sliders animate their own (see stack.rigidWidth).
                            if (item && item["barStack"] !== undefined)
                                item.barStack = stack;
                        }
                    }

                    Component {
                        id: defaultPage
                        DefaultBar {
                            monitorName: root.monitorName
                        }
                    }
                    Component {
                        id: weatherPage
                        WeatherIsland {}
                    }
                    Component {
                        id: searchPage
                        SearchIsland {}
                    }
                    Component {
                        id: systemPage
                        SystemMonitorIsland {}
                    }
                    Component {
                        id: overviewPage
                        OverviewIsland {}
                    }
                    Component {
                        id: wallpaperPage
                        WallpaperIsland {
                            monitorName: root.monitorName
                            screen: root.screen
                        }
                    }
                    Component {
                        id: emptyPage
                        Item {}
                    }
                }
            } // pillClip
        }

        Component {
            id: leftPage
            LeftIsland {
                screenHeight: root.screenHeight
                monitorName: root.monitorName
                screen: root.screen
            }
        }
        Component {
            id: rightPage
            RightIsland {
                screenHeight: root.screenHeight
                monitorName: root.monitorName
            }
        }
        // Releasing a dock mode hands the island back to the inline Loader, which must re-prime
        // its pill so the two never hold the same Registry keys.
        Connections {
            target: Settings
            function onLeftPanelReserveChanged() {
                if (!Settings.panelReserveFor("left"))
                    leftPanelPill.setShown(leftPanelPill.flag);
            }
            function onRightPanelReserveChanged() {
                if (!Settings.panelReserveFor("right"))
                    rightPanelPill.setShown(rightPanelPill.flag);
            }
        }

        // ---- left side pill (independent of the main pill) ----
        // The left island in a forever-alive cached Loader: tab/scroll/chat state survives closes.
        Item {
            id: leftPanelPill
            // Docked to the left screen edge, outermost; the main pill yields. A transparent
            // shell — the surface background lives in the unfold clip so the panel wipes as one.
            x: 8
            y: Settings.barOrientation ? 0 : parent.height - height
            width: Settings.panelWidthFor("left", root.monitorName)
            height: Math.max(400, root.screenHeight - 15)
            visible: leftPanelPill.shown && root.barVisible && !Settings.panelReserveFor("left")
            property bool primed: false
            // close folds (openT 1 -> 0 inside IslandExpandClip) then hides; a reopen mid-fold
            // cancels the hide. openT is discrete — the island's own expand stays pinned at 1.
            property bool shown: false
            property bool flag: BarState.isOpenFor("left", root.monitorName)
            onFlagChanged: leftPanelPill.setShown(leftPanelPill.flag)
            Component.onCompleted: leftPanelPill.setShown(leftPanelPill.flag)
            property real openT: 0
            function setShown(open) {
                if (open) {
                    leftCloseTimer.stop();
                    if (!primed)
                        primed = true;
                    else if (leftLoader.item && leftLoader.item["cancelPendingHide"] !== undefined)
                        leftLoader.item.cancelPendingHide();
                    shown = true;
                    openT = 1;
                } else {
                    if (!shown)
                        return;
                    openT = 0;
                    leftCloseTimer.restart();
                }
            }
            Timer {
                id: leftCloseTimer
                // Any close timer uses the island's real clip duration (per islandAnimStyle
                // and animScale), so leftClip stays the single source.
                interval: leftClip.expandDuration
                onTriggered: leftPanelPill.shown = false
            }
            IslandExpandClip {
                id: leftClip
                expand: leftPanelPill.openT
                contentHeight: leftPanelPill.height
                // One fillet wider on each side so the edge fillets live
                // inside the unfold wipe (attached) instead of beside it.
                x: -Theme.radius
                width: leftPanelPill.width + Theme.radius * 2
                anchors.top: Settings.barOrientation ? parent.top : undefined
                anchors.bottom: Settings.barOrientation ? undefined : parent.bottom
                // Single-fill background (body + flares, one fill — see
                // pillBg above); content Loader sits over the body area.
                PillBackground {
                    id: pillBgL
                    bodyWidth: leftPanelPill.width
                    bodyHeight: leftPanelPill.height
                    topBar: Settings.barOrientation
                    // Outer (screen-side) flare shares the sidebar rail
                    // background so it reads as the rail's extension.
                    leftFlare: true
                    leftFlareColor: Theme.surface
                    x: 0
                    y: Settings.barOrientation ? 0 : leftClip.height - leftPanelPill.height
                }
                Loader {
                    id: leftLoader
                    x: pillBgL.flare
                    y: Settings.barOrientation ? 0 : leftClip.height - leftPanelPill.height
                    width: leftPanelPill.width
                    height: leftPanelPill.height
                    active: leftPanelPill.primed && !Settings.panelReserveFor("left")
                    visible: leftPanelPill.visible
                    asynchronous: false
                    sourceComponent: leftPage
                    onLoaded: {
                        if (item && item["monitorName"] !== undefined)
                            item.monitorName = root.monitorName;
                        if (item && item["screenHeight"] !== undefined)
                            item.screenHeight = root.screenHeight;
                        if (item && item["screen"] !== undefined)
                            item.screen = root.screen;
                    }
                }
            }
        }

        // ---- right side pill (independent of the main pill) ----
        Item {
            id: rightPanelPill
            // Docked to the right screen edge, outermost; the main pill and recording yield.
            // Transparent shell — the background lives inside the unfold clip, like leftPanelPill.
            x: parent.width - width - 8
            y: Settings.barOrientation ? 0 : parent.height - height
            width: Settings.panelWidthFor("right", root.monitorName)
            height: Math.max(400, root.screenHeight - 15)
            visible: rightPanelPill.shown && root.barVisible && !Settings.panelReserveFor("right")
            property bool primed: false
            // Open/close transition, same pattern as leftPanelPill above.
            property bool shown: false
            property bool flag: BarState.isOpenFor("right", root.monitorName)
            onFlagChanged: rightPanelPill.setShown(rightPanelPill.flag)
            Component.onCompleted: rightPanelPill.setShown(rightPanelPill.flag)
            property real openT: 0
            function setShown(open) {
                if (open) {
                    rightCloseTimer.stop();
                    if (!primed)
                        primed = true;
                    else if (rightLoader.item && rightLoader.item["cancelPendingHide"] !== undefined)
                        rightLoader.item.cancelPendingHide();
                    shown = true;
                    openT = 1;
                } else {
                    if (!shown)
                        return;
                    openT = 0;
                    rightCloseTimer.restart();
                }
            }
            Timer {
                id: rightCloseTimer
                interval: leftClip.expandDuration
                onTriggered: rightPanelPill.shown = false
            }
            IslandExpandClip {
                id: rightClip
                expand: rightPanelPill.openT
                contentHeight: rightPanelPill.height
                // One fillet wider on each side so the edge fillets live
                // inside the unfold wipe (attached) instead of beside it.
                x: -Theme.radius
                width: rightPanelPill.width + Theme.radius * 2
                anchors.top: Settings.barOrientation ? parent.top : undefined
                anchors.bottom: Settings.barOrientation ? undefined : parent.bottom
                // Single-fill background (body + flares, one fill — see
                // pillBg above); content Loader sits over the body area.
                PillBackground {
                    id: pillBgR
                    bodyWidth: rightPanelPill.width
                    bodyHeight: rightPanelPill.height
                    topBar: Settings.barOrientation
                    // Outer (screen-side) flare shares the sidebar rail
                    // background so it reads as the rail's extension.
                    rightFlare: true
                    rightFlareColor: Theme.surface
                    x: 0
                    y: Settings.barOrientation ? 0 : rightClip.height - rightPanelPill.height
                }
                Loader {
                    id: rightLoader
                    x: pillBgR.flare
                    y: Settings.barOrientation ? 0 : rightClip.height - rightPanelPill.height
                    width: rightPanelPill.width
                    height: rightPanelPill.height
                    active: rightPanelPill.primed && !Settings.panelReserveFor("right")
                    visible: rightPanelPill.visible
                    asynchronous: false
                    sourceComponent: rightPage
                    onLoaded: {
                        if (item && item["monitorName"] !== undefined)
                            item.monitorName = root.monitorName;
                        if (item && item["screenHeight"] !== undefined)
                            item.screenHeight = root.screenHeight;
                    }
                }
            }
        }

        // ---- left side pill (weather) ----
        // Chained LEFT of the main pill: a full-height shell, fills centered, x tracking per frame.
        Item {
            id: leftSidePill
            x: pill.x - width - Theme.sidePillMargin
            // On the content row's line: the row starts at the stack's own 4px inset, which is
            // sidePillMargin / 2, the same offset the center component now uses — plus the
            // floating margin the main pill moved down (or up, on a bottom bar) by.
            y: Settings.barOrientation ? root.barMargin + Theme.sidePillMargin / 2 : parent.height - height - root.barMargin - Theme.sidePillMargin / 2
            // Grows (Behavior-free — the pill's own height Behavior drives it per frame) when
            // a side pill unfolds, so the click-mask Region tracks the expanded pill
            height: Math.max(root.sidePillBand, (root.sidePillBand - Theme.sidePillHeight) / 2 + weatherPill.height)
            width: leftSideContents.implicitWidth
            visible: root.barVisible
            Row {
                id: leftSideContents
                anchors.horizontalCenter: parent.horizontalCenter
                // pinned to the band edge so pill growth always extends away
                // from the screen edge (down for top bars, up for bottom bars)
                anchors.top: Settings.barOrientation ? parent.top : undefined
                anchors.bottom: Settings.barOrientation ? undefined : parent.bottom
                spacing: Theme.spacing
                WeatherSidePill {
                    id: weatherPill
                    // Band-centered while compact (the inset centers the pill's compact block);
                    // grows off the band while the launcher island is open
                    anchors.top: Settings.barOrientation ? parent.top : undefined
                    anchors.bottom: Settings.barOrientation ? undefined : parent.bottom
                    anchors.topMargin: (root.sidePillBand - Theme.sidePillHeight) / 2
                    anchors.bottomMargin: (root.sidePillBand - Theme.sidePillHeight) / 2
                    monitorName: root.monitorName
                    expanded: BarState.isOpenFor("search", root.monitorName)
                }

                // network pulse wipe: appears on a network change (3s hold, re-armed by
                // hover/click) and never touches the main stack; right-pinned, growing leftward.
                Item {
                    id: networkPiece
                    anchors.top: Settings.barOrientation ? parent.top : undefined
                    anchors.bottom: Settings.barOrientation ? undefined : parent.bottom
                    width: netClip.width
                    height: root.sidePillBand
                    visible: networkPiece.shown
                    readonly property real targetWidth: netLoader.item ? netLoader.item.implicitWidth : 140
                    property bool shown: false
                    property bool flag: BarState.isOpenFor("network", root.monitorName)
                    onFlagChanged: networkPiece.setShown(networkPiece.flag)
                    Component.onCompleted: networkPiece.setShown(networkPiece.flag)
                    property real openT: 0
                    function setShown(open) {
                        if (open) {
                            netCloseTimer.stop();
                            shown = true;
                            openT = 1;
                        } else {
                            if (!shown)
                                return;
                            openT = 0;
                            netCloseTimer.restart();
                        }
                    }
                    Timer {
                        id: netCloseTimer
                        interval: leftClip.expandDuration
                        onTriggered: networkPiece.shown = false
                    }
                    IslandExpandClip {
                        id: netClip
                        horizontal: true
                        fromLeft: false
                        expand: networkPiece.openT
                        contentWidth: networkPiece.targetWidth
                        anchors.right: parent.right
                        anchors.top: parent.top
                        Item {
                            width: networkPiece.targetWidth
                            height: networkPiece.height
                            anchors.right: parent.right
                            anchors.top: parent.top
                            Loader {
                                id: netLoader
                                anchors.centerIn: parent
                                active: networkPiece.shown
                                sourceComponent: networkPiecePage
                                onLoaded: {
                                    if (item && item["monitorName"] !== undefined)
                                        item.monitorName = root.monitorName;
                                }
                            }
                        }
                    }
                    Component {
                        id: networkPiecePage
                        NetworkWidget {}
                    }
                }
            }
        }

        // Hover on the dead right side reveals the record circle in the right pill; suppressed
        // while the right island is open (the cursor dwells there to open it).
        Item {
            id: recHotZone
            x: pill.x + pill.width
            y: pill.y
            width: parent.width - x
            height: pill.height
            HoverHandler {
                id: recHover
                enabled: !BarState.isOpenFor("right", root.monitorName)
            }
        }

        // ---- right side pill (media + recording) ----
        // Chained right of the main pill: each fill its own surface 8px apart, sized by the Row.
        Item {
            id: rightSidePill
            // Rigid chain right of the main pill (no Behavior).
            x: pill.x + pill.width + Theme.sidePillMargin
            y: Settings.barOrientation ? root.barMargin + Theme.sidePillMargin / 2 : parent.height - height - root.barMargin - Theme.sidePillMargin / 2
            // grows per-frame (Behavior-free — media's own height Behavior
            // drives it) so the click-mask Region tracks the expanded pill
            height: Math.max(root.sidePillBand, mediaPiece.height, recordingPiece.height, screenshotPiece.height)
            width: rightSideContents.implicitWidth
            // Read the contents' OWN inputs, never a child's `visible`: Qt propagates false
            // into descendants, so such a binding latches off (media stayed invisible for good).
            visible: root.barVisible && (mediaPiece.hasPlayable || recordingPiece.shown)
            Row {
                id: rightSideContents
                anchors.horizontalCenter: parent.horizontalCenter
                // pinned to the band edge (see leftSidePill) so pill growth
                // always extends away from the screen edge
                anchors.top: Settings.barOrientation ? parent.top : undefined
                anchors.bottom: Settings.barOrientation ? undefined : parent.bottom
                spacing: Theme.spacing

                // mini media status (icon + play state + title): hover/click pulses the player
                // island, middle-click toggles playback; wiped left -> right, width riding the clip.
                Item {
                    id: mediaPiece
                    anchors.top: Settings.barOrientation ? parent.top : undefined
                    anchors.bottom: Settings.barOrientation ? undefined : parent.bottom
                    width: mediaWipe.width
                    // covers the band and media's vertical growth
                    height: Math.max(root.sidePillBand, (root.sidePillBand - Theme.sidePillHeight) / 2 + sideMedia.height)
                    readonly property bool hasPlayable: sideMedia.hasPlayable
                    property bool shown: false
                    property bool flag: sideMedia.hasPlayable
                    onFlagChanged: mediaPiece.setShown(mediaPiece.flag)
                    Component.onCompleted: mediaPiece.setShown(mediaPiece.flag)
                    property real openT: 0
                    function setShown(open) {
                        if (open) {
                            mediaPieceCloseTimer.stop();
                            shown = true;
                            openT = 1;
                        } else {
                            if (!shown)
                                return;
                            openT = 0;
                            mediaPieceCloseTimer.restart();
                        }
                    }
                    Timer {
                        id: mediaPieceCloseTimer
                        interval: leftClip.expandDuration
                        onTriggered: mediaPiece.shown = false
                    }
                    IslandExpandClip {
                        id: mediaWipe
                        horizontal: true
                        fromLeft: true
                        expand: mediaPiece.openT
                        contentWidth: sideMedia.width
                        anchors.left: parent.left
                        anchors.top: parent.top
                        Item {
                            width: sideMedia.width
                            height: mediaPiece.height
                            anchors.left: parent.left
                            anchors.top: parent.top
                            MediaSidePill {
                                id: sideMedia
                                // band-centered when compact, grows off the
                                // band edge while the launcher island is open
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.top: Settings.barOrientation ? parent.top : undefined
                                anchors.bottom: Settings.barOrientation ? undefined : parent.bottom
                                anchors.topMargin: (root.sidePillBand - Theme.sidePillHeight) / 2
                                anchors.bottomMargin: (root.sidePillBand - Theme.sidePillHeight) / 2
                                monitorName: root.monitorName
                                expanded: BarState.isOpenFor("search", root.monitorName)
                            }
                        }
                    }
                }

                // recording wipe piece (right side pills wipe left -> right): fixed-height body,
                // the clip's width animates and the Row reflows on it, so nothing jumps.
                Item {
                    id: recordingPiece
                    anchors.top: Settings.barOrientation ? parent.top : undefined
                    anchors.bottom: Settings.barOrientation ? undefined : parent.bottom
                    width: recWipeClip.width
                    // Grows with the launcher-expanded island (band pinned, growth away from
                    // the edge), Behavior-free: rides the island's own height stem per frame
                    height: Math.max(root.sidePillBand, (root.sidePillBand - Theme.sidePillHeight) / 2 + (recLoader.item ? recLoader.item.height : Theme.sidePillHeight))
                    visible: recordingPiece.shown
                    readonly property real targetWidth: recLoader.item ? recLoader.item.width : 190
                    // Recording on this monitor, or the idle circle from the empty-right hover;
                    // `starting` pins it open through the ~2s pgrep lag before gsr is up.
                    readonly property bool recFlag: (ScreenRecorder.isRecording || ScreenRecorder.starting) && ScreenRecorder.targetMonitors.includes(root.monitorName)
                    property bool shown: false
                    // Revealed on the empty-right hover, on an actual recording/start, or while
                    // the launcher island is open (expansion moment, weather-pill recipe)
                    property bool flag: recHover.hovered || recFlag || BarState.isOpenFor("search", root.monitorName)
                    onFlagChanged: {
                        if (recordingPiece.flag) {
                            recCloseConfirm.stop();
                            recordingPiece.setShown(true);
                        } else {
                            // recHover flaps under a stationary pointer and each fold's wipe
                            // re-churns the re-eval, so the absence must persist to fold.
                            recCloseConfirm.restart();
                        }
                    }
                    Component.onCompleted: recordingPiece.setShown(recordingPiece.flag)
                    property real openT: 0
                    function setShown(open) {
                        if (open) {
                            recCloseTimer.stop();
                            shown = true;
                            openT = 1;
                        } else {
                            if (!shown)
                                return;
                            openT = 0;
                            recCloseTimer.restart();
                        }
                    }
                    Timer {
                        id: recCloseConfirm
                        // Island-standard 1s leave grace: any shorter hover stutter is swallowed
                        // and never touches the wipe
                        interval: 1000
                        onTriggered: if (!recordingPiece.flag)
                            recordingPiece.setShown(false)
                    }
                    Timer {
                        id: recCloseTimer
                        interval: leftClip.expandDuration
                        onTriggered: recordingPiece.shown = false
                    }
                    IslandExpandClip {
                        id: recWipeClip
                        horizontal: true
                        fromLeft: true
                        expand: recordingPiece.openT
                        contentWidth: recordingPiece.targetWidth
                        anchors.left: parent.left
                        anchors.top: parent.top
                        Item {
                            width: recordingPiece.targetWidth
                            height: recordingPiece.height
                            anchors.left: parent.left
                            anchors.top: parent.top
                            Loader {
                                id: recLoader
                                // MediaSidePill pin: edge-pinned so the grown
                                // island extends away from the screen edge
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.top: Settings.barOrientation ? parent.top : undefined
                                anchors.bottom: Settings.barOrientation ? undefined : parent.bottom
                                anchors.topMargin: (root.sidePillBand - Theme.sidePillHeight) / 2
                                anchors.bottomMargin: (root.sidePillBand - Theme.sidePillHeight) / 2
                                active: recordingPiece.shown
                                sourceComponent: recordingPage
                                onLoaded: {
                                    if (item && item["monitorName"] !== undefined)
                                        item.monitorName = root.monitorName;
                                    if (item && item["expanded"] !== undefined)
                                        item.expanded = Qt.binding(() => BarState.isOpenFor("search", root.monitorName));
                                }
                            }
                        }
                    }
                }

                // screenshot piece: same wipe mechanics as recording, revealed by the empty
                // right-zone hover only and folding after the 1s grace (wipe flaps self-sustain).
                Item {
                    id: screenshotPiece
                    anchors.top: Settings.barOrientation ? parent.top : undefined
                    anchors.bottom: Settings.barOrientation ? undefined : parent.bottom
                    width: shotWipeClip.width
                    // grows with the launcher-expanded island (see the
                    // recording piece above for the same recipe)
                    height: Math.max(root.sidePillBand, (root.sidePillBand - Theme.sidePillHeight) / 2 + (shotLoader.item ? shotLoader.item.height : Theme.sidePillHeight))
                    visible: screenshotPiece.shown
                    readonly property real targetWidth: shotLoader.item ? shotLoader.item.width : 190
                    property bool shown: false
                    // reveal on the empty-right-zone hover, or while the
                    // launcher island is open (expansion moment)
                    property bool flag: recHover.hovered || BarState.isOpenFor("search", root.monitorName)
                    onFlagChanged: {
                        if (screenshotPiece.flag) {
                            shotCloseConfirm.stop();
                            screenshotPiece.setShown(true);
                        } else {
                            // require the leave to persist (probe-proven
                            // transient flap must not start a wipe)
                            shotCloseConfirm.restart();
                        }
                    }
                    property real openT: 0
                    function setShown(open) {
                        if (open) {
                            shotCloseTimer.stop();
                            shown = true;
                            openT = 1;
                        } else {
                            if (!shown)
                                return;
                            openT = 0;
                            shotCloseTimer.restart();
                        }
                    }
                    Timer {
                        id: shotCloseConfirm
                        interval: 1000
                        onTriggered: if (!screenshotPiece.flag)
                            screenshotPiece.setShown(false)
                    }
                    Timer {
                        id: shotCloseTimer
                        interval: leftClip.expandDuration
                        onTriggered: screenshotPiece.shown = false
                    }
                    IslandExpandClip {
                        id: shotWipeClip
                        horizontal: true
                        fromLeft: true
                        expand: screenshotPiece.openT
                        contentWidth: screenshotPiece.targetWidth
                        anchors.left: parent.left
                        anchors.top: parent.top
                        Item {
                            width: screenshotPiece.targetWidth
                            height: screenshotPiece.height
                            anchors.left: parent.left
                            anchors.top: parent.top
                            Loader {
                                id: shotLoader
                                // MediaSidePill pin (see the recording loader)
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.top: Settings.barOrientation ? parent.top : undefined
                                anchors.bottom: Settings.barOrientation ? undefined : parent.bottom
                                anchors.topMargin: (root.sidePillBand - Theme.sidePillHeight) / 2
                                anchors.bottomMargin: (root.sidePillBand - Theme.sidePillHeight) / 2
                                active: screenshotPiece.shown
                                sourceComponent: screenshotPage
                                onLoaded: {
                                    if (item && item["monitorName"] !== undefined)
                                        item.monitorName = root.monitorName;
                                    if (item && item["expanded"] !== undefined)
                                        item.expanded = Qt.binding(() => BarState.isOpenFor("search", root.monitorName));
                                }
                            }
                        }
                    }
                }
            }
            Component {
                id: recordingPage
                RecordingIsland {}
            }
            Component {
                id: screenshotPage
                ScreenshotIsland {}
            }
        }

        // ---- media pill (centered floater below the main pill) ----
        // Owns PlayerIsland: visible only while BarState resolves "player" (2.5s, hover pins).
        Item {
            id: mediaPill
            width: mediaLoader.item ? mediaLoader.item.implicitWidth : 408
            height: mediaLoader.item ? mediaLoader.item.implicitHeight : 0
            // Centered under the main pill, clamped 8px inside the edges.
            // x tracks rigidly (no Behavior — coupled to width animations).
            x: Math.max(8, Math.min(parent.width - width - 8, pill.x + (pill.width - width) / 2))
            // Below the main pill like toasts; toasts stack underneath this
            // pill when both show (see the props pushed into notifPill).
            y: Settings.barOrientation ? pill.y + pill.height + 8 + root.waveHangPush : pill.y - height - 8 - root.waveHangPush
            visible: mediaPill.shown && root.barVisible
            property bool shown: false
            property bool flag: BarState.isOpenFor("player", root.monitorName)
            onFlagChanged: mediaPill.setShown(mediaPill.flag)
            Component.onCompleted: mediaPill.setShown(mediaPill.flag)
            function setShown(open) {
                if (open) {
                    mediaCloseTimer.stop();
                    if (!shown) {
                        // Fresh open: the Loader (re)creates PlayerIsland,
                        // whose own onCompleted unfolds expand 0 -> 1.
                        shown = true;
                    } else if (mediaLoader.item && mediaLoader.item["expand"] !== undefined) {
                        // Reopen mid-fold: cancel the fold and unfold again.
                        mediaLoader.item.expand = 1;
                    }
                } else {
                    if (!shown)
                        return;
                    // Fold first; the hide timer below unmaps when done.
                    if (mediaLoader.item && mediaLoader.item["expand"] !== undefined)
                        mediaLoader.item.expand = 0;
                    mediaCloseTimer.restart();
                }
            }
            Timer {
                id: mediaCloseTimer
                interval: leftClip.expandDuration
                onTriggered: mediaPill.shown = false
            }
            Loader {
                id: mediaLoader
                anchors.fill: parent
                active: mediaPill.shown
                asynchronous: false
                sourceComponent: mediaPlayerPage
                onLoaded: {
                    if (item && item["monitorName"] !== undefined)
                        item.monitorName = root.monitorName;
                }
            }
            Component {
                id: mediaPlayerPage
                PlayerIsland {}
            }
        }

        // ---- OSD pill (centered floater below the main pill) ----
        // Owns OsdIsland: shown while "volume"/"brightness" resolves, stacked above toasts.
        Item {
            id: osdPill
            width: osdLoader.item ? osdLoader.item.implicitWidth : 400
            height: osdLoader.item ? osdLoader.item.implicitHeight : 0
            // Centered under the main pill, clamped 8px inside the edges.
            // x tracks rigidly (no Behavior — coupled to width animations).
            x: Math.max(8, Math.min(parent.width - width - 8, pill.x + (pill.width - width) / 2))
            // Below the main pill like toasts; below the media pill when
            // both show (see the props pushed into notifPill).
            y: Settings.barOrientation ? (mediaPill.visible ? mediaPill.y + mediaPill.height + 8 : pill.y + pill.height + 8) + root.waveHangPush : (mediaPill.visible ? mediaPill.y - height - 8 : pill.y - height - 8) - root.waveHangPush
            visible: osdPill.shown && root.barVisible
            property bool shown: false
            // Membership, not resolved state: the resolved state holds one island at a time, so
            // a main-pill switch would unmap the OSD mid-pulse; membership clears with the hold.
            property bool flag: BarState.isOpenFor("volume", root.monitorName) || BarState.isOpenFor("brightness", root.monitorName)
            onFlagChanged: osdPill.setShown(osdPill.flag)
            Component.onCompleted: osdPill.setShown(osdPill.flag)
            function setShown(open) {
                if (open) {
                    osdCloseTimer.stop();
                    if (!shown) {
                        // Fresh open: the Loader (re)creates OsdIsland,
                        // whose own onCompleted unfolds expand 0 -> 1.
                        shown = true;
                    } else if (osdLoader.item && osdLoader.item["expand"] !== undefined) {
                        // Reopen mid-fold: cancel the fold and unfold again.
                        osdLoader.item.expand = 1;
                    }
                } else {
                    if (!shown)
                        return;
                    // Fold first; the hide timer below unmaps when done.
                    if (osdLoader.item && osdLoader.item["expand"] !== undefined)
                        osdLoader.item.expand = 0;
                    osdCloseTimer.restart();
                }
            }
            Timer {
                id: osdCloseTimer
                interval: leftClip.expandDuration
                onTriggered: osdPill.shown = false
            }
            Loader {
                id: osdLoader
                anchors.fill: parent
                active: osdPill.shown
                asynchronous: false
                sourceComponent: osdPage
                onLoaded: {
                    if (item && item["monitorName"] !== undefined)
                        item.monitorName = root.monitorName;
                }
            }
            Component {
                id: osdPage
                OsdIsland {}
            }
        }

        // ---- notification pill (centered below the main pill) ----
        // Tracks the main pill geometry; stays mapped on toasts alone (notifPill.hasContent).
        NotificationPopups {
            id: notifPill
            monitorName: root.monitorName
            pillX: pill.x
            pillY: pill.y
            pillW: pill.width
            pillH: pill.height
            topBar: Settings.barOrientation
            mediaVisible: mediaPill.visible
            mediaY: mediaPill.y
            mediaH: mediaPill.height
            osdVisible: osdPill.visible
            osdY: osdPill.y
            osdH: osdPill.height
            waveHang: root.waveHangPush
        }

        // ---- hot zones (left/right island reveal strips) ----
        HotZone {
            id: leftHot
            side: "left"
            monitorName: root.monitorName
            size: Settings.leftPanelHotZoneSize
            enabled: Settings.leftPanelHotZone
            panelLock: Settings.panelLockFor("left", root.monitorName)
            clickThrough: islandDismiss.clickOutsideActive
        }
        HotZone {
            id: rightHot
            side: "right"
            monitorName: root.monitorName
            size: Settings.rightPanelHotZoneSize
            enabled: Settings.rightPanelHotZone
            panelLock: Settings.panelLockFor("right", root.monitorName)
            clickThrough: islandDismiss.clickOutsideActive
        }
    }

    // The toast pill maps on toasts alone so notifications survive a
    // concealed bar (the old separate window always did).
    visible: barVisible || notifPill.hasContent
}
