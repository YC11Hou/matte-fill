import Foundation

// Entry of the offline checks: `tests-bin 1 2 3 4` runs those requirements' checks (tests/README.md).
// `tests-bin replay <file>` prints a recorded display log step by step (tests/1-external/display-events.txt).
let which = Set(CommandLine.arguments.dropFirst())
if which.contains("replay") {
    let lines = (try? String(contentsOfFile: CommandLine.arguments.last!, encoding: .utf8))?.components(separatedBy: "\n") ?? []
    replay(CommandLine.arguments.last!, lines, verbose: true)
    exit(failures == 0 ? 0 : 1)
}
if which.contains("1") { print("1. external display untouched"); runExternal() }
if which.contains("2") { print("2. system animations untouched"); runAnimation() }
if which.contains("4") { print("4. no crash, no restart loop"); runStability() }
if which.contains("3") { print("3. built-in display: every black area becomes the fill"); runColor() }
print(failures == 0 ? "checks: all passed" : "checks: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
