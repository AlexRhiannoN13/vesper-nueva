import AVKit
import Photos
import Security
import SwiftUI
import UIKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

enum CloudflareKey {
    private static let service = "com.redskystudios.vespernueva.cloudflare"

    static func read(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
        return value
    }

    @discardableResult
    static func save(_ value: String, as account: String) -> Bool {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        remove(account)
        guard !clean.isEmpty else { return false }
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
                                   kSecValueData as String: Data(clean.utf8),
                                   kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                   kSecAttrSynchronizable as String: false]
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func remove(_ account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }

    static var accountID: String? { read("account") }
    static var token: String? { read("token") }
    static var isSet: Bool { accountID != nil && token != nil }
    static func clear() { remove("account"); remove("token") }
}

enum AppleImageStyle: String, CaseIterable, Identifiable {
    case animation = "Animación", illustration = "Ilustración", sketch = "Boceto"
    var id: String { rawValue }
}

@MainActor
final class ImageStudioStore: ObservableObject {
    @Published var gallery: ImageGallery
    @Published var working = false
    @Published var status = ""
    @Published var last: GalleryItem?
    @Published var settings: ImageGenSettings
    private var task: Task<Void, Never>?
    let folder: URL
    private let defaults: UserDefaults
    private var index: URL { folder.appendingPathComponent("gallery.json") }

    init(base: URL, defaults: UserDefaults = .standard) {
        folder = base.appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        gallery = ImageGallery.load(folder.appendingPathComponent("gallery.json"))
        self.defaults = defaults
        settings = ImageGenSettings.load(defaults, fluxKey: CloudflareKey.isSet, apple: Self.appleAvailable)
    }

    func url(_ item: GalleryItem) -> URL { folder.appendingPathComponent(item.file) }
    func data(_ item: GalleryItem) -> Data? { try? Data(contentsOf: url(item)) }

    func keep() { settings.save(defaults) }

    static var appleAvailable: Bool {
        #if canImport(ImagePlayground)
        if #available(iOS 18.4, *) { return true }
        #endif
        return false
    }

    static var osMajor: Int { ProcessInfo.processInfo.operatingSystemVersion.majorVersion }
    static var appleDirectAvailable: Bool { appleAvailable && !AppleImageDiagnosis.directRetired(osMajor: osMajor) }

    func importPlayground(_ data: Data, prompt: String) {
        guard let cg = UIImage(data: data)?.cgImage else { status = "Apple devolvió la imagen pero no pude leerla."; return }
        let clean = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        finish(.success((data, cg.width, cg.height)), prompt: clean.isEmpty ? "Image Playground" : clean, generator: .apple, style: "Image Playground")
    }

    func cancel() {
        task?.cancel()
        // Con un proveedor puede haberse cobrado igual: lo dice `failed` cuando el pedido termina de cerrarse.
        if settings.outside != nil || settings.clip != nil, status.hasPrefix("Pidiéndosela") || status.hasPrefix("Buscando") { status = "Cancelando…"; return }
        task = nil
        working = false
        status = "Cancelado. No se guardó nada."
    }

    func generate(prompt: String) {
        let clean = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !working else { return }
        if SecretGuard.isSecret(clean) { status = "Eso parece una clave o un dato privado: no lo mando a ningún generador."; return }
        keep()
        working = true
        status = settings.generator == .flux ? "Pidiéndola a FLUX en Cloudflare…" : "Generándola en tu iPhone con Apple…"
        gallery.remember(clean); gallery.save(index)
        let settings = self.settings
        task = Task { [weak self] in
            guard let self else { return }
            let outcome: Result<(Data, Int, Int), ImageFailure>
            if settings.generator == .flux {
                let size = ImageGen.size(settings.aspect, settings.resolution)
                outcome = await Self.flux(prompt: clean, width: size.width, height: size.height)
            } else {
                outcome = await Self.apple(prompt: clean, style: settings.style)
            }
            if Task.isCancelled { return }
            self.finish(outcome, prompt: clean, generator: settings.generator, style: settings.generator == .apple ? settings.style : nil)
        }
    }

