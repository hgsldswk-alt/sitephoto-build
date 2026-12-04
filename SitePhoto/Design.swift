import SwiftUI

enum Theme {
    static let ink = Color(red: 59/255, green: 47/255, blue: 37/255)
    static let gold = Color(red: 201/255, green: 147/255, blue: 46/255)
    static let orange = Color(red: 232/255, green: 105/255, blue: 44/255)
    static let paper = Color(red: 244/255, green: 238/255, blue: 226/255)
    static let text = Color(red: 42/255, green: 34/255, blue: 27/255)
    static let muted = Color(red: 122/255, green: 110/255, blue: 98/255)
    static let warning = Color(red: 252/255, green: 239/255, blue: 201/255)
    static let sage = Color(red: 226/255, green: 234/255, blue: 219/255)
    static let mist = Color(red: 225/255, green: 234/255, blue: 239/255)
}

extension View {
    func card(_ radius: CGFloat = 16) -> some View {
        background(.white, in: RoundedRectangle(cornerRadius: radius))
            .shadow(color: Theme.ink.opacity(0.08), radius: 10, x: 0, y: 4)
    }
}

struct ActionButton: View {
    let title: String
    let icon: String
    let id: String
    var background = Theme.ink
    var foreground = Color.white
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.bold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 52)
                .padding(.horizontal, 6)
                .foregroundStyle(foreground)
                .background(background, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

struct IconTile: View {
    let title: String
    let icon: String
    let id: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.subheadline.weight(.semibold))
                    .frame(width: 38, height: 38).background(color, in: RoundedRectangle(cornerRadius: 10))
                Text(title).font(.footnote.bold()).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(10).frame(maxWidth: .infinity, minHeight: 60).contentShape(Rectangle()).card()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

struct IconButton: View {
    let icon: String
    let label: String
    let id: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.title3.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

struct CameraButton: View {
    let id: String
    var size: CGFloat = 72
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "camera").font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white).frame(width: size, height: size)
                .background(Theme.gold, in: Circle())
                .overlay { Circle().strokeBorder(.white, lineWidth: 4) }
                .overlay { Circle().stroke(Theme.orange, lineWidth: 2) }
                .shadow(color: Theme.ink.opacity(0.3), radius: 9, y: 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L.t("capture.open"))
        .accessibilityIdentifier(id)
    }
}

struct TileImage: View {
    let image: UIImage?
    let width: CGFloat
    let height: CGFloat
    var radius: CGFloat = 8
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: "photo").foregroundStyle(Theme.muted).frame(maxWidth: .infinity).background(Theme.paper) }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .contentShape(RoundedRectangle(cornerRadius: radius))
        .accessibilityHidden(true)
    }
}

struct CompareSlider: View {
    let before: UIImage?
    let after: UIImage?
    var beforeLabel: String = L.t("stage.before")
    var afterLabel: String = L.t("stage.after")
    @State private var split: CGFloat = 0.5

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                if before != nil && after != nil {
                    TileImage(image: before, width: size.width, height: size.height, radius: 0)
                    TileImage(image: after, width: size.width, height: size.height, radius: 0)
                        .mask(alignment: .trailing) { Rectangle().frame(width: size.width * (1 - split)) }
                    Rectangle().fill(.white).frame(width: 3).position(x: split * size.width, y: size.height / 2)
                    Image(systemName: "chevron.left.chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.ink).frame(width: 36, height: 36)
                        .background(.white, in: Circle())
                        .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                        .position(x: split * size.width, y: size.height / 2)
                } else {
                    HStack(spacing: 0) {
                        TileImage(image: before ?? after, width: size.width / 2, height: size.height, radius: 0)
                        ZStack {
                            Theme.paper
                            Canvas { context, canvas in
                                for x in stride(from: -canvas.height, through: canvas.width, by: 16) {
                                    var path = Path()
                                    path.move(to: CGPoint(x: x, y: canvas.height))
                                    path.addLine(to: CGPoint(x: x + canvas.height, y: 0))
                                    context.stroke(path, with: .color(Theme.gold.opacity(0.13)), lineWidth: 7)
                                }
                            }
                            Text(L.t("home.beforeHint")).font(.footnote.weight(.semibold))
                                .foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(12)
                        }
                        .frame(width: size.width / 2)
                    }
                }
                HStack(alignment: .bottom) {
                    badge(beforeLabel)
                    Spacer()
                    if after != nil && before != nil { badge(afterLabel) }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(8)
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged {
                guard self.after != nil && self.before != nil else { return }
                self.split = min(0.92, max(0.08, $0.location.x / size.width))
            })
        }
        .frame(height: 214)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.t("report.compare"))
        .accessibilityValue(Text(Double(split).formatted(.percent.precision(.fractionLength(0)))))
        .accessibilityAdjustableAction {
            switch $0 {
            case .increment: self.split = min(0.92, self.split + 0.1)
            case .decrement: self.split = max(0.08, self.split - 0.1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("home.compare")
    }

    private func badge(_ title: String) -> some View {
        Text(title).font(.caption2.bold()).foregroundStyle(.white).padding(5)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct Tape: View {
    let progress: Double
    let title: String

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .trailing) {
                Theme.gold.opacity(0.45)
                HStack(spacing: 0) {
                    Theme.orange.opacity(0.35).frame(width: geo.size.width * progress)
                    Spacer(minLength: 0)
                }
                Canvas { context, size in
                    for x in stride(from: CGFloat(3), to: size.width, by: 9) {
                        var path = Path()
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: 7))
                        context.stroke(path, with: .color(Theme.ink), lineWidth: 1)
                    }
                }
                Text(title).font(.caption2.bold()).lineLimit(1)
                    .padding(.horizontal, 5).background(Theme.warning, in: RoundedRectangle(cornerRadius: 3))
                    .padding(.trailing, 4)
            }
        }
        .frame(height: 22)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.gold) }
    }
}
