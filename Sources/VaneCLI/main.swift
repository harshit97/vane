import Foundation
import VaneCore

enum VaneCLI {
    static func run() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let sub = args.first else {
            printUsage()
            return
        }

        switch sub {
        case "test":
            guard args.count >= 2, let url = URL(string: args[1]) else {
                fputs("Usage: vane-cli test <url> [--source <bundleID>] [--fn] [--airdrop]\n", stderr)
                exit(1)
            }
            var sourceApp: String?
            var fnPressed = false
            var airDrop = false
            var i = 2
            while i < args.count {
                switch args[i] {
                case "--source" where i + 1 < args.count:
                    sourceApp = args[i + 1]
                    i += 2
                case "--fn":
                    fnPressed = true
                    i += 1
                case "--airdrop":
                    airDrop = true
                    i += 1
                default:
                    i += 1
                }
            }
            let store = ConfigStore()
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
            guard args.count >= 2, let url = URL(string: args[1]) else {
                fputs("Usage: vane-cli clean <url>\n", stderr)
                exit(1)
            }
            let unwrapped = URLCleaner.unwrapRedirects(url)
            let cleaned = URLCleaner.stripTrackingParameters(unwrapped)
            print(cleaned.absoluteString)

        case "config-path":
            print(ConfigStore.defaultConfigURL.path)

        default:
            printUsage()
        }
    }

    static func printUsage() {
        print("""
        vane-cli — Vane routing inspector

        Commands:
          vane-cli test <url> [--source <bundleID>] [--fn] [--airdrop]
          vane-cli clean <url>
          vane-cli config-path
        """)
    }
}

VaneCLI.run()
