import Foundation

// Shared measurements for native Markdown, streaming text and formula pages.
// The OS scale and the app's reading preference are independent.
struct ReplyTypography: Equatable {
    static let defaultBody = 17.0
    static let defaultCode = 14.0
    var bodySize: CGFloat
    var scale: CGFloat
    var spacing: CGFloat
    var havi = false
    static let inlineRatio: CGFloat = 0.92
    var body: CGFloat { bodySize * scale }
    var secondary: CGFloat { max(14, bodySize - 1) * scale }
    var spaceScale: CGFloat { min(1.55, max(0.9, body / Self.defaultBody)) }
    var column: CGFloat { min(740, max(560, body * 41)) }

    func size(level: Int, cell: Bool = false) -> CGFloat {
        if cell { return secondary }
        guard level > 0 else { return body }
        return (level == 1 ? 22 : level == 2 ? 20 : 18) * body / Self.defaultBody
    }

    func lineHeight(level: Int, cell: Bool = false, natural: CGFloat) -> CGFloat {
        let standard = level == 0 ? body * 1.5 : size(level: level) * 1.3
        let height = cell ? secondary * 1.4 : (havi && level == 0 ? 1.49 * body : standard)
        // Spacing is an adjustment around the default. Fallback fonts
        // always retain at least their natural line height.
        let adjustment = level > 0 ? 0 : (spacing - 5) * scale
        return max(natural, height + adjustment)
    }
}

enum PreviewLanguage: String {
    case html, svg, css, js, ts, jsx, tsx, mermaid, vega, vegaLite

    init?(tag: String, code: String) {
        guard code.utf8.count <= 150_000, !code.trimmed.isEmpty else { return nil }
        let tag = tag.lowercased().split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
        switch tag {
        case "html", "xhtml": self = .html
        case "svg": self = .svg
        case "xml", "", "plain":
            let markup = code.lowercased()
            guard markup.contains("<svg"), markup.contains("</svg>") else { return nil }
            self = .svg
        case "css": self = .css
        case "js", "javascript", "mjs", "cjs": self = .js
        case "ts", "mts", "cts", "typescript": self = .ts
        case "react", "jsx": self = .jsx
        case "tsx": self = .tsx
        case "mermaid": self = .mermaid
        case "vega": self = .vega
        case "vegalite", "vega-lite": self = .vegaLite
        default: return nil
        }
    }

    var asset: String? {
        switch self {
        case .js, .ts, .jsx, .tsx: "ScriptKit"
        case .mermaid: "DiagramKit"
        case .vega, .vegaLite: "ChartKit"
        default: nil
        }
    }


    // Escape a double-quoted srcdoc attribute in one pass. Only the bundled
    // script needs a second layer of escaping for the HTML script terminator.
    private static func appendAttribute(_ text: String, script: Bool = false, to output: inout [UInt8]) {
        let ampersand = UInt8(ascii: "&")
        let quote = UInt8(ascii: "\"")
        let lessThan = UInt8(ascii: "<")
        var text = text
        text.withUTF8 { bytes in
            var start = 0
            for i in bytes.indices {
                let byte = bytes[i]
                guard byte == ampersand || byte == quote || byte == lessThan else { continue }
                output.append(contentsOf: bytes[start..<i])
                if byte == ampersand { output.append(contentsOf: "&amp;".utf8) }
                else if byte == quote { output.append(contentsOf: "&quot;".utf8) }
                else {
                    output.append(contentsOf: "&lt;".utf8)
                    if script, i + 8 <= bytes.count, bytes[i + 1] == UInt8(ascii: "/"),
                       bytes[(i + 2)..<(i + 8)].elementsEqual("script".utf8, by: { ($0 | 0x20) == $1 }) {
                        output.append(UInt8(ascii: "\\"))
                    }
                }
                start = i + 1
            }
            output.append(contentsOf: bytes[start...])
        }
    }

