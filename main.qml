// Copyright (C) 2026 TyHol
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import org.qfield
import org.qgis
import Theme

// QField Air Traffic — informal live aircraft overlay for QField
// Shows "My aircraft" (default: your own list of ICAO hex codes, drawn with an icon you
// choose; out of the box the six Irish Coast Guard helicopters), all aircraft, or aircraft
// matching filters, in the visible map area plus a small margin.
// Data: adsb.fi (free, 1 request/s, personal non-commercial use, credit adsb.fi),
// adsb.lol (ODbL; 500 requests/day per IP without a key) or any
// ADSBExchange-v2-compatible API. Flown track of a tapped aircraft: adsb.lol.
// NOT an operational tool: coverage gaps are likely when aircraft are low in
// valleys or out of range of volunteer receivers.
//
// Canvas button: tap = start/stop, long-press = what to show + settings.
// Settings also: QField Settings > Plugins > QField Air Traffic > configure (cog).

Item {
  id: plugin

  property var mainWindow: iface.mainWindow()
  property var mapCanvas: iface.mapCanvas()

  // ---- persistent settings -------------------------------------------------
  Settings {
    id: cfg
    category: "ircgHeliTracker"

    // what to show (always only aircraft in the visible map area)
    property string showMode: "mine"           // "mine" | "all" | "filtered" (0.1.0: "coastguard")
    // "My aircraft": ICAO hex code then an optional name, one per line (see parseMyAircraft)
    property string myAircraftList: "4CAEF0: EI-IRD\n4CAF18: EI-IRG\n4CAEF8: EI-IRO\n4CAED0: EI-IRR\n4CAF09: EI-IRS\n4CAF3A: EI-IRT"
    property string myIcon: "rescue"           // a key of `icons`, or "auto" (by aircraft type)
    property string myColour: "#e30613"
    // filters for "filtered" (comma-separated, case-insensitive, match any)
    property string regPrefixes: ""
    property string callsignPrefixes: ""
    property string hexCodes: ""
    // data source
    property string source: "adsb.fi"          // "adsb.fi" | "adsb.lol" | "custom"
    property string baseUrl: "https://api.adsb.lol/v2"   // custom source only
    property string adsblolKey: ""             // optional; sent to api.adsb.lol only
    // display
    property int pollSeconds: 30
    property int staleSeconds: 60
    property bool showCanvasButton: true
    property bool autoStart: false
    property string altUnit: "ft"              // "ft" | "m"
    property string speedUnit: "kt"            // "kt" | "kmh"
  }

  readonly property var showModes: ["mine", "all", "filtered"]
  readonly property var showLabels: ["My aircraft", "All aircraft", "Filtered aircraft"]
  readonly property var modeColours: ({ mine: "#e8501e", all: "#1e88e5", filtered: "#8e24aa" })
  readonly property color modeColour: modeColours[cfg.showMode] || "#e8501e"

  // "My aircraft": ICAO hex code -> name ("" = none). The default list is the six Irish
  // Coast Guard AW189s (Bristow Ireland).
  readonly property var myAircraft: parseMyAircraft(cfg.myAircraftList).map

  // The list's text: one aircraft per line (or comma-separated), its 6-character ICAO hex
  // code then, if you like, a name: "4CAEF0: EI-IRD", "4CAEF0 = EI-IRD" or "4CAEF0 EI-IRD".
  // Quotes and braces are ignored, so {"4CAEF0": "EI-IRD", …} works too.
  // Returns { map: {HEX: name}, bad: [entries not understood] }.
  function parseMyAircraft(text) {
    const map = {}, bad = []
    for (const part of (text || "").split(/[\n,;]+/)) {
      const entry = part.replace(/["'{}]/g, "").trim()
      if (!entry)
        continue
      const m = entry.match(/^([0-9a-f]{6})(?:\s*[:=]\s*|\s+|$)(.*)$/i)
      if (m)
        map[m[1].toUpperCase()] = m[2].trim()
      else
        bad.push(entry)
    }
    return { map: map, bad: bad }
  }
  function isMine(ac) { return myAircraft[(ac.hex || "").toUpperCase()] !== undefined }
  function hasMine() { return Object.keys(myAircraft).length > 0 }

  // the icons and colours "My aircraft" can have (keys: keys of `icons` / colours)
  readonly property var myIconChoices: [
    { key: "rescue", label: "Two-tone helicopter" }, { key: "heli", label: "Helicopter" },
    { key: "small", label: "Light plane" }, { key: "medium", label: "Medium plane" },
    { key: "large", label: "Large plane" }, { key: "auto", label: "By aircraft type" }
  ]
  readonly property var myColourChoices: [
    { key: "#e30613", label: "Red" }, { key: "#f57c00", label: "Orange" },
    { key: "#fdd835", label: "Yellow" }, { key: "#2e7d32", label: "Green" },
    { key: "#1565c0", label: "Blue" }, { key: "#6a1b9a", label: "Purple" },
    { key: "#212121", label: "Black" }, { key: "#ffffff", label: "White" }
  ]

  // the icon an aircraft is drawn with: yours get the one you chose ("auto": by type)
  function iconFor(kind, mine) {
    return mine && icons[cfg.myIcon] ? cfg.myIcon : kind
  }

  // ---- what each aircraft is, and its icon (the QGIS plugin has the same icons and rules) ----
  // ICAO type codes (Doc 8643): helicopters and tiltrotors; planes by wake turbulence category,
  // medium (over 7 t) and heavy (over 136 t); gliders, gyrocopters, balloons, drones. A code in
  // none of these is a light plane.
  readonly property var typeLists: ({
    heli: "A109 A119 A129 A139 A149 A169 A189 A2RT A600 AC31 AC33 ALH ALO2 ALO3 ANST AS32 AS3B AS50 "
      + "AS55 AS65 B06 B06T B105 B150 B212 B214 B222 B230 B305 B407 B412 B427 B429 B430 B47G B47J "
      + "B47T B505 B525 B609 BABY BK17 BRB2 BSTP CH12 CH14 CH7 CHIF COMU DJIN DRAG DYH2 DYH3 EC20 "
      + "EC25 EC30 EC35 EC45 EC55 EC75 EGL3 EH10 ELTO EN28 EN48 ES11 EXEC EXEJ EXPL FH11 FREL "
      + "G2CA GAZL H12T H160 H2 H21 H269 H43A H43B H46 H47 H500 H53 H53S H60 H64 HSMT HUCO HX2 "
      + "IS2 JAG2 K126 K209 K226 KA25 KA26 KA27 KA50 KA52 KA62 KH4 KMAX LAMA LCH LR2T LYNX M74 "
      + "MD52 MD60 MH20 MI10 MI14 MI2 MI24 MI26 MI28 MI34 MI38 MI4 MI6 MI8 NA40 NH90 OH1 PHIL "
      + "PSW4 PUMA R22 R4 R44 R66 RMOU RP1 RVAL S274 S278 S285 S330 S360 S434 S51 S52 S55P S55T "
      + "S58P S58T S61 S61R S62 S64 S65C S76 S92 S97 SB1 SCOR SCOU SH09 SH4 SUCO SURN SYCA TIGR "
      + "UH1 UH12 UH1Y UHEL ULTS V22 V280 V500 W3 WASP WESX WG30 WZ10 X2 X3 X49 XV15 YNHL ZA6 "
      + "ZEFR",
    medium: "A1 A10 A140 A148 A158 A178 A19N A20 A20N A21N A3 A318 A319 A320 A321 A4 A6 A7 A743 A748 "
      + "AG60 AJ27 AJET ALIZ AMX AN12 AN24 AN26 AN30 AN32 AN38 AN70 AN72 AN8 ASTR AT3 AT43 AT44 "
      + "AT45 AT46 AT72 AT73 AT75 AT76 AT8T ATLA ATP B17 B190 B23 B24 B25 B26 B26M B29 B350 B37M "
      + "B38M B39M B3XM B461 B462 B463 B701 B712 B720 B721 B722 B732 B733 B734 B735 B736 B737 "
      + "B738 B739 B752 B753 BA11 BCS1 BCS3 BE12 BE20 BE32 BE40 BE45 BE4W BELF BER2 BER4 BT7 BUC "
      + "C1 C119 C123 C125 C130 C133 C15 C160 C2 C212 C25C C27J C295 C30J C46 C560 C56X C650 C680 "
      + "C68A C700 C750 C82 C919 C97 CARV CAT CKUO CL2P CL2T CL30 CL35 CL44 CL4G CL60 CN35 CNBR "
      + "CONI CORS CRJ1 CRJ2 CRJ7 CRJ9 CRJX CVLP CVLT D328 DC2 DC3 DC3S DC3T DC4 DC6 DC7 DC91 "
      + "DC92 DC93 DC94 DC95 DH4T DH8A DH8B DH8C DH8D DHC4 DHC5 DHC7 E120 E135 E145 E170 E190 "
      + "E195 E2 E275 E290 E295 E35L E390 E45X E530 E545 E550 E55P E737 E75L E75S ETAR EUFI F1 "
      + "F100 F104 F106 F111 F117 F14 F15 F16 F16X F18H F18S F2 F22 F27 F28 F2TH F35 F4 F5 F50 "
      + "F5SA F60 F70 F8 F86 F900 FA10 FA20 FA50 FA5X FA6X FA7X FA8X FC1 G150 G159 G222 G250 G280 "
      + "G850 G96 GA3C GA4C GA5C GA6C GA7C GA8C GALX GFLY GJ11 GL5T GL7T GLEX GLF2 GLF3 GLF4 GLF5 "
      + "GLF6 H111 H25A H25B H25C HA4T HAR HAWK HD34 HF20 HUNT I112 I114 I22 IA50 IL14 IL18 IL28 "
      + "IL38 J10 J20 J328 J728 J8A J8B JAGR JCOM JH7 JL9 JS31 JS32 JS41 JU52 K50 KAAN KF21 KFIR "
      + "KZLA L14 L15 L159 L18 L188 L29A L29B L37 L610 LANC LCA LJ31 LJ35 LJ40 LJ45 LJ55 LJ60 "
      + "LJ70 LJ75 LJ85 LTNG M17 M28 M346 M404 M55 MA60 MA6H MARS MC23 MD81 MD82 MD83 MD87 MD88 "
      + "MD90 METR MG19 MG21 MG23 MG25 MG29 MG31 MG44 MIR2 MIRA MOSQ MRF1 MRJ7 MRJ9 MT2 MU30 MYS4 "
      + "N219 N250 N260 N262 NORA P1 P2 P3 P38 P47 P4Y P61 P8 P82 PC24 Q25 Q4 Q5 R721 R722 RFAL "
      + "RJ1H RJ70 RJ85 S210 S2P S2T S3 S37 SAND SB20 SB29 SB32 SB35 SB37 SB39 SBR1 SBR2 SF34 "
      + "SGCD SGEF SGUP SH33 SH36 SH5 SHAC SHAW SMB2 SR71 SS2 SSAB SU15 SU17 SU24 SU25 SU27 SU57 "
      + "SU7 SU80 SU95 SW4 SWIF T134 T154 T204 T22M T33 T334 T4 T50S T5YY TBM TCAT TOR TU16 TU22 "
      + "TU4 U16 U2 US1 US2 V1 VAUT VF14 VF35 VISC VNOM VULC WB57 WHK2 WHKN WW23 WW24 X29 X32 "
      + "X47B X55 X59 Y12F Y130 Y141 YK28 YK38 YK40 YK42 YS11 YURO",
    large: "A124 A225 A306 A30B A310 A332 A333 A337 A338 A339 A342 A343 A345 A346 A358 A359 A35K "
      + "A388 A3ST A400 A50 AN22 B1 B2 B21 B52 B703 B741 B742 B743 B744 B748 B74D B74R B74S B762 "
      + "B763 B764 B772 B773 B778 B779 B77L B77W B788 B789 B78X BLCF BSCA C135 C141 C17 C5 C5M "
      + "DC10 DC85 DC86 DC87 E3CF E3TF E6 E767 IL62 IL76 IL86 IL96 K35E K35R KC2 KE3 L101 MD11 "
      + "MYA4 R135 SLCH T144 T160 TU95 VC10 VMT W135 Y20",
    other: "A002 A205 AC10 ADEL AG1 AR1 BALL BR54 C08T CDUS CHSY CLD2 CLON CMD1 CMDE CMDT DEAG DRON "
      + "EL10 ELA7 FFLO GANT GLID GOBU GYRO HA2 HAW3 HW4P HW4T J4B2 JAS4 JE2 JRO MM14 MM16 MM19 "
      + "MM21 MM22 MM24 MMAX MT OKHO PARA PAV4 PCA2 PHIX RAF2 REV6 RPUP SCII SHIP SNAD SPGY SPHA "
      + "SSC TSTR UFHT ULAC UM18 VFHC XNON ZZZZ"
  })
  readonly property var typeKinds: {          // type code -> kind
    const out = {}
    for (const kind in typeLists)
      typeLists[kind].split(" ").forEach(t => { out[t] = kind })
    out.TWR = "tower"; out.GND = out.EMER = out.SERV = "vehicle"
    return out
  }
  // ADS-B emitter categories: the size each aircraft says it is
  readonly property var categoryKinds: ({ A1: "small", A2: "medium", A3: "medium", A4: "large",
                                          A5: "large", A7: "heli" })

  function kindOf(ac) {
    const t = (ac.t || "").toUpperCase(), cat = (ac.category || "").toUpperCase()
    const byType = typeKinds[t]
    if (byType === "tower" || byType === "vehicle")
      return byType
    if (cat === "C0" || cat === "C1" || cat === "C2")
      return "vehicle"
    if (byType === "heli")
      return byType
    if (categoryKinds[cat])
      return categoryKinds[cat]
    if (cat[0] === "C")                      // C3-C5: obstacles
      return "tower"
    if (cat[0] === "B")                      // B1-B7: gliders, balloons, drones…
      return "other"
    if (byType)
      return byType
    if (cat === "A6")                        // fast jets
      return "medium"
    return t ? "small" : "other"
  }

  // The icons, pointing up (north), in pixels from the position. Each is a list of shapes drawn
  // in order: [fill, x, y, x, y, …], the right half of the outline from nose to tail, mirrored
  // for the left. Fill "" = the aircraft's colour.
  readonly property var icons: ({
    rescue: [                                  // white + the colour (Coast Guard red by default)
      ["#ffffff", 0,-4.9, 12.2,-17.1, 14.2,-15.1, 2,-2.9, 14.2,9.3, 12.2,11.3, 0,-0.9],
      ["", 0,-13, 3.6,-11.6, 6,-7.5, 6.4,-2, 5.6,2, 0,2],
      ["#ffffff", 0,2, 5.6,2, 3.8,6, 1.8,8.5, 1.4,15, 0,15],
      ["", 0,15, 5.2,15, 5.2,18.5, 0,18.5],
      ["#ffffff", 0,-6.6, 6.1,-6.6, 6.4,-2.6, 0,-2.6]
    ],
    heli: [
      ["", 0,-3.7, 9.2,-13, 10.8,-11.4, 1.5,-2.2, 10.8,7, 9.2,8.6, 0,-0.7],
      ["", 0,-10, 2.8,-8.9, 4.6,-5.6, 4.8,-1, 3.4,3, 1.4,6, 1.1,12, 4,12, 4,14.6, 0,14.6]
    ],
    small: [
      ["", 0,-9.5, 1.4,-8.5, 1.9,-6, 1.9,-4, 10.5,-3.2, 10.5,-0.4, 1.8,0.6, 1,6, 4.2,6.6,
       4.2,8.8, 0,8.4]
    ],
    medium: [
      ["", 0,-13, 1.5,-11.2, 1.9,-8.5, 1.9,-4.5, 12,3, 12,5.4, 1.9,2.4, 1.5,8, 5,10.8,
       5,12.6, 0,11.2]
    ],
    large: [
      ["", 0,-18, 1.8,-16, 2.6,-12.5, 2.6,-6.6, 6,-3.8, 6,-6, 8.2,-6, 8.2,-2, 11,0.3,
       11,-1.9, 13,-1.9, 13,1.9, 17.5,5.6, 17.5,8, 2.6,3.6, 2,11, 7,14.8, 7,17, 0,15.4]
    ],
    vehicle: [
      ["", 0,-7, 3.5,-7, 4.5,-5.5, 4.5,7, 0,7],
      ["#ffffff", 0,-4.5, 3.2,-4.5, 3.2,-1.5, 0,-1.5]
    ],
    tower: [
      ["", 0,-7.5, 7.5,0, 0,7.5],
      ["#ffffff", 0,-2.8, 2.8,0, 0,2.8]
    ],
    other: [
      ["", 0,-12, 8,10, 0,5]
    ]
  })
  readonly property var iconRadius: {         // px from the position to its furthest edge
    const out = {}
    for (const kind in icons)
      out[kind] = 1 + Math.max(...icons[kind].map(s => Math.max(...s.slice(1).map(v => Math.abs(v)))))
    return out
  }

  function drawIcon(ctx, kind, colour) {
    ctx.strokeStyle = "black"
    ctx.lineWidth = 1.2
    ctx.lineJoin = "round"
    for (const s of icons[kind]) {
      ctx.beginPath()
      for (let i = 1; i < s.length; i += 2)
        ctx.lineTo(s[i], s[i + 1])
      for (let i = s.length - 2; i > 0; i -= 2)
        ctx.lineTo(-s[i], s[i + 1])
      ctx.closePath()
      ctx.fillStyle = s[0] || colour
      ctx.fill()
      ctx.stroke()
    }
  }

  // ---- unit formatting (API gives feet and knots) --------------------------
  function fmtAlt(ft) {
    if (ft < 0)
      return "GND"
    return cfg.altUnit === "m" ? Math.round(ft * 0.3048) + " m" : ft + " ft"
  }
  function fmtKm(km) {
    return km < 10 ? km.toFixed(1) + " km" : Math.round(km) + " km"
  }
  function fmtSpeed(kt) {
    if (kt < 0)
      return "? " + (cfg.speedUnit === "kmh" ? "km/h" : "kt")
    return cfg.speedUnit === "kmh" ? Math.round(kt * 1.852) + " km/h"
                                   : Math.round(kt) + " kt"
  }

  // ---- data sources --------------------------------------------------------
  readonly property string adsbLol: "https://api.adsb.lol"
  readonly property string adsbFi: "https://opendata.adsb.fi/api"
  readonly property var sourceIds: ["adsb.fi", "adsb.lol", "custom"]  // order = dialog combo
  readonly property int gapMs: 2000           // from a reply to the next request: adsb.fi allows 1/s
  readonly property int rejectedPauseS: 300   // after 400/401/403/404
  readonly property real margin: 0.10         // added on each side of the visible map

  function v2Base() {
    if (cfg.source === "adsb.fi")
      return adsbFi + "/v2"
    if (cfg.source === "adsb.lol")
      return adsbLol + "/v2"
    return cfg.baseUrl.trim().replace(/\/+$/, "")
  }

  // every aircraft within nm nautical miles of lat/lon
  function pointUrl(lat, lon, nm) {
    if (cfg.source === "adsb.fi")
      return adsbFi + "/v3/lat/" + lat.toFixed(4) + "/lon/" + lon.toFixed(4) + "/dist/" + nm
    return v2Base() + "/point/" + lat.toFixed(4) + "/" + lon.toFixed(4) + "/" + nm
  }

  // several aircraft by ICAO hex code in one request
  function hexUrl(hexes) {
    return v2Base() + "/hex/" + hexes.map(h => h.toLowerCase()).join(",")
  }

  function isAdsbLol(url) { return url.indexOf(adsbLol + "/") === 0 }

  // the adsb.lol key goes to adsb.lol only, never to another host
  function addKeyHeader(xhr, url) {
    const key = cfg.adsblolKey.trim()
    if (key && isAdsbLol(url))
      xhr.setRequestHeader("x-api-key", key)
  }

  function hostOf(url) {
    const m = url.match(/^[a-z]+:\/\/([^\/]+)/i)
    return m ? m[1] : url
  }

  function attribution() {
    if (cfg.source === "adsb.fi")
      return "Data: adsb.fi"
    if (cfg.source === "adsb.lol")
      return "Data: adsb.lol (ODbL)"
    return "Data: " + hostOf(cfg.baseUrl.trim())
  }

  // ---- runtime state -------------------------------------------------------
  property bool tracking: false
  property bool busy: false
  property string lastVisibleKey: "\n"       // "\n" = report the next result whatever it is
  property bool repollPending: false         // poll again once the current one ends
  property var queryBox: null                // {minLat, maxLat, minLon, maxLon}: view + margin
  property bool capWarned: false             // warned about the 250 nm API limit
  property int fetchGen: 0                   // bumped on stop: late replies are ignored
  property real busySince: 0                 // epoch ms the current request was sent
  property real lastRequestAt: 0             // epoch ms the last data request was sent, then answered
  property real pauseUntil: 0                // epoch ms: rate limited / rejected until then
  property int limitHits: 0                  // request limit replies in a row: each doubles the pause
  property var lastReply: null               // {list, at, mode, area}: shown again as the map moves
  property string problem: ""                // problem already reported (not repeated)
  property int quotaLeft: -1                 // adsb.lol requests left (-1 = not seen yet)
  property real quotaResetAt: 0              // epoch ms

  // one of your aircraft within closeKm (of you, else the map centre) speeds polling up:
  // the closer it is, the faster, down to fastestS overhead
  readonly property real closeKm: 15
  readonly property int fastestS: 5
  property string nearName: ""               // nearest of your aircraft within closeKm
  property real nearKm: -1                   // its distance (-1 = none that close)
  property bool fromGps: false               // distances measured from you (else the map centre)
  readonly property int pollIntervalS: pollSecondsFor(cfg.pollSeconds, nearKm)

  // selected (tapped) aircraft
  property string selectedHex: ""
  property var selInfo: ({})                 // latest live data + trace metadata
  property var selTrack: []                  // [{x, y}] map CRS, this flight
  property string selTrackStatus: ""

  // QField renamed GeometryUtils -> QfGeometryUtils; support both.
  readonly property var geomUtils: (typeof QfGeometryUtils !== "undefined")
                                   ? QfGeometryUtils : GeometryUtils

  // QField's map tap dispatcher: it gives plugins taps only (before QField identifies
  // features) and leaves drags to the map, so the markers don't get in the way of panning.
  // null before QField 3.7.2: the MouseAreas and TapHandler below stand in.
  readonly property var pointHandler: (typeof iface.findItemByObjectName === "function")
                                      ? iface.findItemByObjectName("pointHandler") : null
  readonly property string pointHandlerName: "qfield_air_traffic"

  parent: mapCanvas
  anchors.fill: parent

  ListModel { id: acModel }

  Timer {
    id: pollTimer
    interval: plugin.pollIntervalS * 1000      // a change restarts the count from now
    repeat: true
    running: plugin.tracking                   // poll() restarts it: it counts from the last request
    onTriggered: plugin.poll()
  }

  // shortly after the user stops panning/zooming: show the new view, fetching only if need be
  Timer {
    id: viewPollTimer
    interval: 1500
    repeat: false
    onTriggered: if (plugin.tracking) plugin.viewChanged()
  }

  // waits out the gap before the next request (adsb.fi allows one per second)
  Timer {
    id: gapTimer
    interval: plugin.gapMs                     // set before each start
    repeat: false
    onTriggered: if (plugin.tracking) plugin.poll()
  }

  // ---- plugin manager hook -------------------------------------------------
  function configure() {
    settingsDialog.load("")
    settingsDialog.open()
  }

  // ---- helpers -------------------------------------------------------------
  function toast(msg) { mainWindow.displayToast(msg) }

  function splitList(s) {
    return (s || "").split(",").map(x => x.trim().toUpperCase()).filter(x => x.length)
  }

  function hasFilters() {
    return splitList(cfg.regPrefixes).length > 0 || splitList(cfg.callsignPrefixes).length > 0
           || splitList(cfg.hexCodes).length > 0
  }

  function setTracking(on) {
    tracking = on
    if (!on) {
      abortFetch()
      viewPollTimer.stop()
      clearAll()
      toast("QField Air Traffic stopped")
    } else {
      lastVisibleKey = "\n"
      problem = ""
      nearKm = -1; nearName = ""
      if (Date.now() < pauseUntil)
        toast("QField Air Traffic: requests paused for another "
              + waitText(Math.ceil((pauseUntil - Date.now()) / 1000)))
      Qt.callLater(() => { if (tracking) poll() })   // the first poll; pollTimer does the rest
    }
  }

  // my aircraft / all aircraft / filtered aircraft
  function setShow(mode) {
    if (mode === "mine" ? !hasMine() : mode === "filtered" && !hasFilters()) {
      toast("QField Air Traffic: " + (mode === "mine" ? "add your aircraft first"
                                                       : "set the filters first"))
      settingsDialog.load(mode)
      settingsDialog.open()
      return
    }
    if (mode === cfg.showMode)
      return
    cfg.showMode = mode
    pauseUntil = 0
    clearAll()
    if (tracking)
      poll()
  }

  function abortFetch() {
    fetchGen++
    gapTimer.stop()
    busy = false
    repollPending = false
  }

  function waitText(seconds) {
    return seconds >= 90 ? Math.ceil(seconds / 60) + " min" : seconds + " s"
  }

  // report a problem once, not on every poll ("" = all well again)
  function reportProblem(text) {
    if (text !== problem) {
      problem = text
      if (text)
        toast("QField Air Traffic: " + text)
    }
  }

  function mapCentreWgs84() {
    const ms = mapCanvas.mapSettings
    const p = geomUtils.reprojectPoint(ms.center, ms.destinationCrs,
                                       CoordinateReferenceSystemUtils.wgs84Crs())
    return { lon: p.x, lat: p.y }
  }

  function distanceNm(lat1, lon1, lat2, lon2) {
    const r = Math.PI / 180
    const a = Math.pow(Math.sin((lat2 - lat1) * r / 2), 2)
            + Math.cos(lat1 * r) * Math.cos(lat2 * r) * Math.pow(Math.sin((lon2 - lon1) * r / 2), 2)
    return 2 * 3440.065 * Math.asin(Math.min(1, Math.sqrt(a)))
  }

  // Centre, radius (nm) and lat/lon box covering the visible map plus margin.
  // Samples a 3x3 grid of screen points so map rotation is handled too.
  function viewQuery() {
    const ms = mapCanvas.mapSettings
    const wgs = CoordinateReferenceSystemUtils.wgs84Crs()
    const xs = [-width * margin, width / 2, width * (1 + margin)]
    const ys = [-height * margin, height / 2, height * (1 + margin)]
    const box = { minLat: 90, maxLat: -90, minLon: 180, maxLon: -180 }
    for (const sx of xs) {
      for (const sy of ys) {
        const mp = ms.screenToCoordinate(Qt.point(sx, sy))
        const p = geomUtils.reprojectPoint(geomUtils.point(mp.x, mp.y), ms.destinationCrs, wgs)
        box.minLat = Math.min(box.minLat, p.y); box.maxLat = Math.max(box.maxLat, p.y)
        box.minLon = Math.min(box.minLon, p.x); box.maxLon = Math.max(box.maxLon, p.x)
      }
    }
    const c = mapCentreWgs84()
    let radius = 0
    for (const la of [box.minLat, box.maxLat])
      for (const lo of [box.minLon, box.maxLon])
        radius = Math.max(radius, distanceNm(c.lat, c.lon, la, lo))
    return { lat: c.lat, lon: c.lon, radius: radius, box: box }
  }

  // {url, mode, area}: area is the circle {lat, lon, nm} the reply will cover. null for
  // My aircraft: it asks for your codes, so they're found wherever they are.
  function nextRequest() {
    const q = viewQuery()
    queryBox = q.box
    if (cfg.showMode === "mine")                   // just your codes: far less data than the area
      return { url: hexUrl(Object.keys(myAircraft)), mode: "mine", area: null }
    // at least closeKm round the centre, so one of yours close by is always seen
    let nm = Math.max(1, Math.ceil(Math.max(q.radius, closeKm / 1.852)))
    if (nm > 250) {
      nm = 250
      if (!capWarned)
        toast("QField Air Traffic: map view is wider than the API's 250 nm limit, "
              + "showing aircraft within 250 nm of the centre")
      capWarned = true
    } else {
      capWarned = false
    }
    return { url: pointUrl(q.lat, q.lon, nm), mode: cfg.showMode,
             area: { lat: q.lat, lon: q.lon, nm: nm } }
  }

  // has a position inside the visible map plus margin
  function inView(ac) {
    if (ac.lat === undefined || ac.lon === undefined)
      return false
    const b = queryBox
    return !b || (ac.lat >= b.minLat && ac.lat <= b.maxLat && ac.lon >= b.minLon && ac.lon <= b.maxLon)
  }

  // the filters, described for messages ("" when not filtering)
  function activeFilters() {
    if (cfg.showMode !== "filtered")
      return ""
    const parts = []
    const regs = splitList(cfg.regPrefixes)
    const calls = splitList(cfg.callsignPrefixes)
    const hexes = splitList(cfg.hexCodes)
    if (regs.length) parts.push("registration " + regs.join("/"))
    if (calls.length) parts.push("callsign " + calls.join("/"))
    if (hexes.length) parts.push("hex " + hexes.join("/"))
    return parts.join(", ")
  }

  // matches ANY filter (no filters: everything matches)
  function matchesFilters(ac) {
    const regs = splitList(cfg.regPrefixes)
    const calls = splitList(cfg.callsignPrefixes)
    const hexes = splitList(cfg.hexCodes)
    if (!regs.length && !calls.length && !hexes.length)
      return true
    const reg = (ac.r || "").toUpperCase()
    const cs = (ac.flight || "").trim().toUpperCase()
    const hex = (ac.hex || "").toUpperCase()
    return regs.some(p => reg.startsWith(p)) || calls.some(p => cs.startsWith(p))
        || hexes.some(h => hex === h)
  }

  function keep(ac) {
    if (!inView(ac))
      return false
    if (cfg.showMode === "mine")
      return isMine(ac)
    if (cfg.showMode === "filtered")
      return matchesFilters(ac)
    return true
  }

  // callsign, else registration, else your name for it, else hex code
  function aircraftName(ac) {
    const hex = (ac.hex || "").toUpperCase()
    return (ac.flight || "").trim() || ac.r || myAircraft[hex] || hex
  }

  // ---- networking ----------------------------------------------------------
  function poll() {
    if (busy) {
      if (Date.now() - busySince < 60000) {
        repollPending = true                       // e.g. the view moved mid-request
        return
      }
      abortFetch()                                 // a request hung: start afresh
    }
    if (Date.now() < pauseUntil)
      return                                       // rate limited / rejected: wait
    if (cfg.showMode === "mine" && !hasMine()) {
      reportProblem("your aircraft list is empty: add some in Settings")
      return
    }
    const wait = lastRequestAt + gapMs - Date.now()
    if (wait > 0) {                                // pace requests: adsb.fi allows 1/s
      gapTimer.interval = wait
      gapTimer.restart()
      return
    }
    const req = nextRequest()
    const url = req.url
    const gen = fetchGen
    busy = true
    busySince = Date.now()
    lastRequestAt = busySince
    const xhr = new XMLHttpRequest()
    xhr.timeout = 10000
    xhr.onreadystatechange = function() {
      if (xhr.readyState !== XMLHttpRequest.DONE || gen !== fetchGen)
        return                                     // stopped while the request ran
      busy = false
      lastRequestAt = Date.now()                   // the gap runs from the reply, so slow ones can't bunch up
      const list = readReply(xhr, url)
      if (list !== null) {
        lastReply = { list: list, at: lastRequestAt, mode: req.mode, area: req.area }
        update(list, lastRequestAt)
      }
      if (repollPending) {                         // the view moved, or a poll came due, meanwhile
        repollPending = false
        viewChanged()
      }
    }
    xhr.open("GET", url)
    addKeyHeader(xhr, url)
    xhr.send()
    if (tracking)
      pollTimer.restart()                          // the next regular poll is a full interval away
  }

  // The map moved. Show the last reply's aircraft in the new view if that reply covers it,
  // and only ask again if it doesn't: in My aircraft a pan or zoom never needs a request,
  // in the other modes only one that goes beyond the area last asked for.
  function viewChanged() {
    const q = viewQuery()
    if (busy || !covers(lastReply, q)) {
      poll()
      return
    }
    queryBox = q.box
    update(lastReply.list, lastReply.at)
  }

  // the reply is for what is shown now, no older than a poll interval, and its area
  // (null = anywhere) holds the whole view plus margin
  function covers(reply, q) {
    if (!reply || reply.mode !== cfg.showMode || Date.now() - reply.at > pollIntervalS * 1000)
      return false
    if (!reply.area)
      return true
    for (const la of [q.box.minLat, q.box.maxLat])
      for (const lo of [q.box.minLon, q.box.maxLon])
        if (distanceNm(reply.area.lat, reply.area.lon, la, lo) > reply.area.nm)
          return false
    return true
  }

  // the aircraft in a reply; null after an error (reported, perhaps pausing)
  function readReply(xhr, url) {
    if (isAdsbLol(url))
      noteQuota(xhr)
    const host = hostOf(url)
    if (xhr.status === 429) {                      // hit again and again: wait longer each time
      limitHits++
      backOff(Math.max(retryAfter(xhr), Math.min(900, 60 * Math.pow(2, limitHits - 1))),
              host + " request limit reached")
      return null
    }
    if ([400, 401, 403, 404].indexOf(xhr.status) >= 0) {
      backOff(rejectedPauseS, host + ": "
              + (xhr.status === 401 || xhr.status === 403 ? "API key missing or rejected"
                                                          : "request rejected")
              + " (" + xhr.status + ")")
      return null
    }
    if (xhr.status !== 200) {
      reportProblem("request failed (" + (xhr.status || "no connection") + ")")
      return null
    }
    try {
      const list = (JSON.parse(xhr.responseText).ac || []).filter(a => a.hex)
      reportProblem("")
      limitHits = 0
      return list
    } catch (e) {
      reportProblem("bad response from " + host)
      return null
    }
  }

  // ---- rate limits ---------------------------------------------------------
  function retryAfter(xhr) {
    const v = parseInt(xhr.getResponseHeader("Retry-After") || "", 10)
    return isNaN(v) ? 60 : Math.max(1, v)
  }

  // keep what is shown, and send nothing for `seconds`
  function backOff(seconds, why) {
    pauseUntil = Date.now() + seconds * 1000
    repollPending = false
    toast("QField Air Traffic: " + why + ": pausing requests for " + waitText(seconds))
  }

  function noteQuota(xhr) {
    const left = parseInt((xhr.getResponseHeader("x-ratelimit-remaining") || "").split(",")[0], 10)
    const reset = parseInt((xhr.getResponseHeader("x-ratelimit-reset") || "").split(",")[0], 10)
    if (!isNaN(left)) {
      quotaLeft = left
      quotaResetAt = isNaN(reset) ? 0 : Date.now() + reset * 1000
    }
  }

  function quotaStatus() {
    if (quotaLeft < 0)
      return ""
    let text = "adsb.lol: " + quotaLeft + " requests left"
    if (quotaResetAt)
      text += ", allowance resets in "
              + Math.max(0, (quotaResetAt - Date.now()) / 3600000).toFixed(1) + " h"
    return text
  }

  // ---- data handling -------------------------------------------------------
  function toMapCrs(lon, lat) {
    return geomUtils.reprojectPoint(geomUtils.point(lon, lat),
                                    CoordinateReferenceSystemUtils.wgs84Crs(),
                                    mapCanvas.mapSettings.destinationCrs)
  }

  function clearAll() {
    abortFetch()                                   // a reply on its way would be for the old choice
    lastReply = null
    acModel.clear()
    lastVisibleKey = "\n"
    nearKm = -1; nearName = ""
    deselect()
  }

  // ---- poll faster while one of your aircraft is close ------------------------
  function pollSecondsFor(base, km) {
    base = Math.max(fastestS, base)
    if (km < 0 || km >= closeKm)
      return base
    return Math.max(fastestS, Math.round(fastestS + (base - fastestS) * km / closeKm))
  }

  // "close" is measured from your GPS position when there is a fix, else the map centre
  function referencePoint() {
    try {
      const ps = (typeof iface.findItemByObjectName === "function")
                 ? iface.findItemByObjectName("positionSource") : null
      const pi = (ps && ps.active) ? ps.positionInformation : null
      if (pi && pi.latitudeValid && pi.longitudeValid)
        return { lat: pi.latitude, lon: pi.longitude, gps: true }
    } catch (e) {
    }
    const c = mapCentreWgs84()
    return { lat: c.lat, lon: c.lon, gps: false }
  }

  // km from ref to one of your aircraft; -1 for any other aircraft
  function myKm(ref, a) {
    if (!isMine(a) || typeof a.lat !== "number" || typeof a.lon !== "number")
      return -1
    return distanceNm(ref.lat, ref.lon, a.lat, a.lon) * 1.852
  }

  // nearest of your aircraft within closeKm, also one outside a small view or filtered out
  function nearestMine(list, ref) {
    let best = null
    for (const a of list) {
      const km = myKm(ref, a)
      if (km >= 0 && km < closeKm && (!best || km < best.km))
        best = { name: aircraftName(a), km: km, gps: ref.gps }
    }
    return best
  }

  // pollTimer follows pollIntervalS; say so when one comes close and when it leaves
  function adaptInterval(list, ref) {
    const was = nearKm >= 0
    const n = nearestMine(list, ref)
    nearKm = n ? n.km : -1
    nearName = n ? n.name : ""
    if (!tracking)
      return
    if (n && !was)
      toast("QField Air Traffic: " + n.name + " is " + Math.round(n.km) + " km from "
            + (n.gps ? "you" : "the map centre") + ": updating every " + pollIntervalS + " s")
    else if (!n && was)
      toast("QField Air Traffic: none of your aircraft within " + closeKm
            + " km, updating every " + pollIntervalS + " s")
  }

  // at = epoch ms the reply came: ages count from then, as a reply can be shown again later
  function update(list, at) {
    acModel.clear()
    const now = Date.now()
    const ref = referencePoint()
    fromGps = ref.gps
    const names = []
    for (let i = 0; i < list.length; i++) {
      const a = list[i]
      if (!keep(a))
        continue
      const seen = ((typeof a.seen_pos === "number") ? a.seen_pos : 0) + (now - at) / 1000
      const kind = kindOf(a)
      acModel.append({
        hex: a.hex || "",
        kind: kind,                                               // by type: see iconFor
        mine: isMine(a),
        name: aircraftName(a),
        reg: a.r || "",
        callsign: (a.flight || "").trim(),
        acType: kind === "vehicle" ? "Ground vehicle" : kind === "tower" ? "Fixed transmitter" : a.t || "",
        alt: (typeof a.alt_baro === "number") ? a.alt_baro : -1,  // -1 = ground
        gs: (typeof a.gs === "number") ? a.gs : -1,
        track: (typeof a.track === "number") ? a.track : 0,
        seen: seen,
        fixAt: now - seen * 1000,                                 // epoch ms of the position
        distKm: myKm(ref, a),                                     // yours only, else -1
        lat: a.lat,
        lon: a.lon
      })
      names.push(aircraftName(a))
    }

    // keep the selected aircraft's card and track current
    if (selectedHex) {
      const a = liveInfo(selectedHex)
      const info = Object.assign({}, selInfo)
      if (a) {
        info.alt = a.alt; info.gs = a.gs; info.track = a.track; info.seen = a.seen
        info.lat = a.lat; info.lon = a.lon; info.distKm = a.distKm; info.lost = false
        if (selTrack.length) {
          const p = toMapCrs(a.lon, a.lat)
          const last = selTrack[selTrack.length - 1]
          if (last.x !== p.x || last.y !== p.y)
            selTrack = selTrack.concat([{ x: p.x, y: p.y }])
        }
      } else {
        info.lost = true
      }
      selInfo = info
      selCanvas.requestPaint()
    }
    announce(list, names)
    adaptInterval(list, ref)
  }

  // toast only when the set of aircraft shown changes
  function announce(list, names) {
    const key = names.slice().sort().join(",")
    if (key === lastVisibleKey)
      return
    lastVisibleKey = key
    let text
    if (names.length > 6) {
      text = names.length + " aircraft visible"
    } else if (names.length) {
      text = "Visible: " + names.join(", ")
    } else if (cfg.showMode === "mine") {
      const outside = list.filter(a => a.lat !== undefined && !inView(a)).map(a => aircraftName(a)).sort()
      text = "QField Air Traffic: none of your aircraft in view"
             + (outside.length ? " (outside it: " + outside.join(", ") + ")" : "")
    } else if (cfg.showMode === "filtered" && activeFilters() && list.some(a => inView(a))) {
      text = "QField Air Traffic: " + list.filter(a => inView(a)).length
             + " aircraft in view, none match your filters (" + activeFilters() + ")"
    } else {
      text = "QField Air Traffic: no aircraft in view"
    }
    toast(text)
  }

  // ---- selected (tapped) aircraft: details + flown track --------------------
  function liveInfo(hex) {
    for (let i = 0; i < acModel.count; i++)
      if (acModel.get(i).hex === hex)
        return acModel.get(i)
    return null
  }

  function selectAircraft(hex) {
    if (hex === selectedHex) {          // tap again to deselect
      deselect()
      return
    }
    const a = liveInfo(hex)
    if (!a)
      return
    selectedHex = hex
    selInfo = { hex: a.hex, name: a.name, reg: a.reg, callsign: a.callsign, acType: a.acType,
                alt: a.alt, gs: a.gs, track: a.track, seen: a.seen,
                lat: a.lat, lon: a.lon, distKm: a.distKm, desc: "", owner: "", lost: false }
    selTrack = []
    selTrackStatus = "Loading track…"
    fetchTrace(hex)
    selCanvas.requestPaint()
  }

  function deselect() {
    selectedHex = ""
    selInfo = ({})
    selTrack = []
    selTrackStatus = ""
    selCanvas.requestPaint()
  }

  // hex code of the aircraft whose marker is nearest this point (map canvas pixels), "" if none
  function aircraftAt(point) {
    let best = "", bestPx = 24                 // a fingertip
    for (let i = 0; i < acModel.count; i++) {
      const a = acModel.get(i)
      const p = mapCanvas.mapSettings.coordinateToScreen(toMapCrs(a.lon, a.lat))
      const px = Math.hypot(point.x - p.x, point.y - p.y)
      if (px <= bestPx) {
        best = a.hex
        bestPx = px
      }
    }
    return best
  }

  function onCard(point) {
    return selCard.visible && point.x >= selCard.x && point.x <= selCard.x + selCard.width
           && point.y >= selCard.y && point.y <= selCard.y + selCard.height
  }

  // A tap on the map, from QField's point handler. True = handled, so QField doesn't identify
  // features there too. A tap anywhere else closes the card, and QField carries on as usual.
  function mapTapped(point, interactionType) {
    if (interactionType !== "clicked")
      return false
    const hex = aircraftAt(point)
    if (hex) {
      selectAircraft(hex)                      // (the selected one again: deselect)
      return true
    }
    if (onCard(point)) {                       // tap the card: close it
      deselect()
      return true
    }
    if (selectedHex)
      deselect()
    return false
  }

  // older QField without the point handler: a tap away from the aircraft and the card
  // deselects (passive: the map still pans, zooms and identifies)
  TapHandler {
    enabled: !plugin.pointHandler && plugin.selectedHex !== ""
    onTapped: (eventPoint) => {
      if (!plugin.onCard(eventPoint.position) && !plugin.aircraftAt(eventPoint.position))
        plugin.deselect()
    }
  }

  // This flight's positions (from the last "new leg" flag) in map CRS, joined up to
  // the live position: the stored trace runs a few minutes behind it.
  // d = trace JSON; live = {lat, lon, fixAt} or null.
  function buildTrack(d, live) {
    const tr = d.trace || []
    let start = 0
    for (let i = 0; i < tr.length; i++)
      if (tr[i][6] & 2)                 // flag 2 = new leg
        start = i
    const pts = []
    for (let i = start; i < tr.length; i++) {
      const p = toMapCrs(tr[i][2], tr[i][1])
      pts.push({ x: p.x, y: p.y })
    }
    const lastAt = tr.length ? (d.timestamp + tr[tr.length - 1][0]) * 1000 : 0
    if (tr.length && live && live.fixAt > lastAt) {
      const p = toMapCrs(live.lon, live.lat)
      pts.push({ x: p.x, y: p.y })
    }
    return { pts: pts, startAt: tr.length ? (d.timestamp + tr[start][0]) * 1000 : 0 }
  }

  // Full trace for today from adsb.lol (adsb.fi has no trace API): one request.
  function fetchTrace(hex) {
    const xhr = new XMLHttpRequest()
    xhr.timeout = 15000
    xhr.onreadystatechange = function() {
      if (xhr.readyState !== XMLHttpRequest.DONE)
        return
      noteQuota(xhr)
      if (hex !== selectedHex)
        return
      if (xhr.status === 404) { selTrackStatus = "No track recorded today"; return }
      if (xhr.status === 429) {
        selTrackStatus = "adsb.lol request limit reached: no track for "
                         + waitText(retryAfter(xhr))
                         + (cfg.adsblolKey.trim() ? "" : " (a free API key raises the limit)")
        return
      }
      if (xhr.status === 401 || xhr.status === 403) {
        selTrackStatus = "Track: adsb.lol API key missing or rejected (" + xhr.status + ")"
        return
      }
      if (xhr.status !== 200) {
        selTrackStatus = "Track unavailable (" + (xhr.status || "no connection") + ")"
        return
      }
      let d
      try {
        d = JSON.parse(xhr.responseText)
      } catch (e) {
        selTrackStatus = "Track response unreadable"
        return
      }
      const t = buildTrack(d, liveInfo(hex))
      selTrack = t.pts
      const info = Object.assign({}, selInfo)
      info.desc = d.desc || ""
      info.owner = d.ownOp || ""
      selInfo = info
      if (t.startAt) {
        const mins = Math.round((Date.now() - t.startAt) / 60000)
        selTrackStatus = "Track: last " + (mins >= 120 ? Math.round(mins / 60) + " h" : mins + " min")
      } else {
        selTrackStatus = "No positions in track"
      }
      selCanvas.requestPaint()
    }
    const url = adsbLol + "/1/trace/full/" + hex.toLowerCase()
    xhr.open("GET", url)
    addKeyHeader(xhr, url)
    xhr.send()
  }

  // ---- selected aircraft's flown track ---------------------------------------
  Canvas {
    id: selCanvas
    anchors.fill: parent
    renderStrategy: Canvas.Cooperative

    function screen(p) {
      return plugin.mapCanvas.mapSettings.coordinateToScreen(plugin.geomUtils.point(p.x, p.y))
    }
    function polyline(ctx, pts) {
      if (pts.length < 2)
        return
      ctx.beginPath()
      let s = screen(pts[0])
      ctx.moveTo(s.x, s.y)
      for (let i = 1; i < pts.length; i++) {
        s = screen(pts[i])
        ctx.lineTo(s.x, s.y)
      }
      ctx.stroke()
    }

    onPaint: {
      const ctx = getContext("2d")
      ctx.reset()
      if (!plugin.selectedHex || plugin.selTrack.length < 2)
        return
      ctx.lineCap = "round"
      ctx.lineJoin = "round"
      ctx.lineWidth = 6                  // dark casing + yellow line
      ctx.strokeStyle = "#cc000000"
      polyline(ctx, plugin.selTrack)
      ctx.lineWidth = 3.5
      ctx.strokeStyle = "#ffd600"
      polyline(ctx, plugin.selTrack)
    }
  }

  Connections {
    target: plugin.mapCanvas.mapSettings
    function onVisibleExtentChanged() {
      selCanvas.requestPaint()
      if (plugin.tracking)
        viewPollTimer.restart()
    }
    function onRotationChanged() { selCanvas.requestPaint() }
    function onOutputSizeChanged() { selCanvas.requestPaint() }
    function onDestinationCrsChanged() { plugin.clearAll() }
  }

  // ---- aircraft markers ----------------------------------------------------
  Repeater {
    model: acModel

    delegate: Item {
      id: marker
      readonly property bool stale: model.seen > cfg.staleSeconds
      readonly property string iconKind: plugin.iconFor(model.kind, model.mine)
      readonly property color fill: model.mine ? cfg.myColour : stale ? "#9e9e9e" : plugin.modeColour
      readonly property real iconR: plugin.iconRadius[iconKind]

      MapToScreen {
        id: m2s
        mapSettings: plugin.mapCanvas.mapSettings
        mapPoint: plugin.toMapCrs(model.lon, model.lat)
      }

      x: m2s.screenPoint.x
      y: m2s.screenPoint.y
      z: model.mine ? 1 : 0                   // yours on top

      // selection ring
      Rectangle {
        visible: model.hex === plugin.selectedHex
        width: Math.max(40, 2 * marker.iconR + 10); height: width; radius: width / 2
        x: -width / 2; y: -width / 2
        color: "transparent"
        border.color: "#ffd600"
        border.width: 4
      }

      Canvas {
        id: iconCanvas
        width: 2 * Math.ceil(marker.iconR) + 2; height: width
        x: -width / 2; y: -height / 2
        rotation: model.track
        opacity: marker.stale && model.mine ? 0.6 : 1     // yours keep their colours: faded instead
        onPaint: {
          const ctx = getContext("2d")
          ctx.reset()
          ctx.translate(width / 2, height / 2)
          plugin.drawIcon(ctx, marker.iconKind, marker.fill)
        }
        Component.onCompleted: requestPaint()
      }
      onIconKindChanged: iconCanvas.requestPaint()    // your icon or colour changed in Settings
      onFillChanged: iconCanvas.requestPaint()

      Rectangle {
        visible: model.hex !== plugin.selectedHex     // (the card says it)
        x: Math.max(16, marker.iconR + 2); y: -12
        radius: 4
        color: "#ccffffff"
        width: label.implicitWidth + 8
        height: label.implicitHeight + 4
        Text {
          id: label
          anchors.centerIn: parent
          font.pixelSize: 11
          font.bold: true
          color: "black"
          text: model.name + "\n" + plugin.fmtAlt(model.alt)
                + (model.distKm >= 0 ? "  ·  " + plugin.fmtKm(model.distKm) : "")
                + (marker.stale ? "  (" + Math.round(model.seen) + " s old)" : "")
        }
      }

      MouseArea {                             // older QField only: see pointHandler
        enabled: !plugin.pointHandler
        x: -20; y: -20; width: 40; height: 40
        onClicked: plugin.selectAircraft(model.hex)
      }
    }
  }

  // ---- data credit (adsb.fi asks for it; adsb.lol is ODbL) ------------------
  Rectangle {
    visible: plugin.tracking && acModel.count > 0
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    anchors.bottomMargin: 4
    width: creditText.implicitWidth + 8
    height: creditText.implicitHeight + 2
    radius: 3
    color: "#b3ffffff"
    Text {
      id: creditText
      anchors.centerIn: parent
      font.pixelSize: 10
      color: "#333"
      text: plugin.attribution()
    }
  }

  // ---- selected aircraft's card --------------------------------------------
  // Beside the aircraft (its last position, if lost) and between QField's buttons down
  // both edges of the map, so they don't cover it.
  MapToScreen {
    id: cardPoint
    mapSettings: plugin.mapCanvas.mapSettings
    mapPoint: plugin.selInfo.lat === undefined ? plugin.geomUtils.point(0, 0)
                                               : plugin.toMapCrs(plugin.selInfo.lon, plugin.selInfo.lat)
  }

  Rectangle {
    id: selCard
    objectName: "aircraftCard"
    readonly property point sp: cardPoint.screenPoint
    readonly property real side: 56
    readonly property bool above: sp.y - 28 - height > (plugin.mainWindow.sceneTopMargin || 0) + 8
    visible: plugin.selectedHex !== "" && sp.x >= 0 && sp.y >= 0
             && sp.x <= parent.width && sp.y <= parent.height
    width: Math.min(parent.width - 2 * side, cardText.implicitWidth + 20)
    height: cardText.implicitHeight + 14
    x: Math.max(side, Math.min(parent.width - width - side, sp.x - width / 2))
    y: above ? sp.y - 28 - height : sp.y + 28
    radius: 8
    color: "#f2ffffff"
    border.color: "#ffd600"
    border.width: 2

    ColumnLayout {
      id: cardText
      anchors.centerIn: parent
      width: Math.min(implicitWidth, parent.width - 20)
      spacing: 1

      Label {
        Layout.fillWidth: true
        font.bold: true
        font.pixelSize: 15
        color: "black"
        wrapMode: Text.WordWrap
        text: (plugin.selInfo.name || "")
              + (plugin.selInfo.reg && plugin.selInfo.reg !== plugin.selInfo.name
                 ? "  ·  " + plugin.selInfo.reg : "")
              + (plugin.selInfo.lost ? "  (out of view or no signal)" : "")
      }
      Label {
        Layout.fillWidth: true
        color: "black"
        font.pixelSize: 13
        wrapMode: Text.WordWrap
        text: plugin.selInfo.alt === undefined ? "" :
              (plugin.selInfo.alt < 0 ? "On ground" : plugin.fmtAlt(plugin.selInfo.alt))
              + "  ·  " + plugin.fmtSpeed(plugin.selInfo.gs)
              + "  ·  " + Math.round(plugin.selInfo.track || 0) + "°"
              + "  ·  " + Math.round(plugin.selInfo.seen || 0) + " s ago"
              + (plugin.selInfo.distKm >= 0
                 ? "  ·  " + plugin.fmtKm(plugin.selInfo.distKm)
                   + (plugin.fromGps ? " from you" : " from the map centre") : "")
      }
      Label {
        Layout.fillWidth: true
        color: "#555555"
        font.pixelSize: 12
        wrapMode: Text.WordWrap
        visible: text !== ""
        text: [plugin.selInfo.desc || plugin.selInfo.acType || "", plugin.selInfo.owner || ""]
              .filter(s => s).join("  ·  ")
      }
      Label {
        Layout.fillWidth: true
        visible: plugin.selTrackStatus !== ""
        color: "#555555"
        font.pixelSize: 12
        wrapMode: Text.WordWrap
        text: plugin.selTrackStatus
      }
    }

    // tap the card: close it (older QField only: else mapTapped does, and the map pans under it)
    MouseArea { anchors.fill: parent; enabled: !plugin.pointHandler; onClicked: plugin.deselect() }
  }

  // ---- canvas button (optional) --------------------------------------------
  QfToolButton {
    id: trackerButton
    visible: cfg.showCanvasButton
    iconSource: Qt.resolvedUrl("icon.svg")
    iconColor: "white"
    bgcolor: plugin.tracking ? plugin.modeColour : Theme.darkGray
    round: true

    onClicked: plugin.setTracking(!plugin.tracking)
    onPressAndHold: quickMenu.popup(trackerButton, 0, trackerButton.height)
  }

  Menu {
    id: quickMenu
    title: "QField Air Traffic"
    onAboutToShow: {
      mineItem.checked = cfg.showMode === "mine"
      allItem.checked = cfg.showMode === "all"
      filteredItem.checked = cfg.showMode === "filtered"
    }

    MenuItem {
      id: mineItem
      text: plugin.showLabels[0] + (plugin.hasMine() ? "" : "…")
      checkable: true
      onTriggered: plugin.setShow("mine")
    }
    MenuItem {
      id: allItem
      text: plugin.showLabels[1]
      checkable: true
      onTriggered: plugin.setShow("all")
    }
    MenuItem {
      id: filteredItem
      text: plugin.showLabels[2] + (plugin.hasFilters() ? "" : "…")
      checkable: true
      onTriggered: plugin.setShow("filtered")
    }
    MenuSeparator {}
    MenuItem {
      text: "Settings…"
      onTriggered: plugin.configure()
    }
  }

  // ---- settings dialog -----------------------------------------------------
  Dialog {
    id: settingsDialog
    parent: plugin.mainWindow.contentItem
    modal: true
    title: "QField Air Traffic settings"
    width: Math.min(parent.width - 24, 480)
    height: Math.min(parent.height - 48, 720)
    x: (parent.width - width) / 2
    y: (parent.height - height) / 2
    standardButtons: Dialog.Ok | Dialog.Cancel

    // load current settings into the form; mode = what to show instead of the saved one
    function load(mode) {
      trackingSwitch.checked = plugin.tracking
      buttonSwitch.checked = cfg.showCanvasButton
      autoStartSwitch.checked = cfg.autoStart
      const m = mode || cfg.showMode
      mineRadio.checked = m === "mine"
      allRadio.checked = m === "all"
      filteredRadio.checked = m === "filtered"
      regField.text = cfg.regPrefixes
      callField.text = cfg.callsignPrefixes
      hexField.text = cfg.hexCodes
      myField.text = cfg.myAircraftList
      myIconCombo.currentIndex = Math.max(0, myIconCombo.indexOfValue(cfg.myIcon))
      myColourCombo.currentIndex = Math.max(0, myColourCombo.indexOfValue(cfg.myColour))
      altUnitCombo.currentIndex = cfg.altUnit === "m" ? 1 : 0
      speedUnitCombo.currentIndex = cfg.speedUnit === "kmh" ? 1 : 0
      pollSpin.value = cfg.pollSeconds
      staleSpin.value = cfg.staleSeconds
      sourceCombo.currentIndex = Math.max(0, plugin.sourceIds.indexOf(cfg.source))
      urlField.text = cfg.baseUrl
      keyField.text = cfg.adsblolKey
      quotaHint.text = plugin.quotaStatus()
    }

    function chosenMode() {
      return filteredRadio.checked ? "filtered" : allRadio.checked ? "all" : "mine"
    }

    onAccepted: {
      const newMode = chosenMode()
      const newSource = plugin.sourceIds[sourceCombo.currentIndex]
      const newUrl = urlField.text.trim() || "https://api.adsb.lol/v2"
      const changed =
          cfg.showMode !== newMode || cfg.source !== newSource || cfg.baseUrl !== newUrl
          || cfg.regPrefixes !== regField.text.trim()
          || cfg.callsignPrefixes !== callField.text.trim()
          || cfg.hexCodes !== hexField.text.trim()
          || cfg.myAircraftList !== myField.text.trim()
      const keyChanged = cfg.adsblolKey !== keyField.text.trim()

      cfg.showCanvasButton = buttonSwitch.checked
      cfg.autoStart = autoStartSwitch.checked
      cfg.showMode = newMode
      cfg.regPrefixes = regField.text.trim()
      cfg.callsignPrefixes = callField.text.trim()
      cfg.hexCodes = hexField.text.trim()
      cfg.myAircraftList = myField.text.trim()
      cfg.myIcon = myIconCombo.currentValue           // live: markers redraw, no refetch
      cfg.myColour = myColourCombo.currentValue
      cfg.altUnit = altUnitCombo.currentIndex === 1 ? "m" : "ft"
      cfg.speedUnit = speedUnitCombo.currentIndex === 1 ? "kmh" : "kt"
      cfg.pollSeconds = pollSpin.value
      cfg.staleSeconds = staleSpin.value
      cfg.source = newSource
      cfg.baseUrl = newUrl
      cfg.adsblolKey = keyField.text.trim()

      if (changed || keyChanged) {
        plugin.pauseUntil = 0                      // new choice / source / key: try again now
        plugin.limitHits = 0
        plugin.problem = ""
      }
      if (changed)
        plugin.clearAll()
      if (trackingSwitch.checked !== plugin.tracking)
        plugin.setTracking(trackingSwitch.checked)
      else if (plugin.tracking && (changed || keyChanged))
        plugin.poll()
    }

    contentItem: Flickable {
      clip: true
      contentWidth: width
      contentHeight: form.implicitHeight
      ScrollBar.vertical: ScrollBar {}

      ColumnLayout {
        id: form
        width: parent.width
        spacing: 6

        component SectionLabel: Label {
          font.bold: true
          Layout.topMargin: 10
        }
        component Hint: Label {
          wrapMode: Text.WordWrap
          opacity: 0.7
          font.pixelSize: 12
          Layout.fillWidth: true
        }

        // -- general
        SectionLabel { text: "General" }
        Switch { id: trackingSwitch; text: "Tracking active" }
        Switch { id: buttonSwitch; text: "Show canvas button" }
        Hint {
          text: buttonSwitch.checked
                ? "Tap the button to start/stop; press and hold it to choose what to show."
                : "With the button hidden, start/stop tracking from this dialog."
        }
        Switch { id: autoStartSwitch; text: "Start tracking when QField opens" }

        // -- what to show
        SectionLabel { text: "Show (only aircraft in the visible map area)" }
        RadioButton { id: mineRadio; text: plugin.showLabels[0] }
        ColumnLayout {
          Layout.fillWidth: true
          Layout.leftMargin: 32
          Label { text: "ICAO hex code and name, one per line" }
          TextArea {
            id: myField
            Layout.fillWidth: true
            wrapMode: TextEdit.Wrap
            placeholderText: "e.g. 4CAEF0: EI-IRD"
            inputMethodHints: Qt.ImhNoPredictiveText
          }
          Hint {
            text: {
              const p = plugin.parseMyAircraft(myField.text)
              const n = Object.keys(p.map).length
              return (n === 1 ? "1 aircraft" : n + " aircraft")
                     + (p.bad.length ? ". Not understood (each needs a 6-character hex code "
                                       + "first): " + p.bad.join(", ") : ".")
            }
          }
          RowLayout {
            Layout.fillWidth: true
            GridLayout {
              Layout.fillWidth: true
              columns: 2
              Label { text: "Icon" }
              ComboBox {
                id: myIconCombo
                Layout.fillWidth: true
                model: plugin.myIconChoices
                textRole: "label"
                valueRole: "key"
              }
              Label { text: "Colour" }
              ComboBox {
                id: myColourCombo
                Layout.fillWidth: true
                model: plugin.myColourChoices
                textRole: "label"
                valueRole: "key"
              }
            }
            Canvas {                                   // preview of the chosen icon
              id: myIconPreview
              readonly property string kind: myIconCombo.currentValue === "auto" ? "small"
                                             : myIconCombo.currentValue || "rescue"
              readonly property color colour: myColourCombo.currentValue || "#e30613"
              Layout.preferredWidth: 44
              Layout.preferredHeight: 44
              onKindChanged: requestPaint()
              onColourChanged: requestPaint()
              onVisibleChanged: if (visible) requestPaint()
              onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                ctx.translate(width / 2, height / 2)
                plugin.drawIcon(ctx, kind, colour)
              }
            }
          }
          Hint {
            text: "Your aircraft get this icon whatever is shown, and show their distance from "
                  + "you. To find a hex code, search for the registration on globe.adsb.fi."
          }
        }
        RadioButton { id: allRadio; text: plugin.showLabels[1] }
        RadioButton { id: filteredRadio; text: plugin.showLabels[2] }
        ColumnLayout {
          Layout.fillWidth: true
          Layout.leftMargin: 32
          enabled: filteredRadio.checked
          Label { text: "Registration starts with" }
          TextField {
            id: regField; Layout.fillWidth: true; placeholderText: "e.g. EI-, G-MCG"
            inputMethodHints: Qt.ImhNoPredictiveText
          }
          Label { text: "Callsign starts with" }
          TextField {
            id: callField; Layout.fillWidth: true; placeholderText: "e.g. RSC, CG"
            inputMethodHints: Qt.ImhNoPredictiveText
          }
          Label { text: "ICAO hex code" }
          TextField {
            id: hexField; Layout.fillWidth: true; placeholderText: "e.g. 4CA2B1"
            inputMethodHints: Qt.ImhNoPredictiveText
          }
          Hint {
            text: "Separate several with commas. An aircraft is shown if it matches any of them."
          }
        }

        // -- display
        SectionLabel { text: "Display" }
        RowLayout {
          Label { text: "Altitude" }
          ComboBox { id: altUnitCombo; model: ["feet (ft)", "metres (m)"] }
        }
        RowLayout {
          Label { text: "Speed" }
          ComboBox { id: speedUnitCombo; model: ["knots (kt)", "km/h"] }
        }
        Label { text: "Update every (seconds)" }
        SpinBox { id: pollSpin; from: 5; to: 300; stepSize: 5; editable: true }
        Hint {
          text: "Faster while one of your aircraft is within 15 km of you (or of the map "
                + "centre without a GPS fix): the closer it is, the faster, down to every 5 s "
                + "overhead. On adsb.lol that uses its daily allowance faster."
        }
        Label { text: "Grey out after no update for (seconds)" }
        SpinBox { id: staleSpin; from: 15; to: 900; stepSize: 15; editable: true }
        Hint {
          text: "Tap an aircraft for its details and the track it has flown, from adsb.lol "
                + "(one adsb.lol request per tap). Tap anywhere else on the map to close them."
        }

        // -- data source
        SectionLabel { text: "Data source" }
        ComboBox {
          id: sourceCombo
          Layout.fillWidth: true
          model: ["adsb.fi: free, no key, no daily limit",
                  "adsb.lol: 500 requests/day without a key",
                  "Custom URL (ADSBExchange v2 compatible)"]
        }
        Hint {
          text: [
            "Personal, non-commercial use only, and the map credits adsb.fi. adsb.fi briefly "
            + "blocks devices whose requests keep failing, so the plugin pauses 5 minutes "
            + "after a rejected request.",
            "Without a key: 500 requests a day per internet connection, shared by every "
            + "device on it. A free key gives 1,000/day; feeding the network gives 7,200/day. "
            + "Data licensed ODbL.",
            "Base URL ending in /v2, e.g. https://api.adsb.lol/v2. airplanes.live now needs "
            + "a key of its own, which this plugin doesn't send."
          ][sourceCombo.currentIndex] || ""
        }
        Label { text: "Custom URL"; visible: sourceCombo.currentIndex === 2 }
        TextField {
          id: urlField
          visible: sourceCombo.currentIndex === 2
          Layout.fillWidth: true
          placeholderText: "https://…/v2"
          inputMethodHints: Qt.ImhUrlCharactersOnly | Qt.ImhNoAutoUppercase
        }
        Label { text: "adsb.lol API key (optional)" }
        TextField {
          id: keyField
          Layout.fillWidth: true
          echoMode: TextInput.PasswordEchoOnEdit
          placeholderText: "raises adsb.lol's daily limit"
          inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
        }
        Hint {
          text: "Used for the adsb.lol source and for the flown track of a tapped aircraft. "
                + "Sent to adsb.lol only; stored unencrypted in QField's settings."
        }
        Hint { id: quotaHint; visible: text !== "" }

        Hint {
          Layout.topMargin: 10
          text: "Not for operational use: coverage depends on volunteer receivers, and "
                + "low-flying aircraft often drop out."
        }
      }
    }
  }

  Component.onCompleted: {
    if (cfg.showMode === "coastguard")         // saved by 0.1.0
      cfg.showMode = "mine"
    iface.addItemToPluginsToolbar(trackerButton)
    if (pointHandler)
      pointHandler.registerHandler(pointHandlerName,
                                   (point, type, interactionType) => plugin.mapTapped(point, interactionType))
    if (cfg.autoStart)
      setTracking(true)
  }

  Component.onDestruction: {
    if (pointHandler)
      pointHandler.deregisterHandler(pointHandlerName)   // else it outlives the plugin
  }
}
