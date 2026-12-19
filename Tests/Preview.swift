import SwiftUI

@main @MainActor struct Preview {
    static func main() throws {
        _ = NSApplication.shared
        let model = Monitor()
        let series = [19,24,21,14,16,19,29,22,21,19,24,68,88,64,41,43,26,23,28,17,13,14,18,21,37,32,30,46,43,36,38]
        var sys = SystemStats()
        sys.total = 16 << 30
        sys.used = 12 << 30
        sys.wired = 3 << 30
        sys.compressed = 2 << 30
        sys.freeDisk = 120_000_000_000
        sys.diskSize = 500_000_000_000
        sys.battery = 82
        for (i,n) in series.enumerated() {
            var sample = Reading(time:Double(i*2),system:sys)
            sample.visible = 640
            for j in 0..<420 { sample.tasks[Identity(pid:Int32(j),birth:0)] = TaskReading(name:"sample",cpu:0,memory:0,disk:Counts(first:0,second:0)) }
            sample.thermal = .nominal
            var frame = Frame(sample,after:nil,date:Date(timeIntervalSince1970:1766412000+Double(i*2)))
            frame.values[.cpu] = Double(n)
            frame.kernelShare = Double(n) * (0.18 + Double(i%4)*0.06)
            frame.values[.network] = Double((i+6)*n*210)
            frame.values[.disk] = Double(n*n*1300)
            for metric in [Metric.disk, .network] {
                let total = frame.values[metric] ?? 0
                let fraction = Double(2 + (i%6)) / 10
                frame.pairs[metric] = (total * fraction,total * (1 - fraction))
            }
            frame.leaders[.cpu] = ["Xcode","Safari","Finder","Music","WindowServer"].enumerated().map { j,name in
                Row(name:name,id:Identity(pid:Int32(4231+j),birth:0),cpu:Double(n)*[3.8,1.2,0.43,0.15,0.1][j],memory:Double([1820,763,120,312,240][j])*1048576,rates:nil)
            }
            model.history.append(frame)
        }
        let dir = Bundle.main.bundleURL.deletingLastPathComponent()
        for name in ["Live","Rewind","Bars"] {
            model.bars = name == "Bars"
            if name == "Rewind" { model.scrub(12) }
            let view = NSHostingView(rootView: Panel(model:model))
            view.setFrameSize(view.fittingSize)
            view.layoutSubtreeIfNeeded()
            let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(name+".png"))
        }
    }
}
