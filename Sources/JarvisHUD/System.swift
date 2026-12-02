import AppKit
import Carbon
import Darwin
import UserNotifications

/// Télémétrie du Mac (processeur, mémoire) et état des services locaux.
@MainActor
final class Telemetry: ObservableObject {
    @Published var cpu: Double = 0
    @Published var cpuHistory: [Double] = Array(repeating: 0, count: 48)
    @Published var memUsedGB: Double = 0
    @Published var memTotalGB: Double = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    @Published var mlxOnline = false
    @Published var apiOnline = false

    private var previous: (busy: UInt64, total: UInt64)?
    private var timers: [Timer] = []

    func start() {
        sample()
        Task { await checkServices() }
        timers.append(Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        })
        timers.append(Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { Task { await self?.checkServices() } }
        })
    }

    func checkServices() async {
        async let mlx = JarvisAPI.isUp(Config.mlx.appendingPathComponent("v1/models"))
        async let api = JarvisAPI.isUp(Config.api.appendingPathComponent("health"))
        mlxOnline = await mlx
        apiOnline = await api
        voiceName = await Telemetry.currentVoice()
    }

    @Published var voiceName = "Piper · Tom"

    /// Voix réellement utilisée, lue sur le serveur de voix (Piper si absent).
    nonisolated static func currentVoice() async -> String {
        var req = URLRequest(url: Config.voiceServer.appendingPathComponent("health"))
        req.timeoutInterval = 2
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return "Piper · Tom"
        }
        if obj["engine"] == "voxtral" { return "Voxtral · FR" }
        if obj["engine"] == "voxcpm" { return "VoxCPM2 · FR" }
        return "Piper · " + (obj["voice"]?.components(separatedBy: "-").dropFirst().first?.capitalized ?? "")
    }

    private func sample() {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        if ok == KERN_SUCCESS {
            let t = info.cpu_ticks
            let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3)
            let total = busy + UInt64(t.2)
            if let p = previous, total > p.total {
                cpu = Double(busy - p.busy) / Double(total - p.total)
                cpuHistory.removeFirst()
                cpuHistory.append(cpu)
            }
            previous = (busy, total)
        }

        var vm = vm_statistics64()
        var vmCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let vmOk = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vmCount)
            }
        }
        if vmOk == KERN_SUCCESS {
            let page = Double(vm_kernel_page_size)
            let used = (Double(vm.active_count) + Double(vm.wire_count) + Double(vm.compressor_page_count)) * page
            memUsedGB = used / 1_073_741_824
        }
    }
}

/// Notifications macOS. Vorssaint les reprend dans la notch (Dynamic Island).
/// Un seul identifiant : chaque nouvel état remplace le précédent.
enum Notifier {
    private static let id = "jarvis-status"

    static func setup() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    static func status(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = "jarvis"
        content.interruptionLevel = .passive
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    static func clear() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }
}

/// Raccourci clavier global (API Carbon : ne demande pas l'accès « Accessibilité »).
final class HotKey {
    private static var action: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        HotKey.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            HotKey.action?()
            return noErr
        }, 1, &spec, nil, &handler)
        let id = EventHotKeyID(signature: OSType(0x4A52_5653), id: 1)
        RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }
}
