import Foundation

/// Build the command from validated arguments.
public enum AgentSurface: Sendable, Equatable {
    case terminal
    case ternPlain
    case ternDesktop

    fileprivate var prefix: [String] {
        switch self {
        case .terminal: ["omp"]
        case .ternPlain: ["tern", "plain", "omp"]
        case .ternDesktop: ["tern", "-e", "omp"]
        }
    }
}

public enum AgentResume: Sendable, Equatable {
    case useHostDefault
    case latest
    case picker
    case identifier(String)
}

public enum LaunchError: Error, Equatable {
    case invalidDirectory, invalidSelector, invalidIdentifier, desktopRequiresWindow
}

/// Quote raw values only when assembling the shell command.
public struct AgentLaunch: Sendable, Equatable {
    public let surface: AgentSurface
    public let arguments: [String]
    public let directory: String

    public init(surface: AgentSurface = .terminal, directory: String = "~",
                model: String = "", handoff: String = "", resume: AgentResume = .useHostDefault) throws {
        guard (directory == "~" || directory.hasPrefix("~/") || directory.hasPrefix("/")),
              directory.utf8.count <= 4096,
              !directory.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw LaunchError.invalidDirectory }
        for selector in [model, handoff] where !selector.isEmpty {
            guard Self.isSelector(selector) else { throw LaunchError.invalidSelector }
        }

        var tokens = surface.prefix
        if !model.isEmpty { tokens += ["--model", model] }
        if !handoff.isEmpty { tokens += ["--prewalk", "--prewalk-into=" + handoff] }
        // A bare --resume opens the host picker and must be last.
        switch resume {
        case .useHostDefault: break
        case .latest: tokens.append("--continue")
        case .picker: tokens.append("--resume")
        case .identifier(let id):
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
            guard !id.isEmpty, id.utf8.count <= 100, !id.hasPrefix("-"),
                  id.unicodeScalars.allSatisfy(allowed.contains) else { throw LaunchError.invalidIdentifier }
            tokens += ["--resume", id]
        }
        self.surface = surface
        self.directory = directory
        arguments = tokens
    }

    static func isSelector(_ text: String) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./:+@"))
        return !text.isEmpty && !text.hasPrefix("-") && text.utf8.count <= 200
            && text.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// For a dedicated exec request, never for injecting text into a running shell.
    public var command: String {
        Shell.pathSetup + "cd " + Shell.path(directory) + " && exec " + Shell.words(arguments)
    }

    public static let catalogCommand = Shell.pathSetup + "exec omp models --json --no-extensions"
}

/// Only manage workspaces identified by an Orbit UUID.
public struct AgentWorkspace: Identifiable, Hashable, Sendable {
    public let id: UUID
    public init(id: UUID = UUID()) { self.id = id }
    public var name: String { "orbit-" + id.uuidString.lowercased() }
    private var base: String { "exec tmux -u -L orbit-omp -f /dev/null " }

    public func create(_ launch: AgentLaunch) throws -> String {
        guard launch.surface != .ternDesktop else { throw LaunchError.desktopRequiresWindow }
        // Passing separate arguments to tmux avoids a second shell evaluation.
        return Shell.pathSetup + "cd " + Shell.path(launch.directory) + " && "
            + base + "new-session -d -s " + Shell.quote(name) + " -n omp " + Shell.words(launch.arguments)
    }

    public func tracked(_ plan: AgentLaunch, screenshot: Bool) throws -> String {
        guard plan.surface != .ternDesktop else { throw LaunchError.desktopRequiresWindow }
        let folder = "\"$HOME/.orbit-job-" + id.uuidString.lowercased() + "/"
        let hook = "--extension " + folder + "events.mjs\""
        let inputs = screenshot ? " @" + folder + "request.md\" @" + folder + "screen.jpg\" 'Follow the attached request.'" : ""
        let prefix = plan.surface == .terminal ? 1 : 3
        let command = Shell.words(Array(plan.arguments.prefix(prefix))) + " " + hook
        let options = Shell.words(Array(plan.arguments.dropFirst(prefix)))
        return Shell.pathSetup + "cd " + Shell.path(plan.directory) + " && " + base
            + "new-session -d -s " + Shell.quote(name) + " -n omp " + command + " " + options + inputs
    }

    public func createShell(directory: String) throws -> String {
        let plan = try AgentLaunch(directory: directory)
        return Shell.pathSetup + "cd " + Shell.path(plan.directory) + " && "
            + base + "new-session -d -s " + Shell.quote(name) + " -n shell"
    }

    public var attach: String { Shell.pathSetup + base + "attach-session -t " + Shell.quote("=" + name) }
}

/// Preserve the remote login’s PATH order before appending fallback directories.
enum Shell {
    static let pathSetup = #"export PATH="$PATH:$HOME/.local/bin:$HOME/bin:$HOME/.bun/bin:/opt/homebrew/bin:/usr/local/bin:/Applications/Tern.app/Contents/MacOS:$HOME/Applications/Tern.app/Contents/MacOS:$HOME/Library/Application Support/Tern/omp/bin"; "#

    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    static func path(_ validated: String) -> String {
        if validated == "~" { return "\"$HOME\"" }
        if validated.hasPrefix("~/") { return "\"$HOME\"/" + quote(String(validated.dropFirst(2))) }
        return quote(validated)
    }

