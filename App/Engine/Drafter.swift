import Foundation
import SwiftLlama
import llama
#if canImport(Accelerate)
import Accelerate
#endif

/// El acelerador de Gemma 4: una red chiquita (60 a 250 MB) que lee la memoria del modelo grande y adivina los próximos tokens.
/// No escribe nada en esa memoria. Lo que propone siempre lo comprueba el modelo grande.
final class Drafter {
    private let model: LlamaModel
    private let context: OpaquePointer
    private let batch: OpaquePointer
    private let vocabulary: Int
    let width: Int

    /// - Parameter target: el contexto del modelo grande. Tiene que seguir vivo mientras exista este objeto.
    init(path: String, target: OpaquePointer, targetModel: OpaquePointer, gpu: Bool, threads: Int32) throws {
        var modelParams = llama_model_default_params()
        modelParams.n_gpu_layers = gpu ? 999 : 0
        guard let m = LlamaModel(path: path, parameters: modelParams) else {
            throw VesperError("acelerador_ilegible", "El archivo del acelerador no se pudo abrir.")
        }
        guard m.metaValue(forKey: "general.architecture") == "gemma4-assistant" else {
            throw VesperError("acelerador_ajeno", "Ese archivo no es un acelerador de Gemma 4.")
        }
        let size = Int(llama_model_n_embd_out(m.modelPointer))
        guard size == Int(llama_model_n_embd_out(targetModel)) else {
            throw VesperError("acelerador_de_otro", "Ese acelerador es de otro tamaño de Gemma 4.")
        }
        var params = llama_context_default_params()
        params.ctx_type = LLAMA_CONTEXT_TYPE_MTP
        params.ctx_other = target
        params.n_ctx = llama_n_ctx(target)
        params.n_batch = 32
        params.n_ubatch = 32
        params.n_outputs_max = 1
        params.n_threads = threads
        params.n_threads_batch = threads
        params.offload_kqv = gpu
        params.op_offload = gpu
        guard let created = llama_init_from_model(m.modelPointer, params) else {
            throw VesperError("acelerador_sin_lugar", "El acelerador no entró en memoria.")
        }
        guard let made = llama_batch_ext_init(created) else {
            llama_free(created)
            throw VesperError("acelerador_sin_lugar", "El acelerador no entró en memoria.")
        }
        model = m
        context = created
        batch = made
        width = size
        vocabulary = Int(llama_vocab_n_tokens(llama_model_get_vocab(m.modelPointer)))
        llama_set_embeddings_nextn(target, true, true)
        llama_set_embeddings_nextn(created, true, true)
    }

    deinit {
        llama_batch_ext_free(batch)
        llama_free(context)
    }

    /// - Parameters:
    ///   - last: el último token elegido, que todavía no está en la memoria; `position` es el lugar que va a ocupar.
    ///   - hidden: lo que el modelo grande «pensaba» al elegirlo.
    ///   - judge: con cada propuesta y su confianza, dice si va y si conviene pedir otra.
    func propose(after last: llama_token, at position: Int, hidden: [Float], limit: Int, judge: (llama_token, Float) -> DraftPace.Verdict) -> [llama_token] {
        guard limit > 0, hidden.count == width else { return [] }
        var out: [llama_token] = []
        var token = last
        var state = hidden
        // Todas las propuestas usan la misma posición: así se entrenó esta red.
        var place = llama_pos(position)
        while out.count < limit {
            llama_batch_ext_clear(batch)
            let index = llama_batch_ext_add_token(batch, 0, token)
            guard index >= 0, llama_batch_ext_set_pos(batch, index, &place), llama_batch_ext_set_output_logits(batch, index, true) else { break }
            let ready = state.withUnsafeBufferPointer {
                llama_batch_ext_set_embd_state(batch, index, llama_embd(data: $0.baseAddress, n_rows: 1, n_embd: $0.count))
            }
            guard ready, llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0, let logits = llama_get_logits_ith(context, index) else { break }
            let (best, sure) = Self.top(logits, count: vocabulary)
            let verdict = judge(best, sure)
            guard verdict != .stop else { break }
            out.append(best)
            guard verdict == .more, out.count < limit, let row = llama_get_embeddings_nextn_ith(context, index) else { break }
            token = best
            state = Array(UnsafeBufferPointer(start: row, count: width))
        }
        return out
    }

    /// El más probable y qué tan lejos quedó del segundo (0,5 = empate, 1 = sin dudas). Más barato que un softmax entero.
    static func top(_ logits: UnsafeMutablePointer<Float>, count: Int) -> (llama_token, Float) {
        guard count > 1 else { return (0, 1) }
        var first: Float = 0, second: Float = 0
        var index = 0
        #if canImport(Accelerate)
        var place: vDSP_Length = 0
        vDSP_maxvi(logits, 1, &first, &place, vDSP_Length(count))
        index = Int(place)
        logits[index] = -.greatestFiniteMagnitude
        vDSP_maxv(logits, 1, &second, vDSP_Length(count))
        logits[index] = first
        #else
        first = -.greatestFiniteMagnitude; second = first
        for i in 0..<count {
            let value = logits[i]
            if value > first { second = first; first = value; index = i } else if value > second { second = value }
        }
        #endif
        return (llama_token(index), 1 / (1 + exp(second - first)))
    }
}
