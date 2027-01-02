// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "smtp",
    platforms: [
        .macOS(.v27),
        .iOS(.v27),
        .tvOS(.v27),
        .watchOS(.v27),
        .visionOS(.v27),
    ],
    products: [
        .library(name: "SMTP", targets: ["SMTP"]),
        .library(name: "SMTP Test Support", targets: ["SMTP Test Support"]),
    ],
    dependencies: [
        .package(url: "https://github.com/rule-codes/ascii", branch: "main"),
        .package(url: "https://github.com/rule-codes/byte", branch: "main"),
        .package(url: "https://github.com/rule-codes/cardinal", branch: "main"),
        .package(url: "https://github.com/rule-codes/clock", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-1123", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-4013", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-4616", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-4648", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-4954", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-5321", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-5802", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-7677", branch: "main"),
        .package(url: "https://github.com/rule-codes/ietf-rfc-9525", branch: "main"),
        .package(url: "https://github.com/rule-codes/interface", branch: "main"),
        .package(url: "https://github.com/rule-codes/io", branch: "main"),
        .package(url: "https://github.com/rule-codes/kernel", branch: "main"),
        .package(url: "https://github.com/rule-codes/thread", branch: "main", traits: ["Event"]),
        .package(url: "https://github.com/rule-codes/process", branch: "main", traits: ["IO"]),
        .package(url: "https://github.com/rule-codes/random", branch: "main"),
        .package(url: "https://github.com/rule-codes/socket", branch: "main", traits: ["Event"]),
        .package(url: "https://github.com/rule-codes/stream", branch: "main"),
        .package(url: "https://github.com/rule-codes/tls", branch: "main"),
    ],
    targets: [
        .target(
            name: "SMTP",
            dependencies: [
                .product(name: "ASCII", package: "ascii"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Clock Concurrency", package: "clock"),
                .product(name: "IETF RFC 4013", package: "ietf-rfc-4013"),
                .product(name: "IETF RFC 4616", package: "ietf-rfc-4616"),
                .product(name: "IETF RFC 4648", package: "ietf-rfc-4648"),
                .product(name: "IETF RFC 4954", package: "ietf-rfc-4954"),
                .product(name: "IETF RFC 5321", package: "ietf-rfc-5321"),
                .product(name: "IETF RFC 5802", package: "ietf-rfc-5802"),
                .product(name: "IETF RFC 7677", package: "ietf-rfc-7677"),
                .product(name: "IETF RFC 9525", package: "ietf-rfc-9525"),
                .product(name: "Interface", package: "interface"),
                .product(name: "Kernel", package: "kernel"),
                .product(name: "Random", package: "random"),
                .product(name: "Stream", package: "stream"),
                .product(name: "TLS", package: "tls"),
            ]
        ),
        .target(
            name: "SMTP Test Support",
            dependencies: [
                .target(name: "SMTP"),
                .product(name: "IETF RFC 5321", package: "ietf-rfc-5321"),
                .product(name: "Stream Test Support", package: "stream"),
            ]
        ),
        .testTarget(
            name: "SMTP Tests",
            dependencies: [
                .product(name: "Stream Test Support", package: "stream"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Thread Event Stream", package: "thread", condition: .when(platforms: [.linux])),
                .target(name: "SMTP"),
                .target(name: "SMTP Test Support"),
                .product(name: "Clock Concurrency", package: "clock"),
                .product(name: "IETF RFC 1123", package: "ietf-rfc-1123"),
                .product(name: "IO", package: "io", condition: .when(platforms: [.linux])),
                .product(name: "Kernel", package: "kernel"),
                .product(name: "Process", package: "process", condition: .when(platforms: [.linux])),
                .product(name: "Random", package: "random"),
                .product(name: "Socket", package: "socket", condition: .when(platforms: [.linux])),
                .product(name: "Socket Event", package: "socket", condition: .when(platforms: [.linux])),
                .product(name: "Stream", package: "stream"),
                .product(name: "TLS", package: "tls"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)

for target in package.targets where ![.system, .binary, .plugin, .macro].contains(target.type) {
    target.swiftSettings =
        (target.swiftSettings ?? []) + [
            .strictMemorySafety(),
            .enableUpcomingFeature("ExistentialAny"),
            .enableUpcomingFeature("InternalImportsByDefault"),
            .enableUpcomingFeature("MemberImportVisibility"),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            .enableUpcomingFeature("InferIsolatedConformances"),
            .enableExperimentalFeature("Lifetimes"),
            .treatAllWarnings(as: .error),
        ]
}
