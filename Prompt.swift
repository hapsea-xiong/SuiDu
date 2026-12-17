import MediaPlayer
import CoreMotion
import PhotosUI
import AVKit
import SwiftUI
import AVFoundation

@main struct PromptApp: App {
    @AppStorage("draft") var draft = ""
    @State var showing = false
    var body: some Scene {
        WindowGroup {
            VStack(spacing:18) {
                HStack {
                    Text("随读").font(.largeTitle.bold())
                    Spacer()
                    PasteButton(payloadType:String.self) { items in
                        if let text = items.first { draft = text }
                    }.tint(.teal)
                }
                ZStack(alignment:.topLeading) {
                    TextEditor(text:$draft).scrollContentBackground(.hidden)
                    if draft.isEmpty { Text("在这里输入或粘贴口播稿…").foregroundStyle(.secondary).padding(6).allowsHitTesting(false) }
                }.font(.title3).padding(12).background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:20))
                HStack {
                    Text("\(draft.count) 字").monospacedDigit()
                    Spacer()
                    Text("文稿自动保存在本机")
                }.font(.footnote).foregroundStyle(.secondary)
                Button { showing = true } label: {
                    Label("相机预览",systemImage:"video.fill").font(.headline).frame(maxWidth:.infinity).padding(10)
                }.buttonStyle(.borderedProminent).tint(.mint).foregroundColor(.black)
                .disabled(draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.padding(20).preferredColorScheme(.dark)
            .fullScreenCover(isPresented:$showing) { Shoot(text:draft) }
        }
    }
}
final class Lens:UIView {
    override class var layerClass:AnyClass { AVCaptureVideoPreviewLayer.self }
    weak var camera:Camera?
    private var base = 0.0
    private let box = UIView()
    private var hide:DispatchWorkItem?
    func attach(_ cam:Camera) {
        camera = cam
        let preview = layer as! AVCaptureVideoPreviewLayer
        preview.videoGravity = .resizeAspectFill
        preview.session = cam.session
        let tap = UITapGestureRecognizer(target:self,action:#selector(aim(_:)))
        let hold = UILongPressGestureRecognizer(target:self,action:#selector(aim(_:)))
        tap.require(toFail:hold)
        addGestureRecognizer(tap)
        addGestureRecognizer(hold)
        addGestureRecognizer(UIPinchGestureRecognizer(target:self,action:#selector(pinch(_:))))
        let pan = UIPanGestureRecognizer(target:self,action:#selector(bias(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        box.bounds.size = CGSize(width:72,height:72)
        box.layer.borderColor = UIColor.systemYellow.cgColor
        box.layer.borderWidth = 1
        box.isUserInteractionEnabled = false
        box.isHidden = true
        addSubview(box)
    }
    @objc func aim(_ g:UIGestureRecognizer) {
        let lock = g is UILongPressGestureRecognizer
        guard g.state == (lock ? .began : .ended) else { return }
        let p = g.location(in:self)
        let layer = self.layer as! AVCaptureVideoPreviewLayer
        camera?.focus(layer.captureDevicePointConverted(fromLayerPoint:p),lock:lock)
        hide?.cancel()
        box.center = p
        box.isHidden = false
        let item = DispatchWorkItem { [weak self] in self?.box.isHidden = true }
        hide = item
        DispatchQueue.main.asyncAfter(deadline:.now()+1.5,execute:item)
    }
    @objc func pinch(_ g:UIPinchGestureRecognizer) {
        if g.state == .began { base = camera?.zoom ?? 1 }
        camera?.setZoom(base*g.scale)
    }
    @objc func bias(_ g:UIPanGestureRecognizer) {
        if g.state == .began { base = camera?.exposure ?? 0 }
        camera?.setBias(base-g.translation(in:self).y/100)
    }
}
struct Preview:UIViewRepresentable {
    let camera:Camera
    func makeUIView(context:Context)->Lens {
        let v = Lens()
        v.attach(camera)
        return v
    }
    func updateUIView(_ uiView:Lens,context:Context) {}
}
struct Horizon:View {
    @State private var manager = CMMotionManager()
    @State private var angle = 0.0
    var body: some View {
        ZStack {
            Rectangle().fill(.white).frame(width:134,height:1)
            Capsule().fill(abs(angle)<0.025 ? Color.yellow : Color.white)
                .frame(width:78,height:3).rotationEffect(.radians(angle))
        }.shadow(radius:2)
        .onAppear {
            manager.accelerometerUpdateInterval = 0.10
            manager.startAccelerometerUpdates(to:.main) { data,_ in
                if let a = data?.acceleration { angle = atan2(-a.x,-a.y) }
            }
        }.onDisappear { manager.stopAccelerometerUpdates() }
    }
}
struct Thirds:View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            for f in [1.0/3, 2.0/3] {
                let x = size.width*f, y = size.height*f
                path.move(to:CGPoint(x:x,y:0))
                path.addLine(to:CGPoint(x:x,y:size.height))
                path.move(to:CGPoint(x:0,y:y))
                path.addLine(to:CGPoint(x:size.width,y:y))
            }
            context.stroke(path,with:.color(.black.opacity(0.28)),lineWidth:1.3)
            context.stroke(path,with:.color(.white.opacity(0.78)),lineWidth:0.7)
        }
    }
}
struct Shoot:View {
    @AppStorage("showThirds") var gridOn = true
    let text:String
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var phase
    @StateObject var cam = Camera()
    @AppStorage("size") var size = 30.0
    @AppStorage("speed") var speed = 4.0
    @AppStorage("smart") var smart = true
    @State var script = Script("",width:10)
    @State var playback = Playback()
    @State var matched = false
    var count:Int { playback.countdown }
    var recording:Bool { playback.recording }
    var trying:Bool { playback.running && !recording }
    var now:Double { ProcessInfo.processInfo.systemUptime }
    var status:String {
        if cam.busy { return "正在保存…" }
        if !cam.ready { return "准备相机…" }
        if count > 0 { return "即将录像" }
        let mode = recording ? "录像中" : "试读中"
        if !playback.running { return cam.speechOK ? "预览中 · 点试读或录像" : "预览中 · 本机跟读不可用，已选匀速" }
        if Int(playback.progress) >= script.letters.count { return mode + " · 已读完" }
        if !follow { return mode + (cam.speechOK ? " · 每秒 " + String(format:"%.1f",speed) + " 字" : " · 跟读不可用，已转匀速") }
        if cam.heard.isEmpty { return mode + " · 正在听，请照稿读" }
        return mode + (matched ? " · 已跟上" : " · 未匹配，请读黄字")
    }
    @State var showCamera = false
    @AppStorage("levelOn") var levelOn = false
    @State var picked:PhotosPickerItem?
    var canConfigure:Bool { cam.ready && !cam.busy && !recording && count == 0 }
    @State var began = Date()
    @AppStorage("panelHeight") var panelHeight = 0.0
    @AppStorage("panelOpacity") var opacity = 0.64
    @GestureState var resize = 0.0
    @GestureState var drag = 0.0
    let timer = Timer.publish(every:1.0/60,on:.main,in:.common).autoconnect()
    var follow:Bool { smart && cam.speechOK }
    var line:Double { size * 1.42 }
    func seek(_ value:Double) {
        playback.progress = value
        playback.setPosition(script.position(value))
    }
    func layout(_ width:Double) {
        script = Script(text,width:max(4,Int((width-56)/size)))
        seek(playback.progress)
    }
    func stop() {
        if recording { cam.stop() }
        else if trying { cam.rehearse(false) }
        playback.stop()
        matched = false
    }
    func toggle() {
        if recording || count > 0 { stop(); return }
        if trying { stop() }
        playback.begin(record:true,now:now)
    }
    func trial() {
        if trying { stop(); return }
        playback.begin(record:false,now:now)
        cam.rehearse(follow)
    }
    var body:some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                Preview(camera:cam)
                    .overlay { if gridOn { Thirds().allowsHitTesting(false) } }
                    .overlay { if levelOn { Horizon().allowsHitTesting(false) } }
                    .ignoresSafeArea()
                VStack(spacing:4) {
                    reader(Panel(space:geo.size.height,line:line,settings:false))
                    Spacer(minLength:0)
                    if geo.size.height-panelHeightActual(geo.size.height) > 243 {
                        lensBar
                    }
                    HStack(spacing:8) {
                        Text(status).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer()
                        if !recording && count == 0 {
                            Button(action:trial) {
                                Label(trying ? "停止试读" : "试读",systemImage:trying ? "stop.fill" : "play.fill")
                                    .font(.subheadline.bold()).fixedSize().frame(height:42).padding(.horizontal,12)
                                    .background(Color.mint,in:Capsule()).foregroundStyle(.black)
                            }.disabled(!cam.ready || cam.busy)
                        }
                    }.frame(height:44).padding(.leading,14).padding(.trailing,2).background(.black.opacity(0.70),in:Capsule())
                    HStack(spacing:4) {
                        Button { showCamera = true } label: {
                            Image(systemName:"gearshape").frame(width:44,height:44)
                        }.disabled(count > 0 || cam.busy).accessibilityLabel("设置")
                        Spacer()
                        Button {
                            smart.toggle()
                            matched = false
                            if playback.running { cam.rehearse(follow) }
                        } label: {
                            Label(follow ? "智能跟读" : "匀速滚动",systemImage:follow ? "waveform" : "arrow.up")
                        }.disabled(!cam.speechOK)
                        Spacer()
                        Button { cam.flip() } label: { Image(systemName:"camera.rotate").frame(width:44,height:44) }
                        .disabled(recording || count > 0 || !cam.ready || cam.busy)
                    }.padding(.horizontal,12).background(.black.opacity(0.65),in:Capsule())
                    HStack {
                        HStack(spacing:0) {
                            Button { dismiss() } label: { Image(systemName:"chevron.left").frame(width:40,height:50) }
                            PhotosPicker(selection:$picked,matching:.videos,preferredItemEncoding:.current) {
                                Image(systemName:"photo.on.rectangle").frame(width:40,height:50)
                            }.accessibilityLabel("查看相册视频")
                        }
                        .disabled(recording || count > 0 || cam.busy)
                        Spacer()
                        Button(action:toggle) {
                            ZStack {
                                Circle().stroke(.white,lineWidth:4).frame(width:76,height:76)
                                if cam.busy { ProgressView() }
                                else if recording || count > 0 { RoundedRectangle(cornerRadius:7).fill(.red).frame(width:32,height:32) }
                                else { Circle().fill(.red).frame(width:64,height:64).overlay(Text("录像").font(.headline)) }
                            }
                        }.disabled(!cam.ready || cam.busy).accessibilityLabel(recording ? "停止录像" : count > 0 ? "取消倒计时" : "录像")
                        Spacer()
                        Group {
                            if recording { Text(began,style:.timer).monospacedDigit() }
                            else { Color.clear.frame(height:1) }
                        }.frame(width:80)
                    }.shadow(radius:4)
                }.padding(.horizontal,12).padding(.bottom,6)
            }
            .overlay {
                if count > 0 {
                    Text(String(count)).font(.system(size:84,weight:.bold))
                        .frame(width:124,height:124).background(.black.opacity(0.65),in:Circle())
                        .allowsHitTesting(false)
                }
            }
            .onAppear { layout(geo.size.width); UIApplication.shared.isIdleTimerDisabled = true }
            .onChange(of:size) { _ in layout(geo.size.width) }
        }.foregroundColor(.white).tint(.mint)
        .sheet(isPresented:$showCamera) {
            CaptureSettings(cam:cam,grid:$gridOn,level:$levelOn,size:$size,opacity:$opacity,
                            speed:$speed,recording:recording,reset:{ seek(0) })
                .presentationDetents([.medium,.large])
                .presentationDragIndicator(.visible)
                .tint(.mint)
        }
        .allowsHitTesting(picked == nil)
        .accessibilityHidden(picked != nil)
        .overlay {
            if let item = picked {
                Review(selection:item,camera:cam) {
                    picked = nil
                    cam.resumeAfterReview()
                }.onAppear { if trying { stop() } }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)) { _ in cam.refreshInputs() }
        .task { await cam.prepare() }
        .onDisappear { stop(); cam.close(); UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of:phase) { p in if p != .active && (playback.running || count > 0) { stop() } }
        .onChange(of:follow) { _ in
            playback.progress = script.character(at:playback.visual)
            playback.setPosition(playback.visual)
        }
        .onChange(of:cam.failed) { if $0 { playback.stop() } }
        .onChange(of:cam.heard) { heard in
            if playback.running && follow && drag == 0 {
                let before = playback.progress
                playback.hear(heard,script:script)
                matched = playback.progress > before
            }
        }
        .onReceive(timer) { _ in
            guard playback.running || count > 0 else { return }
            if playback.tick(now:now,rate:follow ? 0 : speed,script:script,paused:drag != 0) {
                began = Date()
                cam.start(listen:follow)
            }
        }
        .alert(cam.message,isPresented:Binding(get:{ !cam.message.isEmpty },set:{ if !$0 { cam.message = "" } })) {
            Button("好") { cam.message = "" }
        }
    }
    func panelHeightActual(_ available:Double) -> Double {
        Panel(space:available,line:line,settings:false).height(panelHeight,delta:resize)
    }
    var lensBar:some View {
        HStack(spacing:10) {
            if cam.locked { Image(systemName:"lock.fill").foregroundStyle(.yellow) }
            if !cam.options.selfie && cam.ultraAvailable {
                Button("0.5×") {
                    var o = cam.options
                    o.ultra = true
                    cam.update(o)
                    cam.setZoom(0.5)
                }.disabled(!canConfigure).foregroundStyle(cam.options.ultra ? .yellow : .white)
            }
            Button("1×") {
                if cam.options.ultra {
                    var o = cam.options
                    o.ultra = false
                    cam.update(o)
                    cam.setZoom(1)
                } else { cam.setZoom(1) }
            }.disabled(cam.options.ultra && !canConfigure)
            Button("2×") { cam.setZoom(2) }
            Text(String(format:"%.1f×",cam.zoom)).foregroundStyle(.yellow)
        }.font(.system(size:14,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.72)
            .frame(height:40).padding(.horizontal,12).background(.black.opacity(0.62),in:Capsule())
    }
    func promptLine(_ content:String) -> some View {
        Text(content).font(.system(size:size,weight:.semibold))
            .lineLimit(1).minimumScaleFactor(0.65)
            .multilineTextAlignment(.center)
            .shadow(color:.black.opacity(0.65),radius:2)
            .frame(maxWidth:.infinity,minHeight:line,maxHeight:line,alignment:.center)
    }
    func rollingText(height:Double,visible:Int) -> some View {
        let cue = RollingCue(position:playback.visual,count:script.rows.count,drag:drag,line:line)
        let lower = max(0,cue.header-2)
        let upper = min(script.rows.count,cue.header+visible)
        return ZStack(alignment:.top) {
            ForEach(lower..<upper,id:\.self) { i in
                let y = cue.offset(i)
                let depth = max(0,y/line-1)
                promptLine(script.rows[i])
                    .foregroundStyle(i == cue.header ? Color.yellow : Color.white.opacity(max(0.48,0.96-depth*0.10)))
                    .opacity(min(1,max(0,1+y/line)))
                    .offset(y:y)
            }
        }
        .frame(maxWidth:.infinity)
        .frame(height:height,alignment:.top)
        .clipped()
    }
    func reader(_ panel:Panel) -> some View {
        let height = panel.height(panelHeight,delta:resize)
        let visible = Int(ceil(height / line)) + 2
        return VStack(spacing:0) {
            rollingText(height:height-Panel.trim,visible:visible)
            .contentShape(Rectangle())
            .gesture(DragGesture().updating($drag) { value,state,_ in state = value.translation.height }.onEnded { v in
                let cue = RollingCue(position:playback.visual,count:script.rows.count,drag:v.translation.height,line:line)
                playback.setPosition(cue.position)
                playback.progress = script.character(at:cue.position)
            })
            Capsule().fill(.white.opacity(0.9)).frame(width:56,height:5).shadow(radius:2)
                .frame(maxWidth:.infinity).frame(height:44).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:2,coordinateSpace:.global)
                    .updating($resize) { value,state,_ in state = value.translation.height }
                    .onEnded { value in panelHeight = panel.height(panelHeight,delta:value.translation.height) })
                .accessibilityLabel("提词框高度")
                .accessibilityAdjustableAction { direction in
                    panelHeight = panel.height(panelHeight,delta:direction == .increment ? line : -line)
                }
        }
        .padding(.horizontal,12).padding(.top,8)
        .background(.black.opacity(opacity),in:RoundedRectangle(cornerRadius:16))
    }
}
struct CaptureSettings:View {
    @ObservedObject var cam:Camera
    @Binding var grid:Bool
    @Binding var level:Bool
    @Binding var size:Double
    @Binding var opacity:Double
    @Binding var speed:Double
    let recording:Bool
    let reset:()->Void
    @Environment(\.dismiss) var done
    func change(_ transform:(inout Camera.Options)->Void) {
        var o = cam.options
        transform(&o)
        cam.update(o)
    }
    func select(_ mode:Camera.Mode) {
        change { $0.mode = mode }
    }
    var mode:Camera.Mode { cam.options.mode }
    var body:some View {
        NavigationStack {
            Form {
                Section("构图") {
                    Toggle("九宫格",isOn:$grid)
                    Toggle("水平仪",isOn:$level)
                }
                Section("提词器") {
                    HStack {
                        Text("字号")
                        Slider(value:$size,in:22...42,step:2)
                        Text(String(Int(size))).monospacedDigit()
                    }
                    HStack {
                        Text("背景透明度")
                        Slider(value:Binding(get:{1-opacity},set:{opacity = 1-$0}),in:0...1,step:0.01)
                        Text("\(Int(((1-opacity)*100).rounded()))%").monospacedDigit()
                    }
                    VStack(spacing:4) {
                        HStack {
                            Text("匀速语速")
                            Spacer()
                            Text("\(Int(speed*60)) 字/分").monospacedDigit()
                        }
                        Slider(value:$speed,in:1...12,step:0.25)
                    }
                    Button("回首行") { reset(); done() }
                }
                Section("取景") {
                    HStack {
                        Text("曝光")
                        Slider(value:Binding(get:{cam.exposure},set:cam.setBias),in:-2...2,step:0.1)
                        Button(String(format:"%+.1f",cam.exposure)) { cam.setBias(0) }.buttonStyle(.borderless)
                    }
                    if cam.torchAvailable { Button(cam.torchOn ? "关闭补光灯" : "打开补光灯") { cam.torch() } }
                }.disabled(!cam.ready)
                Section(recording ? "录像 · 停止录制后可修改" : "录像") {
                    Picker("分辨率",selection:Binding(get:{mode.height},set:{ h in
                        let choices = cam.modes.filter { $0.height == h }
                        if let next = choices.min(by:{score($0)<score($1)}) { select(next) }
                    })) {
                        ForEach(Set(cam.modes.map(\.height)).sorted(),id:\.self) { h in
                            Text(h == 2160 ? "4K" : "\(h)p").tag(h)
                        }
                    }.pickerStyle(.segmented)
                    Picker("帧率",selection:Binding(get:{mode.fps},set:{ f in
                        var next = mode
                        next.fps = f
                        select(next)
                    })) {
                        ForEach(cam.modes.filter{$0.height == mode.height && $0.hdr == mode.hdr}.map(\.fps).sorted(),id:\.self) { f in
                            Text("\(f) 帧").tag(f)
                        }
                    }.pickerStyle(.segmented)
                    Toggle("HDR 视频 · HLG",isOn:Binding(get:{mode.hdr},set:{ enabled in
                        var m = mode
                        m.hdr = enabled
                        select(m)
                    })).disabled(!cam.modes.contains { $0.height == mode.height && $0.fps == mode.fps && $0.hdr != mode.hdr })
                    Toggle("标准防抖",isOn:Binding(get:{cam.options.steady && cam.steadyAvailable},set:{ value in change { $0.steady = value } })).disabled(!cam.steadyAvailable)
                    if cam.options.selfie {
                        Toggle("保存镜像自拍",isOn:Binding(get:{cam.options.mirror},set:{ value in change { $0.mirror = value } }))
                    }
                }.disabled(recording).disabled(!cam.ready)
                Section("麦克风") {
                    ForEach(cam.microphones.keys.sorted(),id:\.self) { key in
                        Button { cam.selectMic(key) } label: {
                            HStack {
                                Text(cam.microphones[key] ?? "输入设备")
                                Spacer()
                                if key == cam.selectedMic { Image(systemName:"checkmark") }
                            }
                        }
                    }
                    Text("自动记住上次选择。设备未连接时使用系统可用麦克风。").foregroundStyle(.secondary).font(.footnote)
                }.disabled(recording).disabled(!cam.ready)
                Section {
                    Text("轻点画面测光和对焦，长按锁定，再点一次解锁。上下滑动调曝光，双指缩放。部分前置镜头只支持测光。")
                    Text("4K 和 HDR 更占用存储空间，长时间录制可能发热。每个镜头分别记住曝光和变焦。")
                }.font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle(recording ? "设置 · 录像中" : "设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { done() } }
        }.onAppear { cam.refreshInputs() }
    }
    func score(_ m:Camera.Mode) -> Int { (m.hdr == mode.hdr ? 0 : 100) + abs(m.fps-mode.fps) }
}

enum ReviewError:LocalizedError {
    case unavailable, invalid
    var errorDescription:String? {
        switch self {
        case .unavailable: return "无法从照片取得视频。请确认视频已下载到本机且有足够空间。"
        case .invalid: return "没有可播放的视频轨道，请在「照片」中确认原视频能正常播放。"
        }
    }
}

struct MovieFile {
    static func copy(_ source:URL) throws -> URL {
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try FileManager.default.copyItem(at:source,to:dest)
        return dest
    }
    static func playable(_ url:URL) async throws -> AVURLAsset {
        let asset = AVURLAsset(url:url)
        guard try await asset.load(.isPlayable),
              try await !asset.loadTracks(withMediaType:.video).isEmpty else { throw ReviewError.invalid }
        return asset
    }
}

final class Clip:Transferable,Sendable {
    let url:URL
    init(url:URL) { self.url = url }
    deinit { try? FileManager.default.removeItem(at:url) }
    static var transferRepresentation:some TransferRepresentation {
        FileRepresentation(importedContentType:.movie) { received in
            Clip(url:try MovieFile.copy(received.file))
        }
    }
}

struct NativeMovie:UIViewControllerRepresentable {
    let player:AVPlayer
    func makeUIViewController(context:Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.showsPlaybackControls = true
        vc.allowsPictureInPicturePlayback = false
        vc.videoGravity = .resizeAspect
        return vc
    }
    func updateUIViewController(_ vc:AVPlayerViewController,context:Context) {}
    static func dismantleUIViewController(_ vc:AVPlayerViewController,coordinator:()) {
        vc.player = nil
    }
}

struct VolumeControl:UIViewRepresentable {
    func makeUIView(context:Context)->MPVolumeView { MPVolumeView() }
    func updateUIView(_ view:MPVolumeView,context:Context) {}
}

struct Review:View {
    let selection:PhotosPickerItem
    let camera:Camera
    let close:()->Void
    @State private var clip:Clip?
    @State private var player = AVPlayer()
    @State private var loading = true
    @State private var errorText:String?
    @State private var observer:NSKeyValueObservation?
    @State private var closed = false

    var body:some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing:0) {
                HStack {
                    VolumeControl().frame(width:156,height:32)
                    Spacer()
                    Button("完成") {
                        cleanup()
                        close()
                    }.font(.headline).padding(12)
                }.padding(.horizontal,12)
                ZStack {
                    if let errorText {
                        VStack(spacing:12) {
                            Image(systemName:"exclamationmark.triangle").font(.title)
                            Text("无法播放").font(.headline)
                            Text(errorText).font(.subheadline).multilineTextAlignment(.center)
                        }.padding(24)
                    } else {
                        NativeMovie(player:player)
                        if loading { ProgressView("正在加载视频…").tint(.white) }
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .foregroundStyle(.white)
        .task { await openMovie() }
        .onReceive(NotificationCenter.default.publisher(for:AVPlayerItem.failedToPlayToEndTimeNotification)) { event in
            guard let item = event.object as? AVPlayerItem,item === player.currentItem else { return }
            let error = event.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            errorText = error?.localizedDescription ?? item.error?.localizedDescription ?? "视频播放中断"
        }
        .onDisappear { cleanup() }
    }
    @MainActor func openMovie() async {
        do {
            try Task.checkCancellation()
            guard !closed else { return }
            try await camera.pauseForReview()
            try Task.checkCancellation()
            guard let file = try await selection.loadTransferable(type:Clip.self) else { throw ReviewError.unavailable }
            try Task.checkCancellation()
            let asset = try await MovieFile.playable(file.url)
            try Task.checkCancellation()
            guard !closed else { return }
            clip = file
            let item = AVPlayerItem(asset:asset)
            observer = item.observe(\.status,options:[.initial,.new]) { item,_ in
                DispatchQueue.main.async {
                    guard !closed, player.currentItem === item else { return }
                    if item.status == .readyToPlay { loading = false }
                    if item.status == .failed {
                        errorText = item.error?.localizedDescription ?? "播放器无法读取这段视频"
                    }
                }
            }
            player.replaceCurrentItem(with:item)
            player.play()
        } catch {
            if !Task.isCancelled && !closed { errorText = error.localizedDescription }
        }
    }
    func cleanup() {
        closed = true
        observer?.invalidate()
        observer = nil
        player.pause()
        player.replaceCurrentItem(with:nil)
        clip = nil
    }
}
