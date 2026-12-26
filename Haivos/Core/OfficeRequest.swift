import Foundation

struct OfficeOutput: Identifiable {
    var id = identifier()
    var sheet = ""
    var cells = ""
    var column = ""
    var descending = false
    var group = false
    var value = ""
    var output = "汇总"
    var specification = ""
    var layout = 1

    func operation(_ ext: String) throws -> Fields {
        let lines = specification.components(separatedBy: .newlines).map(\.trimmed).filter { !$0.isEmpty }
        switch ext {
        case "xlsx":
            guard !sheet.trimmed.isEmpty, !cells.trimmed.isEmpty, !column.trimmed.isEmpty else {
                throw Failure("请填写工作表、数据区域和列。")
            }
            var op: Fields = ["sheet": sheet.trimmed, "cells": cells.trimmed.uppercased()]
            if group {
                guard !value.trimmed.isEmpty, !output.trimmed.isEmpty else { throw Failure("请填写数值列和输出表。") }
                op["action"] = "summarize"
                op["group_column"] = column.trimmed.uppercased()
                op["value_column"] = value.trimmed.uppercased()
                op["output_sheet"] = output.trimmed
            } else {
                op["action"] = "sort_rows"
                op["key_column"] = column.trimmed.uppercased()
                op["descending"] = descending
            }
            return op
        case "docx":
            guard (1...30).contains(lines.count) else { throw Failure("请填写 1 至 30 个模板字段。") }
            var keys = Set<String>()
            let fields = try lines.map { line -> [String: String] in
                let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map {
                    String($0).trimmed
                }
                guard pair.count == 2, pair[0].range(of: "^[A-Za-z0-9_]{1,48}$", options: .regularExpression) != nil,
                    keys.insert(pair[0]).inserted, pair[1].count <= 2000
                else { throw Failure("请按“字段名=内容”逐行输入，字段名不可重复。") }
                return ["key": pair[0], "value": pair[1]]
            }
            return ["action": "fill_word_template", "fields": fields]
        case "pptx":
            guard (1...12).contains(lines.count) else { throw Failure("请填写 1 至 12 页幻灯片。") }
            let slides = try lines.map { line -> Fields in
                let parts = line.components(separatedBy: "|").map(\.trimmed)
                guard (2...9).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.count <= 220 }),
                    parts[0].count <= 200
                else {
                    throw Failure("每页需要标题和 1 至 8 个要点，用 | 隔开。")
                }
                return ["title": parts[0], "bullets": Array(parts.dropFirst())]
            }
            return ["action": "create_slides", "layout_index": layout, "slides": slides]
        default: throw Failure("文件格式不支持。")
        }
    }
    static func request(_ items: [Self], ext: String) throws -> Fields {
        guard (1...4).contains(items.count) else { throw Failure("一次可生成 1 至 4 份文件。") }
        if items.count == 1 { return try items[0].operation(ext) }
        let outputs = try items.enumerated().map { index, item -> Fields in
            ["key": "result_\(index+1)", "operation": try item.operation(ext)]
        }
        return ["action": "publish_batch", "items": outputs]
    }
}

struct LocalFile: Identifiable {
    var id = identifier()
    let name: String
    let bytes: Data
    var ext: String { (name as NSString).pathExtension.lowercased() }
    var mime: String {
        switch ext {
        case "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        case "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        case "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        case "pdf": "application/pdf"
        case "mp4": "video/mp4"
        case "mp3": "audio/mpeg"
        case "wav": "audio/wav"
        case "mov": "video/quicktime"
        case "m4a": "audio/mp4"
        default: "text/plain"
        }
    }
    var media: Bool { mime.hasPrefix("video/") || mime.hasPrefix("audio/") }
}

extension Service {
    func sendFile(_ file: LocalFile, room: Room) async throws -> JSON {
        if room.channel == .havi {
            let path = "/havi/attachments?filename=" + file.name.escaped + "&client_request_id=" + file.id.escaped
            var req = try request(path, method: "POST")
            req.httpBody = file.bytes
            req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            return try JSON(data: await download(req))
        }
        guard room.channel == .cloud && !room.id.isEmpty else { throw Failure("请在云端会话中上传文件。") }
        if file.media {
            var req = try request(
                "/haivos/attachments?file_name=" + file.name.escaped + "&conversation_id=" + room.id.escaped,
                method: "POST")
            req.httpBody = file.bytes
            req.setValue(file.mime, forHTTPHeaderField: "Content-Type")
            req.timeoutInterval = 300
            return try Self.decode(await download(req), cloud: true)
        }
        return try await call(
            "/haivos/attachments",
            [
                "conversation_id": room.id, "file_name": file.name, "mime_type": file.mime,
                "data_base64": file.bytes.base64EncodedString(),
            ])
    }
}
