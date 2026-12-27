import Foundation
import LocalAuthentication
import Observation
import NIOCore
import NIOSSH
import rootshellVNC

extension Session {
    var supportsDisplayWake: Bool {
        service == .desktop && tunneled && !options.separateSession && !mac.linux &&
            mac.screenLogin == .mac && mac.screenPort == 5900 && !observing &&
            !requiresUnlock && !suspended && !closed && !closing &&
            phase == .connected && !username.isEmpty && username == account
    }

    var readyForWorkspace: Bool {
        pendingWorkspace && phase == .connected && !requiresUnlock && !suspended &&
            workspaces?.inventory != nil && workspaces?.busy == nil
    }

    func consumeWorkspaceRequest() -> Bool {
        guard readyForWorkspace else { return false }
        pendingWorkspace = false
        return true
    }

    var readyForOMP: Bool {
        pendingOMP && phase == .connected && !requiresUnlock && !suspended &&
            workspaces?.inventory != nil && workspaces?.busy == nil
    }

    var sessionTitle: String {
        if let current = workspaces?.selection { return current.name }
        return mac.name
    }
    func switchTo(_ destination: Service) {
        if let panelAction {
            panelAction(destination == .files ? .files : destination.showsDesktop ? nil : .terminal)
            return
        }
        guard destination != service, phase == .connected, !requiresUnlock, !suspended, !closing else { return }
        if destination == .tern && desktop != nil && tunneled && !mac.usesWorkspaceTern { focusTern(); return }
        onSwitch(destination)
        minimize()
    }

    func startInstallation() {
        guard service == .tools, let tools, let ssh, phase == .connected, console == nil,
              !suspended, !requiresUnlock, tools.canInstall else { return }
        do {
            try ssh.installDesktop()
            tools.installing = true
        } catch { notice = error.localizedDescription }
    }

    func finishInstallation(_ code: Int?) {
        console?.end()
        console = nil
        tools?.installing = false
        tools?.refresh()
        if code == 0 { notice = "Setup finished. Start the private desktop when you’re ready." }
        else { notice = "Setup didn’t complete. Check the package manager, account permissions and VNC password." }
    }

    func leaveWorkspace() {
        console?.end()
        console = nil
        workspaces?.detach()
    }

    func minimize() {
        if let panelAction { panelAction(nil); return }
        guard phase == .connected, !suspended, !closing else { return }
        remoteKeys.finish(cancel: true)
        suspended = true
        project.setActive(false)
        workspaces?.interactive = false
        console?.hideKeyboard()
        clipboard?.sharedClipboardEnabled = false
        clipboard?.setHostFocused(false)
        desktop?.suspendsDisplayPresentation = true
        desktop?.suspendsRemoteDisplaySizeUpdates = true
        onMinimize()
    }

    func resume() {
        guard !requiresUnlock else { return }
        suspended = false
        project.setActive(true)
        workspaces?.interactive = true
        if phase == .connected && workspaces?.selection == nil { workspaces?.refresh() }
        desktop?.suspendsRemoteDisplaySizeUpdates = false
        desktop?.reconcileDisplayPresentation()
        clipboard?.setHostFocused(!observing)
        desktopChanged()
    }

    func changeMode(observe: Bool) {
        if observe { project.hide() }
        if observe { remoteKeys.finish(cancel: true) }
        if observe { clipboard?.sharedClipboardEnabled = false }
        clipboard?.setHostFocused(!observe)
        observing = observe
    }

    func apply(_ settings: ScreenOptions) {
        guard settings.tunnel == options.tunnel else { return }
        let reconnect = settings.layout != options.layout || settings.quality != options.quality ||
            settings.separateSession != options.separateSession || settings.audio != options.audio
        options = settings
        saveOptions(settings)
        if reconnect { start(only: only) }
    }

    func desktopProgress() {
        // Give an established TCP connection more time for Mac authentication.
        if phase == .dialing, desktop?.connectionPhaseDescription != nil {
            armTimeout(seconds: remaining.isEmpty ? 16 : 6)
        }
    }

    func desktopChanged() {
        guard !suspended, !requiresUnlock, let client = desktop else { return }
        switch client.connectionState {
        case .connected where phase == .dialing: connected()
        case .disconnected, .failed:
            if case .authenticationFailed = client.lastError {
                failed("Login refused. Check your password and Screen Sharing login method.", stop: true)
            } else if phase == .connected, client.lastError == nil {
                stopAttempt()
                phase = .ended
            } else {
                failed(client.lastError?.localizedDescription ?? "The Mac closed the connection.")
            }
        default: break
        }
    }

    /// Launch Tern only after SSH verification and screen login.
    func focusTern(installIfMissing: Bool = false) {
        guard phase == .connected, tunneled, desktop != nil, let connection = ssh,
              !suspended, !requiresUnlock, !closing, !closed, openingTern == nil else { return }
        installingTern = installIfMissing
        openingTern = Task { [weak self] in
            do {
                if installIfMissing { try await connection.installTern() }
                guard let self, self.ssh === connection, !self.suspended, !self.requiresUnlock, !Task.isCancelled else {
                    throw CancellationError()
                }
                try await connection.focusTern()
            }
            catch {
                if let self, self.ssh === connection, !Task.isCancelled {
                    if case WorkspaceError.failed(77) = error, !installIfMissing {
                        self.offerTernInstall = true
                    } else {
                        self.notice = installIfMissing ? error.localizedDescription :
                            "Couldn’t open Stencil Tern. Check that your account is signed in to the Mac desktop. Your screen is still connected."
                    }
                }
            }
            if self?.ssh === connection { self?.openingTern = nil; self?.installingTern = false }
        }
    }

    func disconnect() {
        if let panelAction { panelAction(nil); return }
        guard !closing else { return }
        remoteKeys.finish(cancel: true)
        closing = true
        let finish = onClose
        guard let desktop, phase == .connected, options.lockOnExit, mac.screenLogin != .vnc,
              !observing, !requiresUnlock, !suspended else {
            close()
            finish()
            return
        }
        KeyboardInputHandler(sendKeyEvent: { down, code in
            desktop.sendKeyEvent(downFlag: down, key: code)
        }, usesAppleModifierConvention: { desktop.serverUsesAppleModifierConvention })
            .handleKeysymTap(0x71, supplementalModifiers: [.command, .control])
        Task {
            await desktop.flushPendingInput()
            close()
            finish()
        }
    }
}
