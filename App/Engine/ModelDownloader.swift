import CryptoKit
import Foundation

/// Baja los archivos del catálogo, uno a la vez. Sigue con la app cerrada (lo hace iOS) y comprueba el SHA-256 antes de usarlos.
final class ModelDownloader: NSObject, ObservableObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum State: Equatable { case idle, downloading(String, Double), checking(String), failed(String, String) }
    @MainActor @Published private(set) var state: State = .idle

    /// Un archivo comprobado, listo para importar. Quien lo recibe lo mueve a su lugar.
    @MainActor var onReady: ((CatalogItem, URL) -> Void)?

    static let sessionID = "com.redskystudios.vespernueva.modelos"
    private let folder: URL
    private var session: URLSession!

    init(folder: URL) {
        self.folder = folder
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        config.isDiscretionary = false
        // iOS guarda lo bajado y lo entrega la próxima vez que se abre la app. Despertarla con el teléfono bloqueado sería peor: ahí la base de las charlas no se puede leer.
        config.sessionSendsLaunchEvents = false
        // Son gigas: solo por Wi-Fi.
        config.allowsCellularAccess = false
        config.allowsExpensiveNetworkAccess = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        session.getAllTasks { [weak self] tasks in
            guard let task = tasks.first(where: { $0.state == .running || $0.state == .suspended }), let sha = task.taskDescription else { return }
            Task { @MainActor in if self?.state == .idle { self?.state = .downloading(sha, 0) } }
        }
    }

    @MainActor func start(_ item: CatalogItem) {
        switch state { case .downloading, .checking: return; default: break }
        guard let url = item.url else { return }
        do { try DiskSpace.check(bytes: item.bytes, free: DiskSpace.available(at: folder)) } catch {
            state = .failed(item.id, error.localizedDescription)
            return
        }
        let task = session.downloadTask(with: url)
        task.taskDescription = item.id
        task.countOfBytesClientExpectsToReceive = item.bytes
        state = .downloading(item.id, 0)
        task.resume()
    }

    @MainActor func cancel() {
        session.getAllTasks { $0.forEach { $0.cancel() } }
        state = .idle
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let sha = downloadTask.taskDescription, let item = ModelCatalog.item(sha) else { return }
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : item.bytes
        let share = min(1, Double(totalBytesWritten) / Double(max(1, total)))
        Task { @MainActor in
            // Un aviso atrasado no revive una descarga que se canceló. Y de a medio punto: no hace falta redibujar mil veces por segundo.
            guard case .downloading(sha, let shown) = self.state, share - shown >= 0.005 || share >= 1 else { return }
            self.state = .downloading(sha, share)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let sha = downloadTask.taskDescription, let item = ModelCatalog.item(sha) else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 || status == 206 else { fail(sha, "El sitio contestó con un error (\(status))."); return }
        // iOS borra `location` al salir de esta función: primero se mueve.
        let dir = folder.appendingPathComponent("bajando-\(UUID().uuidString)", isDirectory: true)
        let kept = dir.appendingPathComponent(item.fileName)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: location, to: kept)
        } catch { fail(sha, "No se pudo guardar lo bajado."); return }
        Task { @MainActor in self.state = .checking(sha) }
        guard Self.hash(kept) == item.sha256 else {
            try? FileManager.default.removeItem(at: dir)
            fail(sha, "Lo bajado no es el archivo esperado. Se borró.")
            return
        }
        Task { @MainActor in
            self.state = .idle
            self.onReady?(item, kept)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error as NSError?, let sha = task.taskDescription else { return }
        if error.code == NSURLErrorCancelled {
            Task { @MainActor in if case .downloading(sha, _) = self.state { self.state = .idle } }
            return
        }
        fail(sha, error.code == NSURLErrorNotConnectedToInternet ? "Hace falta Wi-Fi." : "Se cortó la descarga. Probá de nuevo.")
    }

    private func fail(_ sha: String, _ why: String) { Task { @MainActor in self.state = .failed(sha, why) } }

    static func hash(_ url: URL) -> String? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        var sha = SHA256()
        while true {
            let more = autoreleasepool { () -> Bool in
                guard let chunk = try? file.read(upToCount: 4 << 20), !chunk.isEmpty else { return false }
                sha.update(data: chunk)
                return true
            }
            if !more { break }
        }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Restos de una descarga que no llegó a importarse.
    static func sweep(_ folder: URL) {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for url in items where url.lastPathComponent.hasPrefix("bajando-") { try? FileManager.default.removeItem(at: url) }
    }
}
