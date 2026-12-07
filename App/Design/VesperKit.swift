import SwiftUI
import UIKit

/// Sistema visual de VESPER (copiado del VESPER anterior): por defecto la piel «Obsidiana» (negro absoluto, violeta de la
/// estrella y celeste de envío); desde el paso 2 también Rose & Lavender (clara), Dark Violet y Color Studio.
enum VK {
    /// Piel activa (Core/Appearance.swift). La app la cambia con `apply`; la raíz se redibuja con `.id(skinKey)`.
    static var tokens = AppearanceSettings().tokens
    static var light: Bool { tokens.isLight }

    static var bg: Color { Color(hex: tokens.hex("bg")) }
    static var card: Color { Color(hex: tokens.hex("card")) }
    static var raised: Color { Color(hex: tokens.hex("raised")) }
    static var mine: Color { Color(hex: tokens.hex("mine")) }
    static var text: Color { Color(hex: tokens.hex("text")) }
    /// Texto secundario, ok, warn y danger ya vienen con contraste 4,5:1 (ver `SkinTokens.resolve`).
    static var muted: Color { Color(hex: tokens.hex("muted")) }
    static var ok: Color { Color(hex: tokens.hex("ok")) }
    static var warn: Color { Color(hex: tokens.hex("warn")) }
    static var danger: Color { Color(hex: tokens.hex("danger")) }
    /// Rellenos (estrella, botones, degradés).
    static var send: Color { Color(hex: tokens.hex("send")) }
    static var venus: Color { Color(hex: tokens.hex("venus")) }
    /// Los mismos colores cuando se usan COMO TEXTO (leyendas, títulos de acento).
    static var venusText: Color { Color(hex: tokens.hex("venusText")) }
    static var sendText: Color { Color(hex: tokens.hex("sendText")) }
    /// Texto o ícono sobre un relleno de acento.
    static let onAccent = Color.black
    /// Detalles que cambian con la piel clara: bordes, sombras, campos de texto, tarjeta destacada del inicio.
    static var line: Color { light ? Color.black.opacity(0.08) : Color.white.opacity(0.07) }
    static var edgeHigh: Color { light ? Color.black.opacity(0.10) : Color.white.opacity(0.12) }
    static var edgeLow: Color { light ? Color.black.opacity(0.03) : Color.white.opacity(0.03) }
    static var shadow: Color { light ? Color.black.opacity(0.12) : Color.black.opacity(0.45) }
    static var field: Color { light ? Color.black.opacity(0.05) : Color.black.opacity(0.35) }
    static var heroFill: Color { light ? card : Color.black }
    /// Ícono sobre el avatar de color de cada módulo.
    static var onAvatar: Color { light ? text : Color.white }
    /// Brillo de color de los mosaicos (lo cambia el editor del inicio).
    static var glow: Double = 1

    /// Aplica la piel a todo el diseño. Devuelve una clave que cambia con la piel (para redibujar en vivo).
    @discardableResult
    static func apply(_ settings: AppearanceSettings) -> String {
        tokens = settings.tokens
        return settings.family.rawValue + "-" + (settings.family.allowsAccentChoice ? settings.accentID : "")
    }

    enum Radius {
        static let small: CGFloat = 14
        static let card: CGFloat = 24
        static let window: CGFloat = 30
    }

    enum Space {
        static let xs: CGFloat = 6
        static let s: CGFloat = 10
        static let m: CGFloat = 16
        static let l: CGFloat = 22
        static let xl: CGFloat = 30
    }

    static var starGradient: LinearGradient {
        LinearGradient(colors: [venus, send], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func accent(_ hex: UInt32) -> Color { Color(hex: hex) }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Identidad: estrella vespertina (Venus)

struct VenusStar: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let inner = r * 0.3
        var p = Path()
        for i in 0..<8 {
            let angle = Double(i) * .pi / 4 - .pi / 2
            let radius = i % 2 == 0 ? r : inner
            let point = CGPoint(x: c.x + CGFloat(cos(angle)) * radius, y: c.y + CGFloat(sin(angle)) * radius)
            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
        }
        p.closeSubpath()
        return p
    }
}

/// La estrella. Solo «respira» (brillo, sin escala) cuando hay trabajo real: así no se redibuja a 120 Hz sin motivo.
struct VenusMark: View {
    var size: CGFloat = 22
    var working = false
    @State private var glow = false

