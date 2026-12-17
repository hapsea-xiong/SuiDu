import Foundation

struct Script {
    var rows = [String]()
    var ends = [Int]()
    var letters = [Character]()
    static func clean(_ s: String) -> [Character] {
        s.lowercased().filter { $0.isLetter || $0.isNumber }.map { $0 }
    }
    init(_ text: String, width: Int) {
        var line = ""
        func flush() {
            let part = line.trimmingCharacters(in: .whitespacesAndNewlines)
            line = ""
            guard !part.isEmpty else { return }
            rows.append(part)
            letters += Self.clean(part)
            ends.append(letters.count)
        }
        for ch in text {
            if ch.isNewline { flush(); continue }
            if line.isEmpty && ch.isWhitespace { continue }
            if line.isEmpty && !rows.isEmpty && "，。！？；：、,.!?;:）】》”’…".contains(ch) {
                rows[rows.count-1].append(ch)
                continue
            }
            line.append(ch)
            if line.count >= width || ("。！？；，、,.!?".contains(ch) && line.count >= width/2) { flush() }
        }
        flush()
    }
    func advance(_ heard: String, from pos: Int) -> Int {
        let tail = Self.clean(String(heard.suffix(32))).suffix(10)
        guard tail.count >= 2, pos < letters.count else { return pos }
        for n in stride(from: tail.count, through: 2, by: -1) {
            let start = max(pos - 3,n)
            let limit = min(letters.count,pos + (n < 4 ? 6 : 32))
            guard start <= limit else { continue }
            for end in start...limit where letters[end-n..<end].elementsEqual(tail.suffix(n)) {
                return max(pos,end)
            }
        }
        return pos
    }
    func row(_ pos: Int) -> Int { ends.firstIndex { $0 > pos } ?? max(0,rows.count-1) }
}

struct Panel {
    let space: Double
    let line: Double
    let settings: Bool
    // Top inset and separate 44-point resize target.
    static let trim = 52.0
    func height(_ saved: Double, delta: Double = 0) -> Double {
        let limit = min(space * 0.75, space - (settings ? 360 : 190))
        let lower = line * 2 + Self.trim
        let upper = max(lower, limit)
        let base = saved > 0 ? saved : line * 6 + Self.trim
        return min(upper, max(lower, min(upper,max(lower,base)) + delta))
    }
}

extension Script {
    func position(_ progress:Double) -> Double {
        let i = row(Int(progress))
        guard i < ends.count else { return 0 }
        let first = i == 0 ? 0 : ends[i-1]
        let fraction = (progress-Double(first))/Double(max(1,ends[i]-first))
        return Double(i) + min(1,max(0,fraction))
    }
}

struct Playback {
    var countdown = 0
    var running = false
    var recording = false
    var progress = 0.0
    private(set) var visual = 0.0
    private var velocity = 0.0
    private var last = 0.0
    private var deadline = 0.0

    mutating func begin(record:Bool,now:Double) {
        running = !record
        recording = false
        countdown = record ? 3 : 0
        deadline = now+3
        last = now
    }
    mutating func stop() { self = Playback() }
    mutating func tick(now:Double,rate:Double,script:Script,paused:Bool) -> Bool {
        defer { last = now }
        if countdown > 0 {
            countdown = max(0,Int(ceil(deadline-now)))
            if countdown == 0 {
                recording = true
                running = true
                return true
            }
        } else if running && !paused {
            let dt = max(0,min(0.05,now-last))
            if rate > 0 {
                // Keep screen velocity constant even when adjacent rows differ in length.
                let rows = Double(script.rows.count)
                let step = dt * rate * rows / Double(max(1,script.letters.count))
                setPosition(min(rows,visual+step))
                progress = script.character(at:visual)
            } else {
                followLine(to:script.position(progress),elapsed:dt)
            }
        }
        return false
    }
    mutating func hear(_ text:String,script:Script) {
        if running { progress = max(progress,Double(script.advance(text,from:Int(progress)))) }
    }
}

extension Playback {
    mutating func setPosition(_ value:Double) {
        visual = value
        velocity = 0
    }
}

extension Script {
    func character(at position:Double) -> Double {
        let i = max(0,Int(position))
        guard i < ends.count else { return Double(letters.count) }
        let start = i == 0 ? 0 : ends[i-1]
        return Double(start)+max(0,position-Double(i))*Double(ends[i]-start)
    }
}

extension Playback {
    // Interpolate partial recognition results, including progress within a row.
    mutating func followLine(to target:Double,elapsed:Double) {
        let dt = max(0,min(0.05,elapsed))
        let gap = max(0,target-visual)
        let desired = min(1.5,min(gap*3.8,0.32+gap*0.54))
        velocity += (desired-velocity)*(1-exp(-dt*7))
        visual += min(gap,velocity*dt)
        if gap < 0.001 { visual = target; velocity = 0 }
    }
}

struct RollingCue {
    let position:Double
    let header:Int
    let line:Double
    init(position:Double,count:Int,drag:Double,line:Double) {
        self.line = line
        let last = Double(max(0,count-1))
        self.position = min(Double(count),max(0,position-drag/line))
        header = min(Int(last),max(0,Int(self.position)))
    }
    func offset(_ row:Int) -> Double { (Double(row)+1-position)*line }
}
