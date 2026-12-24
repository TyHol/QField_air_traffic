import QtQuick
import QtQuick.Controls

// Plays QField for main.qml: iface, a map canvas whose view the steps move, toasts.
ApplicationWindow {
    id: root
    width: 400
    height: 700
    visible: true

    property var plugin: null
    property var toasts: []
    property real sceneTopMargin: 0
    property int passed: 0
    property int total: 0
    property int n0: 0
    property int mark: 0

    function displayToast(msg) {
        toasts = toasts.concat([msg])
        console.log("TOAST " + msg)
    }

    property QtObject ifaceObj: QtObject {
        function mainWindow() { return root }
        function mapCanvas() { return canvas }
        function findItemByObjectName(name) { return name === "pointHandler" ? pointHandler : null }
        function addItemToPluginsToolbar(item) { item.parent = bar }
    }

    QtObject {
        id: pointHandler
        property var handlers: ({})
        function registerHandler(name, fn) { handlers[name] = fn }
        function deregisterHandler(name) { delete handlers[name] }
    }

    Item {
        id: canvas
        anchors.fill: parent
        // WGS 84, north up, `scale` degrees per pixel round (lon0, lat0)
        property QtObject mapSettings: QtObject {
            property real lon0: -8.0
            property real lat0: 53.0
            property real scale: 0.001
            property var destinationCrs: ({ authid: "EPSG:4326" })
            property real rotation: 0
            property size outputSize: Qt.size(canvas.width, canvas.height)
            readonly property var center: ({ x: lon0, y: lat0 })
            signal visibleExtentChanged()
            onLon0Changed: visibleExtentChanged()
            onLat0Changed: visibleExtentChanged()
            onScaleChanged: visibleExtentChanged()
            function screenToCoordinate(p) {
                return { x: lon0 + (p.x - canvas.width / 2) * scale, y: lat0 - (p.y - canvas.height / 2) * scale }
            }
            function coordinateToScreen(p) {
                return Qt.point(canvas.width / 2 + (p.x - lon0) / scale, canvas.height / 2 - (p.y - lat0) / scale)
            }
        }
    }
    Item { id: bar; width: 60; height: 60 }

    function ms() { return canvas.mapSettings }
    function pan(dlon, dlat) { ms().lon0 += dlon; ms().lat0 += dlat }
    function shown(hex) { return plugin.liveInfo(hex) !== null }
    function sent() { return srv.count("") }
    function toastsSince(i) { return toasts.slice(i).join(" | ") }
    function pauseLeft() { return (plugin.pauseUntil - Date.now()) / 1000 }
    function check(name, ok, detail) {
        total++
        if (ok)
            passed++
        console.log((ok ? "PASS  " : "FAIL  ") + name + (ok || detail === undefined ? "" : "  → " + detail))
    }

    // Each step returns nothing (next step), a number (wait that many ms) or a function (wait until true).
    property var steps: [
        () => {
            const c = Qt.createComponent(mainQmlUrl)
            if (c.status !== Component.Ready) {
                check("main.qml loads", false, c.errorString())
                return
            }
            plugin = c.createObject(canvas)
            check("main.qml loads", plugin !== null)
            check("it uses the fake server", plugin.testCfg.source === "custom"
                  && plugin.testCfg.baseUrl.indexOf("http://127.0.0.1:") === 0, plugin.testCfg.baseUrl)
            check("My aircraft by default", plugin.testCfg.showMode === "mine")
        },

        // ---- My aircraft: the request asks for your codes, so the view never needs one
        () => { plugin.setTracking(true); return () => sent() >= 1 },
        () => 1000,
        () => {
            check("starting sends one request, for your aircraft", sent() === 1 && srv.count("/v2/hex/") === 1, srv.log())
            check("EI-IRD (in view) is shown", shown("4caef0"))
            check("EI-IRG (east of the view) is not", !shown("4caf18"))
            n0 = sent()
        },
        () => { pan(0.1, 0); return 2000 },       // five pans east, each past the 1.5 s pause after a move
        () => { pan(0.1, 0); return 2000 },
        () => { pan(0.1, 0); return 2000 },
        () => { pan(0.1, 0); return 2000 },
        () => { pan(0.1, 0); return 2000 },
        () => {
            check("five pans in My aircraft send no request", sent() === n0, (sent() - n0) + " sent")
            check("…and the aircraft panned to (EI-IRG) is shown", shown("4caf18"))
            check("…and EI-IRD, now off the map, is not", !shown("4caef0"))
            const g = plugin.liveInfo("4caf18")
            check("an aircraft shown again from the last reply ages from when that came", g && g.seen > 8,
                  g ? g.seen.toFixed(1) + " s" : "not shown")
        },
        () => { srv.slow(1.5); n0 = sent(); plugin.poll(); return 300 },
        () => { pan(0, -0.05); return 4500 },     // moved while the reply is held back
        () => {
            srv.slow(0)
            check("a pan during a request sends nothing more after it (My aircraft)", sent() === n0 + 1,
                  (sent() - n0) + " sent")
        },

        // ---- All aircraft: a request covers a circle; only a view beyond it needs another
        () => { n0 = sent(); plugin.setShow("all"); return () => srv.count("/v2/point/") >= 1 },
        () => 2500,
        () => {
            check("switching to All aircraft asks for the area once", sent() === n0 + 1, (sent() - n0) + " sent")
            check("…and shows the aircraft in it (EI-ABC)", shown("aaa001"))
            n0 = sent()
        },
        () => { ms().scale = 0.0005; return 2500 },
        () => {
            check("zooming in sends no request", sent() === n0, (sent() - n0) + " sent")
            check("…and EI-ABC is still shown", shown("aaa001"))
        },
        () => { pan(0.02, 0); return 2500 },
        () => check("a small pan inside the area fetched sends no request", sent() === n0, (sent() - n0) + " sent"),
        () => { ms().lat0 = 54.0; ms().lon0 = -8.0; return 2500 },
        () => {
            check("a pan beyond the area fetched asks again, once", sent() === n0 + 1, (sent() - n0) + " sent")
            check("…and shows what is there (G-ABCD)", shown("aaa002"))
            check("…and not what is now off the map (EI-ABC)", !shown("aaa001"))
        },

        // ---- the regular poll counts from the last request, whatever sent it
        () => { n0 = sent(); plugin.testCfg.pollSeconds = 6; return () => sent() > n0 },
        () => 2000,
        () => { n0 = sent(); ms().lat0 = 53.5; return () => sent() > n0 },
        () => { n0 = sent(); return () => sent() > n0 },
        () => {
            check("the next regular poll is a full interval after a pan's request", srv.lastGap() >= 5.5,
                  srv.lastGap().toFixed(1) + " s")
            plugin.testCfg.pollSeconds = 300
        },

        // ---- request limit: pause, and twice as long when it happens again
        () => { mark = toasts.length; srv.fail(1, 429); n0 = sent(); ms().lat0 = 52.5; return () => sent() > n0 },
        () => 500,
        () => {
            check("a request limit reply pauses requests for 60 s", pauseLeft() > 55 && pauseLeft() <= 60,
                  pauseLeft().toFixed(1))
            check("…and says so", toastsSince(mark).indexOf("request limit reached: pausing requests for 60 s") >= 0,
                  toastsSince(mark))
        },
        () => { n0 = sent(); pan(0, -0.5); return 2500 },
        () => check("nothing is sent while paused", sent() === n0, (sent() - n0) + " sent"),
        () => { plugin.pauseUntil = 0; mark = toasts.length; srv.fail(1, 429); n0 = sent(); pan(0, -0.5); return () => sent() > n0 },
        () => 500,
        () => {
            check("hitting the limit again pauses twice as long", pauseLeft() > 115 && pauseLeft() <= 120,
                  pauseLeft().toFixed(1))
            check("…and says so", toastsSince(mark).indexOf("pausing requests for 2 min") >= 0, toastsSince(mark))
        },
        () => { plugin.pauseUntil = 0; n0 = sent(); ms().lat0 = 54.0; return () => sent() > n0 },
        () => 500,
        () => {
            check("a good reply ends the run of limit hits", plugin.limitHits === 0, plugin.limitHits)
            check("…and its aircraft are shown", shown("aaa002"))
        },

        // ---- stopped: nothing sent, nothing shown
        () => { n0 = sent(); plugin.setTracking(false); pan(0.5, 0); return 3000 },
        () => {
            check("stopped: nothing is sent", sent() === n0, (sent() - n0) + " sent")
            check("…and nothing is shown", !shown("aaa002"))
            check("no two requests ever reached the server within 2 s", srv.minGap() >= 1.9,
                  srv.minGap().toFixed(2) + " s")
        }
    ]

    property int si: 0
    property var waitCond: null
    property real waitUntil: 0
    property real sleepUntil: 0

    Timer {
        id: tick
        interval: 50
        repeat: true
        onTriggered: root.advance()
    }

    function advance() {
        if (waitCond) {
            const ok = waitCond()
            if (!ok && Date.now() < waitUntil)
                return
            if (!ok)
                check("step " + si + " timed out waiting", false, srv.log())
            waitCond = null
        }
        if (Date.now() < sleepUntil)
            return
        if (si >= steps.length || (plugin === null && si > 0)) {
            tick.stop()
            console.log("RESULT " + passed + " / " + total + " passed")
            Qt.exit(passed === total ? 0 : 1)
            return
        }
        const r = steps[si++]()
        if (typeof r === "number")
            sleepUntil = Date.now() + r
        else if (typeof r === "function") {
            waitCond = r
            waitUntil = Date.now() + 15000
        }
    }

    function startTests() { tick.start() }
}
