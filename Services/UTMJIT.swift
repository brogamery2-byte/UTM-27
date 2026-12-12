//
// Copyright © 2026 Turing Software, LLC. All rights reserved.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//

#if os(iOS) && WITH_JIT
import Foundation
import UIKit
import Darwin

enum UTMJITMethod: String {
    case waitForDebugger = "wait"
    case stikDebug = "stikdebug"
    case builtIn = "stikjit"

    static var current: UTMJITMethod {
        guard let value = UserDefaults.standard.string(forKey: "JITMethod") else {
            return .waitForDebugger
        }
        return UTMJITMethod(rawValue: value) ?? .waitForDebugger
    }

    var title: String {
        switch self {
        case .waitForDebugger:
            return NSLocalizedString("Wait for Debugger", comment: "UTMJIT")
        case .stikDebug:
            return NSLocalizedString("StikDebug", comment: "UTMJIT")
        case .builtIn:
            return NSLocalizedString("Built-in StikJIT", comment: "UTMJIT")
        }
    }
}

enum UTMJITError: Error {
    case missingGetTaskAllow
    case missingPairingFile
    case invalidPairingFile
    case pairingFileAccessDenied
    case stikDebugNotInstalled
    case debuggerTimedOut
    case helperUnavailable
    case liveContainerUnsupported
    case txmUnsupported
    case jitUnavailable
}

extension UTMJITError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .missingGetTaskAllow:
            return NSLocalizedString("This install cannot enable JIT because it does not have the get-task-allow entitlement. Reinstall UTM with a signing method that keeps this entitlement.", comment: "UTMJIT")
        case .missingPairingFile:
            return NSLocalizedString("Import a pairing file first. Open Settings, tap JIT, then import the pairing file for this device.", comment: "UTMJIT")
        case .invalidPairingFile:
            return NSLocalizedString("That file is not a pairing file. Choose the plist pairing file for this device.", comment: "UTMJIT")
        case .pairingFileAccessDenied:
            return NSLocalizedString("UTM cannot read that file. Copy it to the Files app and import it again.", comment: "UTMJIT")
        case .stikDebugNotInstalled:
            return NSLocalizedString("Cannot open StikDebug. Install StikDebug and try again.", comment: "UTMJIT")
        case .debuggerTimedOut:
            return NSLocalizedString("JIT did not become ready. Make sure LocalDevVPN is connected and the pairing file is valid, then try again.", comment: "UTMJIT")
        case .helperUnavailable:
            return NSLocalizedString("The built-in JIT helper is not available. It needs a device build and iOS 17.4 or later.", comment: "UTMJIT")
        case .liveContainerUnsupported:
            return NSLocalizedString("Built-in StikJIT does not work inside LiveContainer. Select StikDebug instead.", comment: "UTMJIT")
        case .txmUnsupported:
            return NSLocalizedString("This device uses TXM/SPTM. UTM's JIT engine does not support this yet, so JIT cannot be enabled with StikDebug or StikJIT on this device.", comment: "UTMJIT")
        case .jitUnavailable:
            return NSLocalizedString("Your version of iOS does not support running VMs while unmodified. You must either run UTM while jailbroken or with a remote debugger attached. See https://getutm.app/install/ for more details.", comment: "UTMJIT")
        }
    }
}

/// A snapshot of what the JIT status screen shows.
struct UTMJITStatus {
    var isJITReady: Bool
    var hasPairingFile: Bool
    var pairingFileDate: Date?
    var hasDebuggerAttached: Bool
    var hasGetTaskAllow: Bool
    var isTXMPresent: Bool
    var isHelperAvailable: Bool

    static func current() -> UTMJITStatus {
        let fileManager = FileManager.default
        let path = UTMJITController.pairingFileURL.path
        var date: Date?
        if let attributes = try? fileManager.attributesOfItem(atPath: path) {
            date = attributes[.modificationDate] as? Date
        }
        return UTMJITStatus(isJITReady: Main.jitAvailable || jb_has_debugger_attached(),
                            hasPairingFile: fileManager.fileExists(atPath: path),
                            pairingFileDate: date,
                            hasDebuggerAttached: jb_has_debugger_attached(),
                            hasGetTaskAllow: jb_has_get_task_allow(),
                            isTXMPresent: jb_is_txm_present(),
                            isHelperAvailable: UTMHelperProcess.isJITSupported)
    }
}

/// Collects the JIT paths that used to live in ContentView.
@MainActor
final class UTMJITController {
    static let shared = UTMJITController()

    private var isEnabling = false

