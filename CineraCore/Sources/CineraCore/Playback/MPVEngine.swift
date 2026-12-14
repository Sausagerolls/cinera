import Foundation
import QuartzCore
import Metal
import ImageIO
import Libmpv
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// CAMetalLayer with the MoltenVK workarounds mpv needs.
public final class MPVMetalLayer: CAMetalLayer {
    /// MoltenVK sometimes sets a 1×1 drawable to force presentation; ignore it
    /// to avoid flicker.
    public override var drawableSize: CGSize {
        get { super.drawableSize }
        set { if Int(newValue.width) > 1 && Int(newValue.height) > 1 { super.drawableSize = newValue } }
    }

    #if os(macOS)
    /// EDR must be switched on from the main thread. MoltenVK sets it from
    /// mpv's video thread while mpv's core is locked, so waiting for the main
    /// thread here deadlocks whenever the main thread is itself waiting on
    /// mpv (a property read, a resize). Hop over without waiting.
    public override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread { super.wantsExtendedDynamicRangeContent = newValue }
            else { DispatchQueue.main.async { super.wantsExtendedDynamicRangeContent = newValue } }
        }
    }
    #endif

    /// Call from the hosting view's layout.
    public func fit(to bounds: CGRect, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = bounds
        contentsScale = scale
        drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        CATransaction.commit()
    }
}

/// libmpv wrapper. Plays nearly any container and codec directly, renders
/// embedded subtitles (including styled ASS), hardware-decodes with
/// VideoToolbox and passes HDR through on EDR displays.
public final class MPVEngine: @unchecked Sendable {
    public enum Event: Sendable {
        case time(Double)
        case duration(Double)
        case paused(Bool)
        case buffering(Bool)
        case ended
        case failed(String)
        case loaded
    }

    public let layer = MPVMetalLayer()
    private var mpv: OpaquePointer?
    private let queue = DispatchQueue(label: "cinera.mpv", qos: .userInitiated)
    /// Delivered on the main actor.
    var onEvent: (@MainActor (Event) -> Void)?

