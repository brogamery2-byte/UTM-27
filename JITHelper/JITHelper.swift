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

import Foundation
import ExtensionFoundation
// StikJIT ships only an iOS device framework, so it is built in only for iOS devices.
#if os(iOS) && !targetEnvironment(simulator)
import StikJIT
#endif

/// Enables JIT for the app with StikJIT, out of the app's process.
///
/// A process cannot attach a debugger to itself, so this extension does it instead.
/// The extension is separate from the QEMU helper because it is needed on iOS 17.4,
/// before the QEMU helper exists, and it must not be replaced by it.
@main
final class JITHelper: AppExtension {
    required init() {
    }

    /// Xcode writes this into the generated Info.plist, expanding the build setting for UTM
    @AppExtensionPoint.Bind
    var boundExtensionPoint: AppExtensionPoint {
        AppExtensionPoint.Identifier(host: "$(UTM_HOST_BUNDLE_IDENTIFIER)", name: "jit-helper")
    }

    var configuration: some AppExtensionConfiguration {
        ConnectionHandler { connection in
            connection.exportedInterface = NSXPCInterface(with: JITHelperProtocol.self)
            connection.exportedObject = JITHelperService(connection: connection)
            connection.invalidationHandler = {
                _exit(0)
            }
            connection.resume()
            return true
        }
    }
}

final class JITHelperService: NSObject, JITHelperProtocol {
    private weak var connection: NSXPCConnection?
    private let jitQueue = DispatchQueue(label: "UTM StikJIT")

    init(connection: NSXPCConnection) {
        self.connection = connection
    }

    func enableJIT(_ pid: Int32, pairingData: Data, forceScript: Bool, completion: @escaping (Bool, String?) -> Void) {
#if os(iOS) && !targetEnvironment(simulator)
        jitQueue.async {
            let fileManager = FileManager.default
            let temporaryFile = fileManager.temporaryDirectory
                .appendingPathComponent("stikjit-pairing-\(UUID().uuidString).plist")
            defer {
                try? fileManager.removeItem(at: temporaryFile)
            }
            do {
                guard let library = fileManager.urls(for: .libraryDirectory, in: .userDomainMask).first else {
                    completion(false, NSLocalizedString("Cannot find the helper Library directory.", comment: "JITHelper"))
                    return
                }
                let root = library.appendingPathComponent("StikJIT", isDirectory: true)
                try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
                try pairingData.write(to: temporaryFile, options: .atomic)
                let paths = DDIPaths.default(in: root)
                try StikJIT.enableJIT(targetPID: pid,
                                      pairingFile: temporaryFile,
                                      ddiPaths: paths,
                                      script: .universal,
                                      forceScript: forceScript,
                                      progress: { message in
                    NSLog("StikJIT: %@", message)
                })
                completion(true, nil)
            } catch {
                completion(false, error.localizedDescription)
            }
        }
#else
        // There is no StikJIT framework for the Simulator or for visionOS.
        completion(false, NSLocalizedString("Built-in StikJIT needs a real iPhone or iPad. It does not work in the Simulator or on visionOS.", comment: "JITHelper"))
#endif
    }

    func terminate() {
        _exit(0)
    }
}