    nonisolated static var pairingFileURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("StikJIT", isDirectory: true)
            .appendingPathComponent("pairingFile.plist")
    }

    nonisolated static func prepareStorage() {
        let directory = pairingFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Copy the pairing file the user picked into the folder the JIT helper reads.
    nonisolated static func importPairingFile(from url: URL) throws {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer {
            if isScoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        guard let data = try? Data(contentsOf: url) else {
            throw UTMJITError.pairingFileAccessDenied
        }
        guard (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) != nil else {
            throw UTMJITError.invalidPairingFile
        }
        prepareStorage()
        try data.write(to: pairingFileURL, options: .atomic)
    }

    nonisolated static func removePairingFile() {
        try? FileManager.default.removeItem(at: pairingFileURL)
    }

    /// Enable JIT with the method selected in Settings. This does nothing when JIT is already ready.
    func enableIfNeeded() async throws {
        if Main.jitAvailable || jb_has_debugger_attached() {
            Main.jitAvailable = true
            return
        }
        guard !isEnabling else {
            return
        }
        isEnabling = true
        defer {
            isEnabling = false
        }

        switch UTMJITMethod.current {
        case .waitForDebugger:
            // The old path expects Xcode or another external debugger to attach.
            if !UTMCapabilities.current.contains(.hasHypervisorSupport) {
                throw UTMJITError.jitUnavailable
            }
        case .stikDebug:
            guard !jb_is_txm_present() else {
                throw UTMJITError.txmUnsupported
            }
            try await enableWithStikDebug()
        case .builtIn:
            guard !jb_is_txm_present() else {
                throw UTMJITError.txmUnsupported
            }
            try await enableWithStikJIT()
        }
    }

    private func enableWithStikDebug() async throws {
        guard #available(iOS 17.4, *) else {
            throw UTMJITError.jitUnavailable
        }
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else {
            throw UTMJITError.stikDebugNotInstalled
        }
        var components = URLComponents()
        components.scheme = "stikdebug"
        components.host = "enable-jit"
        components.queryItems = [
            URLQueryItem(name: "bundle-id", value: bundleIdentifier),
            URLQueryItem(name: "pid", value: String(getpid())),
        ]
        guard let url = components.url else {
            throw UTMJITError.stikDebugNotInstalled
        }
        let opened = await withCheckedContinuation { continuation in
            UIApplication.shared.open(url, options: [:]) { success in
                continuation.resume(returning: success)
            }
        }
        guard opened else {
            throw UTMJITError.stikDebugNotInstalled
        }
        try await waitForDebugger()
    }

    private func enableWithStikJIT() async throws {
        guard #available(iOS 17.4, *) else {
            throw UTMJITError.helperUnavailable
        }
        guard UTMHelperProcess.isJITSupported else {
            throw UTMJITError.helperUnavailable
        }
        guard getenv("LC_HOME_PATH") == nil else {
            throw UTMJITError.liveContainerUnsupported
        }
        guard jb_has_get_task_allow() else {
            throw UTMJITError.missingGetTaskAllow
        }
        Self.prepareStorage()
        guard let pairingData = try? Data(contentsOf: Self.pairingFileURL) else {
            throw UTMJITError.missingPairingFile
        }
        let forceScript = UserDefaults.standard.bool(forKey: "JITForceScript")
        let helper: UTMHelperProcess
        do {
            helper = try await UTMHelperProcess.launchJIT()
        } catch {
            throw UTMJITError.helperUnavailable
        }
        helper.connection.remoteObjectInterface = NSXPCInterface(with: JITHelperProtocol.self)
        helper.connection.resume()
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                guard let proxy = helper.connection.remoteObjectProxy as? JITHelperProtocol else {
                    continuation.resume(throwing: UTMJITError.helperUnavailable)
                    return
                }
                proxy.enableJIT(getpid(), pairingData: pairingData, forceScript: forceScript) { success, message in
                    if success {
                        continuation.resume()
                    } else {
                        let reason = message ?? NSLocalizedString("The JIT helper failed.", comment: "UTMJIT")
                        continuation.resume(throwing: NSError(domain: "UTMJIT", code: 1, userInfo: [
                            NSLocalizedDescriptionKey: reason,
                        ]))
                    }
                }
            }
            // The helper must stay alive until the debugger is seen, so keep it running while we wait.
            try await waitForDebugger()
        } catch {
            await helper.terminate()
            throw error
        }
        await helper.terminate()
    }

    private func waitForDebugger() async throws {
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            if jb_has_debugger_attached() {
                Main.jitAvailable = true
                return
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw UTMJITError.debuggerTimedOut
    }
}
#endif