    var body: some View {
        VenusStar()
            .fill(VK.starGradient)
            .frame(width: size, height: size)
            .shadow(color: VK.venus.opacity(glow ? 0.75 : 0.35), radius: glow ? size * 0.45 : size * 0.2)
            .animation(working ? .easeInOut(duration: 2.4).repeatForever(autoreverses: true) : .default, value: glow)
            .onAppear { if working { DispatchQueue.main.async { glow = true } } }
            .onChange(of: working) { _, now in glow = now }
            .accessibilityHidden(true)
    }
}

/// Fondo de borde a borde: solo el fondo ignora las zonas seguras, el contenido no.
struct VKBackdrop: View {
    var tint: Color = VK.venus

    var body: some View {
        ZStack {
            VK.bg
            RadialGradient(colors: [tint.opacity(0.16), .clear], center: .topLeading, startRadius: 10, endRadius: 460)
            RadialGradient(colors: [VK.send.opacity(0.06), .clear], center: .bottomTrailing, startRadius: 10, endRadius: 520)
        }
        .ignoresSafeArea()
    }
}

struct ModuleAvatar: View {
    var symbol: String
    var accent: Color
    var size: CGFloat = 56
    var active = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(LinearGradient(colors: [accent.opacity(0.95), accent.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().fill(RadialGradient(colors: [Color.white.opacity(0.28), .clear], center: .topLeading, startRadius: 1, endRadius: size * 0.7)))
                .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
                .shadow(color: accent.opacity(active ? 0.6 : 0.3), radius: active ? 14 : 8, y: 4)
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.38, weight: .semibold))
                        .foregroundStyle(VK.onAvatar)
                        .symbolRenderingMode(.hierarchical)
                )
            VenusMark(size: size * 0.3)
                .padding(size * 0.05)
                .background(Circle().fill(VK.bg))
                .offset(x: size * 0.04, y: size * 0.04)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Estados visibles

enum VKState: Equatable {
    case off, loading, thinking, ready, failed

    var title: String {
        switch self {
        case .off: return "Sin cargar"
        case .loading: return "Cargando"
        case .thinking: return "Pensando"
        case .ready: return "Listo"
        case .failed: return "Con error"
        }
    }

    var color: Color {
        switch self {
        case .ready: return VK.ok
        case .off: return VK.muted
        case .loading, .thinking: return VK.warn
        case .failed: return VK.danger
        }
    }

    var pulses: Bool { self == .loading || self == .thinking }
}

struct VKBadge: View {
    var state: VKState
    @State private var dim = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(state.color)
                .frame(width: 7, height: 7)
                .opacity(state.pulses && dim ? 0.3 : 1)
                .animation(state.pulses ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : nil, value: dim)
            Text(state.title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(VK.text)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(state.color.opacity(0.16)))
        .overlay(Capsule().stroke(state.color.opacity(0.35), lineWidth: 1))
        .onAppear { DispatchQueue.main.async { dim = true } }
        .accessibilityLabel(state.title)
    }
}

// MARK: - Tarjetas

struct VKCard<Content: View>: View {
    var title: String
    var symbol: String
    var accent: Color = VK.venus
    var caption: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: VK.Space.m) {
            HStack(spacing: VK.Space.s) {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(accent.opacity(0.16)))
                Text(title)
                    .font(.headline)
                    .foregroundStyle(VK.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            if let caption {
                Text(caption)
                    .font(.subheadline)
                    .foregroundStyle(VK.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content()
        }
        .padding(VK.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .vkSurface(accent: accent)
    }
}

extension View {
    /// Superficie con profundidad: degradé sutil, borde fino y sombra suave.
    func vkSurface(accent: Color = VK.venus, radius: CGFloat = VK.Radius.card) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [VK.raised, VK.card], startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(LinearGradient(colors: [accent.opacity(0.10), .clear], startPoint: .topLeading, endPoint: .center))
                )
                .shadow(color: VK.shadow, radius: 18, y: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(LinearGradient(colors: [VK.edgeHigh, VK.edgeLow], startPoint: .top, endPoint: .bottom), lineWidth: 1)
        )
    }
}

struct VKButtonStyle: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        VKButtonBody(configuration: configuration, primary: primary)
    }

    private struct VKButtonBody: View {
        let configuration: ButtonStyleConfiguration
        let primary: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(minHeight: 44)
                .background(Capsule().fill(primary ? AnyShapeStyle(VK.starGradient) : AnyShapeStyle(VK.mine)))
                .foregroundStyle(primary ? VK.onAccent : VK.text)
                .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
        }
    }
}

