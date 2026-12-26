import SwiftUI

/// The first port's forward, under the service's name: its button or address and
/// the path field on one line, an error on a line of its own.
struct ServiceForwardLine: View {
    let forward: PortForward?
    let start: () -> Void
    let stop: () -> Void
    let open: () -> Void
    /// Names the port the path is remembered for.
    let pathField: PortForwardPathField

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The field takes the rest of the line. With less than 120 left it
            // stands under the button.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    control.layoutPriority(1)
                    field
                }
                VStack(alignment: .leading, spacing: 8) {
                    control
                    field
                }
            }
            if forward?.status == .failed, let reason = forward?.error {
                Text(verbatim: reason)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.text2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .rowPart("forward error")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var field: some View {
        pathField
            .rowPart("forward field")
            .frame(minWidth: 120, idealWidth: 120, maxWidth: .infinity)
    }

    @ViewBuilder
    private var control: some View {
        switch forward?.status {
        case .active: address
        case .starting:
            waiting("Starting port forward…", tip: "").accessibilityLabel("Port forward starting")
        case .reconnecting:
            waiting("Reconnecting…", tip: forward?.error ?? "The tunnel dropped and is being re-established.")
                .accessibilityLabel("Port forward reconnecting")
        case .failed:
            button("Retry port forward", icon: "arrow.clockwise", color: Theme.bad, action: start)
        case nil:
            button("Port Forward", icon: "network.badge.shield.half.filled", color: Theme.cpu, action: start)
        }
    }

    private var address: some View {
        let port = forward?.localPort ?? 0, path = PortForward.normalize(forward?.path ?? "")
        let whole = "localhost:\(String(port))\(path)"
        return HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 5) {
                    Circle().fill(Theme.ok).frame(width: 6, height: 6)
                    // Host and port are never cut, only the path.
                    HStack(spacing: 0) {
                        Text(verbatim: "localhost:\(String(port))")
                            .fixedSize()
                            .rowPart("forward host")
                        if !path.isEmpty {
                            Text(verbatim: path)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .rowPart("forward path")
                        }
                    }
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                }
                .modifier(ForwardBox(color: Theme.ok))
            }
            .buttonStyle(.plain)
            .tip("Open http://\(whole)")
            .accessibilityLabel("Open \(whole)")

            Button(action: stop) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.text2)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tip("Stop forwarding")
            .accessibilityLabel("Stop port forward")
        }
    }

    // Not a wheel: two of them took most of a processor here.
    private func waiting(_ text: String, tip: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(Theme.warn).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
        }
        .fixedSize()
        .modifier(ForwardBox(color: Theme.warn))
        .rowPart("forward button")
        .tip(tip)
    }

    private func button(_ title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .semibold, design: .monospaced))
            }
            .fixedSize()
            .modifier(ForwardBox(color: color))
        }
        .buttonStyle(.plain)
        .rowPart("forward button")
        .accessibilityLabel(title)
    }
}