    /// Crea una imagen con un proveedor. El costo ya se mostró en el botón.
    func createOutside(_ prompt: String, _ order: MediaOrder, runner: CloudMediaRunner, settings hybrid: HybridSettings) {
        let clean = prompt.trimmingCharacters(in: .whitespacesAndNewlines), order = order.clean
        guard !clean.isEmpty, !working else { return }
        if SecretGuard.isSecret(clean) { status = "Eso parece una clave o un dato privado: no lo mando a ningún generador."; return }
        keep()
        working = true
        status = "Pidiéndosela a \(order.model.title)…"
        gallery.remember(clean); gallery.save(index)
        task = Task { [weak self] in
            do {
                let data = order.model.isVideo ? try await runner.video(clean, order, settings: hybrid) : try await runner.image(clean, order, settings: hybrid)
                self?.keepMade(data, prompt: clean, order: order)
            } catch { self?.failed(error, runner) }
        }
    }
    /// Retira un video que quedó en camino. No cuesta nada.
    func fetchVideo(runner: CloudMediaRunner, settings hybrid: HybridSettings) {
        guard !working else { return }
        working = true
        status = "Buscando el video que quedó en camino…"
        task = Task { [weak self] in
            do {
                let found = try await runner.fetch(settings: hybrid)
                self?.keepMade(found.data, prompt: found.video.prompt, order: found.video.order)
            } catch { self?.failed(error, runner) }
        }
    }
    private func failed(_ error: Error, _ runner: CloudMediaRunner) {
        working = false; task = nil
        pending = runner.waiting
        if error is CancellationError { status = pending == nil ? "Cancelado." : "Dejé de esperar. El video sigue en camino y ya está pago: podés ir a buscarlo."; return }
        status = (error as? VesperError)?.message ?? "No se pudo crear."
    }
    private func keepMade(_ data: Data, prompt: String, order: MediaOrder) {
        working = false; task = nil; pending = nil
        let video = order.model.isVideo, made = video ? nil : UIImage(data: data)?.cgImage
        guard video || made != nil else { status = "Llegó algo que no es una imagen. Quedó contada como cobrada."; return }
        let item = GalleryItem(file: UUID().uuidString + (video ? ".mp4" : data.starts(with: [0x89, 0x50]) ? ".png" : ".jpg"), prompt: prompt, generator: .flux, width: made?.width ?? 0, height: made?.height ?? 0,
                               at: Date(), style: nil, by: order.model.title, video: video ? true : nil, cost: order.price)
        do {
            try data.write(to: url(item), options: [.atomic, .completeFileProtection])
            gallery.add(item); gallery.save(index); last = item
            status = "\(video ? "Listo" : "Lista") · \(item.maker) · \(order.price.text)"
        } catch { status = "Se hizo pero no se pudo guardar en el iPhone: \(error.localizedDescription)" }
    }
    @Published var pending: PendingVideo?

