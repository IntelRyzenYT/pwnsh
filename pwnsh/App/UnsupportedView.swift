import SwiftUI

struct UnsupportedView: View {
    let version: IOSVersion
    @ObservedObject private var settings = AppSettings.shared

    private let repoURL = URL(string: "https://github.com/alolaxd/pwnsh")!

    var body: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "lock.slash")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(settings.palette.red)

            Text("No method available")
                .font(.system(size: 22, weight: .semibold, design: .monospaced))
                .foregroundStyle(settings.palette.foreground)

            Text("iOS \(version.detailedDescription) isn't supported by any\ncurrently integrated access method.")
                .multilineTextAlignment(.center)
                .font(.system(size: 15, design: .monospaced))
                .foregroundStyle(settings.palette.gray)
                .fixedSize(horizontal: false, vertical: true)

            Text("Check back later - new methods are added as\nthey're published for newer builds.")
                .multilineTextAlignment(.center)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(settings.palette.gray.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)

            Link(destination: repoURL) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.right.square")
                    Text("project on GitHub")
                }
                .font(.system(size: 14, weight: .medium, design: .monospaced))
                .foregroundStyle(settings.palette.cyan)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .padding(.top, 8)

            Spacer()

            Text("pwnsh")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(settings.palette.gray)
                .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
        .background(settings.palette.background)
        .preferredColorScheme(.dark)
    }
}
