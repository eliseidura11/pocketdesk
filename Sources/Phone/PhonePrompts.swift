import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Monitorul nu primește atingeri, deci orice întrebare a unei pagini
/// (cameră, fișiere, liste, confirmări) apare pe telefon.
@MainActor
final class PhonePrompts: NSObject {
    static let shared = PhonePrompts()
    weak var host: UIViewController?

    private var fileCompletion: (([URL]?) -> Void)?

    /// Arată o alertă; apelează `cancelled` dacă nu poate fi afișată.
    private func present(_ controller: UIViewController, cancelled: () -> Void) {
        guard let host, host.presentedViewController == nil else { return cancelled() }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = host.view
            popover.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1)
        }
        host.present(controller, animated: true)
    }

    func confirm(title: String, message: String?, yes: String, no: String?, completion: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        if let no { alert.addAction(UIAlertAction(title: no, style: .cancel) { _ in completion(false) }) }
        alert.addAction(UIAlertAction(title: yes, style: .default) { _ in completion(true) })
        present(alert) { completion(false) }
    }

    func choose(_ options: [String], completion: @escaping (Int) -> Void) {
        let sheet = UIAlertController(title: "Alege o opțiune", message: nil, preferredStyle: .actionSheet)
        for (index, option) in options.enumerated() {
            sheet.addAction(UIAlertAction(title: option, style: .default) { _ in completion(index) })
        }
        sheet.addAction(UIAlertAction(title: "Renunță", style: .cancel))
        present(sheet) {}
    }

    func pickFiles(multiple: Bool, completion: @escaping ([URL]?) -> Void) {
        guard fileCompletion == nil else { return completion(nil) }
        fileCompletion = completion
        let sheet = UIAlertController(title: "Încarcă în pagină", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Din Poze", style: .default) { _ in self.showPhotos(multiple) })
        sheet.addAction(UIAlertAction(title: "Din Fișiere", style: .default) { _ in self.showDocuments(multiple) })
        sheet.addAction(UIAlertAction(title: "Renunță", style: .cancel) { _ in self.finish(nil) })
        present(sheet) { finish(nil) }
    }

    func share(_ url: URL) {
        present(UIActivityViewController(activityItems: [url], applicationActivities: nil)) {}
    }

    /// O singură imagine, direct din Poze.
    func pickPhoto(completion: @escaping (URL?) -> Void) {
        guard fileCompletion == nil else { return completion(nil) }
        fileCompletion = { completion($0?.first) }
        showPhotos(false, filter: .images)
    }

    private func finish(_ urls: [URL]?) {
        let completion = fileCompletion
        fileCompletion = nil
        completion?(urls)
    }

    private func showPhotos(_ multiple: Bool, filter: PHPickerFilter? = nil) {
        var configuration = PHPickerConfiguration()
        configuration.filter = filter
        configuration.selectionLimit = multiple ? 0 : 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        picker.isModalInPresentation = true
        present(picker) { finish(nil) }
    }

    private func showDocuments(_ multiple: Bool) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = multiple
        picker.delegate = self
        picker.isModalInPresentation = true
        present(picker) { finish(nil) }
    }
}

extension PhonePrompts: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finish(urls) }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }
}

extension PhonePrompts: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !results.isEmpty else { return finish(nil) }
        Task {
            var urls: [URL] = []
            for result in results {
                if let url = await Self.export(result.itemProvider) { urls.append(url) }
            }
            finish(urls.isEmpty ? nil : urls)
        }
    }

    nonisolated private static func export(_ provider: NSItemProvider) async -> URL? {
        let types = provider.registeredTypeIdentifiers
        guard let type = types.first(where: {
            guard let t = UTType($0) else { return false }
            return t.conforms(to: .image) || t.conforms(to: .movie)
        }) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { source, _ in
                guard let source else { return continuation.resume(returning: nil) }
                // Fișierul original dispare după acest bloc, deci îl copiem.
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                let target = folder.appendingPathComponent(source.lastPathComponent)
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: source, to: target)
                    continuation.resume(returning: target)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
