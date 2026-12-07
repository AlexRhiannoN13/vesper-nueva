import Foundation

/// Inicio editable (de VESPER, build 10): orden, ancho (1 o 2 columnas), nombres, textos, ocultos y brillo.
/// Sin SwiftUI para que se pruebe en Linux. Diferencias con el VESPER viejo: los mosaicos salen de `Feature`
/// (solo funciones reales) y no hay mosaicos propios todavía (abrían chats extra, que no son parte del paso 1).
struct HomeTile: Codable, Equatable, Identifiable {
    var id: String
    var title: String? = nil
    var subtitle: String? = nil
    var wide: Bool = false
    var hidden: Bool = false
}

struct HomeLayout: Codable, Equatable {
    var tiles: [HomeTile]
    /// El chat como tarjeta grande arriba (de fábrica) o como un mosaico más de la grilla.
    var chatOnTop: Bool = true
    var heroTitle: String? = nil
    var heroSubtitle: String? = nil
    var studioTitle: String? = nil
    var slogan: String? = nil
    /// Brillo de color de cada mosaico (1 = de fábrica).
    var glow: Double = 1

    static let hero = Feature.chat.rawValue
    static let defaultHeroTitle = "VESPER Chat"
    static let defaultHeroSubtitle = Feature.chat.subtitle
    static let defaultStudioTitle = "VESPER Estudio"
    static let defaultSlogan = "Tu espacio para crear, aprender y explorar"
    static let glowRange: ClosedRange<Double> = 0...2

    static var factoryOrder: [String] { Feature.homeFeatures.map(\.rawValue) }
    static var factory: HomeLayout {
        HomeLayout(tiles: factoryOrder.map { HomeTile(id: $0, wide: $0 == Feature.settings.rawValue) })
    }

    /// Mosaicos de la grilla (el chat no se repite si está arriba).
    var visible: [HomeTile] { tiles.filter { !$0.hidden && !(chatOnTop && $0.id == Self.hero) } }
    var hiddenTiles: [HomeTile] { tiles.filter(\.hidden) }
    var heroVisible: Bool { chatOnTop && tiles.contains { $0.id == Self.hero && !$0.hidden } }
    /// No hay nada para mostrar en la grilla (la sección «Estudio» se oculta en vez de quedar vacía).
    var gridIsEmpty: Bool { visible.isEmpty }

    /// Suma lo que falte de fábrica (una función nueva de un paso futuro) y saca lo que ya no existe.
    func normalized(known: [String] = HomeLayout.factoryOrder) -> HomeLayout {
        var copy = self
        var seen = Set<String>()
        let knownSet = Set(known)
        copy.tiles = tiles.filter { knownSet.contains($0.id) && seen.insert($0.id).inserted }
        for id in known where !seen.contains(id) {
            copy.tiles.append(HomeTile(id: id, wide: id == Feature.settings.rawValue))
        }
        copy.glow = min(Self.glowRange.upperBound, max(Self.glowRange.lowerBound, glow.isFinite ? glow : 1))
        return copy
    }

    /// Filas de la grilla: un mosaico ancho ocupa la fila; dos angostos se emparejan; uno solo queda a la izquierda.
    static func rows(_ tiles: [HomeTile]) -> [[HomeTile]] {
        var out: [[HomeTile]] = []
        var pending: HomeTile?
        for tile in tiles {
            if tile.wide {
                if let p = pending { out.append([p]); pending = nil }
                out.append([tile])
            } else if let p = pending {
                out.append([p, tile]); pending = nil
            } else {
                pending = tile
            }
        }
        if let p = pending { out.append([p]) }
        return out
    }

    mutating func move(_ id: String, before target: String?) {
        guard let from = tiles.firstIndex(where: { $0.id == id }) else { return }
        let tile = tiles.remove(at: from)
        if let target, let to = tiles.firstIndex(where: { $0.id == target }) {
            tiles.insert(tile, at: to)
        } else {
            tiles.append(tile)
        }
    }

    /// Mueve un lugar entre los visibles (botones ‹ › del modo edición).
    mutating func shift(_ id: String, by step: Int) {
        let ids = visible.map(\.id)
        guard let i = ids.firstIndex(of: id) else { return }
        let j = i + step
        guard j >= 0, j < ids.count else { return }
        if step > 0 {
            move(id, before: j + 1 < ids.count ? ids[j + 1] : nil)
        } else {
            move(id, before: ids[j])
        }
    }

    mutating func update(_ id: String, _ change: (inout HomeTile) -> Void) {
        guard let i = tiles.firstIndex(where: { $0.id == id }) else { return }
        change(&tiles[i])
    }

    mutating func hide(_ id: String) { update(id) { $0.hidden = true } }
    mutating func show(_ id: String) { update(id) { $0.hidden = false } }

    /// Guarda un texto propio; vacío o igual al de fábrica vuelve a nil (así un cambio futuro de fábrica se ve).
    static func custom(_ raw: String, factory: String, max: Int) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || t == factory ? nil : String(t.prefix(max))
    }

    /// «Orden original»: orden, tamaños, nombres, textos y brillo de fábrica.
    mutating func resetToFactory() { self = .factory }

    // MARK: Textos efectivos

    func title(_ tile: HomeTile) -> String { tile.title ?? Feature(rawValue: tile.id)?.title ?? tile.id }
    func subtitle(_ tile: HomeTile) -> String { tile.subtitle ?? Feature(rawValue: tile.id)?.subtitle ?? "" }
    var effectiveHeroTitle: String { heroTitle ?? Self.defaultHeroTitle }
    var effectiveHeroSubtitle: String { heroSubtitle ?? Self.defaultHeroSubtitle }
    var effectiveStudioTitle: String { studioTitle ?? Self.defaultStudioTitle }
    var effectiveSlogan: String { slogan ?? Self.defaultSlogan }

    // MARK: Guardado

    static let key = "vesper.nueva.home.layout.v1"

    static func load(_ defaults: UserDefaults) -> HomeLayout {
        guard let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode(HomeLayout.self, from: data) else { return .factory }
        return saved.normalized()
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}
