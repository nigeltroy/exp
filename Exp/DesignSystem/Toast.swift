import SwiftUI

/// A short confirmation at the bottom of the screen, optionally with Undo ("Thanks. Hay was removed.").
struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    var text: String
    /// Shown as an "Undo" capsule when set.
    var undo: (@MainActor () -> Void)?
    /// How long it shows, when longer than the usual 4 s.
    var duration: Duration?
    /// Undo as plain #AEB9FF text instead of a capsule.
    var plainUndo = false

    static func == (lhs: ToastMessage, rhs: ToastMessage) -> Bool { lhs.id == rhs.id }
}

/// Dark pill: 16 pt side insets, 104 pt above the bottom, min height 52, radius 26, padding 10 by 16,
/// rgba(11,15,46,0.94), white Inter 15, a #7CE0A3 checkmark, and an Undo capsule (34 tall, white at 14%).
struct ToastView: View {
    let toast: ToastMessage
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color(hex: 0x7CE0A3))
            Text(toast.text)
                .font(.body(15, relativeTo: .subheadline))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
            if toast.undo != nil {
                Button("Undo", action: onUndo)
                    .font(.body(15, weight: .semibold, relativeTo: .subheadline))
                    .foregroundStyle(toast.plainUndo ? Color(hex: 0xAEB9FF) : .white)
                    .padding(.horizontal, toast.plainUndo ? 0 : 14)
                    .frame(height: 34)
                    .background(.white.opacity(toast.plainUndo ? 0 : 0.14), in: .capsule)
                    .contentShape(.rect.inset(by: -5))
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("toast.undo")
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .background(Color.ink.opacity(0.94), in: .rect(cornerRadius: 26, style: .continuous))
        // The element's frame is the visible capsule, before the outer padding.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("toast")
        .padding(.horizontal, 16)
        .padding(.bottom, 104)
    }
}

/// Shows `AppModel.toast`. Display only: AppModel times it and announces it.
/// The app's overlay steps aside while a sheet has its own, so the toast shows once, over the sheet.
struct ToastOverlay: ViewModifier {
    @Environment(AppModel.self) private var model
    let inSheet: Bool

    private var shown: ToastMessage? {
        inSheet || model.sheetToastHosts == 0 ? model.toast : nil
    }

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let toast = shown {
                ToastView(toast: toast) {
                    toast.undo?()
                    model.toast = nil
                }
                // 104 pt from the screen's bottom edge, not from above the home indicator.
                .frame(maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea(.container, edges: .bottom)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth, value: shown)
        .onAppear { if inSheet { model.sheetToastHosts += 1 } }
        .onDisappear { if inSheet { model.sheetToastHosts -= 1 } }
    }
}

extension View {
    /// `inSheet: true` on a sheet's content: its toasts then show over the sheet instead of behind it.
    func toastOverlay(inSheet: Bool = false) -> some View { modifier(ToastOverlay(inSheet: inSheet)) }
}
