// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Entrehojas",
    platforms: [.macOS("26.0")],
    targets: [
        // Las funciones sobre los PDF, sin ventana. Se pueden probar solas.
        .target(name: "Nucleo"),
        // La ventana.
        .executableTarget(name: "Entrehojas", dependencies: ["Nucleo"]),
        .testTarget(name: "NucleoTests", dependencies: ["Nucleo"]),
    ],
    swiftLanguageModes: [.v5]
)