    /// La misma generación que el botón Crear, para el chat. Usa el motor y los ajustes ya guardados.
    func make(prompt: String) async -> Result<GalleryItem, ImageFailure> {
        let clean = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return .failure(ImageFailure(message: "falta qué imagen crear")) }
        guard !working else { return .failure(ImageFailure(message: "ya hay una imagen generándose")) }
        if SecretGuard.isSecret(clean) { return .failure(ImageFailure(message: "eso parece una clave: no la mando")) }
        keep()
        working = true
        status = settings.generator == .flux ? "Pidiéndola a FLUX en Cloudflare…" : "Generándola en tu iPhone con Apple…"
        gallery.remember(clean)
        gallery.save(index)
        let chosen = settings
        let outcome: Result<(Data, Int, Int), ImageFailure>
        if chosen.generator == .flux {
            let size = ImageGen.size(chosen.aspect, chosen.resolution)
            outcome = await Self.flux(prompt: clean, width: size.width, height: size.height)
        } else {
            outcome = await Self.apple(prompt: clean, style: chosen.style)
        }
        finish(outcome, prompt: clean, generator: chosen.generator, style: chosen.generator == .apple ? chosen.style : nil)
        switch outcome {
        case .failure(let failure): return .failure(failure)
        case .success:
            if let last { return .success(last) }
            return .failure(ImageFailure(message: status))
        }
    }

    struct ImageFailure: Error { var message: String }

    private func finish(_ outcome: Result<(Data, Int, Int), ImageFailure>, prompt: String, generator: ImageGenerator, style: String?) {
        working = false; task = nil
        switch outcome {
        case .failure(let failure): status = failure.message
        case .success(let (data, w, h)):
            let ext = data.starts(with: [0x89, 0x50]) ? "png" : "jpg"
            let item = GalleryItem(file: UUID().uuidString + "." + ext, prompt: prompt, generator: generator, width: w, height: h, at: Date(), style: style)
            do {
                try data.write(to: url(item), options: [.atomic, .completeFileProtection])
                gallery.add(item); gallery.save(index); last = item
                status = "Lista · \(generator.label) · \(w)×\(h)"
            } catch {
                status = "Se generó pero no se pudo guardar en el iPhone: \(error.localizedDescription)"
            }
        }
    }

    private static func flux(prompt: String, width: Int, height: Int) async -> Result<(Data, Int, Int), ImageFailure> {
        guard let account = CloudflareKey.accountID, let token = CloudflareKey.token, let endpoint = ImageGen.endpoint(account: account) else {
            return .failure(ImageFailure(message: "Falta tu Account ID o token de Cloudflare. Cargalos en la tarjeta de la clave."))
        }
        let boundary = "vesper-\(UUID().uuidString)"
        var req = URLRequest(url: endpoint, timeoutInterval: 90)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = ImageGen.multipart(prompt: prompt, width: width, height: height, seed: Int.random(in: 1...999_999), boundary: boundary)
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            switch ImageGen.parse(data, status: (resp as? HTTPURLResponse)?.statusCode ?? 0) {
            case .image(let img): return .success((img, width, height))
            case .failure(let message): return .failure(ImageFailure(message: message))
            }
        } catch {
            if (error as? URLError)?.code == .cancelled { return .failure(ImageFailure(message: "Cancelado.")) }
            return .failure(ImageFailure(message: "Sin conexión con Cloudflare: \(error.localizedDescription)"))
        }
    }

    private static func apple(prompt: String, style: String) async -> Result<(Data, Int, Int), ImageFailure> {
        #if canImport(ImagePlayground)
        if AppleImageDiagnosis.directRetired(osMajor: osMajor) { return .failure(ImageFailure(message: AppleImageDiagnosis.retiredMessage)) }
        if #available(iOS 18.4, *) {
            do {
                let creator = try await ImageCreator()
                let chosen: ImagePlaygroundStyle = style == "Animación" ? .animation : style == "Boceto" ? .sketch : .illustration
                for try await created in creator.images(for: [.text(prompt)], style: chosen, limit: 1) {
                    let cg = created.cgImage
                    guard let png = UIImage(cgImage: cg).pngData() else { break }
                    return .success((png, cg.width, cg.height))
                }
                return .failure(ImageFailure(message: "Apple no devolvió ninguna imagen."))
            } catch {
                if error is CancellationError { return .failure(ImageFailure(message: "Cancelado.")) }
                let code = String(describing: error)
                return .failure(ImageFailure(message: AppleImageDiagnosis.message(errorCase: code, detail: error.localizedDescription, osMajor: osMajor)))
            }
        }
        #endif
        return .failure(ImageFailure(message: "El generador de Apple necesita iOS 18.4 o posterior."))
    }

    func delete(_ item: GalleryItem) {
        try? FileManager.default.removeItem(at: url(item))
        gallery.remove(item.id); gallery.save(index)
        if last?.id == item.id { last = nil }
    }

    @Published var savingPhotoID: String?
    @Published var savedPhotoID: String?

    func saveToPhotos(_ item: GalleryItem) {
        guard savingPhotoID == nil, let data = data(item) else {
            if data(item) == nil { status = "No encuentro el archivo de esa imagen." }
            return
        }
        savingPhotoID = item.id
        savedPhotoID = nil
        status = "Guardando en Fotos…"
        Self.writeToPhotos(data, video: item.isVideo ? url(item) : nil) { message in
            self.savingPhotoID = nil
            if let message {
                self.status = message
            } else {
                self.savedPhotoID = item.id
                self.status = "Guardada en Fotos."
            }
        }
    }

    /// `nil` si quedó en Fotos. Si no, el aviso.
    static func writeToPhotos(_ data: Data, video: URL? = nil, done: @escaping @MainActor (String?) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { auth in
            guard auth == .authorized || auth == .limited else {
                Task { @MainActor in done("Sin permiso para Fotos: activalo en Ajustes › VESPER › Fotos.") }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                if let video { PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: video, options: nil) }
                else { PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil) }
            }) { ok, error in
                Task { @MainActor in
                    if ok { done(nil) }
                    else { done("No se pudo guardar en Fotos: \(error?.localizedDescription ?? "error")") }
                }
            }
        }
    }
}

