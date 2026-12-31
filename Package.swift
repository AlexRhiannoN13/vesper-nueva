// swift-tools-version:5.9
// Solo para las pruebas de lógica pura (Linux y macOS). La app se genera con XcodeGen (project.yml).
import PackageDescription

// En Apple, SQLite viene con el sistema (`import SQLite3`). En Linux se usa la biblioteca instalada.
#if os(Linux)
let sqlite: [Target] = [.systemLibrary(name: "CSQLite", path: "CSQLite", providers: [.apt(["libsqlite3-dev"])])]
let sqliteDependency: [Target.Dependency] = ["CSQLite"]
#else
let sqlite: [Target] = []
let sqliteDependency: [Target.Dependency] = []
#endif

let package = Package(
    name: "VesperNuevaCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [.library(name: "VesperNuevaCore", targets: ["VesperNuevaCore"])],
    targets: sqlite + [
        .target(name: "VesperNuevaCore", dependencies: sqliteDependency, path: "Core",
                linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "VesperNuevaCoreTests", dependencies: ["VesperNuevaCore"], path: "Tests/VesperNuevaCoreTests", exclude: ["Datos"])
    ]
)
