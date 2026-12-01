import AppKit

let VERSION = 39
let APP_NAME = "Screen Copy (Mantra)"
let NDI_GREEN = NSColor(red: 0.20, green: 0.80, blue: 0.36, alpha: 1)

final class Tab {
    let phoneId: String
    var name: String
    let session: Session
    let view: VideoView
    var nextRecordingName: String
    var recordingMonitor = false
    var muteBeforeRecording: Bool?
    init(phoneId: String, name: String) {
        self.phoneId = phoneId; self.name = name
        self.nextRecordingName = Recorder.defaultName(phone: name)
        let pid = phoneId
        session = Session(phoneId: phoneId, routes: { Discovery.shared.routes(pid) })
        view = VideoView(session: session)
    }
    var title: String {
        let l = session.serial.isEmpty ? "…" : linkName2(session.serial)
        return "\(name) · \(l)"
    }
}

final class Root: NSView {
    weak var owner: Controller?
    override func layout() { super.layout(); owner?.layoutAll() }
}

final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate {
    var window: NSWindow!
    let root = Root()
    let tabBar = TabBar()
    let panel = PhonesPanel()
    var panelShown = false
    var tabs: [Tab] = []
    var active = 0
    let hl1 = hairline()
    var sliderRow: [NSView] = []
    let slider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    let pvValue = label("100 %", size: 12, color: BRIGHT)
    let status = label("", size: 11)
    /// v37: why there is no sound, above the picture (hidden when the sound goes out normally)
    let cueLabel = label("", size: 11, color: ACCENT)
    var rotBtn: RoundIconButton!
    // v33 (Marko, 29.11.2026): "action button, when it's green, it means NDI is enabled" and the slider gets "v o l".
    var ndiBtn: WordButton!
    let volLabel = label("VOL", size: 11, color: DIM)
    var timer: Timer?
    var lastLog = Date()
    var lastFdLog = Date.distantPast
    var immersive = false
    var closedIds = Set<String>()
    var lastMouse = Date()
    var cursorHidden = false
    let muteBtn = NSButton(title: "", target: nil, action: nil)
    var meterTimer: Timer?
    let permBtn = NSButton(title: "", target: nil, action: nil)
    var lastPermCheck = Date.distantPast
    var recBtn: WordButton!
    var pauseRecBtn: WordButton!
    var stopRecBtn: WordButton!
    var nextRecBtn: WordButton!
    var renameRecBtn: WordButton!
    var monitorRecBtn: WordButton!
    let recordNameField = NSTextField()
    let recordElapsed = label("00:00", size: 11, color: BRIGHT)
    var recordRow: [NSView] = []
    var lastRecordStatusWrite = Date.distantPast

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.regular)
        buildMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 960), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Screen Copy (Mantra) v\(VERSION)"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(white: 0.06, alpha: 1)
        window.minSize = NSSize(width: 420, height: 320)
        window.delegate = self
        window.collectionBehavior = [.fullScreenPrimary]
        window.acceptsMouseMovedEvents = true
        window.contentView = root
        root.owner = self
        root.wantsLayer = true
        root.addSubview(tabBar); root.addSubview(hl1)
        root.addSubview(panel); panel.isHidden = true
        tabBar.onSelect = { [weak self] i in self?.select(i) }
        tabBar.onClose = { [weak self] i in self?.close(i) }
                panel.onOpen = { [weak self] id in self?.openPhone(id) }
        panel.onRoute = { [weak self] id, a in self?.forceRoute(id, a) }
        panel.onTcpip = { [weak self] id in self?.enableTcpip(id) }
        panel.onScan = { Discovery.shared.scanNow() }
        panel.onAddr = { [weak self] in self?.addAddress() }
        panel.onPair = { [weak self] in self?.pairPhone() }

        slider.target = self; slider.action = #selector(volumeChanged)
        slider.isContinuous = true
        slider.minValue = 0; slider.maxValue = 100; slider.doubleValue = 100
        slider.setAccessibilityLabel("VOL, this phone's sound on this Mac")
        rotBtn = RoundIconButton(target: self, action: #selector(toggleRotation))
        volLabel.setAccessibilityLabel("VOL, the phone's own volume")
        volLabel.toolTip = "VOL: how loud this phone sounds on this Mac's speakers. It never changes the phone's own volume, and NDI always gets the phone's sound at full level."
        ndiBtn = WordButton("NDI", target: self, action: #selector(ndiClicked))
        ndiBtn.normal = DIM
        sliderRow = [volLabel, slider, pvValue, rotBtn, ndiBtn]
        for v in sliderRow { root.addSubview(v) }
        root.addSubview(status)
        cueLabel.wantsLayer = true; cueLabel.drawsBackground = true; cueLabel.backgroundColor = NSColor(white: 0, alpha: 0.65)
        cueLabel.isHidden = true
        root.addSubview(cueLabel)
        recBtn = WordButton("REC", target: self, action: #selector(recordClicked))
        pauseRecBtn = WordButton("PAUSE", target: self, action: #selector(pauseRecordingClicked))
        stopRecBtn = WordButton("STOP", target: self, action: #selector(stopRecordingClicked))
        nextRecBtn = WordButton("NEXT", target: self, action: #selector(nextRecordingClicked))
        renameRecBtn = WordButton("RENAME", target: self, action: #selector(renameRecordingClicked))
        monitorRecBtn = WordButton("MONITOR", target: self, action: #selector(monitorRecordingClicked))
        recBtn.setAccessibilityLabel("Record")
        pauseRecBtn.setAccessibilityLabel("Pause recording")
        stopRecBtn.setAccessibilityLabel("Stop recording")
        nextRecBtn.setAccessibilityLabel("Next recording")
        renameRecBtn.setAccessibilityLabel("Rename recording")
        monitorRecBtn.setAccessibilityLabel("Monitor off")
        recordNameField.delegate = self
        recordNameField.target = self; recordNameField.action = #selector(recordNameEdited)
        recordNameField.font = NSFont.systemFont(ofSize: 11)
        recordNameField.textColor = BRIGHT
        recordNameField.backgroundColor = NSColor(white: 1, alpha: 0.06)
        recordNameField.drawsBackground = true
        recordNameField.isBezeled = false
        recordNameField.isEditable = true; recordNameField.isSelectable = true
        recordNameField.setAccessibilityLabel("Recording name")
        recordElapsed.setAccessibilityLabel("Recording elapsed 00:00")
        recordRow = [recBtn, pauseRecBtn, stopRecBtn, nextRecBtn, recordNameField, recordElapsed, monitorRecBtn, renameRecBtn]
        for v in recordRow { root.addSubview(v) }
        permBtn.isBordered = false
        permBtn.attributedTitle = NSAttributedString(string: "PERMISSIONS", attributes: [.foregroundColor: NSColor(red: 0.91, green: 0.64, blue: 0.24, alpha: 1), .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)])
        permBtn.target = self; permBtn.action = #selector(permClicked)
        permBtn.setAccessibilityLabel("PERMISSIONS")
        permBtn.isHidden = true
        root.addSubview(permBtn)
        // v29 (Marko, 14.11.2026): speaker top right; filled = sound on, hollow slash = every phone muted on the Mac.
        AudioOut.globalMute = UserDefaults.standard.bool(forKey: "muteAll")
        muteBtn.isBordered = false; muteBtn.bezelStyle = .regularSquare; muteBtn.imagePosition = .imageOnly
        muteBtn.imageScaling = .scaleProportionallyDown
        muteBtn.target = self; muteBtn.action = #selector(muteClicked)
        root.addSubview(muteBtn)
        paintMute()

        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        logLine("started v\(VERSION), window number \(window.windowNumber)")
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .mouseMoved, .leftMouseDown]) { [weak self] e in
            guard let s = self else { return e }
            return s.monitor(e)
        }
        Discovery.shared.onChange = { [weak self] in self?.discoveryChanged() }
        Discovery.shared.start()
        restore()
        MicLink.shared.start()
        ControlServer.shared.start(owner: self)
        // v27 (Marko, 14.11.2026: "If I'm clicking on my Pixel phone to transcribe ... it should take the microphone from the
        // phone"): the Mac microphone goes to a phone only while he drives THAT phone from the Mac: Screen Copy is the active
        // app, its window is key, that phone's tab is shown and it got a click/key from the Mac in the last 5 s.
        MicLink.shared.gate = { [weak self] phoneId in
            guard let me = self else { return "NO app-gone" }
            var why = ""
            DispatchQueue.main.sync {
                if !NSApp.isActive { why = "NO screen-copy-not-front"; return }
                if !(me.window?.isKeyWindow ?? false) { why = "NO window-not-key"; return }
                guard me.tabs.indices.contains(me.active), me.tabs[me.active].phoneId == phoneId else { why = "NO other-tab"; return }
                let age = Date().timeIntervalSince(me.tabs[me.active].session.lastMacInput)
                if age > 5 { why = "NO local (no Mac input for \(Int(age)) s)"; return }
            }
            return why
        }
        Updater.checkAtStart()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in self?.updateMeters() }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        writeRecordStatus()
    }

    func pipes(_ v: [NSView]) -> [NSView] {
        var r: [NSView] = []
        for (i, x) in v.enumerated() {
            if i > 0 { r.append(label("|", size: 12, color: DIM)) }
            r.append(x)
        }
        return r
    }

    func buildMenu() {
        let main = NSMenu()
        let app = NSMenuItem(); main.addItem(app)
        let m = NSMenu()
        m.addItem(withTitle: "Quit Screen Copy (Mantra)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.submenu = m
        let ph = NSMenuItem(); main.addItem(ph)
        let pm = NSMenu(title: "Phones")
        for (t, s) in [("Scan now", #selector(menuScan)), ("Add an address…", #selector(menuAddr)), ("Pair a phone…", #selector(menuPair)), ("Switch on Wi-Fi access for the phone on USB", #selector(menuTcpip))] {
            let it = NSMenuItem(title: t, action: s, keyEquivalent: ""); it.target = self; pm.addItem(it)
        }
        ph.submenu = pm
        let tabItem = NSMenuItem(); main.addItem(tabItem)
        let tm = NSMenu(title: "Tabs")
        for i in 1...9 {
            let it = NSMenuItem(title: "Tab \(i)", action: #selector(menuTab(_:)), keyEquivalent: "\(i)")
            it.tag = i - 1; it.target = self; tm.addItem(it)
        }
        let im = NSMenuItem(title: "Immersive", action: #selector(toggleImmersive), keyEquivalent: "f"); im.target = self; tm.addItem(im)
        tabItem.submenu = tm
        NSApp.mainMenu = main
    }
    @objc func menuTab(_ s: NSMenuItem) { select(s.tag) }
    @objc func menuScan() { Discovery.shared.scanNow() }
    @objc func menuAddr() { addAddress() }
    @objc func menuPair() { pairPhone() }
    @objc func menuTcpip() { if tabs.indices.contains(active) { enableTcpip(tabs[active].phoneId) } }

    // MARK: layout
    func layoutAll() {
        let w = root.bounds.width, h = root.bounds.height
        if immersive {
            for t in tabs { t.view.frame = root.bounds }
            for v in [tabBar, hl1, panel, status] as [NSView] { v.isHidden = true }
            for v in sliderRow { v.isHidden = true }
            for v in recordRow { v.isHidden = true }
            muteBtn.isHidden = true
            cueLabel.isHidden = true
            return
        }
        tabBar.isHidden = false; hl1.isHidden = false; status.isHidden = false; panel.isHidden = true
        for v in sliderRow { v.isHidden = false }
        for v in recordRow { v.isHidden = false }
        let twoRows = w < 980
        let tabH: CGFloat = 36, bottom: CGFloat = twoRows ? 88 : 56
        tabBar.frame = NSRect(x: 0, y: h - tabH, width: w, height: tabH)
        cueLabel.frame = NSRect(x: 0, y: h - tabH - 20, width: w, height: 18)
        hl1.frame = NSRect(x: 0, y: bottom, width: w, height: 1)
        let area = NSRect(x: 0, y: bottom + 1, width: w, height: max(0, h - tabH - bottom - 1))
        for t in tabs { t.view.frame = area }
        panel.frame = area
        if twoRows {
            center(sliderRow, y: 16, spacing: 12)
            centerRecording(y: 48)
        } else {
            center(sliderRow + recordRow, y: 16, spacing: 8)
        }
        status.frame = NSRect(x: 12, y: h / 2 - 9, width: w - 24, height: 18)
        muteBtn.frame = NSRect(x: w - 40, y: h - 34, width: 32, height: 32); muteBtn.isHidden = false
        permBtn.frame = NSRect(x: w - 148, y: h - 28, width: 104, height: 20)
    }
    func center(_ views: [NSView], y: CGFloat, spacing: CGFloat) {
        var sizes: [NSSize] = []
        for v in views {
            if v === slider { sizes.append(NSSize(width: max(70, min(180, root.bounds.width - 330)), height: 18)) }
            else if v === pvValue { sizes.append(NSSize(width: 70, height: 20)) }
            else if v === rotBtn { sizes.append(NSSize(width: 48, height: 40)) }
            else if v === recordNameField { sizes.append(NSSize(width: 180, height: 22)) }
            else if v === recordElapsed { sizes.append(NSSize(width: 42, height: 20)) }
            else { sizes.append(NSSize(width: fitW(v), height: 20)) }
        }
        let total = sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, views.count - 1))
        var x = (root.bounds.width - total) / 2
        for (i, v) in views.enumerated() {
            v.frame = NSRect(x: x, y: y + (24 - sizes[i].height) / 2, width: sizes[i].width, height: sizes[i].height)
            x += sizes[i].width + spacing
        }
    }
    func centerRecording(y: CGFloat) {
        let spacing: CGFloat = 6
        let fixed = recordRow.filter { $0 !== recordNameField }.reduce(CGFloat(0)) { sum, v in sum + (v === recordElapsed ? 42 : fitW(v)) }
        let nameWidth = max(48, min(220, root.bounds.width - 16 - fixed - spacing * CGFloat(recordRow.count - 1)))
        let widths = recordRow.map { $0 === recordNameField ? nameWidth : ($0 === recordElapsed ? 42 : fitW($0)) }
        let total = widths.reduce(0, +) + spacing * CGFloat(recordRow.count - 1)
        var x = max(8, (root.bounds.width - total) / 2)
        for (i, v) in recordRow.enumerated() {
            let height: CGFloat = v === recordNameField ? 22 : 20
            v.frame = NSRect(x: x, y: y, width: widths[i], height: height)
            x += widths[i] + spacing
        }
    }

    // MARK: panel and discovery
    func togglePanel() { panelShown.toggle(); panel.isHidden = !panelShown; if panelShown { reloadPanel() } }
    func reloadPanel() {
        var m: [String: (open: Bool, active: String?, forced: String?)] = [:]
        for t in tabs { m[t.phoneId] = (true, t.session.serial.isEmpty ? nil : t.session.serial, t.session.forced) }
        panel.reload(phones: Discovery.shared.all(), tabs: m, searching: !Discovery.shared.firstDone)
    }
    func discoveryChanged() {
        for t in tabs { if let n = Discovery.shared.name(t.phoneId) { t.name = n } }
        // every phone that is found gets its tab and stream by itself, best route first
        for p in Discovery.shared.all() where !tabs.contains(where: { $0.phoneId == p.id }) && !closedIds.contains(p.id) {
            addTab(phoneId: p.id, name: p.name, select: tabs.isEmpty)
            panelShown = false; panel.isHidden = true
        }
        reloadPanel(); refreshTabs(); save()
    }

    // MARK: tabs
    @discardableResult
    func addTab(phoneId: String, name: String, select sel: Bool = true) -> Tab {
        if let t = tabs.first(where: { $0.phoneId == phoneId }) { return t }
        let t = Tab(phoneId: phoneId, name: name)
                t.view.onDouble = { [weak self] in self?.toggleImmersive() }
        t.session.onChange = { [weak self] in self?.refreshStatus(); self?.refreshTabs() }
        tabs.append(t)
        root.addSubview(t.view, positioned: .below, relativeTo: panel)
        t.view.showNote("CONNECTING")
        layoutAll()
        t.session.start()
        // v33: NDI is on for every phone unless it was switched off for that phone (remembered per phone)
        if UserDefaults.standard.object(forKey: "ndi.\(phoneId)") as? Bool ?? true { _ = applyNdi(t, on: true) }
        t.session.audio.volume = Controller.gain(macVolPercent(t))
        save()
        if sel { select(tabs.count - 1) }
        refreshRecordUI()
        writeRecordStatus()
        return t
    }

    func openPhone(_ id: String) {
        closedIds.remove(id)
        if let i = tabs.firstIndex(where: { $0.phoneId == id }) { select(i) }
        else { addTab(phoneId: id, name: Discovery.shared.name(id) ?? id) }
        panelShown = false; panel.isHidden = true
    }

    func forceRoute(_ id: String, _ addr: String) {
        openPhone(id)
        guard let t = tabs.first(where: { $0.phoneId == id }) else { return }
        t.session.forced = (t.session.forced == addr) ? nil : addr
        t.session.reconnect()
        reloadPanel()
    }

    func select(_ i: Int) {
        guard i >= 0, i < tabs.count else { return }
        if tabs.indices.contains(active) { tabs[active].nextRecordingName = recordNameField.stringValue }
        active = i
        let t = tabs[i]
        root.addSubview(t.view, positioned: .below, relativeTo: panel)
        for o in tabs where o !== t { root.addSubview(o.view, positioned: .below, relativeTo: t.view) }
        t.session.sendResetVideo()
        applyAudio()
        showVol()
        recordNameField.stringValue = tabs[i].nextRecordingName
        refreshTabs(); refreshStatus(); refreshRecordUI(); paintNdi()
        window.makeFirstResponder(t.view)
    }

    func close(_ i: Int) {
        guard i >= 0, i < tabs.count else { return }
        let t = tabs.remove(at: i)
        stopRecordingFor(t)
        closedIds.insert(t.phoneId)
        let sess = t.session
        DispatchQueue.global().async { sess.restorePhone(); sess.stop() }
        t.view.removeFromSuperview()
        active = min(active, max(0, tabs.count - 1))
        save(); refreshTabs()
        if !tabs.isEmpty { select(active) }
        refreshStatus(); reloadPanel()
        writeRecordStatus()
    }

    func refreshTabs() {
        tabBar.live = tabs.map { $0.session.status == "LIVE" }
        tabBar.titles = tabs.map { $0.title }
        tabBar.selected = active
        tabBar.recordingStates = tabs.map { $0.session.audio.recorder.snapshot().state }
    }

    // MARK: persistence
    func save() {
        UserDefaults.standard.set(tabs.map { $0.phoneId }, forKey: "phones")
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: tabs.map { ($0.phoneId, $0.name) }), forKey: "names")
    }
    func restore() {
        let ids = UserDefaults.standard.stringArray(forKey: "phones") ?? []
        let names = UserDefaults.standard.dictionary(forKey: "names") as? [String: String] ?? [:]
        if !ids.isEmpty {
            for id in ids { addTab(phoneId: id, name: names[id] ?? id, select: false) }
            select(0)
            panelShown = false; panel.isHidden = true
        }
    }

    // MARK: adding by hand
    func addAddress() {
        let a = NSAlert()
        a.messageText = "Phone address"
        a.informativeText = "Only if the scan did not find it. Wi-Fi adb or Tailscale, like 10.146.4.95:5555"
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        f.placeholderString = "10.0.0.5:5555"
        a.accessoryView = f
        a.addButton(withTitle: "CONNECT"); a.addButton(withTitle: "CANCEL")
        if a.runModal() == .alertFirstButtonReturn {
            var s = f.stringValue.trimmingCharacters(in: .whitespaces)
            if s.isEmpty { return }
            if !s.contains(":") { s += ":5555" }
            DispatchQueue.global().async { let r = adb(nil, ["connect", s], timeout: 10); logLine("adb connect \(s): \(r)"); Discovery.shared.scanNow() }
        }
    }

    func pairPhone() {
        let a = NSAlert()
        a.messageText = "Pair a new phone"
        a.informativeText = "On the phone: Developer options, Wireless debugging, Pair device with pairing code. Type the address and the six-digit code it shows."
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 56))
        let f1 = NSTextField(frame: NSRect(x: 0, y: 32, width: 260, height: 24)); f1.placeholderString = "address:port, like 10.0.0.5:37123"
        let f2 = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); f2.placeholderString = "pairing code"
        box.addSubview(f1); box.addSubview(f2)
        a.accessoryView = box
        a.addButton(withTitle: "PAIR"); a.addButton(withTitle: "CANCEL")
        if a.runModal() == .alertFirstButtonReturn {
            let addr = f1.stringValue.trimmingCharacters(in: .whitespaces), code = f2.stringValue.trimmingCharacters(in: .whitespaces)
            if addr.isEmpty || code.isEmpty { return }
            DispatchQueue.global().async {
                let r = adb(nil, ["pair", addr, code], timeout: 20)
                logLine("adb pair: \(r)")
                Discovery.shared.scanNow()
                DispatchQueue.main.async { self.panel.heading.stringValue = r.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            }
        }
    }

    /// A phone that is on USB only: make it reachable over Wi-Fi and Tailscale as well (adb tcpip 5555).
    func enableTcpip(_ id: String) {
        guard let usb = Discovery.shared.all().first(where: { $0.id == id })?.routes.first(where: { $0.link == "USB" })?.addr else { return }
        panel.heading.stringValue = "SWITCHING WI-FI ACCESS ON…"
        DispatchQueue.global().async {
            logLine("tcpip: \(adb(usb, ["tcpip", "5555"], timeout: 15))")
            var ip = ""
            for _ in 0..<8 where ip.isEmpty {
                sleep(2)
                let out = adb(usb, ["shell", "ip", "-f", "inet", "addr", "show", "wlan0"], timeout: 8)
                if let r = out.range(of: "inet ") { ip = String(out[r.upperBound...].prefix(while: { $0 != "/" && $0 != " " })) }
            }
            if !ip.isEmpty { logLine("tcpip connect \(ip): \(adb(nil, ["connect", "\(ip):5555"], timeout: 10))") }
            Discovery.shared.scanNow()
        }
    }

    // MARK: immersive
    @objc func toggleImmersive() { window.toggleFullScreen(nil) }
    func windowDidEnterFullScreen(_ n: Notification) { immersive = true; lastMouse = Date(); layoutAll(); if let t = tabs.indices.contains(active) ? tabs[active] : nil { window.makeFirstResponder(t.view) } }
    func windowDidExitFullScreen(_ n: Notification) { immersive = false; showCursor(); layoutAll() }
    func showCursor() { if cursorHidden { NSCursor.unhide(); cursorHidden = false } }
    func monitor(_ e: NSEvent) -> NSEvent? {
        if e.window !== window { return e }
        if e.type == .mouseMoved || e.type == .leftMouseDown { lastMouse = Date(); showCursor(); return e }
        guard immersive else { return e }
        let shift = e.modifierFlags.contains(.shift)
        let other = e.modifierFlags.intersection([.command, .control, .option]).isEmpty == false
        if other { return e }
        switch e.keyCode {
        case 48 where !tabs.isEmpty:
            select((active + (shift ? tabs.count - 1 : 1)) % tabs.count); return nil
        case 53: window.toggleFullScreen(nil); return nil
        case 3 where !shift: window.toggleFullScreen(nil); return nil
        default: return e
        }
    }

    // MARK: controls
    func cur() -> Session? { active < tabs.count ? tabs[active].session : nil }
    func applyAudio() {
        for t in tabs where !t.session.audio.enabled { t.session.audio.enabled = true }   // every phone's sound, pre-fader, to the Mac's default output
    }

    func controlTabs() -> [[String: Any]] {
        tabs.enumerated().map { (i, tab) -> [String: Any] in
            [
                "tab": i + 1,
                "phone": tab.name,
                "serial": tab.session.serial,
                "connected": tab.session.status == "LIVE",
                "active": i == active,
                "ndi": tab.session.ndi.isOn,
                "ndi_name": tab.session.ndi.publishedName,
                "vol": self.macVolPercent(tab),
                "mac_output_alive": AudioHub.shared.outputAlive,
                "sound_cue": i == self.active ? self.cueLabel.stringValue : "",
                "level_in_db": tab.session.audio.levelDb,
                "level_out_db": tab.session.audio.playedDb
            ]
        }
    }

    func controlTap(tab index: Int, x: Int, y: Int) throws -> [String: Any] {
        guard tabs.indices.contains(index) else { throw ControlActionError.notFound("unknown tab \(index + 1)") }
        let session = tabs[index].session
        guard session.status == "LIVE", session.width > 0, session.height > 0 else {
            throw ControlActionError.conflict("tab \(index + 1) is not connected")
        }
        guard x >= 0, x < session.width, y >= 0, y < session.height else {
            throw ControlActionError.badRequest("tap coordinates must be within \(session.width)x\(session.height)")
        }
        session.touch(action: 0, x: x, y: y)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { session.touch(action: 1, x: x, y: y) }
        return ["tab": index + 1, "x": x, "y": y]
    }

    func controlKey(tab index: Int, code: Int) throws -> [String: Any] {
        guard tabs.indices.contains(index) else { throw ControlActionError.notFound("unknown tab \(index + 1)") }
        guard code >= 0, UInt64(code) <= UInt64(UInt32.max) else {
            throw ControlActionError.badRequest("keycode must be an unsigned 32-bit integer")
        }
        guard tabs[index].session.status == "LIVE" else {
            throw ControlActionError.conflict("tab \(index + 1) is not connected")
        }
        tabs[index].session.key(UInt32(code))
        return ["tab": index + 1, "code": code]
    }

    func controlText(tab index: Int, text: String) throws -> [String: Any] {
        guard tabs.indices.contains(index) else { throw ControlActionError.notFound("unknown tab \(index + 1)") }
        guard !text.isEmpty, Array(text.utf8).count <= 300 else {
            throw ControlActionError.badRequest("text must contain 1 to 300 UTF-8 bytes")
        }
        guard tabs[index].session.status == "LIVE" else {
            throw ControlActionError.conflict("tab \(index + 1) is not connected")
        }
        tabs[index].session.text(text)
        return ["tab": index + 1, "text": text]
    }

    // The slider is the phone's own media volume, two ways: moving it sets the phone, a change on the phone moves it.
    // (The Mac listens pre-fader, so this never changes what you hear.)
    // Rotation: the phone is asked to turn (`cmd window user-rotation lock`, auto-rotate stays off). If the app in front
    // keeps the phone upright (the home screen does), the PICTURE is turned by the capture instead, so the view is landscape anyway.
    // v20 (14.11.2026): a press is one request that is seen through. While it is on its way the button is dimmed and further
    // presses wait (before, a second press 2-3 s later undid the first one: "it rotates and comes back"). The phone is asked
    // (auto-rotate off, ignore-orientation-request, fixed-to-user-rotation, user-rotation lock), read back every 0.4 s for 5 s
    // and asked again once if it did not turn; then for 20 s a guard puts it back if the phone or an app resets it.
    var wantLandscape: [String: Bool] = [:]
    var rotPending: [String: Date] = [:]          // phone id -> when the request was sent (dimmed button, presses ignored)
    @objc func toggleRotation() {
        guard let s = cur(), s.width > 0, tabs.indices.contains(active) else { return }
        let id = tabs[active].phoneId
        if rotPending[id] != nil { logLine("rotation \(id): press ignored, the last one is still on its way"); return }
        rotate(s.width > s.height ? 0 : 1)        // one press turns the phone from what it really shows now
    }
    func realRotation(_ ser: String) -> Int? {
        let out = adb(ser, ["shell", "dumpsys window displays | grep -m1 mCurrentRotation"], timeout: 8)
        guard let r = out.range(of: "ROTATION_") else { return nil }
        guard let deg = Int(out[r.upperBound...].prefix(while: { $0.isNumber })) else { return nil }
        return deg >= 90 ? deg / 90 : deg          // ROTATION_90 is 1
    }
    static func askRotation(_ ser: String, _ n: Int) {
        _ = adb(ser, ["shell", "settings put system accelerometer_rotation 0; cmd window set-ignore-orientation-request -d 0 \(n == 1 ? "true" : "false"); cmd window fixed-to-user-rotation -d 0 \(n == 1 ? "enabled" : "default"); settings put system user_rotation \(n); cmd window user-rotation -d 0 lock \(n)"], timeout: 10)
    }
    func rotate(_ n: Int) {
        guard tabs.indices.contains(active), !tabs[active].session.serial.isEmpty else { return }
        let t = tabs[active]
        let id = t.phoneId
        wantLandscape[id] = (n == 1)
        rotPending[id] = Date()
        rotBtn.landscape = (n == 1); rotBtn.alphaValue = 0.45
        let ser = t.session.serial
        DispatchQueue.global().async { [weak self] in
            let t0 = Date()
            Controller.askRotation(ser, n)
            var real = self?.realRotation(ser)
            var asked = 1
            while real != n && Date().timeIntervalSince(t0) < 5 {
                usleep(400_000)
                real = self?.realRotation(ser)
                if real != n && asked == 1 && Date().timeIntervalSince(t0) > 2.5 { Controller.askRotation(ser, n); asked = 2 }
            }
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            logLine("rotation \(ser): asked \(n) (\(asked)x), real rotation \(real.map { String($0) } ?? "?") after \(ms) ms")
            // the press stays "on its way" until the picture on the Mac has turned too (paintRotation), at most 6 s
            // the guard: for 20 s the phone is kept where it was asked to be
            var fixes = 0
            while Date().timeIntervalSince(t0) < 25 && fixes < 4 {
                usleep(1_500_000)
                guard let me = self, me.wantLandscape[id] == (n == 1) else { return }     // a newer press took over
                if let r = me.realRotation(ser), r != n {
                    fixes += 1
                    logLine("rotation \(ser): the phone went back to \(r), asked \(n) again (guard \(fixes))")
                    Controller.askRotation(ser, n)
                }
            }
        }
    }
    /// The window turns with the phone: its shape follows the picture, around the same centre.
    var lastLand: Bool?
    func reshapeWindow(_ land: Bool) {
        if lastLand == nil { lastLand = land; return }
        if lastLand == land { return }
        lastLand = land
        if immersive || window.styleMask.contains(.fullScreen) { return }
        let f = window.frame
        let vis = window.screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1600, height: 1000)
        let w = min(f.height, vis.width), h = min(f.width, vis.height)
        var nf = NSRect(x: f.midX - w / 2, y: f.midY - h / 2, width: w, height: h)
        nf.origin.x = max(vis.minX, min(nf.origin.x, vis.maxX - w)); nf.origin.y = max(vis.minY, min(nf.origin.y, vis.maxY - h))
        window.setFrame(nf, display: true, animate: true)
    }
    func paintRotation() {
        guard let s = cur(), s.width > 0 else { return }
        let land = s.width > s.height
        // the button shows the request until the picture follows; only then (at least 1.5 s, at most 6 s) the next press counts
        if tabs.indices.contains(active), let t0 = rotPending[tabs[active].phoneId] {
            let id = tabs[active].phoneId
            let age = Date().timeIntervalSince(t0)
            if (age >= 1.5 && land == (wantLandscape[id] ?? land)) || age > 6 { rotPending[id] = nil; rotBtn.alphaValue = 1 } else { return }
        }
        if rotBtn.landscape != land { rotBtn.landscape = land }
        reshapeWindow(land)
    }

    // v36 (Marko, 29.11.2026: "sound volume slider on screen copy is not actually changing the volume in the phone itself.
    // It is just how application is receiving audio ... NDI is going pre fader full volume"): VOL is this phone's level on
    // the Mac's speakers only, remembered per phone. The phone's own volume is never read or set any more; NDI and the
    // recorder take the sound before VOL, mute and MONITOR.
    /// 0..100 % to gain, a squared taper: 50 % = -12 dB, 10 % = -40 dB, 1 % = -80 dB, 0 = silent.
    static func gain(_ percent: Int) -> Float { let x = Float(max(0, min(100, percent))) / 100; return x * x }
    func macVolPercent(_ t: Tab) -> Int {
        UserDefaults.standard.object(forKey: "macVol.\(t.phoneId)") as? Int ?? 100
    }
    func setMacVol(tab index: Int, percent: Int) throws -> [String: Any] {
        guard tabs.indices.contains(index) else { throw ControlActionError.notFound("unknown tab \(index + 1)") }
        let t = tabs[index]
        let p = max(0, min(100, percent))
        UserDefaults.standard.set(p, forKey: "macVol.\(t.phoneId)")
        t.session.audio.volume = Controller.gain(p)
        if index == active { showVol() }
        logLine("VOL \(t.name): \(p) % (gain \(Controller.gain(p))), Mac speakers only; phone volume and NDI untouched")
        return ["tab": index + 1, "phone": t.name, "vol": p]
    }
    func showVol() {
        guard tabs.indices.contains(active) else { pvValue.stringValue = "—"; return }
        let p = macVolPercent(tabs[active])
        slider.doubleValue = Double(p)
        pvValue.stringValue = "\(p) %"
    }
    @objc func volumeChanged() {
        guard tabs.indices.contains(active) else { return }
        _ = try? setMacVol(tab: active, percent: Int(slider.doubleValue.rounded()))
    }
    // MARK: sound cue (v37)
    /// One line above the picture when the active phone's sound does not reach the Mac's speakers, and why.
    func refreshSoundCue() {
        var cue = ""
        if tabs.indices.contains(active) {
            let t = tabs[active], a = t.session.audio
            let arriving = Date().timeIntervalSince(a.lastPacketAt) < 2
            if !AudioHub.shared.outputAlive { cue = "MAC SOUND OUTPUT STOPPED · RESTARTING IT" }
            else if AudioOut.globalMute { cue = "SPEAKERS MUTED · THE SPEAKER TOP RIGHT TURNS THEM ON" }
            else if a.muted { cue = "MONITOR OFF · THIS PHONE IS RECORDED, NOT HEARD" }
            else if macVolPercent(t) == 0 { cue = "VOL 0 · THIS PHONE IS SILENT ON THE MAC" }
            else if t.session.status == "LIVE" && (!arriving || t.session.audioState.hasPrefix("AUDIO OFF") || t.session.audioState.hasPrefix("AUDIO ERROR")) { cue = "NO SOUND COMES FROM THE PHONE (\(t.session.audioState))" }
        }
        if cueLabel.stringValue != cue {
            cueLabel.stringValue = cue
            if !cue.isEmpty { logLine("sound cue: \(cue)") }
        }
        cueLabel.isHidden = cue.isEmpty || immersive
    }

    // MARK: NDI (v33)
    /// The NDI name of a phone: its name (cleaned, no parentheses) + " Screen Copy", a number added when two phones share a name.
    func ndiName(for t: Tab) -> String {
        let base = NdiOut.cleanName(t.name)
        let before = tabs.prefix(while: { $0 !== t }).filter { NdiOut.cleanName($0.name) == base }.count
        return base + " Screen Copy" + (before > 0 ? " \(before + 1)" : "")
    }
    /// Switches one phone's source; the choice is remembered for that phone.
    @discardableResult
    func applyNdi(_ t: Tab, on: Bool) -> Bool {
        UserDefaults.standard.set(on, forKey: "ndi.\(t.phoneId)")
        let name = on ? ndiName(for: t) : t.session.ndi.publishedName
        let ok = t.session.setNdi(on, name: name)
        if on && !ok { logLine("ndi \(t.name): could not switch on (runtime \(NdiRuntime.shared.path.isEmpty ? "missing" : NdiRuntime.shared.path))") }
        paintNdi()
        return ok
    }
    @objc func ndiClicked() {
        guard tabs.indices.contains(active) else { return }
        let t = tabs[active]
        applyNdi(t, on: !t.session.ndi.isOn)
    }
    func setNdi(tab index: Int, on: Bool) throws -> [String: Any] {
        guard tabs.indices.contains(index) else { throw ControlActionError.notFound("unknown tab \(index + 1)") }
        let t = tabs[index]
        if !applyNdi(t, on: on) { throw ControlActionError.conflict("NDI could not start: no NDI runtime (install NDI Tools)") }
        return ["tab": index + 1, "phone": t.name, "ndi": t.session.ndi.isOn, "ndi_name": t.session.ndi.publishedName]
    }
    func paintNdi() {
        guard ndiBtn != nil else { return }
        guard tabs.indices.contains(active) else { ndiBtn.normal = DIM; ndiBtn.isEnabled = false; return }
        ndiBtn.isEnabled = true
        let n = tabs[active].session.ndi
        let on = n.isOn
        ndiBtn.normal = on ? NDI_GREEN : DIM
        ndiBtn.setAccessibilityLabel(on ? "NDI on" : "NDI off")
        ndiBtn.toolTip = on ? "NDI on: this phone is the NDI source \(n.publishedName). Click to switch it off." :
            (NdiRuntime.shared.path.isEmpty && UserDefaults.standard.bool(forKey: "ndi.\(tabs[active].phoneId)") ? "NDI off: no NDI runtime on this Mac (install NDI Tools)." : "NDI off. Click to send this phone as an NDI source (OBS, vMix).")
    }

    func paintMute() {
        let m = AudioOut.globalMute
        let name = m ? "speaker.slash" : "speaker.wave.2.fill"
        let cfg = NSImage.SymbolConfiguration(pointSize: 17, weight: .regular)
        muteBtn.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        muteBtn.contentTintColor = m ? DIM : BRIGHT
        muteBtn.setAccessibilityLabel(m ? "Unmute all phones" : "Mute all phones")
        muteBtn.toolTip = m ? "All phones are muted on this Mac. Click to unmute." : "Mute the sound of all phones on this Mac."
    }
    @objc func muteClicked() {
        AudioOut.globalMute.toggle()
        UserDefaults.standard.set(AudioOut.globalMute, forKey: "muteAll")
        paintMute(); updateMeters()
        logLine("mute all phones: \(AudioOut.globalMute ? "MUTED" : "sound on") (player gain \(AudioOut.globalMute ? 0 : 1), phone volume untouched)")
    }
    func updateMeters() {
        for (i, t) in tabs.enumerated() where i < tabBar.meters.count {
            let a = t.session.audio, m = tabBar.meters[i]
            let fresh = Date().timeIntervalSince(a.lastPacketAt) < 0.25
            m.db = fresh ? (a.levelDbL, a.levelDbR) : (-120, -120)
            m.dim = AudioOut.globalMute
            m.step()
        }
        tabBar.stepRecordingDots()
    }

    // MARK: sound recorder
    @objc func recordClicked() {
        do { _ = try recordStart(tab: active, name: recordNameField.stringValue) }
        catch { logLine("recorder: \(error)") }
    }
    @objc func pauseRecordingClicked() {
        guard tabs.indices.contains(active) else { return }
        do {
            if tabs[active].session.audio.recorder.snapshot().state == .paused {
                _ = try recordResume(tab: active)
            } else {
                _ = try recordPause(tab: active)
            }
        } catch { logLine("recorder: \(error)") }
    }
    @objc func stopRecordingClicked() {
        do { _ = try recordStop(tab: active) }
        catch { logLine("recorder: \(error)") }
    }
    @objc func nextRecordingClicked() {
        do { _ = try recordNext(tab: active, name: nil) }
        catch { logLine("recorder: \(error)") }
    }
    @objc func renameRecordingClicked() {
        do { _ = try recordRename(tab: active, from: nil, to: recordNameField.stringValue) }
        catch { logLine("recorder: \(error)") }
    }
    @objc func monitorRecordingClicked() {
        guard tabs.indices.contains(active) else { return }
        do { _ = try recordMonitor(tab: active, on: !tabs[active].recordingMonitor) }
        catch { logLine("recorder: \(error)") }
    }
    @objc func recordNameEdited() {
        guard tabs.indices.contains(active) else { return }
        tabs[active].nextRecordingName = recordNameField.stringValue
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        guard (notification.object as? NSTextField) === recordNameField else { return }
        recordNameEdited()
    }

    @discardableResult
    func recordStart(tab index: Int, name: String?) throws -> [String: Any] {
        guard tabs.indices.contains(index) else { throw ControlActionError.notFound("unknown tab \(index + 1)") }
        let t = tabs[index]
        let state = t.session.audio.recorder.snapshot().state
        guard state != .recording, state != .paused else {
            throw ControlActionError.conflict("tab \(index + 1) is already recording")
        }
        let proposed = (name ?? t.nextRecordingName).trimmingCharacters(in: .whitespacesAndNewlines)
        let useName = proposed.isEmpty ? Recorder.defaultName(phone: t.name) : proposed
        guard let url = t.session.audio.recorder.start(phone: t.name, name: useName) else {
            throw ControlActionError.internalError("could not start recording")
        }
        t.muteBeforeRecording = t.session.audio.muted
        t.recordingMonitor = false
        t.session.audio.muted = true
        t.nextRecordingName = url.deletingPathExtension().lastPathComponent
        if index == active { recordNameField.stringValue = t.nextRecordingName }
        recordingChanged()
        return recordingState(tab: index)
    }

    @discardableResult
    func recordPause(tab index: Int) throws -> [String: Any] {
        guard tabs.indices.contains(index) else { throw ControlActionError.notFound("unknown tab \(index + 1)") }
        let recorder = tabs[index].session.audio.recorder
        guard recorder.snapshot().state == .recording else {
            throw ControlActionError.conflict("tab \(index + 1) is not recording")
        }
        guard recorder.pause() else { throw ControlActionError.conflict("could not pause tab \(index + 1)") }
        recordingChanged()
        return recordingState(tab: index)
    }

    @discardableResult
    func recordResume(tab index: Int) throws -> [String: Any] {
        guard tabs.indices.contains(index) else { throw ControlActionError.notFound("unknown tab \(index + 1)") }
        let recorder = tabs[index].session.audio.recorder
        guard recorder.snapshot().state == .paused else {
            throw ControlActionError.conflict("tab \(index + 1) is not paused")
        }
        guard recorder.resume() else { throw ControlActionError.conflict("could not resume tab \(index + 1)") }
        recordingChanged()
        return recordingState(tab: index)
    }

    @discardableResult
    func recordStop(tab index: Int) throws -> [String: Any] {
        guard tabs.indices.contains(index) else { throw ControlActionError.notFound("unknown tab \(index + 1)") }
        guard stopRecordingFor(tabs[index]) else {
            throw ControlActionError.conflict("tab \(index + 1) has no active recording")
        }
        recordingChanged()
        return recordingState(tab: index)
    }

    func stopRecordingFor(_ tab: Tab) -> Bool {
        let stopped = tab.session.audio.recorder.stop()
        if let wasMuted = tab.muteBeforeRecording {
            tab.session.audio.muted = wasMuted
            tab.muteBeforeRecording = nil
        }
        tab.recordingMonitor = false
        return stopped
    }

    @discardableResult
    func recordNext(tab index: Int, name: String?) throws -> [String: Any] {
        guard tabs.indices.contains(index) else { throw ControlActionError.notFound("unknown tab \(index + 1)") }
        let t = tabs[index]
        let current = t.session.audio.recorder.snapshot().name
        let base = current.isEmpty ? t.nextRecordingName : current
        _ = stopRecordingFor(t)
        recordingChanged()
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let next: String
        if let trimmed = trimmed, !trimmed.isEmpty {
            next = trimmed
        } else {
            next = Recorder.nextName(after: base)
        }
        return try recordStart(tab: index, name: next)
    }

    @discardableResult
    func recordRename(tab index: Int, from: String?, to: String) throws -> [String: Any] {
        guard tabs.indices.contains(index) else { throw ControlActionError.notFound("unknown tab \(index + 1)") }
        let t = tabs[index]
        guard let renamed = t.session.audio.recorder.renameFinished(from: from, to: to) else {
            throw ControlActionError.conflict("recording could not be renamed; stop it first and check the source name")
        }
        let stem = renamed.deletingPathExtension().lastPathComponent
        t.nextRecordingName = stem
        if index == active { recordNameField.stringValue = stem }
        recordingChanged()
        return recordingState(tab: index)
    }

    @discardableResult
    func recordMonitor(tab index: Int, on: Bool) throws -> [String: Any] {
        guard tabs.indices.contains(index) else { throw ControlActionError.notFound("unknown tab \(index + 1)") }
        let t = tabs[index]
        let state = t.session.audio.recorder.snapshot().state
        guard state == .recording || state == .paused else {
            throw ControlActionError.conflict("tab \(index + 1) has no active recording")
        }
        t.recordingMonitor = on
        t.session.audio.muted = !on
        refreshRecordUI()
        logLine("recorder: monitor \(on ? "on" : "off") for \(t.name)")
        writeRecordStatus()
        var result = recordingState(tab: index)
        result["monitor"] = on
        return result
    }

    func recordingChanged() {
        refreshTabs()
        refreshRecordUI()
        writeRecordStatus()
    }

    func refreshRecordUI() {
        for t in tabs {
            let state = t.session.audio.recorder.snapshot().state
            if state != .recording && state != .paused, let wasMuted = t.muteBeforeRecording {
                t.session.audio.muted = wasMuted
                t.muteBeforeRecording = nil
                t.recordingMonitor = false
            }
        }
        guard tabs.indices.contains(active) else {
            recordElapsed.stringValue = "00:00"
            recordElapsed.setAccessibilityLabel("Recording elapsed 00:00")
            recBtn.isEnabled = false; pauseRecBtn.isEnabled = false; stopRecBtn.isEnabled = false
            nextRecBtn.isEnabled = false; renameRecBtn.isEnabled = false; monitorRecBtn.isEnabled = false
            return
        }
        let t = tabs[active]
        let snapshot = t.session.audio.recorder.snapshot()
        let activeTake = snapshot.state == .recording || snapshot.state == .paused
        recBtn.isEnabled = !activeTake
        pauseRecBtn.isEnabled = activeTake
        stopRecBtn.isEnabled = activeTake
        nextRecBtn.isEnabled = true
        renameRecBtn.isEnabled = snapshot.state == .stopped
        monitorRecBtn.isEnabled = activeTake
        let pauseWord = snapshot.state == .paused ? "RESUME" : "PAUSE"
        if pauseRecBtn.word != pauseWord {
            pauseRecBtn.word = pauseWord
            root.needsLayout = true
        }
        pauseRecBtn.setAccessibilityLabel(snapshot.state == .paused ? "Resume recording" : "Pause recording")
        monitorRecBtn.setAccessibilityLabel(t.recordingMonitor ? "Monitor on" : "Monitor off")
        let seconds = Int(snapshot.elapsed.rounded(.down))
        let elapsed = String(format: "%02d:%02d", seconds / 60, seconds % 60)
        recordElapsed.stringValue = elapsed
        recordElapsed.setAccessibilityLabel("Recording elapsed \(elapsed)")
    }

    func recordingState(tab index: Int) -> [String: Any] {
        let t = tabs[index]
        let snapshot = t.session.audio.recorder.snapshot()
        return [
            "tab": index + 1,
            "phone": t.name,
            "state": snapshot.state.rawValue,
            "name": snapshot.name,
            "file": snapshot.file?.path ?? "",
            "elapsed_s": snapshot.elapsed,
            "level_rms": snapshot.levelRMS
        ]
    }

    func recordStatusEntries() -> [[String: Any]] {
        tabs.indices.map { recordingState(tab: $0) }
    }

    func writeRecordStatus() {
        lastRecordStatusWrite = Date()
        let entries = recordStatusEntries()
        do {
            let support = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
                .appendingPathComponent("ScreenCopyMantra", isDirectory: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: entries)
            try data.write(to: support.appendingPathComponent("record_status.json"), options: .atomic)
        } catch {
            logLine("recorder: status write failed: \(error)")
        }
    }

    func recordingTabIndex(_ query: [String: String]) -> Int? {
        guard let text = query["tab"] else { return tabs.indices.contains(active) ? active : nil }
        guard let number = Int(text), tabs.indices.contains(number - 1) else { return nil }
        return number - 1
    }

    @objc func permClicked() { MicPermission.clicked(); lastPermCheck = .distantPast }
    func tick() {
        if Date().timeIntervalSince(lastFdLog) >= 60 {
            lastFdLog = Date()
            if let entries = try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd") {
                logLine("open file descriptors: \(entries.count)")
            } else {
                logLine("open file descriptors: unavailable")
            }
        }
        if Date().timeIntervalSince(lastPermCheck) > 2 {
            lastPermCheck = Date()
            permBtn.isHidden = MicLink.allowed() || immersive
            permBtn.frame = NSRect(x: root.bounds.width - 148, y: root.bounds.height - 28, width: 104, height: 20)
        }
        refreshStatus()
        refreshSoundCue()
        paintRotation()
        if immersive && !cursorHidden && Date().timeIntervalSince(lastMouse) > 2 { NSCursor.hide(); cursorHidden = true }
        refreshTabs()
        refreshRecordUI()
        if Date().timeIntervalSince(lastRecordStatusWrite) >= 1 { writeRecordStatus() }
        if Date().timeIntervalSince(lastLog) > 5 {
            lastLog = Date()
            logLine(AudioHub.shared.statsLine())
            for t in tabs { logLine("\(t.title): \(t.session.status) \(t.session.width)x\(t.session.height) frames \(t.session.framesTotal) fps \(t.session.fps) \(t.session.audioState) packets \(t.session.audio.packets) level \(Int(t.session.audio.levelDb)) dB VOL \(macVolPercent(t)) % played \(Int(t.session.audio.playedDb)) dB \(t.session.audio.statsLine()) \(t.session.ndi.statsLine())") }
        }
    }

    func refreshStatus() {
        for t in tabs { t.view.showNote(t.session.status == "LIVE" ? nil : (Discovery.shared.hint(t.phoneId) ?? t.session.status)) }
        guard let t = tabs.indices.contains(active) ? tabs[active] : nil else { status.stringValue = Discovery.shared.firstDone ? "NO PHONE FOUND · PLUG ONE IN OR TURN ON ITS WI-FI DEBUGGING" : "LOOKING FOR PHONES…"; return }
        let s = t.session
        let db = s.audio.levelDb <= -100 ? "silent" : "\(Int(s.audio.levelDb)) dB"
        _ = db; status.stringValue = ""
    }

    func application(_ app: NSApplication, open urls: [URL]) {
        for u in urls where u.scheme == "screencopy" {
            if u.host == "record" {
                let components = URLComponents(url: u, resolvingAgainstBaseURL: false)
                var query: [String: String] = [:]
                for item in components?.queryItems ?? [] where !item.name.isEmpty {
                    if let value = item.value { query[item.name] = value }
                }
                let action = u.path
                logLine("recorder URL: action \(action.isEmpty ? "/" : action) tab \(query["tab"] ?? "active")")
                let index = recordingTabIndex(query)
                guard let index = index else {
                    logLine("recorder URL: invalid tab \(query["tab"] ?? "?")")
                    continue
                }
                do {
                    switch action {
                    case "/start":
                        _ = try recordStart(tab: index, name: query["name"])
                    case "/pause":
                        _ = try recordPause(tab: index)
                    case "/resume":
                        _ = try recordResume(tab: index)
                    case "/stop":
                        _ = try recordStop(tab: index)
                    case "/next":
                        _ = try recordNext(tab: index, name: query["name"])
                    case "/rename":
                        guard let from = query["from"], let to = query["to"] else {
                            throw ControlActionError.badRequest("rename needs from and to")
                        }
                        _ = try recordRename(tab: index, from: from, to: to)
                    default:
                        throw ControlActionError.notFound("unknown recorder action \(action)")
                    }
                } catch {
                    logLine("recorder URL: \(error)")
                }
                continue
            }
            if u.host == "tab", let n = Int(u.lastPathComponent) { panelShown = false; panel.isHidden = true; select(n - 1) }
            if u.host == "volume", let n = Int(u.lastPathComponent), tabs.indices.contains(active) { _ = try? setMacVol(tab: active, percent: n) }
            // test hook: screencopy://testtone/<dBFS>?tab=N&seconds=S - the tab's sound replaced by a 1 kHz tone (see AudioOut.testTone)
            if u.host == "testtone", let db = Double(u.lastPathComponent) {
                var q: [String: String] = [:]
                for it in URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? [] { if let v = it.value { q[it.name] = v } }
                if let i = recordingTabIndex(q) { tabs[i].session.audio.testTone(dbfs: db, seconds: Double(q["seconds"] ?? "10") ?? 10) }
            }
            if u.host == "audiorec", let n = Int(u.lastPathComponent), tabs.indices.contains(active) { tabs[active].session.audio.startRecording(seconds: max(1, min(120, n))) }
            if u.host == "jitter", let n = Int(u.lastPathComponent) { for t in tabs { t.session.audio.setFixedTarget(ms: n) } }
            if u.host == "mute" { muteClicked() }
            if u.host == "audiostop" { AudioHub.shared.simulateStop() }      // test hook: the engine stops as on a device change
            // test hook: screencopy://ndi = one press on the NDI button; screencopy://ndi/on or /off for the active tab
            if u.host == "ndi", tabs.indices.contains(active) {
                let arg = u.lastPathComponent
                if arg == "on" || arg == "off" { _ = applyNdi(tabs[active], on: arg == "on") } else { ndiClicked() }
            }          // test hook: the same as a press on the speaker
            if u.host == "rotate" { toggleRotation() }          // test hook: the same as a press on the button
            // test hook: screencopy://tap/<x>/<y> in phone pixels = one Mac click on the active tab (down, 80 ms, up)
            if u.host == "tap", u.pathComponents.count >= 3, let x = Int(u.pathComponents[1]), let y = Int(u.pathComponents[2]), tabs.indices.contains(active) {
                do { _ = try controlTap(tab: active, x: x, y: y) }
                catch { logLine("tap URL: \(error)") }
            }
            if u.host == "window" { logLine("window number \(window.windowNumber)") }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) {
        let g = DispatchGroup()
        for t in tabs { g.enter(); DispatchQueue.global().async { t.session.restorePhone(); g.leave() } }
        _ = g.wait(timeout: .now() + 7)
        for t in tabs { t.session.stop() }
        writeRecordStatus()
        MicLink.shared.removeAllReverse()
    }
}

