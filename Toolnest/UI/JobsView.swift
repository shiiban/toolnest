import SwiftUI

struct JobsView: View {
    @Environment(JobCenter.self) private var jobs
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button { state.sidebar = .home } label: {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help("All Tools")
                .keyboardShortcut("[", modifiers: .command)
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 18))
                Text("Jobs").font(.title3.weight(.semibold))
                Spacer()
                Button("Clear Finished") { jobs.clearFinished() }
                    .buttonStyle(.glass)
                    .disabled(jobs.jobs.allSatisfy(\.isRunning))
            }
            .padding(.horizontal, 6).padding(.top, 4)
            Text("Tools keep working in the background while you use others. Progress also shows on the Dock icon.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
            if jobs.jobs.isEmpty {
                ContentUnavailableView("No jobs yet", systemImage: "clock", description: Text("Run any tool and it shows up here."))
                    .padding(.top, 40)
            } else {
                ForEach(jobs.jobs) { JobRow(job: $0) }
            }
        }
    }
}

struct JobRow: View {
    let job: Job
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ToolIcon(tool: job.toolID.tool, size: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(job.title).lineLimit(1).truncationMode(.middle)
                switch job.status {
                case .running:
                    if let p = job.progress {
                        ProgressView(value: p)
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                    if !job.detail.isEmpty { Text(job.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                case .finished(let url):
                    Label(url?.lastPathComponent ?? "Done", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(.green)
                case .failed(let message):
                    Text(message).font(.caption).foregroundStyle(.red).textSelection(.enabled).lineLimit(4)
                case .cancelled:
                    Text("Cancelled").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            switch job.status {
            case .running:
                Button("Stop") { job.cancel() }
            case .finished(let url?):
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                if !url.hasDirectoryPath { Button("Open") { NSWorkspace.shared.open(url) } }
            default:
                Button("Open Tool") { state.open(job.toolID) }
            }
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.panelStroke))
    }
}
