import AppKit
import SwiftUI

/// Hover state shared between the AppKit tracking area and the SwiftUI content.
@MainActor @Observable
final class ToastHover {
    var isHovered = false
    /// Set by the double-tap Shift shortcut: the Keep button flashes before the toast goes.
    var keepFlash = false
    /// This is the toast double-tap Shift would keep, so its Keep button shows the shortcut.
    var showsShortcut = false
}

/// Laid out to match a macOS alert-style notification. Measured from a Tahoe screenshot (2x):
/// 344 x 72 pt card, ~20 pt corners, 32 pt icon 13 pt from the edge, text 13 pt (title semibold, body
/// regular, 16 pt line pitch) starting 58 pt in.
/// Lets a toast's icon be swapped for a real preview after it is already on screen.
@MainActor @Observable
final class ToastPreview {
    var image: NSImage?
}

struct ToastView: View {
    static let width: CGFloat = 344
    static let radius: CGFloat = 20
    static let actionWidth: CGFloat = 92

    let model: ToastModel
    let hover: ToastHover
    let preview: ToastPreview
    let onKeep: () -> Void
    let onSecond: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            HStack(alignment: .top, spacing: 13) {
                icon
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(bodyText)
                        .font(.system(size: 13))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, 13)
            .padding(.trailing, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onDrag { NSItemProvider(contentsOf: model.fileURL) ?? NSItemProvider() }

            // Alert-style action column: two flat cells split by hairlines.
            Rectangle().fill(.separator).frame(width: 0.5)
            VStack(spacing: 0) {
                actionCell(model.keepLabel, shortcut: hover.showsShortcut ? "⇧⇧" : nil, flash: hover.keepFlash, onKeep)
                Rectangle().fill(.separator).frame(height: 0.5)
                actionCell(model.secondLabel, onSecond)
            }
            .frame(width: Self.actionWidth)
        }
        .frame(width: Self.width)
        .frame(minHeight: 60)
        .glassEffect(.regular, in: .rect(cornerRadius: Self.radius))
        .overlay(alignment: .topLeading) {
            if hover.isHovered {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 20, height: 20)
                        .background(.regularMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(.separator))
                }
                .buttonStyle(.plain)
                .offset(x: -6, y: -6)
                .help("Dismiss")
            }
        }
        .padding(8)
    }

    @ViewBuilder private var icon: some View {
        if let image = preview.image {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.separator))
        } else if let placeholder = model.placeholder {
            Text(placeholder)
                .font(.system(size: 27))
                .frame(width: 32, height: 32)
        } else {
            Image(nsImage: NSWorkspace.shared.icon(forFile: model.fileURL.path))
                .resizable()
                .frame(width: 32, height: 32)
        }
    }

    private func actionCell(_ label: String, shortcut: String? = nil, flash: Bool = false,
                            _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.system(size: 13))
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Double-tap Shift")
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .scaleEffect(flash ? 1.12 : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(ToastActionStyle())
        // The Keep cell is the card's top-right corner, so the flash follows its curve (no clipping, which
        // changes how the glass renders the text).
        .background {
            if flash { UnevenRoundedRectangle(topTrailingRadius: Self.radius).fill(Color.accentColor.opacity(0.4)) }
        }
        .animation(.easeOut(duration: 0.12), value: flash)
        .overlay { if flash { SparkleBurst() } }
    }

    private var title: String { model.fileURL.lastPathComponent }

    /// "will be trashed after 14 days" shown as a sentence under the filename title.
    private var bodyText: String {
        guard model.message.hasPrefix(title) else { return model.message }
        let rest = model.message.dropFirst(title.count).trimmingCharacters(in: .whitespaces)
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }
}

private struct ToastActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .background(configuration.isPressed ? Color.primary.opacity(0.12) : .clear)
    }
}

/// A short burst of sparkles radiating from the centre of whatever it overlays.
private struct SparkleBurst: View {
    @State private var progress: CGFloat = 0

    private static let sparks: [(angle: Double, distance: CGFloat, size: CGFloat, color: Color)] = [
        (0, 34, 11, .yellow), (32, 26, 8, .white), (70, 38, 10, .orange), (105, 24, 7, .yellow),
        (140, 34, 11, .white), (178, 28, 8, .yellow), (215, 38, 10, .white), (250, 26, 7, .orange),
        (285, 34, 11, .yellow), (325, 24, 8, .white),
    ]

    var body: some View {
        ZStack {
            ForEach(Self.sparks.indices, id: \.self) { i in
                let s = Self.sparks[i]
                let radians = s.angle * .pi / 180
                let dx = CGFloat(cos(radians)) * s.distance * progress
                let dy = CGFloat(sin(radians)) * s.distance * progress
                let fade = 1.0 - Double(progress * progress)
                Image(systemName: "sparkle")
                    .font(.system(size: s.size, weight: .bold))
                    .foregroundStyle(s.color)
                    .scaleEffect(0.3 + progress * 0.9)
                    .rotationEffect(.degrees(Double(progress) * 70))
                    .offset(x: dx, y: dy)
                    .opacity(fade)
            }
        }
        .allowsHitTesting(false)
        .onAppear { withAnimation(.easeOut(duration: 0.5)) { progress = 1 } }
    }
}