/// Pantalla de sección: fondo de borde a borde, cabecera con avatar y la flecha de volver dentro de la tarjeta.
struct VKScreen<Content: View>: View {
    var title: String
    var purpose: String
    var symbol: String
    var accent: Color
    var state: VKState? = nil
    @ViewBuilder var content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @State private var shown = false
    @State private var backFloated = false
    @State private var restOffset: CGFloat?

    var body: some View {
        ZStack {
            VKBackdrop(tint: accent)
            ScrollView {
                VStack(alignment: .leading, spacing: VK.Space.l) {
                    hero
                    content()
                }
                .padding(.horizontal, VK.Space.m)
                .padding(.top, VK.Space.s)
                .padding(.bottom, VK.Space.xl)
                .opacity(shown ? 1 : 0)
                .offset(y: shown ? 0 : 14)
            }
            .scrollIndicators(.hidden)
            .vkKeyboardDismiss()
            .modifier(VKScrollAway(rest: $restOffset, away: $backFloated))
        }
        .vkStatusScrim()
        .overlay(alignment: .topLeading) {
            if backFloated {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(VK.text)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(VK.mine.opacity(0.96)))
                        .overlay(Circle().strokeBorder(VK.text.opacity(0.18), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(.leading, VK.Space.m)
                .padding(.top, 4)
                .accessibilityLabel("Volver")
                .transition(.opacity)
                .zIndex(2)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) { shown = true } }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: VK.Space.m) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(VK.text)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(VK.mine.opacity(0.8)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Volver")
                Spacer()
                if let state { VKBadge(state: state) }
            }
            HStack(alignment: .center, spacing: VK.Space.m) {
                ModuleAvatar(symbol: symbol, accent: accent, size: 56, active: state?.pulses ?? false)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(VK.text)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    Text(purpose)
                        .font(.subheadline)
                        .foregroundStyle(VK.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(VK.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .vkSurface(accent: accent, radius: VK.Radius.card)
    }
}

private struct VKScrollAway: ViewModifier {
    @Binding var rest: CGFloat?
    @Binding var away: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y
            } action: { _, y in
                if rest == nil { rest = y }
                let base = rest ?? y
                let shown = y - base > 64
                if shown != away {
                    withAnimation(.easeOut(duration: 0.2)) { away = shown }
                }
            }
        } else {
            content
        }
    }
}

// MARK: - Teclado y barra de estado

enum VKKeyboard {
    static func hide() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
}

/// Cierra el teclado al arrastrar el contenido. A propósito NO hay barra «Listo» sobre el teclado
/// (`ToolbarItemGroup(placement: .keyboard)`): en iOS 26 se dibuja como un botón de vidrio flotante que tapa el botón de
/// enviar y se corre de lugar con la barra de sugerencias/pegado. Donde hace falta, el botón para cerrar el teclado va
/// DENTRO de la pantalla (ver `VKDismissKeyboardButton`).
struct VKKeyboardDismiss: ViewModifier {
    func body(content: Content) -> some View {
        content.scrollDismissesKeyboard(.interactively)
    }
}

/// Botón chico para cerrar el teclado, pensado para ir dentro de una tarjeta o del compositor (nunca flotante).
struct VKDismissKeyboardButton: View {
    var size: CGFloat = 34
    var body: some View {
        Button { VKKeyboard.hide() } label: {
            Image(systemName: "keyboard.chevron.compact.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(VK.muted)
                .frame(width: size, height: size)
                .background(Circle().fill(VK.mine.opacity(0.7)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Cerrar el teclado")
    }
}

/// Lo que se desplaza pasa por debajo de un velo del fondo: ningún contenido queda encima de la hora.
struct VKStatusScrim: ViewModifier {
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            GeometryReader { g in
                LinearGradient(colors: [VK.bg, VK.bg.opacity(0.92), VK.bg.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: g.safeAreaInsets.top + 14)
                    .offset(y: -g.safeAreaInsets.top)
            }
            .allowsHitTesting(false)
        }
    }
}

extension View {
    func vkKeyboardDismiss() -> some View { modifier(VKKeyboardDismiss()) }
    func vkStatusScrim() -> some View { modifier(VKStatusScrim()) }
}
