import QtQuick
import Quickshell.Hyprland
import qs.theme
import qs.services
import qs.widgets.shared

// Bottom workspace strip: 10 bars, 5px tall, across the bar width; a switch,
// hover or special-open expands it to show app icons (ring wave from focus).
Item {
    id: root

    // Each Bar creates its own strip. Keep workspace focus, special-workspace
    // state, and client alerts tied to the monitor that owns this instance.
    property string monitorName: ""
    // Pills sit on the bar's outer edge: top bar = strip hangs down, bottom bar =
    // mirrored (strip above the row, wave climbs). Every anchor below follows this.
    property bool topBar: true

    property int count: 10
    property real barHeight: 2
    property real iconSize: Theme.fontSizeSmall
    property real btnSpacing: 0
    // Horizontal inset of the strip Row so the end buttons don't flush against
    // the pill's straight edges.
    property real edgeMargin: 0
    property real hitHeight: 6
    // Gap between a slot's icon holder and its bar (Column spacing).
    property real iconSpacing: 2
    // --- wave reveal tuning ---
    // Each ring out adds `waveStep` from a floor fitting icon + bar; `maxRings` caps the ramp.
    property real headroom: 0
    property real waveStep: 4
    property int maxRings: 4
    property int peekDuration: 1000
    // Width of the special slot relative to a normal one.
    property real specialRatio: 0.55
    // Bottom edge of the never-growing pill, in strip coordinates: hang
    // backgrounds must paint only below it or they double-blend darker.
    property real pillOuterPad: 4
    readonly property real pillFlush: root.hitHeight + root.pillOuterPad

    // --- derived wave geometry ---
    // Normal slots map 1-5 → 0-4, the narrow special takes 5, 6-10 follow as 6-10.
    function slotIndex(wid) {
        return wid <= 5 ? wid - 1 : wid;
    }
    // Button the wave radiates from: hover wins, then special focus, else the
    // nearest edge (slot MouseAreas track it, the strip HoverHandler clears it).
    property int hoverAnchor: -1
    readonly property int focusIndex: {
        if (root.hoverAnchor >= 0)
            return root.hoverAnchor;
        if (root.specialFocusedHere)
            return 5;
        return Math.max(0, Math.min(root.count, root.slotIndex(root.focusedId)));
    }
    // Full height of a button's content (icon holder + gap + bar).
    readonly property real contentMin: root.iconSize + root.iconSpacing + root.barHeight
    // Shortest button: its own content plus `headroom`, so the ring that is
    // furthest from focus still never clips.
    readonly property real floorHeight: root.contentMin + root.headroom
    // Tallest button (ring 0, the focused one) — also the strip's own
    // expanded height, so the pill's bottom edge rests on it.
    readonly property real expandedHeight: root.floorHeight + root.waveStep * root.maxRings
    // Overshoot headroom so the bounce peak is never clipped by the canvas,
    // strip row or pill clip; rest geometry stays at expandedHeight.
    readonly property real wavePeakFactor: 1.30
    readonly property real waveExtent: root.hitHeight + (root.expandedHeight - root.hitHeight) * root.wavePeakFactor

    property bool expanded: false
    // Edge-latched hover peek: a HoverHandler fires on a fresh item under a still
    // cursor (every island switch recreates this widget) — only real edges count.
    property bool hoverPeek: false
    // Settle gate: ignore all auto-expand triggers for a beat after
    // creation so recreation/refresh transients can't pop the strip.
    property bool _ready: false
    // True while icons are revealed.
    readonly property bool showIcons: root.expanded || root.hoverPeek
    // Shared wave phase: one animated value each drives every slot together.
    property real waveT: root.showIcons ? 1 : 0
    Behavior on waveT {
        NumberAnimation {
            duration: Theme.anim.defaultSpatial
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.anim.expressiveDefaultSpatial
        }
    }
    property real waveCenter: root.focusIndex
    Behavior on waveCenter {
        NumberAnimation {
            duration: Theme.anim.defaultSpatial
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.anim.expressiveDefaultSpatial
        }
    }
    property real specialT: root.specialOpen ? 1 : 0
    Behavior on specialT {
        NumberAnimation {
            duration: Theme.anim.defaultSpatial
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.anim.expressiveDefaultSpatial
        }
    }
    // Overshoot-settle multiplier: strip reveal peaks past rest, then rings
    // down 0.93 -> 1.05 -> 1; one multiplier scales every slot together.
    property real waveBounce: 1
    SequentialAnimation {
        id: bounceAnim
        Anim {
            target: root
            property: "waveBounce"
            to: root.wavePeakFactor
            duration: Theme.anim.micro
            easing.bezierCurve: Theme.anim.standard
        }
        Anim {
            target: root
            property: "waveBounce"
            to: 0.93
            duration: Theme.anim.small
            easing.bezierCurve: Theme.anim.standard
        }
        Anim {
            target: root
            property: "waveBounce"
            to: 1.05
            duration: Theme.anim.micro
            easing.bezierCurve: Theme.anim.standard
        }
        Anim {
            target: root
            property: "waveBounce"
            to: 1.0
            duration: Theme.anim.micro
            easing.bezierCurve: Theme.anim.standard
        }
    }
    // Wave/alarm gate for the window input mask + bar hover chaining: hangs sit
    // outside the pill, so clicks need their own region; `_hangHold` outlives it.
    readonly property bool hasBlinks: Object.keys(root.blinking).length > 0
    property bool _hangHold: false
    Timer {
        id: hangHoldTimer
        interval: 280
        onTriggered: root._hangHold = false
    }
    onHasBlinksChanged: {
        if (!root.hasBlinks) {
            root._hangHold = true;
            hangHoldTimer.restart();
        }
    }
    readonly property bool stripExpanded: root.showIcons || root.waveT > 0 || root.hasBlinks || root._hangHold || root.specialOpen || root.specialT > 0
    readonly property bool stripHovered: stripHover.hovered
    // Px the buttons hang below the pill; Bar.qml extends the clip by this while
    // the wave is up.
    readonly property real stripHang: root.waveExtent - root.hitHeight
    // The strip Row spans the full wave extent below the pill — the mask
    // region item for the hanging buttons (root itself is only 6px tall).
    readonly property Item waveHitbox: strip
    // 0 collapsed → 1 at this button's target; drives icon opacity so a waiting
    // button is invisible rather than short, and fades with its own collapse.
    function revealProgress(reveal, target) {
        return Math.max(0, Math.min(1, (reveal - root.hitHeight) / Math.max(1, target - root.hitHeight)));
    }
    function liftShape(x) {
        const c = Math.max(0, Math.min(1, x));
        return c * c * (3 - 2 * c) * root.waveBounce;
    }
    // Shared wave phase: 0 at the centre's feet, 1 once the front has passed.
    function waveLift(d) {
        return root.liftShape((root.waveT * (root.count + 2) - d) / 2);
    }
    // Alert rides the same spatial shape as a centred wave slot.
    function alertFactor(alerting, t) {
        return alerting ? root.liftShape(t * (root.count + 2) / 2) : 0;
    }

    // Buttons idle at 50%; on reveal the focused one is 100% and each ring out loses half
    // the headroom, hitting the 50% floor at maxRings.
    readonly property real idleOpacity: 0.3
    function revealOpacity(ring) {
        return 1.0 - (1.0 - root.idleOpacity) / root.maxRings * ring;
    }

    // --- new-client blink: 3 blinks on unfocused workspaces ---
    // Count increase arms 6 half-blinks at 220ms; map wid → ticks, reassigned whole.
    property var _counts: ({})
    property bool _countsInit: false
    property var blinking: ({})
    property bool blinkPhase: true
    // Per-wid animated alert phase for the Canvas; delegates own the Behavior.
    property var alertProg: ({})
    property int alertRev: 0
    function publishAlert(wid, t) {
        root.alertProg[wid] = t;
        root.alertRev++;
    }
    readonly property var clientCounts: {
        Hyprland.toplevels.values;
        const m = {};
        for (let i = 1; i <= root.count; i++)
            m[i] = 0;
        for (const t of Hyprland.toplevels.values) {
            if (t.monitor?.name !== root.monitorName)
                continue;
            const id = t.workspace?.id ?? -1;
            if (id >= 1 && id <= root.count)
                m[id]++;
        }
        return m;
    }
    onClientCountsChanged: {
        const cur = root.clientCounts;
        if (!root._countsInit) {
            root._counts = Object.assign({}, cur);
            root._countsInit = true;
            return;
        }
        const prev = root._counts;
        const nb = Object.assign({}, root.blinking);
        let touch = false;
        let armed = false;
        for (let i = 1; i <= root.count; i++) {
            const o = prev[i] ?? 0, n = cur[i] ?? 0;
            if (n > o && i !== root.focusedId) {
                // A new client on an unfocused workspace rides its own button
                // alone — no strip-wide reveal, no conflict with a running wave.
                nb[i] = 6;
                touch = true;
                armed = true;
            } else if (i === root.focusedId && nb[i] !== undefined) {
                delete nb[i];
                touch = true;
            }
        }
        root._counts = Object.assign({}, cur);
        if (touch)
            root.blinking = nb;
        // Expanded strip is already at full reveal; only its blink shows.
        if (armed && !root.showIcons)
            root.kickBounce();
    }
    Timer {
        id: blinkTimer
        interval: 220
        repeat: true
        running: Object.keys(root.blinking).length > 0
        onTriggered: {
            root.blinkPhase = !root.blinkPhase;
            const nb = {};
            for (const k in root.blinking) {
                const r = root.blinking[k] - 1;
                if (r > 0)
                    nb[k] = r;
            }
            root.blinking = nb;
        }
    }

    Timer {
        id: readyTimer
        interval: 400
        onTriggered: root._ready = true
    }
    Component.onCompleted: readyTimer.start()

    function requestExpand() {
        if (!root._ready)
            return;
        root.expanded = true;
        peekTimer.restart();
    }
    function kickBounce() {
        if (Theme.anim.scale <= 0) {
            bounceAnim.stop();
            root.waveBounce = 1;
            return;
        }
        bounceAnim.restart();
    }

    // Fully retracted: clear the hover peak and hold the clip one more
    // flight so the last tab finishes its fold.
    function finishCollapse() {
        if (!root.showIcons && root.waveT <= 0 && root._ready) {
            root.hoverAnchor = -1;
            root._hangHold = true;
            hangHoldTimer.restart();
        }
    }
    onWaveTChanged: root.finishCollapse()
    // Sub-frame hover: showIcons can fall before waveT ever leaves 0, so the
    // retraction check must also run on the way down, not only at waveT == 0.
    onShowIconsChanged: {
        root.finishCollapse();
        if (root.showIcons)
            root.kickBounce();
        else {
            bounceAnim.stop();
            root.waveBounce = 1;
        }
    }

    // Layout vs geometry: the Column sees only the collapsed strip, so the pill
    // never resizes; the hang lives on `strip` below (Bar.qml wires waveHitbox).
    implicitHeight: hitHeight

    readonly property var localMonitor: {
        Hyprland.monitors.values;
        if (!root.monitorName)
            return null;
        return Hyprland.monitors.values.find(m => m.name === root.monitorName) ?? null;
    }
    // activeWorkspace stays local when the pointer focuses another monitor;
    // focusedWorkspace is only the startup/hotplug fallback.
    readonly property var localWorkspace: {
        const active = root.localMonitor?.activeWorkspace;
        if (active)
            return active;
        return Hyprland.focusedMonitor?.name === root.monitorName ? Hyprland.focusedWorkspace : null;
    }
    readonly property int focusedId: root.localWorkspace?.id ?? 1
    onFocusedIdChanged: {
        // Entering special is not a numbered switch: only the special tab hangs;
        // leaving it lands on a real workspace and peeks normally.
        if (!root.specialFocusedHere) {
            root.requestExpand();
            if (root.showIcons)
                root.kickBounce();
        }
        // A real switch re-peaks the wave even while the mouse leaves: clearing
        // here is one coherent retarget, not the old double animation.
        root.hoverAnchor = -1;
        if (root.blinking[root.focusedId] !== undefined) {
            const nb = Object.assign({}, root.blinking);
            delete nb[root.focusedId];
            root.blinking = nb;
        }
    }
    Timer {
        id: peekTimer
        interval: root.peekDuration
        onTriggered: root.expanded = false
    }

    // per-workspace snapshot (reactive): [{id, occupied, icon}]
    readonly property var wsData: {
        Hyprland.toplevels.values;
        Hyprland.workspaces.values;
        const out = [];
        for (let i = 1; i <= root.count; i++) {
            const tops = Hyprland.toplevels.values.filter(t => (t.workspace?.id ?? -1) === i);
            out.push({
                id: i,
                occupied: tops.length > 0,
                icon: tops.length > 0 ? WorkspaceIcons.forToplevel(tops[0]) : WorkspaceIcons.emptyIcon
            });
        }
        return out;
    }

    // --- special workspace (reactive) ---
    readonly property var specialTops: {
        Hyprland.toplevels.values;
        Hyprland.workspaces.values;
        return Hyprland.toplevels.values.filter(t => t.monitor?.name === root.monitorName && ((t.workspace?.name ?? "") + "").startsWith("special"));
    }
    readonly property bool specialOccupied: root.specialTops.length > 0
    readonly property bool specialFocusedHere: ((root.localWorkspace?.name ?? "") + "").startsWith("special")
    // Quickshell 0.3.2 ignores Hyprland's activespecial event and leaves
    // activeToplevel stale, so track special visibility from the raw event instead.
    property bool _specialSeen: false
    property bool _specialOn: false
    readonly property bool _specialSeed: {
        const sp = root.localMonitor?.lastIpcObject?.specialWorkspace;
        return ((sp?.name ?? "") + "").startsWith("special");
    }
    readonly property bool specialOpen: root._specialSeen ? root._specialOn : root._specialSeed
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name !== "activespecial")
                return;
            const data = event.data ?? "";
            const cut = data.lastIndexOf(",");
            if (cut < 0 || data.slice(cut + 1) !== root.monitorName)
                return;
            root._specialSeen = true;
            root._specialOn = cut > 0;
        }
    }
    onSpecialOpenChanged: {
        // Special toggling never peeks the wave; the tab hangs on its own. On
        // close, grab the one-flight hold so the fold plays under the clip.
        if (!root.specialOpen) {
            root._hangHold = true;
            hangHoldTimer.restart();
        }
    }
    readonly property string specialIconText: root.specialOccupied ? WorkspaceIcons.forToplevel(root.specialTops[0]) : WorkspaceIcons.specialIcon

    // Shared normal-slot delegate so left (1-5) and right (6-10) halves
    // stay identical.
    Component {
        id: wsSlot
        Item {
            id: slot
            required property var modelData
            readonly property int wid: modelData
            readonly property bool focused: root.focusedId === wid
            readonly property bool occupied: {
                const d = root.wsData[wid - 1];
                return d ? d.occupied : false;
            }
            readonly property bool alerting: root.blinking[slot.wid] !== undefined
            // Per-slot alert phase: same spatial rise and bounce as the wave.
            property real alertT: 0
            Behavior on alertT {
                id: alertBehavior
                Anim {}
            }
            onAlertingChanged: {
                if (slot.alerting) {
                    slot.alertT = 1;
                } else {
                    alertBehavior.enabled = false;
                    slot.alertT = 0;
                    alertBehavior.enabled = true;
                }
            }
            onAlertTChanged: root.publishAlert(slot.wid, slot.alertT)
            readonly property string iconText: {
                const d = root.wsData[wid - 1];
                return d ? d.icon : WorkspaceIcons.emptyIcon;
            }

            // Continuous distance from the wave centre; each ring out adds `waveStep`.
            readonly property real dist: Math.abs(root.slotIndex(slot.wid) - root.waveCenter)
            readonly property real ringD: Math.min(root.maxRings, slot.dist)
            readonly property real targetH: root.expandedHeight - root.waveStep * slot.ringD
            readonly property real reveal: root.hitHeight + (slot.targetH - root.hitHeight) * Math.max(root.waveLift(slot.dist), root.alertFactor(slot.alerting, slot.alertT))
            readonly property real revealT: root.revealProgress(slot.reveal, slot.targetH)

            width: strip.normalW
            height: strip.height

            // Anchored to the pill's outer edge and clipped: the animating height carries
            // the button away from the bar; one fixed anchor made every button ride an edge.
            Item {
                id: revealBox
                width: slot.width
                height: Math.max(0, slot.reveal)
                anchors.top: root.topBar ? parent.top : undefined
                anchors.bottom: root.topBar ? undefined : parent.bottom
                clip: true

                // Icon + line travel together off the pill's edge: the line leads at the far
                // end and the icon trails it. A bottom bar mirrors the pair, so the line sits
                // on the pill side and the icon drops below it.
                Item {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: root.topBar ? parent.bottom : undefined
                    anchors.top: root.topBar ? undefined : parent.top
                    height: slotIcon.height + root.iconSpacing + root.barHeight

                    // The reveal box clips the icon while the wave runs; an alerting
                    // button shows it even collapsed (the blink drives opacity).
                    Item {
                        id: slotIcon
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: root.topBar ? 0 : root.barHeight + root.iconSpacing
                        width: slot.width
                        height: (root.showIcons || slot.alerting) ? root.iconSize : 0

                        Text {
                            anchors.centerIn: parent
                            text: slot.iconText
                            color: slot.alerting ? Theme.accent : slot.focused ? Theme.accent : slot.occupied ? Theme.fg : Theme.muted
                            transformOrigin: Item.Center
                            scale: root.showIcons ? 1 + (root.waveBounce - 1) * 0.55 : 1
                            opacity: slot.revealT * (slot.alerting ? (root.blinkPhase ? 1.0 : 0.15) : root.showIcons ? root.revealOpacity(slot.ringD) : root.idleOpacity)
                            font.family: Theme.fontFamily
                            font.pixelSize: root.iconSize
                        }
                    }

                }
            }

            MouseArea {
                // Clicks/hover only over the revealed extent — the slot is the full
                // wave height and would swallow empty space; anchor clears on leave only.
                anchors.top: root.topBar ? parent.top : undefined
                anchors.bottom: root.topBar ? undefined : parent.bottom
                anchors.left: parent.left
                width: slot.width
                height: Math.max(0, slot.reveal)
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Hyprland.dispatch(`hl.dsp.focus({workspace=${slot.wid}})`)
                onEntered: root.hoverAnchor = root.slotIndex(slot.wid)
            }
        }
    }

    // One continuous wave line + hang fill under the Row: the contour through
    // every slot centre, stroked in per-slot slices of a single path.
    Canvas {
        id: waveCanvas
        x: root.edgeMargin
        anchors.top: root.topBar ? parent.top : undefined
        anchors.bottom: root.topBar ? undefined : parent.bottom
        width: strip.width
        height: root.waveExtent
        z: 0
        property color fill: Theme.surface
        property var paintInputs: [root.waveT, root.waveCenter, root.specialT, root.waveBounce, root.alertRev, root.blinkPhase, root.focusedId, root.blinking, root.wsData, strip.normalW, strip.specialW, root.btnSpacing, root.barHeight, root.expandedHeight, root.hitHeight, root.pillFlush, root.topBar, root.count, root.waveStep, root.maxRings, root.idleOpacity, Theme.accent, Theme.fg, Theme.muted, Theme.radius, Theme.surface]
        onFillChanged: requestPaint()
        onPaintInputsChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d");
            if (!ctx || width <= 0 || height <= 0)
                return;
            ctx.reset();
            const slots = [];
            let sx = 0;
            for (let k = 0; k < 11; k++) {
                const isSpecial = k === 5;
                const wid = isSpecial ? 0 : (k < 5 ? k + 1 : k);
                const coord = isSpecial ? 5 : root.slotIndex(wid);
                const w = isSpecial ? strip.specialW : strip.normalW;
                const d = Math.abs(coord - root.waveCenter);
                const ringD = Math.min(root.maxRings, d);
                const targetH = root.expandedHeight - root.waveStep * ringD;
                let revealH = root.hitHeight;
                let color = Theme.accent;
                let alpha = root.idleOpacity + (1.0 - root.idleOpacity) * root.waveT;
                if (isSpecial) {
                    revealH = root.hitHeight + (targetH - root.hitHeight) * Math.max(root.waveLift(d), root.specialT);
                } else {
                    const alerting = root.blinking[wid] !== undefined;
                    const entry = root.wsData ? root.wsData[wid - 1] : null;
                    const occupied = entry ? entry.occupied : false;
                    const alertLift = root.alertFactor(alerting, root.alertProg[wid] ?? 0);
                    revealH = root.hitHeight + (targetH - root.hitHeight) * Math.max(root.waveLift(d), alertLift);
                    color = alerting || root.focusedId === wid ? Theme.accent : occupied ? Theme.fg : Theme.muted;
                    if (alerting)
                        alpha = root.blinkPhase ? 1.0 : 0.15;
                }
                slots.push({
                    start: sx,
                    width: w,
                    end: sx + w + (k < 10 ? root.btnSpacing : 0),
                    center: sx + w / 2,
                    reveal: revealH,
                    fillH: Math.max(root.pillFlush, revealH),
                    color: color,
                    alpha: alpha
                });
                sx += w + root.btnSpacing;
            }
            const lineY = h => root.topBar ? h - root.barHeight / 2 : height - h + root.barHeight / 2;
            const fillY = h => root.topBar ? h : height - h;
            // Monotone Hermite: zero end tangents keep joins flat; sign change zeroes peak.
            const dx = [], d = [], m = [];
            let minR = slots[0].reveal, maxR = minR;
            for (let i = 0; i < slots.length; i++) {
                minR = Math.min(minR, slots[i].reveal);
                maxR = Math.max(maxR, slots[i].reveal);
                if (i < slots.length - 1) {
                    dx[i] = Math.max(1, slots[i + 1].center - slots[i].center);
                    d[i] = (slots[i + 1].reveal - slots[i].reveal) / dx[i];
                }
            }
            m[0] = 0;
            m[10] = 0;
            for (let i = 1; i < 10; i++)
                m[i] = d[i - 1] * d[i] <= 0 ? 0 : 2 * d[i - 1] * d[i] / (d[i - 1] + d[i]);
            const yAt = x => {
                if (x <= slots[0].center)
                    return lineY(slots[0].reveal);
                if (x >= slots[10].center)
                    return lineY(slots[10].reveal);
                for (let i = 1; i < slots.length; i++) {
                    if (x <= slots[i].center) {
                        const h = dx[i - 1];
                        const t = (x - slots[i - 1].center) / h;
                        const t2 = t * t, t3 = t2 * t;
                        const rv = (2 * t3 - 3 * t2 + 1) * slots[i - 1].reveal + (t3 - 2 * t2 + t) * h * m[i - 1] + (-2 * t3 + 3 * t2) * slots[i].reveal + (t3 - t2) * h * m[i];
                        return lineY(Math.max(minR, Math.min(maxR, rv)));
                    }
                }
                return lineY(slots[10].reveal);
            };
            // Hang fill against the pill, flush line to contour, far corners rounded.
            let maxFill = root.pillFlush;
            for (const s of slots)
                maxFill = Math.max(maxFill, s.fillH);
            if (maxFill > root.pillFlush) {
                const flushY = root.topBar ? root.pillFlush : height - root.pillFlush;
                const r = Math.min(Theme.radius, (maxFill - root.pillFlush) / 2, width / 2);
                const rL = Math.min(r, Math.max(0, slots[0].fillH - root.pillFlush) / 2);
                const rR = Math.min(r, Math.max(0, slots[10].fillH - root.pillFlush) / 2);
                const far0 = fillY(slots[0].fillH);
                const farR = fillY(slots[10].fillH);
                const dir = root.topBar ? -1 : 1;
                ctx.fillStyle = fill;
                ctx.beginPath();
                ctx.moveTo(0, flushY);
                ctx.lineTo(width, flushY);
                ctx.lineTo(width, farR + dir * rR);
                if (rR > 0)
                    ctx.quadraticCurveTo(width, farR, width - rR, farR);
                for (let i = slots.length - 1; i >= 0; i--)
                    ctx.lineTo(slots[i].center, fillY(slots[i].fillH));
                ctx.lineTo(rL, far0);
                if (rL > 0)
                    ctx.quadraticCurveTo(0, far0, 0, far0 + dir * rL);
                ctx.closePath();
                ctx.fill();
            }
            // One continuous contour, clipped to each slot's interval.
            ctx.lineWidth = root.barHeight;
            ctx.lineCap = "round";
            ctx.lineJoin = "round";
            for (const s of slots) {
                if (s.width <= 0)
                    continue;
                ctx.save();
                ctx.globalAlpha = s.alpha;
                ctx.strokeStyle = s.color;
                ctx.beginPath();
                ctx.rect(s.start, 0, s.end - s.start, height);
                ctx.clip();
                ctx.beginPath();
                ctx.moveTo(s.start, yAt(s.start));
                let lx = Math.ceil((s.start + 1e-6) / 2) * 2;
                let ci = 0;
                while (ci < slots.length && slots[ci].center <= s.start + 1e-6)
                    ci++;
                let lastX = s.start;
                while (lx < s.end - 1e-6 || (ci < slots.length && slots[ci].center < s.end - 1e-6)) {
                    const cx = ci < slots.length ? slots[ci].center : Infinity;
                    const nx = Math.min(lx, cx);
                    const advL = lx <= cx + 1e-6;
                    const advC = cx <= lx + 1e-6;
                    if (advL)
                        lx += 2;
                    if (advC)
                        ci++;
                    if (nx > lastX + 1e-6) {
                        ctx.lineTo(nx, yAt(nx));
                        lastX = nx;
                    }
                }
                ctx.lineTo(s.end, yAt(s.end));
                ctx.stroke();
                ctx.restore();
            }
            ctx.globalAlpha = 1.0;
        }
    }

    Row {
        id: strip
        // Full wave extent from the pill-side edge: the root is only 6px tall, so this
        // row deliberately hangs past it — below the pill on a top bar, above it on a bottom
        // bar. It also paints over the row's zone so the climbing wave is never buried.
        anchors.top: root.topBar ? parent.top : undefined
        anchors.bottom: root.topBar ? undefined : parent.bottom
        anchors.left: parent.left
        anchors.leftMargin: root.edgeMargin
        anchors.right: parent.right
        anchors.rightMargin: root.edgeMargin
        height: root.waveExtent
        spacing: root.btnSpacing
        z: root.topBar ? 0 : 1

        HoverHandler {
            id: stripHover
            onHoveredChanged: {
                // Latch genuine enter edges only — a fresh item materializing
                // under a stationary cursor (bar island switch) must not peek.
                if (stripHover.hovered) {
                    if (root._ready)
                        root.hoverPeek = true;
                } else {
                    root.hoverPeek = false;
                    // Anchor stays while collapsing (clearing retargets every button
                    // mid-flight, reads as lag); cleared when the collapse completes.
                }
            }
        }
        // 10 normal slots + 1 narrow special slot, 10 gaps total.
        readonly property real normalW: Math.max(0, (strip.width - root.btnSpacing * root.count) / (root.count + root.specialRatio))
        readonly property real specialW: strip.normalW * root.specialRatio

        Repeater {
            model: [1, 2, 3, 4, 5]
            delegate: wsSlot
        }

        // --- special workspace slot: middle, narrower, standout ---
        Item {
            id: specialSlot
            width: strip.specialW
            height: strip.height

            // Same wave at coordinate 5, plus its own open phase: the tab hangs
            // alone while the rest stays collapsed unless the wave unfolds it.
            readonly property real dist: Math.abs(5 - root.waveCenter)
            readonly property real ringD: Math.min(root.maxRings, specialSlot.dist)
            readonly property real targetH: root.expandedHeight - root.waveStep * specialSlot.ringD
            readonly property real reveal: root.hitHeight + (specialSlot.targetH - root.hitHeight) * Math.max(root.waveLift(specialSlot.dist), root.specialT)
            readonly property real revealT: root.revealProgress(specialSlot.reveal, specialSlot.targetH)

            Item {
                id: specialRevealBox
                width: specialSlot.width
                height: Math.max(0, specialSlot.reveal)
                anchors.top: root.topBar ? parent.top : undefined
                anchors.bottom: root.topBar ? undefined : parent.bottom
                clip: true

                // Same mirrored pair as the normal slots: line on the pill side, icon beyond.
                Item {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: root.topBar ? parent.bottom : undefined
                    anchors.top: root.topBar ? undefined : parent.top
                    height: specialIcon.height + root.iconSpacing + root.barHeight

                    Item {
                        id: specialIcon
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: root.topBar ? 0 : root.barHeight + root.iconSpacing
                        width: specialSlot.width
                        height: (root.showIcons || root.specialOpen) ? root.iconSize + 2 : 0

                        Text {
                            anchors.centerIn: parent
                            text: root.specialIconText
                            color: Theme.accent
                            transformOrigin: Item.Center
                            scale: root.showIcons ? 1 + (root.waveBounce - 1) * 0.55 : 1
                            opacity: specialSlot.revealT * (root.showIcons ? root.revealOpacity(specialSlot.ringD) : root.idleOpacity)
                            font.family: Theme.fontFamily
                            font.pixelSize: root.iconSize
                        }
                    }

                }
            }

            MouseArea {
                // Same rule as the normal slots: only the revealed extent.
                anchors.top: root.topBar ? parent.top : undefined
                anchors.bottom: root.topBar ? undefined : parent.bottom
                anchors.left: parent.left
                width: specialSlot.width
                height: Math.max(0, specialSlot.reveal)
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Hyprland.dispatch("hl.dsp.workspace.toggle_special()")
                onEntered: root.hoverAnchor = 5
            }
        }

        Repeater {
            model: [6, 7, 8, 9, 10]
            delegate: wsSlot
        }
    }
}
