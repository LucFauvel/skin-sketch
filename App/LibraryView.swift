import SwiftUI

struct LibraryView: View {
    @Environment(ProjectStore.self) private var store
    @State private var path: [UUID] = []
    @State private var naming = false
    @State private var name = ""
    @State private var deleting: TattooProject?
    @State private var error: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(store.projects) { project in
                    NavigationLink(value: project.id) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(project.name).font(.headline)
                            Text("\(project.createdAt.formatted(date: .abbreviated, time: .omitted)) · \(status(project))")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button("Delete") { deleting = project }.tint(.red)
                    }
                }
            }
            .overlay {
                if store.projects.isEmpty {
                    ContentUnavailableView {
                        Label("No projects", systemImage: "hand.raised")
                    } description: {
                        Text("Scan a client's arm or leg now and design on it later.")
                    } actions: {
                        Button("New project") { startNaming() }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Skin Sketch")
            .toolbar { Button("New project", systemImage: "plus") { startNaming() } }
            .navigationDestination(for: UUID.self) { ProjectView(id: $0) }
        }
        .alert("New project", isPresented: $naming) {
            TextField("Client and placement", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create") { create() }
        }
        .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { project in
            Button("Delete scan and design", role: .destructive) {
                do { try store.delete(project.id) } catch { self.error = error.localizedDescription }
            }
        }
        .errorAlert($error)
    }

    private func startNaming() {
        name = ""
        naming = true
    }

    private func create() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do { path = [try store.create(name: trimmed.isEmpty ? "Untitled" : trimmed).id] }
        catch { self.error = error.localizedDescription }
    }

    private func status(_ project: TattooProject) -> String {
        switch project.stage {
        case .new: "Not scanned"
        case .captured: "Photos taken, model not built"
        case .scanned: "Needs trimming"
        case .ready: "Ready to design"
        }
    }
}

extension View {
    func errorAlert(_ message: Binding<String?>) -> some View {
        alert("Something went wrong", isPresented: .init(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK") {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