    public init(hdr: Bool) {
        layer.framebufferOnly = true
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        if hdr { layer.wantsExtendedDynamicRangeContent = true }

        mpv = mpv_create()
        guard let mpv else { return }
        var wid = layer
        mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &wid)
        // No user config, no Lua scripts. Cinera draws its own controls, and
        // mpv's built-in scripts (stats, console, OSC…) run on LuaJIT, whose
        // generated code the hardened runtime kills the app for on macOS.
        set("config", "no")
        set("load-scripts", "no")
        set("osc", "no")
        set("load-stats-overlay", "no")
        set("load-console", "no")
        set("load-auto-profiles", "no")
        set("load-select", "no")
        set("load-positioning", "no")
        set("load-commands", "no")
        set("load-context-menu", "no")
        set("input-default-bindings", "no")
        set("input-vo-keyboard", "no")
        set("vo", "gpu-next")
        set("gpu-api", "vulkan")
        set("gpu-context", "moltenvk")
        set("hwdec", "videotoolbox")
        set("ytdl", "no")
        set("keep-open", "yes")            // stay on the last frame; we handle "ended"
        set("cache", "yes")
        set("demuxer-max-bytes", "150MiB")
        set("demuxer-readahead-secs", "20")
        set("sub-ass-override", "no")       // keep styled subtitles as authored
        set("audio-channels", "auto-safe")
        #if os(macOS)
        // AVFoundation output follows the system device by itself. The
        // CoreAudio output's device-change listener can fire after mpv has
        // freed it (crash in hotplug_cb when headphones connect or disconnect).
        set("ao", "avfoundation,coreaudio")
        #if DEBUG
        if let ao = UserDefaults.standard.string(forKey: "shotAO") { set("ao", ao) }
        #endif
        #endif
        set("target-colorspace-hint", hdr ? "yes" : "no")
        if !hdr { set("tone-mapping", "auto") }
        #if DEBUG
        mpv_request_log_messages(mpv, "warn")
        #endif
        guard mpv_initialize(mpv) >= 0 else {
            mpv_terminate_destroy(mpv)
            self.mpv = nil
            return
        }
        mpv_observe_property(mpv, 1, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(mpv, 2, "duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(mpv, 3, "pause", MPV_FORMAT_FLAG)
        mpv_observe_property(mpv, 4, "paused-for-cache", MPV_FORMAT_FLAG)
        mpv_observe_property(mpv, 5, "eof-reached", MPV_FORMAT_FLAG)
        mpv_set_wakeup_callback(mpv, { ctx in
            guard let ctx else { return }
            Unmanaged<MPVEngine>.fromOpaque(ctx).takeUnretainedValue().drain()
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    public var isReady: Bool { mpv != nil }

    deinit { destroy() }

    /// Shuts mpv down. Safe to call more than once.
    public func destroy() {
        guard let handle = mpv else { return }
        mpv_set_wakeup_callback(handle, nil, nil)
        mpv = nil
        queue.sync { mpv_terminate_destroy(handle) }
    }

    // MARK: Commands

    public func load(_ url: URL, start: TimeInterval, headers: [String: String] = [:]) {
        if !headers.isEmpty {
            set("http-header-fields", headers.map { "\($0.key): \($0.value.replacingOccurrences(of: ",", with: "\\,"))" }.joined(separator: ","))
        }
        var opts: [String] = []
        if start > 1 { opts.append("start=\(start)") }
        command(["loadfile", url.isFileURL ? url.path : url.absoluteString, "replace", "-1", opts.joined(separator: ",")])
    }

    public func play() { setFlag("pause", false) }
    public func pause() { setFlag("pause", true) }
    public func seek(to t: TimeInterval) { command(["seek", String(t), "absolute+exact"]) }
    public func setRate(_ r: Float) { setDouble("speed", Double(r)) }
    public func setVolume(_ v: Float) { setDouble("volume", Double(v * 100)) }
    public func setMuted(_ m: Bool) { setFlag("mute", m) }

    /// mpv track ids count from 1 within each type, in container order.
    public func selectAudio(_ id: Int) { set("aid", String(id)) }
    public func selectSubtitle(_ id: Int?) { set("sid", id.map(String.init) ?? "no") }
    public func addSubtitle(_ url: URL, title: String) {
        command(["sub-add", url.isFileURL ? url.path : url.absoluteString, "select", title])
    }
    public func setSubtitleScale(_ s: Double) { setDouble("sub-scale", s) }
    public func setSubtitleDelay(_ s: Double) { setDouble("sub-delay", s) }
    public func setAudioDelay(_ s: Double) { setDouble("audio-delay", s) }

    #if DEBUG
    /// Test hook: saves what mpv draws (after scaling and debanding).
    public func debugScreenshot(to path: String) {
        guard let mpv else { return }
        // screenshot-raw: mpv returns the pixels (bgr0) of what it draws.
        let words = ["screenshot-raw", "window"]
        var args: [UnsafePointer<CChar>?] = words.map { UnsafePointer(strdup($0)) } + [nil]
        defer { for p in args where p != nil { free(UnsafeMutablePointer(mutating: p)) } }
        var result = mpv_node()
        guard mpv_command_ret(mpv, &args, &result) >= 0 else { DebugLog.write("[SelfTest] screenshot-raw failed"); return }
        defer { mpv_free_node_contents(&result) }
        guard result.format == MPV_FORMAT_NODE_MAP, let list = result.u.list?.pointee else { return }
        var w = 0, h = 0, stride = 0
        var bytes: Data?
        for i in 0..<Int(list.num) {
            let key = String(cString: list.keys[i]!)
            let v = list.values[i]
            switch key {
            case "w": w = Int(v.u.int64)
            case "h": h = Int(v.u.int64)
            case "stride": stride = Int(v.u.int64)
            case "data": if let ba = v.u.ba?.pointee { bytes = Data(bytes: ba.data, count: ba.size) }
            default: break
            }
        }
        guard let bytes, w > 0, h > 0,
              let provider = CGDataProvider(data: bytes as CFData),
              let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
    }
    #endif

    /// After the view or display changes size: makes mpv redraw at the new
    /// drawable size now, even while paused (it otherwise keeps drawing at
    /// the old size until the next frame, pinned to the top-left).
    public func redrawForResize() {
        // Async commands: this runs on the main thread during window resizes,
        // and a blocking property call there can stall behind mpv's core.
        command(["add", "video-zoom", "0.000001"])
        command(["add", "video-zoom", "-0.000001"])
    }

    /// Sets any mpv property from a string (runtime-changeable options).
    public func setProperty(_ name: String, _ value: String) {
        guard let mpv else { return }
        mpv_set_property_string(mpv, name, value)
    }

    /// Reads a property as text (nil when unavailable). Thread-safe.
    public func string(_ name: String) -> String? {
        guard let mpv, let c = mpv_get_property_string(mpv, name) else { return nil }
        defer { mpv_free(c) }
        return String(cString: c)
    }

    public func double(_ name: String) -> Double? {
        guard let mpv else { return nil }
        var v = 0.0
        return mpv_get_property(mpv, name, MPV_FORMAT_DOUBLE, &v) >= 0 ? v : nil
    }

    // MARK: Plumbing

    private func set(_ name: String, _ value: String) {
        guard let mpv else { return }
        mpv_set_option_string(mpv, name, value)
    }

    private func setFlag(_ name: String, _ flag: Bool) {
        guard let mpv else { return }
        var v: Int32 = flag ? 1 : 0
        mpv_set_property(mpv, name, MPV_FORMAT_FLAG, &v)
    }

    private func setDouble(_ name: String, _ value: Double) {
        guard let mpv else { return }
        var v = value
        mpv_set_property(mpv, name, MPV_FORMAT_DOUBLE, &v)
    }

    private func command(_ args: [String]) {
        guard let mpv else { return }
        var cargs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) } + [nil]
        defer { for p in cargs where p != nil { free(UnsafeMutablePointer(mutating: p)) } }
        mpv_command_async(mpv, 0, &cargs)
    }

    private func emit(_ e: Event) {
        let handler = onEvent
        DispatchQueue.main.async { MainActor.assumeIsolated { handler?(e) } }
    }

    private func drain() {
        queue.async { [weak self] in
            guard let self else { return }
            while let mpv = self.mpv, let event = mpv_wait_event(mpv, 0) {
                let id = event.pointee.event_id
                if id == MPV_EVENT_NONE { break }
                switch id {
                case MPV_EVENT_PROPERTY_CHANGE:
                    guard let prop = UnsafePointer<mpv_event_property>(OpaquePointer(event.pointee.data))?.pointee,
                          let data = prop.data else { continue }
                    let name = String(cString: prop.name)
                    switch (name, prop.format) {
                    case ("time-pos", MPV_FORMAT_DOUBLE): self.emit(.time(data.load(as: Double.self)))
                    case ("duration", MPV_FORMAT_DOUBLE): self.emit(.duration(data.load(as: Double.self)))
                    case ("pause", MPV_FORMAT_FLAG): self.emit(.paused(data.load(as: Int32.self) != 0))
                    case ("paused-for-cache", MPV_FORMAT_FLAG): self.emit(.buffering(data.load(as: Int32.self) != 0))
                    case ("eof-reached", MPV_FORMAT_FLAG): if data.load(as: Int32.self) != 0 { self.emit(.ended) }
                    default: break
                    }
                case MPV_EVENT_FILE_LOADED:
                    self.emit(.loaded)
                case MPV_EVENT_END_FILE:
                    if let end = UnsafePointer<mpv_event_end_file>(OpaquePointer(event.pointee.data))?.pointee,
                       end.reason == MPV_END_FILE_REASON_ERROR {
                        self.emit(.failed(String(cString: mpv_error_string(end.error))))
                    }
                case MPV_EVENT_LOG_MESSAGE:
                    #if DEBUG
                    if let m = UnsafePointer<mpv_event_log_message>(OpaquePointer(event.pointee.data))?.pointee {
                        let line = "[mpv] \(String(cString: m.prefix)): \(String(cString: m.text))"
                        print(line, terminator: "")
                        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        DispatchQueue.main.async { DebugLog.write(text) }
                    }
                    #endif
                case MPV_EVENT_SHUTDOWN:
                    return
                default:
                    break
                }
            }
        }
    }
}
