// swift-tools-version: 6.1
// nbime-azookey: azooKey (+ Zenzai) conversion server for NBInputMethod.
// Build on the NextBSD VM with build.sh (it adds the FreeBSD workarounds).
import PackageDescription

let package = Package(
    name: "nbime-azookey",
    dependencies: [
        .package(path: "../../AzooKeyKanaKanjiConverter", traits: ["ZenzaiCPU"])
    ],
    targets: [
        .executableTarget(
            name: "nbime-azookey",
            dependencies: [
                .product(name: "KanaKanjiConverterModuleWithDefaultDictionary",
                         package: "AzooKeyKanaKanjiConverter")
            ],
            swiftSettings: [.swiftLanguageMode(.v5), .interoperabilityMode(.Cxx)]
        )
    ]
)
