// swift-tools-version:5.7
// Solo para probar la lógica sin iPhone: `swift test`. La app se arma con project.yml.
import PackageDescription

let package = Package(
    name: "Nucleo",
    platforms: [.macOS(.v12), .iOS(.v16)],
    targets: [
        .target(name: "Nucleo", path: "Nucleo"),
        .testTarget(name: "NucleoPruebas", dependencies: ["Nucleo"], path: "Pruebas")
    ]
)
