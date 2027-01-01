import SwiftUI

struct BulkImportSheet: View {
    @Environment(\.clusterAccent) private var accent
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss

    @State private var input = ""
    @State private var format: ImportFormat = .env
    @State private var mode: ImportMode = .merge
    @State private var parsedPairs: [(String, String)] = []
    @State private var parseError: String?

    enum ImportFormat: String, CaseIterable {
        case env = ".env"
        case json = "JSON"
    }

    enum ImportMode: String, CaseIterable {
        case merge = "Merge"
        case replace = "Replace"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack {
                Image(systemName: "square.and.arrow.down")
                    .foregroundStyle(accent)
                Text("Bulk Import").sheetTitle("Bulk Import")
                Spacer()
            }

            // Format + Mode pickers
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    formatPicker
                    modePicker
                    modeHint
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 16) {
                        formatPicker
                        modePicker
                    }
                    modeHint
                }
                VStack(alignment: .leading, spacing: 10) {
                    formatPicker
                    modePicker
                    modeHint
                }
            }

            // Input
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Paste data")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.text2)
                    Spacer()
                    if !input.isEmpty {
                        Text(verbatim: "\(input.components(separatedBy: "\n").count) lines")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.text3)
                    }
                }
                TextEditor(text: $input)
                    .tracklessScrollBar()
                    .font(.system(size: 13.5, design: .monospaced))
                    .frame(minHeight: 60, idealHeight: 160, maxHeight: 160)
                    .padding(4)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    .scrollContentBackground(.hidden)
                    .onChange(of: input) { _, _ in parseInput() }
                    .onChange(of: format) { _, _ in parseInput() }
            }

            // The preview keeps its room from the start: a sheet doesn't grow
            // with its content, so an area that came with the first paste
            // pushed the buttons out of the window.
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: parsedPairs.isEmpty ? "Preview" : "Preview of \(parsedPairs.count) key\(parsedPairs.count == 1 ? "" : "s")")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.text2)

                ScrollView { preview.frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(minHeight: 60, idealHeight: 150, maxHeight: 150)
                    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 6))
            }

            // Actions
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(Theme.SoftPill())
                    .keyboardShortcut(.cancelAction)
                Button(parsedPairs.isEmpty ? "Import" : "Import \(parsedPairs.count) Key\(parsedPairs.count == 1 ? "" : "s")") {
                    state.bulkImport(pairs: parsedPairs, replace: mode == .replace)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(Theme.PrimaryPill())
                .disabled(parsedPairs.isEmpty)
            }
            .rowPart("sheet buttons")
        }
        .sheetFrame(width: 600)
    }

    private var formatPicker: some View {
        Picker("Format", selection: $format) {
            ForEach(ImportFormat.allCases, id: \.self) { f in
                Text(f.rawValue).tag(f)
            }
        }
        .pickerStyle(.segmented)
        .fixedSize()
    }

    private var modePicker: some View {
        Picker("Mode", selection: $mode) {
            ForEach(ImportMode.allCases, id: \.self) { m in
                Text(m.rawValue).tag(m)
            }
        }
        .pickerStyle(.segmented)
        .fixedSize()
    }

    private var modeHint: some View {
        Text(mode == .merge ? "Keeps your other keys" : "Removes your other keys")
            .font(.system(size: 12))
            .foregroundStyle(Theme.text2)
            .fixedSize()
            .rowPart("mode hint")
    }

    @ViewBuilder
    private var preview: some View {
        if let error = parseError {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Theme.bad)
                .padding(8)
        } else if parsedPairs.isEmpty {
            Text("The keys found in your data appear here.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.text3)
                .padding(8)
        } else {
            LazyVStack(spacing: 2) {
                ForEach(parsedPairs, id: \.0) { key, value in
                    HStack {
                        Text(key)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(minWidth: 120, maxWidth: 260, alignment: .leading)
                        Text("=")
                            .foregroundStyle(Theme.text3)
                        // Covered like every value; what was pasted can be
                        // read in the field above.
                        Text(KVRow.mask(value))
                            .accessibilityLabel("Value hidden for \(key)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func parseInput() {
        parseError = nil
        parsedPairs = []
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return }

        switch format {
        case .env:
            parsedPairs = parseEnv(trimmed)
        case .json:
            parsedPairs = parseJSON(trimmed)
        }
    }

    private func parseEnv(_ text: String) -> [(String, String)] {
        // The same parser Export's output is written for, so an exported .env
        // imports back unchanged — multi-line values included.
        let result = EnvExport.parse(text)
        if result.isEmpty && !text.isEmpty {
            parseError = "No valid KEY=VALUE pairs found"
        }
        return result
    }

    private func parseJSON(_ text: String) -> [(String, String)] {
        do {
            return try JSONImport.parse(text)
        } catch {
            parseError = error.localizedDescription
            return []
        }
    }
}

/// Reads a flat JSON object as key/value text, or says which key it can't.
enum JSONImport {
    enum Failure: LocalizedError, Equatable {
        case notAnObject
        case unsupported(key: String, kind: String)

        var errorDescription: String? {
            switch self {
            case .notAnObject:
                return "Invalid JSON — expected { \"key\": \"value\" }"
            case .unsupported(let key, let kind):
                return "\"\(key)\" is \(kind). Only text, numbers, true and false can be imported."
            }
        }
    }

    static func parse(_ text: String) throws -> [(String, String)] {
        // Checked as written first, then read with its numbers quoted, so that
        // 1.10 or a 20-digit id arrives as typed and not as a rounded number.
        guard (try? JSONSerialization.jsonObject(with: Data(text.utf8))) is [String: Any],
              let json = try? JSONSerialization.jsonObject(with: Data(quotingNumbers(text).utf8)) as? [String: Any]
        else { throw Failure.notAnObject }

        return try json.sorted(by: { $0.key < $1.key }).map { key, value in
            switch value {
            case let string as String: return (key, string)
            case let bool as Bool: return (key, bool ? "true" : "false")
            case is NSNull: throw Failure.unsupported(key: key, kind: "null")
            case is [Any]: throw Failure.unsupported(key: key, kind: "a list")
            default: throw Failure.unsupported(key: key, kind: "a nested object")
            }
        }
    }

    /// Valid JSON with every number outside a string put in quotes.
    private static func quotingNumbers(_ json: String) -> String {
        var out = String.UnicodeScalarView()
        var inString = false, escaped = false, inNumber = false
        for c in json.unicodeScalars {
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if inNumber {
                if !"0123456789+-.eE".unicodeScalars.contains(c) { out.append("\""); inNumber = false }
            } else if c == "\"" {
                inString = true
            } else if "-0123456789".unicodeScalars.contains(c) {
                out.append("\""); inNumber = true
            }
            out.append(c)
        }
        return String(out)
    }
}

// MARK: - Export Sheet