struct ImageGenStudio: View {
    @EnvironmentObject private var store: ImageStudioStore
    @EnvironmentObject private var app: AppModel
    @State private var prompt = ""
    @State private var making = Making.image
    @State private var player: AVPlayer?
    @State private var keySet = CloudflareKey.isSet
    @State private var viewing: GalleryItem?

    var body: some View {
        VKScreen(title: "Imágenes", purpose: Feature.images.subtitle, symbol: Feature.images.symbol, accent: VK.accent(Feature.images.accentHex)) {
            VKCard(title: "Crear imagen", symbol: "wand.and.stars", accent: VK.accent(Feature.images.accentHex),
                   caption: "Nada se manda sin que toques Crear. Lo que elijas queda guardado.") {
                Picker("Qué crear", selection: $making) { ForEach(Making.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                TextField("Ej.: un faro al atardecer, estilo acuarela", text: $prompt, axis: .vertical)
                    .lineLimit(2...6).padding(12)
                    .background(RoundedRectangle(cornerRadius: VK.Radius.small, style: .continuous).fill(Color.black.opacity(0.35)))
                    .foregroundStyle(VK.text)
                maker
                if order == nil {
                    if store.settings.generator == .flux && !keySet { CloudflareKeyCard { keySet = CloudflareKey.isSet } }
                    options
                } else { outsideOptions }
                HStack {
                    if store.working {
                        ProgressView().tint(VK.venus)
                        Button(making == .video ? "Dejar de esperar" : "Cancelar", role: .cancel) { store.cancel() }.buttonStyle(VKButtonStyle())
                    } else if let order {
                        Button { if let runner { player?.pause(); store.createOutside(prompt, order, runner: runner, settings: app.hybrid) } } label: { Label("Crear por \(order.price.text)", systemImage: "sparkles") }
                            .buttonStyle(VKButtonStyle(primary: true))
                            .disabled(prompt.trimmingCharacters(in: .whitespaces).isEmpty || trouble != nil || store.pending != nil)
                            .accessibilityIdentifier("crear-afuera")
                    } else {
                        Button { store.generate(prompt: prompt) } label: { Label("Crear", systemImage: "sparkles") }
                            .buttonStyle(VKButtonStyle(primary: true))
                            .disabled(prompt.trimmingCharacters(in: .whitespaces).isEmpty || !ready)
                    }
                }
                if !store.status.isEmpty { Text(store.status).font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true) }
            }
            if let video = store.pending, !store.working { pendingCard(video) }
            if let item = store.last { resultCard(item) }
            if !store.gallery.prompts.isEmpty { historyCard }
            if !store.gallery.items.isEmpty { galleryCard }
            if !(store.settings.generator == .flux && !keySet) { CloudflareKeyCard { keySet = CloudflareKey.isSet } }
        }
        .sheet(item: $viewing) { item in NavigationStack { detail(item) } }
        .onAppear {
            store.pending = runner?.waiting
            if store.settings.clip == nil { store.settings.clip = MediaOrder(.grokVideoLite) }
        }
        .onDisappear { player?.pause() }
    }

    enum Making: String, CaseIterable { case image = "Imagen", video = "Video" }

    private var runner: CloudMediaRunner? { app.ledger.map { CloudMediaRunner(ledger: $0, key: { ProviderKeys.value(for: $0) }) } }
    /// Lo elegido, si se crea con un proveedor. `nil`: con Cloudflare o con Apple, como siempre.
    private var order: MediaOrder? { making == .video ? store.settings.clip?.clean : store.settings.outside?.clean }
    private var trouble: String? { order.flatMap { runner?.trouble($0, settings: app.hybrid) } }
    private func set(_ change: (inout MediaOrder) -> Void) {
        guard var fresh = order else { return }
        change(&fresh)
        if making == .video { store.settings.clip = fresh.clean } else { store.settings.outside = fresh.clean }
        store.keep()
    }

    private var maker: some View {
        Picker("Con qué", selection: Binding<String>(
            get: { order?.model.rawValue ?? store.settings.generator.rawValue },
            set: { id in
                if let model = MediaModel(rawValue: id) {
                    if order == nil { store.settings.outside = MediaOrder(model); store.keep() } else { set { $0.model = model } }
                } else if let plain = ImageGenerator(rawValue: id) { store.settings.outside = nil; store.settings.generator = plain; store.keep() }
            })) {
            if making == .image { ForEach(ImageGenerator.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) } }
            ForEach(making == .video ? MediaModel.videos : MediaModel.images) { Text("\($0.title) (\($0.provider.title))").tag($0.rawValue) }
        }
        .pickerStyle(.menu).tint(VK.venusText)
        .accessibilityIdentifier("con-que-crear")
    }

