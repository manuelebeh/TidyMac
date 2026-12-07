import ArgumentParser

enum Shells: String, CaseIterable, ExpressibleByArgument {
    case zsh, bash, fish
}

struct CompletionCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "completion",
        abstract: "Print the script that completes tidymac's commands in your shell.",
        discussion: """
        zsh:  tidymac completion zsh > <a folder of your $fpath>/_tidymac
        bash: tidymac completion bash >> ~/.bashrc
        fish: tidymac completion fish > ~/.config/fish/completions/tidymac.fish
        """)

    @Argument(help: "Your shell.")
    var shell: Shells

    func run() {
        let kind: CompletionShell = switch shell {
        case .zsh: .zsh
        case .bash: .bash
        case .fish: .fish
        }
        Output.show(TidyMacCommand.completionScript(for: kind))
    }
}
