import SwiftUI

struct StatusBar: View {
    @ObservedObject var session: TerminalSession
    @ObservedObject private var settings = AppSettings.shared

    private var active: Bool { session.accessLevel > .unsupported }

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(active ? settings.palette.green : settings.palette.red)
                .frame(width: 8, height: 8)

            Text("iOS \(session.iosVersion.description)")
                .foregroundStyle(settings.palette.foreground)
                .lineLimit(1)

            Divider().frame(height: 12)

            Text(session.methodName)
                .foregroundStyle(settings.palette.cyan)
                .lineLimit(1)
                .truncationMode(.tail)

            Text(settings.terminalMode == .normal ? "normal" : "elevated")
                .foregroundStyle(settings.palette.gray)
                .lineLimit(1)

            Spacer()

            Text(session.accessLevel.badge)
                .foregroundStyle(active ? settings.palette.yellow : settings.palette.gray)
                .lineLimit(1)
        }
        .font(.system(size: 12, weight: .medium, design: .monospaced))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(red: 0.04, green: 0.05, blue: 0.06))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: 1)
        }
    }
}
