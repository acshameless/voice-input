import AppKit
import SwiftUI

/// Compact, always-available Atelier Draft Pad ("青竹传音符").
/// Automatically appears when the user switches windows mid-transcription (so text is NEVER lost),
/// and can also be summoned anytime from the Menu Bar to view, edit, or re-copy the latest transcript.
@MainActor
public final class FloatingDraftPanel {
    private var panel: NSPanel?
    private let viewModel = DraftPadViewModel()
    private var autoDismissTask: Task<Void, Never>?
    private var showGeneration: UInt64 = 0

    public init() {}

    public func show(text: String, notice: String, autoDismissSeconds: TimeInterval = 2.4) {
        autoDismissTask?.cancel()
        showGeneration &+= 1
        let capturedGen = showGeneration

        viewModel.text = text
        viewModel.notice = notice
        viewModel.copied = false

        if panel == nil {
            let hosting = NSHostingController(rootView: DraftPadView(
                vm: viewModel,
                onHoverChanged: { [weak self] hovering in
                    if hovering {
                        self?.cancelAutoDismiss()
                    } else {
                        self?.scheduleAutoDismiss(after: 1.6)
                    }
                },
                onCopy: { [weak self] in self?.copyCurrentText() },
                onClear: { [weak self] in self?.clearAndHide() },
                onClose: { [weak self] in self?.hide() }
            ))

            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 430, height: 172),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.isMovableByWindowBackground = true
            p.contentViewController = hosting
            self.panel = p
        }

        positionBottomCenter()
        panel?.alphaValue = 0
        panel?.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel?.animator().alphaValue = 1.0
        }

        // Automatically dismiss after the user sees it; restarts cleanly when hover ends
        scheduleAutoDismiss(after: autoDismissSeconds)
    }

    public func scheduleAutoDismiss(after seconds: TimeInterval) {
        autoDismissTask?.cancel()
        let capturedGen = showGeneration
        autoDismissTask = Task { @MainActor [weak self] in
            let nanos = UInt64(max(0.6, seconds) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard let self = self, !Task.isCancelled, self.showGeneration == capturedGen else { return }
            self.hide()
        }
    }

    public func cancelAutoDismiss() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
    }

    public func hide() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        guard let p = panel, p.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            p.animator().alphaValue = 0.0
        }, completionHandler: {
            Task { @MainActor in
                p.orderOut(nil)
                p.alphaValue = 1.0
            }
        })
    }

    private func copyCurrentText() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(viewModel.text, forType: .string)
        viewModel.copied = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            self?.hide()
        }
    }

    private func clearAndHide() {
        viewModel.text = ""
        hide()
    }

    private func positionBottomCenter() {
        guard let p = panel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = round(visible.midX - p.frame.width / 2.0)
        let y = round(visible.minY + 142)
        p.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

@MainActor
private final class DraftPadViewModel: ObservableObject {
    @Published var text: String = ""
    @Published var notice: String = ""
    @Published var copied: Bool = false
}

private struct DraftPadView: View {
    @ObservedObject var vm: DraftPadViewModel
    let onHoverChanged: (Bool) -> Void
    let onCopy: () -> Void
    let onClear: () -> Void
    let onClose: () -> Void

    private let emerald = Color(red: 13/255, green: 53/255, blue: 46/255)
    private let goldBright = Color(red: 231/255, green: 201/255, blue: 131/255)
    private let ivory = Color(red: 248/255, green: 243/255, blue: 232/255)
    private let statusGreen = Color(red: 47/255, green: 168/255, blue: 102/255)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "scroll.fill")
                    .font(.system(size: 11))
                    .foregroundColor(goldBright)
                Text("青竹传音符")
                    .font(.system(size: 12, weight: .bold, design: .serif))
                    .foregroundColor(goldBright)
                Text("· \(vm.notice)")
                    .font(.system(size: 11))
                    .foregroundColor(ivory.opacity(0.75))
                    .lineLimit(1)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(ivory.opacity(0.7))
                }
                .buttonStyle(.plain)
            }

            TextEditor(text: $vm.text)
                .font(.system(size: 13.5))
                .foregroundColor(ivory)
                .scrollContentBackground(.hidden)
                .frame(height: 78)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.24))
                )

            HStack(spacing: 8) {
                Text("可直接编辑、删除，或 ⌘V 粘贴")
                    .font(.system(size: 10.5))
                    .foregroundColor(ivory.opacity(0.65))
                Spacer()
                Button(action: onClear) {
                    Text("删除")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                        .foregroundColor(ivory.opacity(0.85))
                }
                .buttonStyle(.plain)

                Button(action: onCopy) {
                    HStack(spacing: 4) {
                        Image(systemName: vm.copied ? "checkmark" : "doc.on.doc")
                        Text(vm.copied ? "已复制" : "复制")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(vm.copied ? statusGreen : goldBright))
                    .foregroundColor(vm.copied ? ivory : emerald)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 430, height: 172)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(emerald.opacity(0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(goldBright.opacity(0.55), lineWidth: 1)
        )
        .onHover { hovering in
            onHoverChanged(hovering)
        }
    }
}
