import Foundation
import Darwin

/// La cola serializa el timer y los cortes de fase. Solo LlamaEngine usa los relojes.
/// El llamador recoge el resultado después de que generate haya retornado o lanzado.
final class GenerationProbe: @unchecked Sendable {
    private let queue = DispatchQueue(label: "vesper.probe", qos: .utility)
    private let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
    private var metrics: GenerationMetrics?
    private var start: UInt64 = 0
    private var prefill: UInt64 = 0
    private var decode: UInt64 = 0
    private var active = false
    let memory: Bool
    let search: Bool

    init(memory: Bool, search: Bool) {
        self.memory = memory
        self.search = search
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.queue.sync { if self.active { self.sample(during: true) } }
        }
        timer.schedule(deadline: .now() + .milliseconds(500), repeating: .milliseconds(500),
                       leeway: .milliseconds(50))
        timer.resume()
    }

    deinit { timer.cancel() }

    private static func footprint() -> UInt64? {
        var info = task_vm_info_data_t()
        let capacity = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS, Int(count) == capacity else { return nil }
        return UInt64(info.phys_footprint)
    }

    private func sample(during: Bool, initial: Bool = false) {
        let available = DeviceInfo.availableMemory()
        let raw = ProcessInfo.processInfo.thermalState.rawValue
        let thermal: Int? = (0...3).contains(raw) ? raw : nil
        metrics?.observe(available: available, thermal: thermal, footprint: Self.footprint(), during: during)
        if initial {
            metrics?.beforeBytes = available
            metrics?.thermalStart = thermal
        } else if !during {
            metrics?.afterBytes = available
            metrics?.thermalEnd = thermal
        }
    }

    func begin(_ row: GenerationMetrics, started: UInt64) {
        start = started
        queue.sync {
            metrics = row
            sample(during: false, initial: true)
            active = true
        }
    }

    func fitted(dropped: Int) { queue.sync { metrics?.droppedMessages = dropped } }

    func beginPrefill() { prefill = DispatchTime.now().uptimeNanoseconds }

    func note(precision: KVPrecision, settled: Bool) {
        queue.sync {
            metrics?.kvPrecision = precision == .full ? "f16" : "q8_0"
            metrics?.settledBefore = settled
        }
    }

    func didPrefill(tokens: Int, reused: Int, restored: Bool = false) {
        let elapsed = DispatchTime.now().uptimeNanoseconds - prefill
        queue.sync {
            metrics?.prefilled(tokens: tokens, reused: reused, milliseconds: Double(elapsed) / 1e6)
            metrics?.checkpointRestored = restored
            sample(during: true)
        }
        decode = DispatchTime.now().uptimeNanoseconds
    }

    func firstToken() {
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        queue.sync { metrics?.firstTokenMs = Double(elapsed) / 1e6 }
    }

    func drafted(kind: DraftKind, proposed: Int, accepted: Int, rounds: Int) {
        queue.sync {
            metrics?.draftKind = kind.rawValue
            metrics?.draftProposed = proposed
            metrics?.draftAccepted = accepted
            metrics?.draftRounds = rounds
        }
    }

    func finish(generated: Int, reason: String) {
        let now = DispatchTime.now().uptimeNanoseconds
        timer.cancel()
        queue.sync {
            active = false
            metrics?.end = GenerationMetrics.End(rawValue: reason) ?? .failed
            metrics?.generatedTokens = generated
            if decode > 0, now > decode {
                metrics?.generationTPS = Double(generated) * 1e9 / Double(now - decode)
            }
            sample(during: false)
        }
    }

    var result: GenerationMetrics? { queue.sync { metrics } }
}
