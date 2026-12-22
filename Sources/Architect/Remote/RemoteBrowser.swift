import SwiftUI

/// This Mac's browser for a project of another computer. Its servers are reached through the connection.
struct RemoteBrowser: View {
    let computer: RemoteComputer
    let shown: RemoteComputer.Browser
    @EnvironmentObject private var model: BrowserModel

    var body: some View {
        let key = RemoteKey(computer.id, shown.project)
        let _ = model.resolve[key.uuid] = { [weak computer] in await computer?.address($0) ?? $0 }  // before its first tab is made
        BrowserContent(page: model.page(for: key.uuid), project: key.uuid, servers: shown.servers) { task in
            computer.page.call("addTask(\([key.project, task.title, task.detail ?? ""].map(RemotePage.quoted).joined(separator: ", ")))")
        }
        .onChange(of: shown.servers, initial: true) {
            // As for this Mac's projects: the only server there is opens by itself, once.
            guard !model.autoLoaded.contains(key.uuid), shown.servers.count == 1, model.page(for: key.uuid).url == nil else { return }
            model.autoLoaded.insert(key.uuid)
            model.page(for: key.uuid).go(String(shown.servers[0].port))
        }
    }
}
