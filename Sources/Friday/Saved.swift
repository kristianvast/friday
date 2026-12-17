import Foundation
import UniformTypeIdentifiers

enum Saved {
    struct Original {
        let data: Data
        let mime: String
        let name: String
    }

    private static let inlineLimit = 15_000_000
    private static let readable = ["image/", "audio/", "video/", "application/pdf"]

    static func save(_ address: String, note: String = "") async -> JSON {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            return await link(url, note: note)
        }
        let file = trimmed.hasPrefix("file://") ? URL(string: trimmed) : URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
        guard let file else { return ["error": "Nothing to save at \(trimmed)"] }
        do { _ = try Files.resolve(file.path) } catch { // AUDIT F3: local saves honour the Files policy (home root + blocklist)
            return ["error": (error as? FridayError)?.message ?? "Nothing to save at \(trimmed)"]
        }
        guard let data = try? Data(contentsOf: file) else { return ["error": "Nothing to save at \(trimmed)"] }
        let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        return await keep(Original(data: data, mime: mime, name: file.lastPathComponent), source: file.path, note: note)
    }

    static func keep(_ original: Original, source: String?, note: String = "", title: String? = nil, text: String? = nil,
                     collection: String? = nil) async -> JSON {
        let ext = UTType(mimeType: original.mime)?.preferredFilenameExtension ?? (original.name as NSString).pathExtension
        guard let file = Memory.shared.storeFile(original.data, ext: ext) else { return ["error": "Could not store \(original.name)"] }
        if let text, !text.isEmpty {
            return store(title: title, text: text, origin: Memory.Origin(source: source, collection: collection, file: file))
        }
        var context = "File: \(original.name) (\(original.mime))"
        var inline: [(data: Data, mime: String)] = []
        if original.mime.hasPrefix("text/") {
            context += "\n\n" + String(String(decoding: original.data, as: UTF8.self).prefix(20_000))
        } else if readable.contains(where: original.mime.hasPrefix), original.data.count <= inlineLimit {
            inline = [(original.data, original.mime)]
        }
        return await summarized(context, note: note, inline: inline, origin: Memory.Origin(source: source, collection: collection, file: file))
    }

    private static func link(_ url: URL, note: String) async -> JSON {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Friday", forHTTPHeaderField: "User-Agent")
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            Log.write("saved: could not fetch \(url.host() ?? "link"): \(error.localizedDescription)")
            return await summarized("Link: \(url.absoluteString) (the page could not be fetched)", note: note, inline: [],
                                    origin: Memory.Origin(source: url.absoluteString))
        }
        let mime = response.mimeType ?? "text/html"
        if readable.contains(where: mime.hasPrefix) {
            return await keep(Original(data: data, mime: mime, name: url.lastPathComponent), source: url.absoluteString, note: note)
        }
        let html = String(decoding: data.prefix(2_000_000), as: UTF8.self)
        let title = html.range(of: "<title[^>]*>([^<]*)</title>", options: [.regularExpression, .caseInsensitive])
            .map { plainText(fromHTML: String(html[$0])) } ?? ""
        let page = String(plainText(fromHTML: html).prefix(20_000))
        return await summarized("Link: \(url.absoluteString)\nPage title: \(title)\n\n\(page)", note: note, inline: [],
                                origin: Memory.Origin(source: url.absoluteString))
    }

    private static func summarized(_ context: String, note: String, inline: [(data: Data, mime: String)], origin: Memory.Origin) async -> JSON {
        let collections = Set(Memory.shared.allNotes().compactMap { $0.origin?.collection }).sorted().joined(separator: ", ")
        let prompt = """
            Collections in use: \(collections.isEmpty ? "none yet" : collections)
            \(note.isEmpty ? "" : "The user said: \(note)\n")
            \(context)
            """
        do {
            let reply = try await Vertex.structured(model: Config.memoryModel, instruction: Prompts.saveItem, prompt: prompt, files: inline)
            var filed = origin
            if filed.collection == nil { filed.collection = (reply["collection"] as? String).flatMap { $0.isEmpty ? nil : $0 } }
            return store(title: reply["title"] as? String, text: reply["text"] as? String ?? "", origin: filed)
        } catch {
            Log.write("saved: summary failed: \(error.localizedDescription)")
            return ["error": "Could not read it to save: \(error.localizedDescription)"]
        }
    }

    static func selftest() async -> Bool {
        let link = await save("https://paulgraham.com/todo.html", note: "for later")
        let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        let image = await keep(Original(data: pixel, mime: "image/png", name: "dot.png"), source: "selftest")
        let saved = Memory.shared.allNotes().filter { $0.kind == "saved" }
        for note in saved { print("memory-save: \(note.title) [\(note.origin?.collection ?? "-")] \(note.origin?.source ?? "") \(note.origin?.file ?? ""): \(note.text)") }
        print("memory-save: link \(link), image \(image)")
        return saved.count == 2 && saved.allSatisfy { $0.origin?.collection != nil }
            && saved.contains { $0.origin?.source == "https://paulgraham.com/todo.html" && $0.text.localizedCaseInsensitiveContains("regret") }
            && saved.contains { $0.origin?.file.flatMap(Memory.shared.fileURL) != nil }
    }

    private static func store(title: String?, text: String, origin: Memory.Origin) -> JSON {
        let added = Memory.shared.add(kind: "saved", text: text, title: title, origin: origin)
        Log.write("saved: \(added ? "kept" : "already had") \(title ?? text.prefix(40).description)")
        return ["ok": true, "stored": added, "saved": title ?? String(text.prefix(60)), "collection": origin.collection ?? ""]
    }
}
