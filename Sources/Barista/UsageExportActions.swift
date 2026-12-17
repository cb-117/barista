import AppKit
import BaristaCore
import SwiftUI
import UniformTypeIdentifiers

private struct SharedUsage: Transferable {
    let html: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .html) { Data($0.html.utf8) }
            .suggestedFileName("Barista usage.html")
    }
}

struct UsageExportActions: View {
    let data: UsageSelection
    @Binding var names: Bool
    let privacy: Bool
    private var report: UsageExport { UsageExport(data, names: names && !privacy) }

    var body: some View {
        Menu {
            Toggle("Include project names", isOn: $names).disabled(privacy)
            Divider()
            Button("CSV…") { save(.commaSeparatedText) }
            Button("Web page…") { save(.html) }
            Button("PDF…") { save(.pdf) }
            Button("Image…") { save(.png) }
        } label: {
            Label(names && !privacy ? "Export with names" : "Export", systemImage: "arrow.down.doc")
        }.fixedSize()
        ShareLink(item: SharedUsage(html: report.html), preview: SharePreview("Barista usage", image: Image(systemName: "chart.bar"))) {
            Label(names && !privacy ? "Share with names" : "Share", systemImage: "square.and.arrow.up")
        }.fixedSize()
    }

    private func save(_ type: UTType) {
        let file = NSSavePanel()
        file.allowedContentTypes = [type]
        file.nameFieldStringValue = "Barista usage." + (type.preferredFilenameExtension ?? "html")
        guard file.runModal() == .OK, let url = file.url else { return }
        let output = report
        do {
            let bytes: Data
            switch type {
            case .commaSeparatedText: bytes = Data(output.csv.utf8)
            case .html: bytes = Data(output.html.utf8)
            case .pdf: bytes = try UsageDocument.pdf(output)
            default: bytes = try UsageDocument.png(output)
            }
            try bytes.write(to: url, options: .atomic)
        } catch { NSAlert(error: error).runModal() }
    }
}

/// Draw only the safe tabular projection. No screenshot of application windows,
/// clipboard access or temporary HTML files are needed.
@MainActor
enum UsageDocument {
    private static let width = 880
    private static let rowsPerPage = 32
    private enum Failure: LocalizedError {
        case large, drawing
        var errorDescription: String? {
            switch self {
            case .large: "This selection is too long for one image. Choose a shorter range or export a PDF."
            case .drawing: "Barista couldn’t render this report."
            }
        }
    }

    static func pdf(_ output: UsageExport) throws -> Data {
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: width, height: 970)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &bounds, nil) else { throw Failure.drawing }
        for start in stride(from: 0, to: output.rows.count, by: rowsPerPage) {
            context.beginPDFPage(nil)
            draw(context, bounds: bounds, output: output, rows: output.rows.dropFirst(start).prefix(rowsPerPage))
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    static func png(_ output: UsageExport) throws -> Data {
        let height = 128 + 26 * output.rows.count
        guard height <= 12_000 else { throw Failure.large }
        guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: image) else { throw Failure.drawing }
        draw(context.cgContext, bounds: CGRect(x: 0, y: 0, width: width, height: height),
             output: output, rows: output.rows[...])
        guard let data = image.representation(using: .png, properties: [:]) else { throw Failure.drawing }
        return data
    }

    private static func draw(_ context: CGContext, bounds: CGRect, output: UsageExport, rows: ArraySlice<[String]>) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSColor.white.setFill()
        bounds.fill()
        func text(_ string: String, at x: CGFloat, _ y: CGFloat, width: CGFloat, size: CGFloat, bold: Bool) {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            (string as NSString).draw(in: CGRect(x: x, y: bounds.height - y, width: width, height: size + 6),
                withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: bold ? .semibold : .regular),
                                 .foregroundColor: NSColor.black, .paragraphStyle: style])
        }
        text("Barista usage · \(output.range)", at: 24, 45, width: 810, size: 20, bold: true)
        text(UsageExport.note, at: 24, 68, width: 810, size: 12, bold: false)
        let columns: [CGFloat] = [24, 96, 322, 412, 494, 608, 714, 866]
        for (i, row) in ([output.headings] + rows).enumerated() {
            let y = CGFloat(102 + i * 26)
            if i.isMultiple(of: 2) {
                NSColor(calibratedRed: 1, green: 0.95, blue: 0.90, alpha: 1).setFill()
                CGRect(x: 16, y: bounds.height - y - 4, width: 848, height: 26).fill()
            }
            for (j, cell) in row.enumerated() {
                text(cell, at: columns[j], y, width: columns[j + 1] - columns[j] - 6, size: 12, bold: i == 0)
            }
        }
    }
}
