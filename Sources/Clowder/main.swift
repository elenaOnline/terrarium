import Foundation

// Dual entry point:
//   `Terrarium --scan [--verbose]`  → headless text dump of the terrarium (data-layer check)
//   `Terrarium`                     → the SwiftUI app
let arguments = CommandLine.arguments
if arguments.contains("--scan") {
    AgentScannerCLI.run(verbose: arguments.contains("--verbose"))
} else {
    TerrariumApp.main()
}
