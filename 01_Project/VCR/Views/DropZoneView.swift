import SwiftUI

struct DropZoneView: View {
    var viewModel: MainViewModel

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "film.stack")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)

            Text("Drop video files here")
                .font(.title2)
                .foregroundStyle(.secondary)

            Text("or click Add Files to get started")
                .font(.subheadline)
                .foregroundStyle(.tertiary)

            if !viewModel.entries.isEmpty {
                Text("Select a file from the sidebar to view details")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}
