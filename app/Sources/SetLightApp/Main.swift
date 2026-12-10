import Foundation

@main
enum Main {
    @MainActor static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if ["--render", "--write-default-scene", "--scene", "--setup"].contains(where: args.contains) {
            exit(Headless.run(arguments: args))
        }
        SetLightApp.main()
    }
}
