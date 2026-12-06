import Foundation

/// Después de cerrar el pensamiento por su tope, no se lo vuelve a seguir.
/// Si en unos pocos tokens no aparece texto visible, se para: no se gasta el resto del contexto.
/// Pensar+ no agrega otras reglas: el modo es el de la 0.4.
enum ThoughtBudget {
    static let visibleGrace = 64

    static func shouldStop(alreadyCapped: Bool, backInThought: Bool, answerTokens: Int, visibleEmpty: Bool) -> Bool {
        guard alreadyCapped else { return false }
        if backInThought { return true }
        return visibleEmpty && answerTokens >= visibleGrace
    }
}