/// One height for all states, so nothing below moves when the state changes.
private struct ForwardBox: ViewModifier {
    let color: Color
    func body(content: Content) -> some View {
        content
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(color.opacity(0.25), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// A service's port: always a card of the full width, with every part at the
/// same place in every state. All ports of a pane have the same form.
struct ServicePortCard: View {
    /// Below this width of the pane every port takes two lines.
    static let oneLineFrom: CGFloat = 480
    static let box: CGFloat = 58

    /// The width of a service's Target boxes. A number fits into 58; a name, up to
    /// 15 letters, is there to be read and compared, so the box grows for it.
    static func targetBox(_ ports: [ServicePort]) -> CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
        let widest = ports.map { ($0.targetPort as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return max(box, ceil(widest) + 10)
    }

    /// One form for all ports: two lines in a narrow pane, or when one line
    /// would leave the name less than 60.
    static func takesTwoLines(_ ports: [ServicePort], pane: CGFloat) -> Bool {
        let boxes = box + 16 + targetBox(ports) + (ports.contains { $0.nodePort != nil } ? 16 + box : 0)
        let name = pane - 2 * DetailMetrics.edge - 20 - boxes - 84 - 38 - 3 * 8
        return pane < oneLineFrom || name < 60
    }

    let port: ServicePort
    let forward: PortForward?
    let twoLines: Bool
    let targetBox: CGFloat
    /// Another port of the service has a node port: keep its place free here.
    var nodePorts = false
    let start: () -> Void
    let open: () -> Void

    var body: some View {
        Group {
            if twoLines {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) { name; state; transport }
                    boxes
                }
            } else {
                HStack(spacing: 8) { name; boxes; state; transport }
            }
        }
        .padding(10)
        // Never wider than the pane: a line that is too long would hold the pane's
        // measured width up, and the card would never change to two lines.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
        .background { Color.clear.rowPart("port card \(port.port)") }
    }

    private var name: some View {
        Text(verbatim: port.name)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .lineLimit(1)
            .truncationMode(.tail)
            .rowPart(port.name.isEmpty ? nil : "port name \(port.port)")
            .tip(port.name)
            .frame(minWidth: 60, maxWidth: .infinity, alignment: .leading)
    }

    private var boxes: some View {
        HStack(spacing: 3) {
            numberBox("\(port.port)", color: Theme.cpu, label: "Port")
            arrow
            numberBox(port.targetPort, color: Theme.ok, label: "Target", width: targetBox)
            if let node = port.nodePort {
                arrow
                numberBox("\(node)", color: Theme.warn, label: "Node")
            } else if nodePorts, !twoLines {
                arrow.hidden()
                Color.clear.frame(width: Self.box, height: 1)
            }
        }
        .fixedSize()
    }

    private var arrow: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 9))
            .foregroundStyle(Theme.text3)
            .frame(width: 10)
            .accessibilityHidden(true)
    }

    private func numberBox(_ value: String, color: Color, label: String, width: CGFloat = box) -> some View {
        VStack(spacing: 1) {
            Text(verbatim: value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
                .fixedSize()
                .rowPart("port \(label) \(port.port)")
            Text(label)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Theme.text3)
                .fixedSize()
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .frame(width: width)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .combine)
    }

    private var transport: some View {
        Text(verbatim: port.protocol_)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(Theme.text2)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            .rowPart("port transport \(port.port)")
            .frame(width: 38, alignment: .trailing)
    }

    /// Every state a forward can be in, always in the same column.
    private var state: some View {
        Group {
            switch forward?.status {
            case .active:
                let local = forward?.localPort ?? 0
                Button(action: open) {
                    HStack(spacing: 4) {
                        Circle().fill(Theme.ok).frame(width: 5, height: 5)
                        Text(verbatim: ":\(String(local))")
                    }
                }
                .buttonStyle(Theme.ChipButton())
                .tip("Open http://localhost:\(String(local))")
                .accessibilityLabel("Open forwarded port \(String(local)) in browser")
            case .starting:
                word("starting", Theme.text2, tip: "")
                    .accessibilityLabel("Port forward starting")
            case .reconnecting:
                word("reconnecting", Theme.warn, tip: forward?.error ?? "The tunnel dropped and is being re-established.")
                    .accessibilityLabel("Port forward reconnecting")
            case .failed:
                Button(action: start) {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9)).foregroundStyle(Theme.bad)
                        Text("retry")
                    }
                }
                .buttonStyle(Theme.ChipButton())
                .tip(forward?.error ?? "Port forward failed. Click to try again.")
                .accessibilityLabel("Port forward failed, retry")
            case nil:
                Button(action: start) { Image(systemName: "bolt.horizontal") }
                    .buttonStyle(IconButtonStyle())
                    .tip("Forward port \(String(port.port)) to a local port and open it")
                    .accessibilityLabel("Forward port \(String(port.port))")
            }
        }
        .fixedSize()
        .rowPart("port state \(port.port)")
        .frame(width: 84, height: 22, alignment: .trailing)
    }

    private func word(_ text: String, _ color: Color, tip: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(Theme.warn).frame(width: 5, height: 5)
            Text(text)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(color)
        }
        .tip(tip)
    }
}
