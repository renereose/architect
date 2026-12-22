/// A server the project has running: on this Mac, or on another computer and brought here through the connection.
struct BrowserServer: Equatable, Hashable {
    let name: String, port: Int
    /// The port it has on this Mac. Nil while it is being brought here.
    var here: Int?

    /// Another port here than there means that this Mac uses that one itself.
    var label: String { "\(name) :\(port)" + (here.map { $0 == port ? "" : ", here :\($0)" } ?? "") }
}