    static func words(_ values: [String]) -> String { values.map(quote).joined(separator: " ") }
}

/// The caller must ask before running an installer.
public enum WorkspaceTool: String, Identifiable, Sendable, CaseIterable {
    case tern, omp, tmux
    public var id: String { rawValue }
    public var title: String {
        switch self { case .tern: "Stencil Tern"; case .omp: "Oh My Pi"; case .tmux: "tmux" }
    }
    public var source: String {
        switch self {
        case .tern: "https://stencil.so/tern.sh"
        case .omp: "https://omp.sh/install"
        case .tmux: "Homebrew or your Linux distribution’s package repository"
        }
    }

    fileprivate var installation: String {
        let setup = Shell.pathSetup + """
        set -eu
        umask 077
        if command -v \(rawValue) >/dev/null 2>&1; then exit 0; fi
        case "$(uname -s)/$(uname -m)" in
          Darwin/arm64|Darwin/x86_64|Linux/aarch64|Linux/arm64|Linux/x86_64) ;;
          *) exit 78 ;;
        esac
        temp=$(mktemp -d) || exit 79
        trap 'rm -rf "$temp"' EXIT
        cd "$temp" || exit 79

        """
        if self == .tmux {
            return setup + """
            if command -v brew >/dev/null; then
              NONINTERACTIVE=1 brew install tmux
            elif command -v apt-get >/dev/null && command -v dpkg-deb >/dev/null; then
              apt-get download tmux || exit 80
              dpkg-deb -x ./tmux_*.deb "$temp/unpacked" || exit 80
              "$temp/unpacked/usr/bin/tmux" -V || exit 80
              mkdir -p "$HOME/.local/bin"
              install -m 755 "$temp/unpacked/usr/bin/tmux" "$HOME/.local/bin/tmux"
            else
              exit 80
            fi
            tmux -V
            """
        }
        // Check the exact installer before running it.
        let digest = self == .tern
            ? "2d86e7938a0918371e6c5e3ff01ce4a9cf5656a71d8cc3114e7a2bd1ec8343df"
            : "596a28c19ad95d4d52d96e31ccf69681df9b1895ec37d95d78c6076f72beb9c2"
        let run = self == .tern ? """
        if [ "$(uname -s)" = Darwin ]; then
          mkdir -p "$HOME/Applications"
          export TERN_INSTALL_DIR="$HOME/Applications"
        fi
        /bin/sh setup.sh
        """ : "PI_INSTALL_DIR=\"$HOME/.local/bin\" /bin/sh setup.sh --binary"
        return setup + """
        unset PI_BUILD_URL TERN_BUILD_URL TERN_INSTALL_DIR TERN_BIN_DIR
        curl --proto '=https' --proto-redir '=https' --max-time 60 --fail --silent --show-error --location '\(source)' -o setup.sh || exit 81
        if command -v shasum >/dev/null; then
          actual=$(shasum -a 256 setup.sh | cut -d ' ' -f1)
        else
          actual=$(sha256sum setup.sh | cut -d ' ' -f1)
        fi
        [ "$actual" = "\(digest)" ] || exit 82
        \(run)
        command -v \(rawValue) >/dev/null || exit 83
        """
    }
}

/// Build one command for a verified workspace channel.
public enum WorkspaceCommand: Sendable {
    case inventory
    case monitored(AgentWorkspace, AgentLaunch, screenshot: Bool)
    case events([UUID])
    case tests(AgentWorkspace, host: UUID, directory: String, ProjectTest, alerts: Bool = true)
    case device(DeviceAction)
    case install(WorkspaceTool)
    case models
    case createShell(AgentWorkspace, directory: String)
    case createAgent(AgentWorkspace, AgentLaunch)
    case showInTern(AgentWorkspace)
    case consoleUsers, wakeDisplay
    case openTern
    case newTernAgent(AgentLaunch)

    public var timeoutSeconds: Int64 {
        if case .install = self { return 300 }
        if case .consoleUsers = self { return 3 }
        if case .wakeDisplay = self { return 5 }
        return 20
    }

    public var limit: Int {
        if case .install = self { return 1024 * 1024 }
        if case .device(.tailnet) = self { return 8 * 1024 * 1024 }
        if case .models = self { return 8 * 1024 * 1024 }
        return 128 * 1024
    }

    public static var desktopSetup: String { "/bin/sh -c " + Shell.quote(DeviceAction.setup) }

