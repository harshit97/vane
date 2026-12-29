import Foundation
import VaneCore

enum VaneCLI {
    static var programName: String {
        let raw = CommandLine.arguments.first ?? "vane"
        let base = URL(fileURLWithPath: raw).lastPathComponent
        return base.isEmpty ? "vane" : base
    }

    static func run() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let sub = args.first else {
            printUsage(to: stdout)
            return
        }

        switch sub {
        case "test":
            guard args.count >= 2, let url = URL(string: args[1]), url.scheme != nil else {
                fputs("Usage: \(programName) test <url> [--source <bundleID>] [--fn] [--airdrop]\n", stderr)
                exit(1)
            }
            var sourceApp: String?
            var fnPressed = false
            var airDrop = false
            var i = 2
            while i < args.count {
                switch args[i] {
                case "--source":
                    guard i + 1 < args.count, !args[i + 1].isEmpty, !args[i + 1].hasPrefix("-") else {
                        fputs("Error: --source requires a bundle identifier argument\n", stderr)
                        exit(1)
                    }
                    sourceApp = args[i + 1]
                    i += 2
                case "--fn":
                    fnPressed = true
                    i += 1
                case "--airdrop":
                    airDrop = true
                    i += 1
                default:
                    fputs("Error: unknown flag '\(args[i])'\n", stderr)
                    fputs("Usage: \(programName) test <url> [--source <bundleID>] [--fn] [--airdrop]\n", stderr)
                    exit(1)
                }
            }
            let store = ConfigStore()
            if let err = store.lastLoadError {
                fputs("Warning: \(err)\n", stderr)
            }
            let engine = RuleEngine()
            let ctx = RouteContext(
                originalURL: url,
                sourceAppBundleID: sourceApp,
                isFnPressed: fnPressed,
                isAirDrop: airDrop
            )
            let decision = engine.resolve(context: ctx, config: store.config)
            print("Original URL : \(decision.originalURL.absoluteString)")
            print("Final URL    : \(decision.finalURL.absoluteString)")
            print("Destination  : \(decision.destination.idKey)")
            print("Matched Rule : \(decision.matchedRuleName ?? "(none — primary fallback)")")
            print("Background   : \(decision.openInBackground)")
            print("New Window   : \(decision.forceNewWindow)")
            print("Elapsed      : \(decision.elapsedMicroseconds) µs")
            print("Trace:")
            for step in decision.trace {
                print("  • \(step)")
            }

        case "clean":
            guard args.count == 2, let url = URL(string: args[1]), url.scheme != nil else {
                fputs("Usage: \(programName) clean <url>\n", stderr)
                exit(1)
            }
            let unwrapped = URLCleaner.unwrapRedirects(url)
            let cleaned = URLCleaner.stripTrackingParameters(unwrapped)
            print(cleaned.absoluteString)

        case "config-path":
            print(ConfigStore.defaultConfigURL.path)

        case "-h", "--help", "help":
            printUsage(to: stdout)

        default:
            fputs("Error: unknown command '\(sub)'\n", stderr)
            printUsage(to: stderr)
            exit(1)
        }
    }

    static func printUsage(to stream: UnsafeMutablePointer<FILE>) {
        fputs("""
        \(programName) — Vane routing inspector

        Commands:
          \(programName) test <url> [--source <bundleID>] [--fn] [--airdrop]
          \(programName) clean <url>
          \(programName) config-path
        
        """, stream)
    }
}

VaneCLI.run()
