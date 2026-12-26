import DogTagsKit
import Foundation

// A card printer that's only a window onto a network port: it takes jobs as a real one would, saves a picture of each side, and says
// how it is when it's asked. For trying DogTags' own drivers without a printer, and without using up cards.

setvbuf(stdout, nil, _IOLBF, 0)
// A printer goes on when the other end hangs up while it's being told something.
signal(SIGPIPE, SIG_IGN)

let options: ToolOptions
do {
    options = try ToolOptions(CommandLine.arguments.dropFirst())
} catch {
    print((error as? ToolOptions.Mistake)?.words ?? "\(error)")
    print("--help says what it can do.")
    exit(2)
}
if options.showsHelp {
    print(ToolOptions.usage)
    exit(0)
}

let bench = Bench(options)
do {
    try bench.open()
} catch {
    print((error as? PortError)?.words ?? "\(error)")
    exit(1)
}
dispatchMain()