    @ViewBuilder private var outsideOptions: some View {
        if let order {
            Picker("Formato", selection: Binding(get: { order.aspect }, set: { now in set { $0.aspect = now } })) { ForEach(AspectRatio.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            Picker("Tamaño", selection: Binding(get: { order.size }, set: { now in set { $0.size = now } })) { ForEach(order.model.sizes, id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented)
            if order.model.hasQuality { Toggle("Con más detalle", isOn: Binding(get: { order.fine }, set: { now in set { $0.fine = now } })).tint(VK.venus).foregroundStyle(VK.text) }
            if order.model.isVideo {
                Stepper("Dura \(order.seconds) segundos", value: Binding(get: { order.seconds }, set: { now in set { $0.seconds = now } }), in: MediaOrder.durations).foregroundStyle(VK.text)
            }
            Text("Sale \(order.price.text) según el precio publicado, y se descuenta de tus topes. Tu pedido viaja a \(order.model.provider.title)." + (order.model.isVideo ? " Trae sonido y puede tardar varios minutos: si cerrás la app, después lo vas a buscar sin pagar de nuevo." : ""))
                .font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
            if let trouble { Text(trouble).font(.caption).foregroundStyle(VK.warn).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func pendingCard(_ video: PendingVideo) -> some View {
        VKCard(title: "Un video en camino", symbol: "film", caption: "Ya está pago. Buscarlo no cuesta.") {
            Text(video.prompt).font(.footnote).foregroundStyle(VK.text).lineLimit(3)
            HStack {
                Button { if let runner { store.fetchVideo(runner: runner, settings: app.hybrid) } } label: { Label("Ir a buscarlo", systemImage: "arrow.down.circle") }.buttonStyle(VKButtonStyle(primary: true))
                Button("Olvidarlo", role: .destructive) { runner?.forget(); store.pending = nil }.buttonStyle(VKButtonStyle())
            }
        }
    }

    /// Una imagen, o el video con sus controles.
    @ViewBuilder private func show(_ item: GalleryItem) -> some View {
        if item.isVideo {
            VideoPlayer(player: player)
                .frame(height: 260).clipShape(RoundedRectangle(cornerRadius: VK.Radius.small, style: .continuous))
                .onAppear { player = AVPlayer(url: store.url(item)) }
                .id(item.id)
        } else if let img = picture(item) { img.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: VK.Radius.small, style: .continuous)) }
    }
    private func facts(_ item: GalleryItem) -> String {
        item.maker + (item.style.map { " · \($0)" } ?? "") + (item.width > 0 ? " · \(item.width)×\(item.height)" : "") + (item.cost.map { " · \($0.text)" } ?? "")
    }

    private var ready: Bool { store.settings.generator == .flux ? keySet : ImageStudioStore.appleDirectAvailable }

    @ViewBuilder private var options: some View {
        if store.settings.generator == .flux {
            Picker("Formato", selection: $store.settings.aspect) { ForEach(AspectRatio.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
                .onChange(of: store.settings.aspect) { _, _ in store.keep() }
            Picker("Resolución", selection: $store.settings.resolution) { ForEach(ImageResolution.allCases) { Text($0.label).tag($0) } }
                .pickerStyle(.segmented)
                .onChange(of: store.settings.resolution) { _, _ in store.keep() }
            let size = ImageGen.size(store.settings.aspect, store.settings.resolution)
            Text("\(size.width)×\(size.height) · ≈\(Int(ImageGen.neurons(width: size.width, height: size.height))) neuronas · el cupo gratis de Cloudflare (10.000 por día) alcanza para ≈\(ImageGen.freeImagesPerDay(width: size.width, height: size.height)) de estas. Sin plan pago, al pasarte da error: no cobra.")
                .font(.caption).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true)
        } else {
            Picker("Estilo", selection: $store.settings.style) {
                ForEach(AppleImageStyle.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .onChange(of: store.settings.style) { _, _ in store.keep() }
            Text(ImageStudioStore.appleDirectAvailable
                 ? "Gratis y en el iPhone. Requiere Apple Intelligence. Apple elige el tamaño y solo hace estilos de dibujo, no fotos realistas."
                 : ImageStudioStore.appleAvailable ? AppleImageDiagnosis.retiredMessage
                 : "El generador de Apple necesita iOS 18.4 o posterior con Apple Intelligence.")
                .font(.caption).foregroundStyle(ImageStudioStore.appleDirectAvailable ? VK.muted : VK.warn).fixedSize(horizontal: false, vertical: true)
            #if canImport(ImagePlayground)
            if #available(iOS 18.1, *) {
                ApplePlaygroundButton(prompt: prompt, primary: !ImageStudioStore.appleDirectAvailable,
                                      onImage: { store.importPlayground($0, prompt: prompt) },
                                      onMessage: { store.status = $0 })
            }
            #endif
        }
    }

    private func resultCard(_ item: GalleryItem) -> some View {
        VKCard(title: "Resultado", symbol: "photo", caption: facts(item)) {
            show(item)
            actions(item)
        }
    }

    /// Miniatura guardada: antes cada letra del pedido volvía a leer y abrir entera cada imagen de la galería.
    private func picture(_ item: GalleryItem, side: Int = 1600) -> Image? {
        RowCache.thumbnail(store.url(item), side: side).map { Image(uiImage: $0) }
    }

    @ViewBuilder private func actions(_ item: GalleryItem) -> some View {
        HStack(spacing: VK.Space.s) {
            saveButton(item)
            if item.isVideo {
                ShareLink(item: store.url(item)) { Image(systemName: "square.and.arrow.up") }.buttonStyle(VKButtonStyle())
            } else if let small = picture(item) {
                ShareLink(item: store.url(item), preview: SharePreview("Imagen de VESPER", image: small)) { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(VKButtonStyle())
            }
        }
    }

    private func saveButton(_ item: GalleryItem) -> some View {
        let saving = store.savingPhotoID == item.id
        let saved = store.savedPhotoID == item.id
        return Button { store.saveToPhotos(item) } label: {
            Label(saved ? "Guardada" : (saving ? "Guardando…" : "Guardar en Fotos"),
                  systemImage: saved ? "checkmark.circle.fill" : "square.and.arrow.down")
        }
        .buttonStyle(VKButtonStyle(primary: saved || saving))
        .disabled(saving)
        .animation(.easeInOut(duration: 0.2), value: saved)
        .accessibilityLabel(saved ? "Guardada en Fotos" : "Guardar en Fotos")
    }

    private var historyCard: some View {
        VKCard(title: "Pedidos anteriores", symbol: "clock.arrow.circlepath", caption: "Tocá uno para reusarlo.") {
            ForEach(store.gallery.prompts.prefix(8), id: \.self) { item in
                Button { prompt = item } label: {
                    Text(item).font(.footnote).foregroundStyle(VK.text).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
            }
        }
    }

    private var galleryCard: some View {
        VKCard(title: "Galería", symbol: "square.grid.2x2", caption: "\(store.gallery.items.count) en este iPhone.") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                ForEach(store.gallery.items) { item in
                    Button { viewing = item } label: {
                        ZStack(alignment: .bottomTrailing) {
                            if item.isVideo { Color.black.frame(width: 92, height: 92).overlay(Image(systemName: "play.fill").foregroundStyle(.white)) }
                            else if let img = picture(item, side: 560) { img.resizable().scaledToFill().frame(width: 92, height: 92).clipped() }
                            else { Color.black.frame(width: 92, height: 92) }
                            Image(systemName: item.generator == .flux ? "cloud.fill" : "apple.logo")
                                .font(.caption2).padding(4).background(Circle().fill(.black.opacity(0.6))).foregroundStyle(.white).padding(4)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func detail(_ item: GalleryItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VK.Space.m) {
                show(item)
                Text(item.prompt).font(.footnote).foregroundStyle(VK.text)
                Text(facts(item))
                    .font(.caption).foregroundStyle(VK.muted)
                actions(item)
                HStack {
                    Button("Reusar el pedido") { prompt = item.prompt; viewing = nil }.buttonStyle(VKButtonStyle())
                    Button("Borrar", role: .destructive) { store.delete(item); viewing = nil }.buttonStyle(VKButtonStyle())
                }
            }.padding(VK.Space.m)
        }
        .background(VK.bg.ignoresSafeArea())
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { viewing = nil } } }
    }
}

struct CloudflareKeyCard: View {
    @State private var account = ""
    @State private var token = ""
    @State private var saved = CloudflareKey.isSet
    @State private var status = ""
    var onChange: () -> Void = {}

    var body: some View {
        VKCard(title: "Clave de Cloudflare", symbol: "key.fill", caption: "Para FLUX. Token con permiso «Workers AI». Queda solo en el Llavero de este iPhone.") {
            if saved {
                Label("Account ID y token guardados en el Llavero", systemImage: "lock.fill").font(.footnote).foregroundStyle(VK.send)
                Button("Quitar", role: .destructive) { CloudflareKey.clear(); saved = false; status = "Quitados del Llavero."; onChange() }.buttonStyle(VKButtonStyle())
            } else {
                TextField("Account ID (32 caracteres)", text: $account)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).padding(12)
                    .background(RoundedRectangle(cornerRadius: VK.Radius.small, style: .continuous).fill(Color.black.opacity(0.35))).foregroundStyle(VK.text)
                SecureField("API token", text: $token)
                    .textContentType(.password).autocorrectionDisabled().textInputAutocapitalization(.never).padding(12)
                    .background(RoundedRectangle(cornerRadius: VK.Radius.small, style: .continuous).fill(Color.black.opacity(0.35))).foregroundStyle(VK.text)
                Button("Guardar en el Llavero") {
                    guard ImageGen.endpoint(account: account.lowercased()) != nil else { status = "El Account ID son 32 letras o números (a-f, 0-9)."; return }
                    saved = CloudflareKey.save(account.lowercased(), as: "account") && CloudflareKey.save(token, as: "token")
                    if !saved { CloudflareKey.clear() }
                    account = ""; token = ""
                    status = saved ? "Guardados. No se muestran nunca más." : "No se pudo guardar en el Llavero."
                    onChange()
                }
                .buttonStyle(VKButtonStyle(primary: true))
                .disabled(account.isEmpty || token.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(VK.muted) }
        }
    }
}

#if canImport(ImagePlayground)
@available(iOS 18.1, *)
struct ApplePlaygroundButton: View {
    @Environment(\.supportsImagePlayground) private var supported
    var prompt: String
    var primary: Bool
    var onImage: (Data) -> Void
    var onMessage: (String) -> Void
    @State private var show = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { show = true } label: { Label("Abrir Image Playground", systemImage: "sparkles.rectangle.stack") }
                .buttonStyle(VKButtonStyle(primary: primary))
                .disabled(!supported)
            Text(supported
                 ? "Abre la ventana de Apple con tu descripción. La imagen que elijas vuelve a la galería."
                 : "iOS dice que Image Playground no está disponible en este iPhone.")
                .font(.caption).foregroundStyle(supported ? VK.muted : VK.warn).fixedSize(horizontal: false, vertical: true)
        }
        .imagePlaygroundSheet(isPresented: $show, concept: prompt, sourceImage: nil, onCompletion: { url in
            if let data = try? Data(contentsOf: url) { onImage(data) } else { onMessage("Apple devolvió la imagen pero no pude leerla.") }
        }, onCancellation: { onMessage("Cerraste Image Playground sin elegir imagen.") })
    }
}
#endif
