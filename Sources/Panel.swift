import SwiftUI
import ServiceManagement

extension Color {
    static let mintInk = Color(red:0.369,green:0.918,blue:0.71)
    static let muted = Color(red:0.68,green:0.73,blue:0.8)
}
extension Metric {
    var ink: Color {
        switch self {
        case .cpu: .mintInk
        case .memory: Color(red:0.74,green:0.63,blue:1)
        case .disk: Color(red:1,green:0.73,blue:0.45)
        case .network: Color(red:0.39,green:0.78,blue:1)
        }
    }
    var icon: String {
        switch self {
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .network: "arrow.up.arrow.down"
        }
    }
    var labels: [String] {
        switch self {
        case .cpu: ["User", "System"]
        case .memory: ["Anon", "Wired", "Compressed"]
        case .disk: ["Read", "Write"]
        case .network: ["Down", "Up"]
        }
    }
    var title: String {
        switch self {
        case .cpu: "CPU usage"
        case .memory: "Memory used"
        case .disk: "Process disk I/O"
        case .network: "Network traffic"
        }
    }
}

struct SoftButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle())
            .background(.white.opacity(configuration.isPressed ? 0.15 : 0), in: RoundedRectangle(cornerRadius:8))

    }
}

struct Trace: View {
    let timeline: Timeline
    let data: [Double?]
    let color: Color
    let maximum: Double
    var selected: Int?
    var small = false
    var layers: [[Double]]? = nil
    static func palette(_ accent: Color) -> [Color] { [accent, Metric.network.ink, Metric.memory.ink] }
    var body: some View {
        Canvas { ctx, size in
            let margin: CGFloat = small ? 1 : 7
            ctx.translateBy(x:margin,y:margin)
            let w = max(0,size.width - 2*margin), h = max(0,size.height - 2*margin)
            if !small {
                for i in [0,2,4] {
                    let y = h * CGFloat(i) / 4
                    var line = Path()
                    line.move(to: .init(x:0,y:y))
                    line.addLine(to: .init(x:w,y:y))
                    ctx.stroke(line, with:.color(.white.opacity(0.10)),lineWidth:0.7)
                }
            }
            if let layers, timeline.barEdges.count == layers.count + 1 {
                let colors = Self.palette(color)
                let peak = small ? nil : data.compactMap { $0 }.max()
                let peakIndex = peak.flatMap { data.firstIndex(of: $0) }
                // Batch by layer and opacity instead of issuing a fill per segment.
                var paths = Array(repeating: Path(), count: colors.count * 2)
                var outline: CGRect?
                var marker: CGRect?
                for (i, parts) in layers.enumerated() {
                    let bar = timeline.bar(at: i, width: Double(w), small: small)
                    let x = CGFloat(bar.x), width = CGFloat(bar.width)
                    let offset = i > (selected ?? data.count) ? colors.count : 0
                    var y = h
                    for (j, value) in parts.enumerated() where value > 0 {
                        let height = min(y, h * CGFloat(value / maximum))
                        y -= height
                        let rect = CGRect(x: x, y: y, width: width, height: height)
                        if small || width < 4 {
                            paths[offset+j].addRect(rect)
                        } else {
                            let radius = min(1.5, height / 2)
                            paths[offset+j].addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius))
                        }
                    }
                    if selected == i {
                        outline = CGRect(x: x-0.5, y: 0, width: width+1, height: h)
                    } else if i == peakIndex {
                        marker = CGRect(x: x+width/2-2, y: y-6, width: 4, height: 4)
                    }
                }
                for (i, path) in paths.enumerated() where !path.isEmpty {
                    let opacity = i >= colors.count ? 0.32 : 0.9
                    ctx.fill(path, with: .color(colors[i % colors.count].opacity(opacity)))
                }
                if let marker { ctx.fill(Path(ellipseIn: marker), with: .color(color)) }
                if let outline {
                    ctx.stroke(Path(roundedRect: outline, cornerRadius: 2), with: .color(.white), lineWidth: 1)
                }
                return
            }
            var line = Path()
            var first: CGPoint?
            var last: CGPoint?
            func drawRun() {
                guard let start = first, let end = last else { return }
                var area = line
                area.addLine(to:.init(x:end.x,y:h))
                area.addLine(to:.init(x:start.x,y:h))
                area.closeSubpath()
                ctx.fill(area, with:.linearGradient(Gradient(colors:[color.opacity(0.23),color.opacity(0.015)]),
                    startPoint:.init(x:0,y:0),endPoint:.init(x:0,y:h)))
                ctx.stroke(line,with:.color(color),style:StrokeStyle(lineWidth:small ? 1.3 : 2,lineCap:.round,lineJoin:.round))
                if start == end { ctx.fill(Path(ellipseIn:CGRect(x:end.x-1.5,y:end.y-1.5,width:3,height:3)),with:.color(color)) }
            }
            var dot: CGPoint?
            let peak = data.compactMap { $0 }.max()
            let peakIndex = data.firstIndex(of: peak)
            var peakPoint: CGPoint?
            for (i,v) in data.enumerated() {
                guard let v else { drawRun(); line = Path(); first = nil; last = nil; continue }
                let point = CGPoint(x: CGFloat(timeline.positions[i]) * w, y: h * CGFloat(1 - min(1, v / maximum)))
                if let previous = last {
                    let mid = (point.x + previous.x)/2
                    line.addCurve(to:point,control1: .init(x:mid,y:previous.y),control2: .init(x:mid,y:point.y))
                } else { first = point; line.move(to:point) }
                last = point
                if i == peakIndex { peakPoint = point }
                if i == (selected ?? data.count-1) { dot = point }
            }
            drawRun()
            if !small, let peak = peakPoint, selected != peakIndex {
                let ring = Path(ellipseIn:CGRect(x:peak.x-3,y:peak.y-3,width:6,height:6))
                ctx.fill(ring,with:.color(Color(white:0.08)))
                ctx.stroke(ring,with:.color(color),lineWidth:1.5)
            }
            if let selected, data.count > 1 {
                let x = CGFloat(timeline.positions[selected]) * w
                ctx.fill(Path(CGRect(x:x,y:0,width:w-x,height:h)),with:.color(Color(red:0.06,green:0.07,blue:0.09).opacity(0.65)))
            }
            if !small, let p = dot {
                if selected != nil { ctx.fill(Path(CGRect(x:p.x,y:0,width:1,height:h)),with:.color(color.opacity(0.65))) }
                for r in [7.0,4.0] {
                    ctx.fill(Path(ellipseIn:CGRect(x:p.x-r,y:p.y-r,width:r*2,height:r*2)),with:.color(color.opacity(r>4 ? 0.22 : 1)))
                }
            }
        }
    }
}