    public func script() throws -> String {
        switch self {
        case .device(let action):
            return try "/bin/sh -c " + Shell.quote(action.body)
        case .install(let tool):
            return "/bin/sh -c " + Shell.quote(tool.installation)
        case .monitored(let workspace, let plan, let image):
            return try workspace.tracked(plan, screenshot: image)
        case .tests(let workspace, let host, let directory, let suite, let alerts):
            return try suite.launch(workspace, host: host, directory: directory, alerts: alerts)
        case .events(let jobs):
            guard !jobs.isEmpty, jobs.count <= 64 else { throw LaunchError.invalidIdentifier }
            let ids = jobs.map { $0.uuidString.lowercased() }.joined(separator: " ")
            let body = "for id in " + ids + #"; do f="$HOME/.orbit-job-$id/status.json"; if [ -f "$f" ]; then head -c 512 "$f"; echo; fi; done"#
            return "/bin/sh -c " + Shell.quote(body)
        case .inventory:
            // Inspect only the Orbit-owned tmux namespace. Never read pane contents.
            return Shell.pathSetup + """
            printf 'orbit/1\\n'
            if [ "$(uname -s)" = Linux ]; then printf 'linux\\n'; fi
            if [ -x /Applications/Tern.app/Contents/MacOS/tern ] || command -v tern >/dev/null 2>&1; then printf 'tern\\n'; fi
            if command -v omp >/dev/null 2>&1 || [ -x "$HOME/Library/Application Support/Tern/omp/bin/omp" ]; then printf 'omp\\n'; fi
            if command -v tmux >/dev/null 2>&1; then
              printf 'tmux\\n'
              tmux -u -L orbit-omp -f /dev/null list-sessions -F 'live #{session_name}' 2>/dev/null || :
            fi
            printf 'orbit/end\\n'
            """
        case .models:
            return AgentLaunch.catalogCommand
        case .createShell(let workspace, let directory):
            return try workspace.createShell(directory: directory)
        case .createAgent(let workspace, let plan):
            return try workspace.create(plan)
        case .consoleUsers:
            return "/usr/sbin/ioreg -a -n Root -d1 | /usr/bin/plutil -extract IOConsoleUsers json -o - -"
        case .wakeDisplay:
            return "/usr/bin/caffeinate -u -t 1"
        case .openTern:
            return """
            /usr/bin/open -b so.stencil.tern && exit 0
            if [ -d /Applications/Tern.app ] || [ -d "$HOME/Applications/Tern.app" ]; then exit 75; fi
            exit 77
            """
        case .newTernAgent(let plan):
            guard plan.surface == .ternDesktop else { throw LaunchError.desktopRequiresWindow }
            // Tern draws the agent in its own window.
            return Shell.pathSetup + """
            cd \(Shell.path(plan.directory)) || exit 2
            /usr/bin/open -b so.stencil.tern || exit 75
            sleep 0.6
            exec tern new tab --cwd "$PWD" -- \(Shell.words(Array(plan.arguments.dropFirst(2))))
            """
        case .showInTern(let workspace):
            // GUI apps may have a different PATH.
            let target = Shell.quote("=" + workspace.name)
            let pane = Shell.quote("=" + workspace.name + ":")
            return Shell.pathSetup + """
            mux=$(command -v tmux) || exit 72
            "$mux" -u -L orbit-omp -f /dev/null has-session -t \(target) || exit 73
            sock=$("$mux" -u -L orbit-omp display-message -p -t \(pane) '#{socket_path}') || exit 73
            [ -S "$sock" ] || exit 73
            /usr/bin/open -b so.stencil.tern || exit 75
            sleep 0.6
            if tern focus \(Shell.quote(workspace.name + "/tmux")) >/dev/null 2>&1; then exit 0; fi
            before=$("$mux" -S "$sock" display-message -p -t \(pane) '#{session_attached}') || exit 73
            block=$(tern new session \(Shell.quote(workspace.name)) -- "$mux" -u -S "$sock" attach-session -t \(target)) || exit 75
            case "$block" in ''|*[!0-9]*) exit 75;; esac
            tern focus "$block" >/dev/null || exit 75
            for tick in 1 2 3 4 5 6 7 8 9 10 11 12; do
                now=$("$mux" -S "$sock" display-message -p -t \(pane) '#{session_attached}') || exit 73
                if [ "$now" -gt "$before" ]; then exit 0; fi
                sleep 0.25
            done
            exit 76
            """
        }
    }
}

public struct WorkspaceInventory: Equatable, Sendable {
    public let isLinux: Bool
    public let hasTern: Bool
    public let hasTmux: Bool
    public let hasOMP: Bool
    public let live: Set<UUID>

    public init?(_ output: Data) {
        let lines = String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline)
        guard let start = lines.lastIndex(of: "orbit/1"),
              let end = lines[start...].firstIndex(of: "orbit/end") else { return nil }
        let records = lines[start..<end]
        isLinux = records.contains("linux")
        hasTern = records.contains("tern")
        hasTmux = records.contains("tmux")
        hasOMP = records.contains("omp")
        let prefix = "live orbit-"
        live = Set(records.compactMap { line -> UUID? in
            guard line.hasPrefix(prefix) else { return nil }
            return UUID(uuidString: String(line.dropFirst(prefix.count)))
        })
    }
}

public extension WorkspaceInventory {
    var canOpenDesktop: Bool { hasTern && !isLinux }
    func has(_ tool: WorkspaceTool) -> Bool {
        switch tool { case .tern: hasTern; case .tmux: hasTmux; case .omp: hasOMP }
    }
}
