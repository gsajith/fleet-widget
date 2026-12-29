import Foundation
import Testing

@testable import FleetCore

private func problem(_ json: String) -> String? {
    do {
        _ = try Config(json: Data(json.utf8))
        return nil
    } catch {
        return error.text
    }
}

@Test func theExampleConfigIsValid() throws {
    let url = URL(filePath: #filePath).appending(path: "../../../../config.example.json").standardized
    let config = try Config(contentsOf: url)
    #expect(config.thisMac == "Studio Laptop")
    #expect(config.remotes == [Config.Remote(name: "Attic PC", ssh: "attic-pc", hermes: "hermes-courier")])
}

@Test func withoutAFileThereIsOnlyThisMac() throws {
    #expect(try Config(contentsOf: URL(filePath: "/no/such/config.json")) == Config())
}

@Test func theAgentsAreClaudeCodeAndCodexUnlessTheFileNamesOthers() throws {
    #expect(try Config(json: Data("{}".utf8)).agentNames == ["claude", "codex"])
    #expect(try Config(json: Data(#"{"agents": ["made-up-agent"]}"#.utf8)).agentNames == ["made-up-agent"])
}

@Test func detectionIsOnUnlessTheFileTurnsItOff() throws {
    #expect(try Config(json: Data("{}".utf8)).detect)
    #expect(try !Config(json: Data(#"{"detect": false}"#.utf8)).detect)
    #expect(problem(#"{"detect": "no"}"#) == "\"detect\" must be true or false.")
}

@Test func aFileThatCannotBeReadIsAProblem() {
    #expect(throws: Config.Problem(text: "The file cannot be read.")) { try Config(contentsOf: URL(filePath: "/tmp")) }
}

@Test func aMachineWithoutANameShowsItsAlias() throws {
    #expect(try Config(json: Data(#"{"machines": [{"ssh": "attic-pc"}]}"#.utf8)).remotes.first?.name == "attic-pc")
}

@Test(arguments: [
    (#"{"machines": [{"ssh": "a"}, {"name": "Attic PC"}]}"#, "\"ssh\" in machine 2 is missing."),
    (#"{"machines": [{"ssh": 5}]}"#, "\"ssh\" in machine 1 must be text."),
    (#"{"machines": [{"ssh": null}]}"#, "\"ssh\" in machine 1 is empty."),
    (#"{"machines": ["attic-pc"]}"#, "Machine 1 must be an object."),
    (#"{"machines": {"ssh": "a"}}"#, "\"machines\" must be a list."),
    (#"{"thisMac": "Studio Laptop"}"#, "\"thisMac\" must be an object."),
    (#"{"thisMac": {"name": 5}}"#, "\"name\" in thisMac must be text."),
    (#"{"thisMac": {"name": " "}}"#, "\"name\" in thisMac is empty."),
    (#"{"machines": [{"ssh": "a"}, {"shh": "b"}]}"#, "\"shh\" in machine 2 is not a known field."),
    (#"{"thisMac": {"nmae": "Desk"}}"#, "\"nmae\" in thisMac is not a known field."),
    (#"{"machine": []}"#, "\"machine\" is not a known field."),
    // It would match every process.
    (#"{"machines": [{"ssh": "a", "hermes": " "}]}"#, "\"hermes\" in machine 1 is empty."),
    (#"{"thisMac": {"hermes": ""}}"#, "\"hermes\" in thisMac is empty."),
    (#"{"machines": [{"ssh": "a", "hermes": true}]}"#, "\"hermes\" in machine 1 must be text."),
    (#"{"machines": [{"ssh": "a", "os": "beos"}]}"#, "\"os\" in machine 1 must be \"windows\", \"macos\" or \"linux\"."),
    (#"{"machines": [{"ssh": "a", "os": 5}]}"#, "\"os\" in machine 1 must be text."),
    (#"{"agents": "claude"}"#, "\"agents\" must be a list."),
    (#"{"agents": ["claude", 5]}"#, "Each name in \"agents\" must be text."),
    (#"{"agents": []}"#, "\"agents\" must hold the names of programs, without a folder."),
    (#"{"agents": ["/opt/tools/claude"]}"#, "\"agents\" must hold the names of programs, without a folder."),
    (#"{"agents": [" "]}"#, "\"agents\" must hold the names of programs, without a folder."),
    ("[]", "The file must be an object."),
    ("{\n\"machines\": [\n}", "It is not valid JSON. Look at line 3."),
    // `ssh` would run the command in this option on the Mac.
    (#"{"machines": [{"ssh": "-oProxyCommand=true"}]}"#, "\"ssh\" in machine 1 is not a host alias."),
    (#"{"machines": [{"ssh": ""}]}"#, "\"ssh\" in machine 1 is not a host alias."),
    (#"{"machines": [{"ssh": "a", "name": "PC"}, {"ssh": "b", "name": "PC "}]}"#, "\"name\" in machine 2 is used twice."),
    (#"{"thisMac": {"name": "PC"}, "machines": [{"ssh": "PC"}]}"#, "\"name\" in machine 1 is used twice."),
])
func aBrokenFileNamesTheProblemAndTheField(json: String, text: String) {
    #expect(problem(json) == text)
}
