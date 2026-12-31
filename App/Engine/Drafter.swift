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

/// Las capas de predicción que trae el propio GGUF (Qwen 3.5 y 3.8 de 9B). No piden otro archivo.
/// A diferencia del acelerador de Gemma, esta red tiene su propia memoria: hay que mostrarle cada token que lee el modelo grande.
final class HeadDrafter {
    private let context: OpaquePointer
    private let memory: OpaquePointer
    private let batch: OpaquePointer
    private let vocabulary: Int
    private let width: Int
    private let bulk: Int

    private struct Owed { var token: llama_token; var place: Int; var state: [Float] }
    /// Lo que falta mostrarle. Se junta con la próxima pregunta: así no cuesta una vuelta aparte.
    private var owed: [Owed] = []
    /// Hasta dónde leyó esta red, y hasta dónde leyó el modelo grande.
    private var count = 0, known = 0
    /// Lo que el modelo grande «pensaba» en su último token.
    private var tail: [Float]
    /// El último token de una pregunta se leyó con datos verdaderos: no hace falta repetirlo.
    private var asked: (place: Int, token: llama_token)?

    /// - Parameter model: el mismo modelo, cargado con sus capas de predicción.
    init(model: LlamaModel, target: OpaquePointer, gpu: Bool, threads: Int32, batchSize: Int) throws {
        guard llama_model_n_layer_nextn(model.modelPointer) == 1 else {
            throw VesperError("sin_prediccion", "El modelo no trae capas de predicción.")
        }
        var params = llama_context_default_params()
        params.ctx_type = LLAMA_CONTEXT_TYPE_MTP
        params.ctx_other = target
        params.n_ctx = llama_n_ctx(target)
        params.n_batch = UInt32(batchSize)
        params.n_ubatch = UInt32(batchSize)
        params.n_outputs_max = 1
        params.n_threads = threads
        params.n_threads_batch = threads
        params.offload_kqv = gpu
        params.op_offload = gpu
        guard let created = llama_init_from_model(model.modelPointer, params) else {
            throw VesperError("prediccion_sin_lugar", "Las capas de predicción no entraron en memoria.")
        }
        guard let made = llama_batch_ext_init(created), let own = llama_get_memory(created) else {
            llama_free(created)
            throw VesperError("prediccion_sin_lugar", "Las capas de predicción no entraron en memoria.")
        }
        context = created
        memory = own
        batch = made
        bulk = batchSize
        width = Int(llama_model_n_embd_out(model.modelPointer))
        vocabulary = Int(llama_vocab_n_tokens(llama_model_get_vocab(model.modelPointer)))
        tail = [Float](repeating: 0, count: width)
        // Del modelo grande hacen falta todas las filas, no solo las que eligen palabra.
        llama_set_embeddings_nextn(target, true, false)
        llama_set_embeddings_nextn(created, true, true)
    }

    deinit {
        llama_batch_ext_free(batch)
        llama_free(context)
    }

    func reset() {
        llama_memory_clear(memory, true)
        owed = []
        count = 0
        known = 0
        asked = nil
        tail = [Float](repeating: 0, count: width)
    }

    /// El modelo grande acaba de leer `tokens` desde `start`. Se llama antes de su próxima vuelta, mientras sus filas valen.
    func follow(_ tokens: [llama_token], from start: Int, target: OpaquePointer) {
        guard !tokens.isEmpty, let rows = llama_get_embeddings_nextn(target) else { known = -1; return }
        let truthful = asked.map { $0.place == start && $0.token == tokens[0] && count == start + 1 && known == start } ?? false
        if start != known {
            // Se volvió atrás o hubo un salto (una foto): lo anterior a este token puede no conocerse.
            tail = owed.first { $0.place == start }?.state ?? [Float](repeating: 0, count: width)
            owed.removeAll { $0.place >= start }
            if start < count { cut(to: start) }
            if start > count + owed.count { llama_memory_clear(memory, true); owed = []; count = start }
        } else if !truthful, start < count { cut(to: start) }
        for (k, token) in tokens.enumerated() where !(truthful && k == 0) {
            owed.append(Owed(token: token, place: start + k, state: k == 0 ? tail : Array(UnsafeBufferPointer(start: rows + (k - 1) * width, count: width))))
        }
        tail = Array(UnsafeBufferPointer(start: rows + (tokens.count - 1) * width, count: width))
        known = start + tokens.count
        asked = nil
        // La pregunta se lee después de mostrar la primera palabra, no antes: nadie espera por esta red.
        if owed.count >= (tokens.count > 1 ? bulk : 32) { _ = flush(adding: nil) }
    }

    private func cut(to place: Int) {
        _ = llama_memory_seq_rm(memory, 0, llama_pos(place), -1)
        count = place
    }

    /// Lee lo que se le debía y, si hay, un token más del que se espera respuesta.
    /// - Returns: en qué lugar del lote quedó la respuesta.
    private func flush(adding extra: Owed?) -> Int32? {
        // Lo que se probó adivinando no cuenta.
        _ = llama_memory_seq_rm(memory, 0, llama_pos(count), -1)
        var list = owed[...]
        owed = []
        while !list.isEmpty || extra != nil {
            let part = list.prefix(extra == nil ? bulk : bulk - 1)
            list = list.dropFirst(part.count)
            let closing = list.isEmpty ? extra : nil
            llama_batch_ext_clear(batch)
            var answer: Int32?
            for item in part { guard add(item, output: false) != nil else { return fail() } }
            if let closing {
                guard let index = add(closing, output: true) else { return fail() }
                answer = index
            }
            guard llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else { return fail() }
            count += part.count + (closing == nil ? 0 : 1)
            if list.isEmpty { return answer }
        }
        return nil
    }

    private func fail() -> Int32? {
        llama_memory_clear(memory, true)
        count = known
        return nil
    }

    private func add(_ item: Owed, output: Bool) -> Int32? {
        let index = llama_batch_ext_add_token(batch, 0, item.token)
        var place = llama_pos(item.place)
        guard index >= 0, llama_batch_ext_set_pos(batch, index, &place), llama_batch_ext_set_output_logits(batch, index, output) else { return nil }
        let ready = item.state.withUnsafeBufferPointer { llama_batch_ext_set_embd_state(batch, index, llama_embd(data: $0.baseAddress, n_rows: 1, n_embd: $0.count)) }
        return ready ? index : nil
    }

    /// - Parameters: como en `Drafter.propose`.
    func propose(after last: llama_token, at position: Int, limit: Int, judge: (llama_token, Float) -> DraftPace.Verdict) -> [llama_token] {
        guard limit > 0, known == position else { return [] }
        guard var index = flush(adding: Owed(token: last, place: position, state: tail)) else { return [] }
        asked = (position, last)
        var out: [llama_token] = []
        while true {
            guard let logits = llama_get_logits_ith(context, index) else { break }
            let (best, sure) = Drafter.top(logits, count: vocabulary)
            let verdict = judge(best, sure)
            guard verdict != .stop else { break }
            out.append(best)
            guard verdict == .more, out.count < limit, let row = llama_get_embeddings_nextn_ith(context, index) else { break }
            let next = Owed(token: best, place: position + out.count, state: Array(UnsafeBufferPointer(start: row, count: width)))
            llama_batch_ext_clear(batch)
            guard let added = add(next, output: true), llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else { break }
            index = added
        }
        return out
    }
}
