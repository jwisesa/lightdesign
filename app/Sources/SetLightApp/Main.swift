import Foundation

@main
enum Main {
    @MainActor static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.contains("--render") || args.contains("--write-default-scene") {
            exit(Headless.run(arguments: args))
        }
        SetLightApp.main()
    }
}
