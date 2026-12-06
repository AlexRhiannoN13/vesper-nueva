// swift-tools-version:5.9
// Solo para las pruebas de lógica pura (Linux y macOS). La app se genera con XcodeGen (project.yml).
import PackageDescription

let package = Package(
    name: "VesperNuevaCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [.library(name: "VesperNuevaCore", targets: ["VesperNuevaCore"])],
    targets: [
        .target(name: "VesperNuevaCore", path: "Core"),
        .testTarget(name: "VesperNuevaCoreTests", dependencies: ["VesperNuevaCore"], path: "Tests/VesperNuevaCoreTests")
    ]
)