struct Panel: View {
    @ObservedObject var model: Monitor
    var f: Frame? { model.frame }
    var m: Metric { model.metric }
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var shade: Color { model.paused ? Color(red:1,green:0.706,blue:0.33) : .mintInk }
    var body: some View {
        let frames = model.shown
        let timeline = Timeline(frames.map(\.date), bars: model.bars)
        VStack(spacing: 12) {
            header
            HStack(spacing: 8) {
                ForEach(Metric.allCases,id: \.self) { metric in tile(metric, frames: frames, timeline: timeline) }
            }
            chart(frames: frames, timeline: timeline)
            Divider()
            ranking
            Divider()
            footer
        }
        .padding(.horizontal,16).padding(.vertical,16)
        .frame(width:422)
        .font(.system(size:12,weight:.medium))
        .foregroundStyle(.white)
        .buttonStyle(SoftButton())
        .background(Color(red:0.055,green:0.067,blue:0.086).opacity(0.92))
        .background(.ultraThinMaterial)
        .animation(reduceMotion ? nil : .easeInOut(duration:0.2), value:model.paused)
        .onMoveCommand { direction in
            guard direction == .left || direction == .right else { return }
            let all = model.history.frozen ?? model.history.frames
            let current = model.paused ? model.history.index : all.count-1
            let next = current + (direction == .left ? -1 : 1)
            if next >= all.count { model.resume() }
            else { model.inspect(max(all.count-frames.count,next)) }
        }
        .onExitCommand { if model.paused { model.resume() } else { model.close?() } }
        .environment(\.colorScheme,.dark)
        .alert("Lilt",isPresented: Binding(get:{ model.message != nil },set:{ if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: { Text(model.message ?? "") }
    }

    var header: some View {
        HStack(spacing:7) {
            HStack(spacing:2) {
                ForEach(0..<5) { i in
                    Capsule().fill(Color(red:0.3,green:0.99-Double(i)*0.06,blue:0.73+Double(i)*0.065))
                        .frame(width:3.5,height:[7,15,23,14,6][i])
                }
            }.rotationEffect(.degrees(13)).accessibilityHidden(true)
            Text("Lilt").font(.system(size:20,weight:.bold,design:.rounded))
            Spacer()
            if let s = f?.system, s.battery >= 0 {
                HStack(spacing:4) {
                    Image(systemName:s.charging != 0 ? "battery.100.bolt" : "battery.\(min(4,(s.battery+12)/25)*25)")
                    Text("\(s.battery)%")
                }.foregroundStyle(Color.muted).help(s.plugged != 0 ? "Power adapter" : "Battery power")
            }
            Button { model.pinned.toggle() } label: {
                Image(systemName:model.pinned ? "pin.fill" : "pin").frame(width:26,height:26)
                    .foregroundStyle(model.pinned ? Color.mintInk : Color.muted)
            }.help("Keep panel open").accessibilityLabel("Keep panel open")
            Menu {
                Picker("Chart style",selection:$model.bars) {
                    Text("Line").tag(false)
                    Text("Stacked bars").tag(true)
                }
                Picker("Menu bar",selection:$model.menuMetric) {
                    ForEach(Metric.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                }
                Button { model.login() } label: {
                    Label("Launch at login",systemImage: SMAppService.mainApp.status == .enabled ? "checkmark" : "power")
                }
                Divider()
                Button("About Lilt") { NSApp.orderFrontStandardAboutPanel(nil) }
                Button("Quit Lilt") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: { Image(systemName:"ellipsis.circle").font(.system(size:16)).foregroundStyle(Color.muted).frame(width:22,height:26) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Settings and quit").accessibilityLabel("Settings and quit")
        }
    }

    func tile(_ metric: Metric, frames: [Frame], timeline: Timeline) -> some View {
        let values = frames.map { model.value($0,metric) }
        let active = metric == m
        return Button { model.metric = metric } label: {
            VStack(alignment:.leading,spacing:2) {
                HStack(spacing:4) {
                    Image(systemName:metric.icon).foregroundStyle(active ? shade : Color.muted)
                    Text(metric.rawValue).foregroundStyle(active ? .white : Color.muted)
                }.font(.system(size:11,weight:.semibold))
                Text(metric.format(model.value(f,metric))).font(.system(size:21,weight:.semibold,design:.rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.53).frame(height:24).contentTransition(.numericText())
                Trace(timeline:timeline,data:values,color:model.bars ? shade : metric.ink,maximum:metric.percent ? 100 : max(1,values.compactMap{$0}.max() ?? 0)*1.12,small:true,layers:stacks(frames,metric))
                    .frame(height:15)
            }
            .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,8).padding(.vertical,6)
            .background(active ? shade.opacity(0.08) : .white.opacity(0.025),in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).stroke(active ? shade.opacity(0.8) : .white.opacity(0.08)))
        }.accessibilityAddTraits(active ? .isSelected : [])
    }

    func stacks(_ frames: [Frame], _ metric: Metric) -> [[Double]]? {
        model.bars ? frames.map { $0.layers(metric,devices:model.showDevices) } : nil
    }

    var legend: some View {
        let parts = f?.layers(m, devices:model.showDevices) ?? []
        return HStack(spacing:7) {
            ForEach(m.labels.indices,id:\.self) { i in
                HStack(spacing:3) {
                    Circle().fill(Trace.palette(shade)[i]).frame(width:6,height:6)
                    Text(m.labels[i] + " " + m.format(parts.indices.contains(i) ? parts[i] : nil))
                }
            }
        }.monospacedDigit()
    }

    func chart(frames: [Frame], timeline: Timeline) -> some View {
        let values = frames.map { model.value($0,m) }
        let peak = values.compactMap { $0 }.max()
        let selected = model.paused ? frames.firstIndex { $0.date == f?.date } : nil
        let limit = m.percent ? 100 : max(2,(peak ?? 0)*1.1)
        let peakIndex = peak.flatMap { values.firstIndex(of:$0) }
        return VStack(spacing:10) {
            HStack(spacing:6) {
                Text(m == .disk && model.showDevices ? "Device disk I/O" : m.title).font(.system(size:15,weight:.semibold))
                Spacer()
                Button { model.bars.toggle() } label: {
                    Image(systemName:model.bars ? "chart.xyaxis.line" : "chart.bar.fill")
                        .frame(width:26,height:24).foregroundStyle(Color.muted)
                }.help(model.bars ? "Show line chart" : "Show stacked bars")
                 .accessibilityLabel(model.bars ? "Show line chart" : "Show stacked bars")
                Button {
                    if model.paused { model.resume() } else { model.scrub(frames.count-1) }
                } label: {
                    HStack(spacing:5) {
                        if model.paused {
                            Image(systemName:"arrow.uturn.backward")
                            Text("Back to live")
                        } else {
                            Circle().fill(shade).frame(width:6,height:6).shadow(color:shade.opacity(0.5),radius:3)
                            Text("Live")
                        }
                    }.foregroundStyle(shade).padding(.horizontal,7).frame(height:23)
                        .background(shade.opacity(0.09),in:Capsule())
                }.keyboardShortcut(.space,modifiers:[]).help(model.paused ? "Resume live readings" : "Pause here")
                HStack(spacing:0) {
                    ForEach([60,300],id:\.self) { span in
                        Button { model.resume(); model.span = span } label: {
                            Text("\(span/60)m").frame(width:38,height:21)
                                .background(.white.opacity(model.span == span ? 0.17 : 0),in:RoundedRectangle(cornerRadius:5))
                        }.accessibilityAddTraits(model.span == span ? .isSelected : [])
                    }
                }.padding(2).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:7))
            }
            HStack {
                if model.bars { legend } else { Text(detail) }
                Spacer(minLength:4)
                if let peak, let peakIndex {
                    Button { model.scrub(peakIndex) } label: {
                        HStack(spacing:4) {
                            Image(systemName:"mountain.2")
                            Text((selected == peakIndex ? "At peak " : "Peak ") + m.format(peak))
                        }.foregroundStyle(shade).padding(.horizontal,3)
                    }.help("Jump to the highest reading")
                }
            }.font(.system(size:11)).foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.75)
            GeometryReader { geo in
                Trace(timeline:timeline,data:values,color:shade,maximum:limit,selected:selected,layers:stacks(frames,m))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:0).onChanged { action in
                        let pick = timeline.selection(x:action.location.x-7,width:geo.size.width-14,peak:peakIndex)
                        if pick != selected {
                            if pick == peakIndex && !reduceMotion {
                                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime:.now)
                            }
                            model.scrub(pick)
                        }
                    }.onEnded { action in
                        if action.location.x > geo.size.width + 8 { model.resume() }
                    })
                    .help("Drag across the chart to inspect earlier activity")
                    .accessibilityLabel("Inspect history")
                    .accessibilityValue(m.format(model.value(f,m)))
                    .accessibilityAdjustableAction { dir in
                        model.scrub(min(frames.count-1,max(0,(selected ?? frames.count-1)+(dir == .increment ? 1 : -1))))
                    }
                if peak == nil {
                    Text(frames.count < 2 ? "Sampling…" : "Reading unavailable").foregroundStyle(Color.muted)
                        .frame(maxWidth:.infinity,maxHeight:.infinity).allowsHitTesting(false)
                }
                VStack(alignment:.trailing,spacing:0) {
                    Text(m.format(limit))
                    Spacer()
                    Text(m.format(limit/2))
                    Spacer()
                    Text(m.format(0))
                }.font(.system(size:10,design:.rounded)).monospacedDigit().foregroundStyle(Color.muted)
                    .frame(width:m.percent ? 34 : 69,height:geo.size.height-4,alignment:.trailing)
                    .offset(x:geo.size.width,y:2).allowsHitTesting(false)
            }.frame(height:112).padding(.trailing,m.percent ? 34 : 69)
            HStack {
                Text(clock(frames.first))
                Spacer()
                if model.paused { Text(clock(f)).foregroundStyle(shade).fontWeight(.bold) }
                else { Text("Drag to inspect") }
                Spacer()
                Text(model.paused ? clock(frames.last) : "Now")
            }.font(.system(size:11)).monospacedDigit().foregroundStyle(Color.muted)
        }
    }

    func clock(_ frame: Frame?) -> String {
        frame?.date.formatted(.dateTime.hour().minute().second()) ?? ""
    }
    var detail: String {
        guard let f else { return "" }
        let s = f.system
        switch m {
        case .cpu:
            let t: String
            switch f.thermal {
            case .nominal: t = "Normal"
            case .fair: t = "Warm"
            case .serious: t = "Serious"
            case .critical: t = "Critical"
            @unknown default: t = "Unknown"
            }
            return "\(ProcessInfo.processInfo.processorCount) cores  ·  Thermal state  \(t)"
        case .memory:
            guard s.total > 0 else { return "Memory unavailable" }
            let swap = s.swap == .max ? "" : "  ·  Swap " + bytes(Double(s.swap),binary:true)
            return bytes(Double(s.used),binary:true) + " of " + bytes(Double(s.total),binary:true) + swap
        default:
            guard let (a,b) = (m == .disk && model.showDevices ? f.devicePair : f.pairs[m]) else { return "" }
            return (m == .disk ? "Read " : "↓ ") + m.format(a) + (m == .disk ? "   Write " : "   ↑ ") + m.format(b)
        }
    }

    var hardware: Bool {
        (m == .disk && model.showDevices) || (m == .network && model.showInterfaces)
    }

    var rankedRows: [Row] {
        if m == .disk && hardware { return f?.devices ?? [] }
        if m == .network && !hardware { return f?.networkTasks ?? [] }
        return f?.leaders[m] ?? []
    }

    var scopeControl: some View {
        HStack(spacing:0) {
            ForEach([false,true],id:\.self) { physical in
                Button {
                    if m == .disk { model.showDevices = physical }
                    else { model.showInterfaces = physical }
                } label: {
                    Text(physical ? (m == .network ? "Interfaces" : "Devices") : "Processes")
                        .foregroundStyle(hardware == physical ? shade : Color.muted)
                        .frame(width:75,height:22)
                        .background(shade.opacity(hardware == physical ? 0.12 : 0),in:RoundedRectangle(cornerRadius:5))
                }.accessibilityAddTraits(hardware == physical ? .isSelected : [])
            }
        }.padding(2).background(.white.opacity(0.05),in:RoundedRectangle(cornerRadius:7))
    }

    var emptyMessage: String {
        if m == .network && !hardware {
            return f?.taskTraffic == nil ? "No process rates for this sample. Try Interfaces." : "No measured process traffic"
        }
        return m == .disk && model.value(f,m) == 0 ? "No measured disk activity" : "No readings for this interval"
    }

    var ranking: some View {
        let rows = rankedRows
        return VStack(spacing:7) {
            HStack {
                if m.percent {
                    Text("Top processes").foregroundStyle(.white).font(.system(size:15,weight:.semibold))
                        .help("Bars show share of this Mac’s capacity")
                } else { scopeControl }
                Spacer()
                if m.percent {
                    Text("CPU cores").frame(width:77,alignment:.trailing).foregroundStyle(m == .cpu ? shade : Color.muted)
                    Text("Memory").frame(width:80,alignment:.trailing).foregroundStyle(m == .memory ? shade : Color.muted)
                } else {
                    Text(m == .disk ? "Read" : "Down").frame(width:94,alignment:.trailing)
                    Text(m == .disk ? "Write" : "Up").frame(width:94,alignment:.trailing)
                }
            }.foregroundStyle(Color.muted).font(.system(size:11,weight:.semibold))
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(rows,id:\.key) { row in
                        HoverRow { hovered in
                            rowView(row, hovered: hovered)
                        }
                    }
                }
                .animation(model.paused && !reduceMotion ? .spring(response:0.35,dampingFraction:0.8) : nil,value:rows.map(\.key))
            }.frame(height:170).id(m.rawValue + String(hardware)).overlay {
                if rows.isEmpty {
                    Text(emptyMessage)
                        .foregroundStyle(Color.muted)
                }
            }
        }
    }

    func rowView(_ row: Row, hovered: Bool) -> some View {
        let capacity: Double
        switch m {
        case .cpu: capacity = Double(ProcessInfo.processInfo.processorCount)*100
        case .memory: capacity = Double(f?.system.total ?? 0)
        case .network where !hardware: capacity = f?.taskTraffic ?? 0
        default: capacity = model.value(f,m) ?? 0
        }
        let ratio = min(1,(row.score(m) ?? 0)/max(1,capacity))
        return HStack(spacing:5) {
            HStack(spacing:6) {
                Group {
                    if let id = row.id, let image = model.icon(id, name:row.name) {
                        Image(nsImage:image).resizable()
                    } else {
                        Image(systemName: hardware ? m.icon : "gearshape.fill")
                            .foregroundStyle(Color.muted)
                    }
                }.frame(width:20,height:20).accessibilityHidden(true)
                Text(row.name).lineLimit(1).truncationMode(.middle)
                if let pid = row.id?.pid, hovered {
                    Text(String(pid)).font(.system(size:11)).foregroundStyle(Color.muted)
                }
            }.padding(.leading,4).frame(maxWidth:.infinity,alignment:.leading)
            Group {
                if m.percent {
                    Text(cores(row.cpu)).frame(width:77,alignment:.trailing).foregroundStyle(m == .cpu ? shade : Color.muted)
                    Text(bytes(row.memory,binary:true)).frame(width:80,alignment:.trailing).foregroundStyle(m == .memory ? shade : Color.muted)
                } else {
                    Text(m.format(row.rates?.0)).frame(width:94,alignment:.trailing)
                    Text(m.format(row.rates?.1)).frame(width:94,alignment:.trailing)
                }
            }.font(.system(size:13,weight:.medium,design:.rounded)).monospacedDigit().contentTransition(.numericText())
        }.font(.system(size:13,weight:.medium)).frame(height:30)
        .background {
            GeometryReader { g in
                RoundedRectangle(cornerRadius:6).fill(shade.opacity(0.14)).frame(width:g.size.width*ratio)
            }
        }
        .frame(height:34).contentShape(Rectangle())
        .help(row.name)
        .contextMenu {
            if let pid = row.id?.pid {
                Button("Copy PID \(pid)") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(String(pid),forType:.string)
                }
            }
            Button("Copy name") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(row.name,forType:.string)
            }
        }
    }

    var coverage: String {
        if m == .network {
            if hardware { return "Wi-Fi and Ethernet" }
            if let rate = f?.taskTraffic { return m.format(rate) + " attributed" }
            return "Process rates unavailable"
        }
        return hardware ? "Block devices" : f?.coverage ?? ""
    }

    var footer: some View {
        HStack {
            if let s = f?.system, s.diskSize > 0 {
                Label(bytes(Double(s.freeDisk)) + " free",systemImage:"internaldrive")
                    .help(bytes(Double(s.diskSize)) + " on startup volume")
            }
            Text("·")
            Text(coverage).help(m == .network ? "Network chart totals come from interfaces. Some traffic cannot be attributed to visible processes." : coverage)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength:3)
            Button { model.activityMonitor() } label: {
                HStack(spacing:4) {
                    Text("Activity Monitor")
                    Image(systemName:"arrow.up.right").font(.system(size:10,weight:.bold))
                }.padding(4)
            }
        }.foregroundStyle(Color.muted).font(.system(size:11))
    }
}

// Isolate hover updates so moving across the list never rebuilds the charts.
private struct HoverRow<Content: View>: View {
    let content: (Bool) -> Content
    private var hovered = State(initialValue: false)

    init(@ViewBuilder content: @escaping (Bool) -> Content) {
        self.content = content
    }

    var body: some View {
        content(hovered.wrappedValue)
            .contentShape(Rectangle())
            .onHover { hovered.wrappedValue = $0 }
    }
}