    // All submitted material stays inside an opaque-origin frame. No native handlers
    // are installed in this web view. Only the formula view can report its height.
    func document(code: String, runtime: String = "") -> String {
        let policy = """
        default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:;
        font-src data:; media-src data: blob:; connect-src 'none'; frame-src 'none'; worker-src 'none';
        base-uri 'none'; form-action 'none'; object-src 'none'
        """
        var page = """
        <!doctype html><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(policy)">
        <meta name="referrer" content="no-referrer">
        <style>body{font:16px system-ui;margin:16px}pre{white-space:pre-wrap;overflow-wrap:anywhere}
        svg{max-width:100%}#problem{color:#ba3030}</style>
        <script>
        function logText(text,id){
          let el=document.getElementById(id)
          if(!el){el=document.createElement('pre');el.id=id;(document.body||document.documentElement).append(el)}
          el.textContent=(el.textContent+String(text)+'\\n').slice(-16000)
        }
        window.addEventListener('error',e=>logText(e.message||'资源无法加载','problem'))
        window.addEventListener('unhandledrejection',e=>logText(e.reason,'problem'))
        window.addEventListener('securitypolicyviolation',e=>{if(/^https?:/.test(e.blockedURI))logText('离线预览已阻止外部资源','problem')})
        </script>
        """
        var output = [UInt8]()
        output.reserveCapacity(runtime.utf8.count + code.utf8.count + 2048)
        let outer = """
        <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>body{margin:0}iframe{position:fixed;inset:0;border:0;width:100%;height:100%}</style>
        <iframe title="离线预览" sandbox="allow-scripts" referrerpolicy="no-referrer" srcdoc="
        """
        output.append(contentsOf: outer.utf8)
        switch self {
        case .html, .svg:
            page += code
        case .css:
            page += """
            <style>\(code)</style><main><h1>样式预览</h1><div class="card"><p>正文与 <a href="#">链接</a></p>
            <button class="btn">按钮</button> <input placeholder="输入框"></div></main>
            """
        default:
            let source = Data(code.utf8).base64EncodedString()
            page += #"<div id="root"></div><script>"#
            Self.appendAttribute(page, to: &output)
            Self.appendAttribute(runtime, script: true, to: &output)
            page = """
            </script>
            <script>
            console.log=(...args)=>logText(args.map(x=>typeof x==='object'?JSON.stringify(x):String(x)).join(' '),'output')
            console.error=(...args)=>logText(args.join(' '),'problem')
            const source=new TextDecoder().decode(Uint8Array.from(atob('\(source)'),c=>c.charCodeAt(0)))
            window.renderPreview(source,'\(rawValue)')
            </script>
            """
        }
        Self.appendAttribute(page, to: &output)
        output.append(contentsOf: "\"></iframe>".utf8)
        return String(decoding: output, as: UTF8.self)
    }
}

enum ReplyFormula {
    static func needsTypesetting(_ text: String) -> Bool {
        guard text.utf8.count <= 100_000 else { return false }
        guard text.contains("$") || text.contains("\\(") || text.contains("\\[") else { return false }
        // Match the renderer's single-dollar rules without mounting WebKit
        // for prices, literal code samples or Markdown link destinations.
        var input = text[...]
        var ticks = 0
        var dollar: String.Index?
        while let c = input.first {
            let at = input.startIndex
            input.removeFirst()
            if c == "`" {
                let run = input.prefix { $0 == c }.count + 1
                input = input.dropFirst(run - 1)
                if ticks == run { ticks = 0 } else if ticks == 0 { ticks = run }
                continue
            }
            if ticks != 0 { continue }
            if c == "\\" {
                if input.first == "(" || input.first == "[" { return true }
                input = input.dropFirst()
            } else if c == "]", input.first == "(", let close = StreamingInline.destinationEnd(input.dropFirst()) {
                input = input[close...].dropFirst()
            } else if c == "$" {
                if input.first == "$" { return true }
                if let start = dollar, start < at, !text[text.index(before: at)].isWhitespace,
                   input.first?.isNumber != true { return true }
                dollar = input.first?.isWhitespace == false ? input.startIndex : nil
            }
        }
        return false
    }

    static func document(runtime: String) -> String {
        """
        <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; font-src data:;
          style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <style>
        \(Palette.embeddedStyle)
        body{margin:0;background:transparent;font-family:-apple-system,system-ui;
        overflow-wrap:anywhere;-webkit-text-size-adjust:none}#math{display:flow-root;letter-spacing:.1px}
        #math .katex{font-size:1.12em;letter-spacing:normal}
        #math .katex-display{margin:.45em 0;overflow:auto hidden;padding:4px 0}
        #math .katex-display>.katex{min-width:max-content}
        code{font-family:ui-monospace,Menlo,monospace;font-size:\(ReplyTypography.inlineRatio)em;background:var(--panel);border-radius:4px}
        </style><div id="math"></div><script>\(runtime)</script>
        """
    }
}
