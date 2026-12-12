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
import SwiftUI
import UniformTypeIdentifiers

struct JITStatusView: View {
    @Environment(\.presentationMode) private var presentationMode
    @State private var status = UTMJITStatus.current()
    @State private var isImporting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationView {
            Form {
                Section {
                    row("JIT Ready", status.isJITReady ? "Yes" : "No")
                    row("Method", UTMJITMethod.current.title)
                    row("Built-in Helper", status.isHelperAvailable ? "Available" : "Not Available")
                } header: {
                    Text("Status")
                }
                Section {
                    row("Pairing File", status.hasPairingFile ? "Imported" : "Not Imported")
                    if let date = status.pairingFileDate {
                        row("Imported", date.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("Import Pairing File…") {
                        isImporting = true
                    }
                    if status.hasPairingFile {
                        Button("Remove Pairing File", role: .destructive) {
                            UTMJITController.removePairingFile()
                            status = UTMJITStatus.current()
                        }
                    }
                } header: {
                    Text("Pairing File")
                } footer: {
                    Text("Choose the pairing file for this iPhone or iPad. UTM keeps a copy in its Documents folder, at StikJIT/pairingFile.plist.")
                }
                Section {
                    row("Debugger Attached", yesNo(status.hasDebuggerAttached))
                    row("get-task-allow", yesNo(status.hasGetTaskAllow))
                    row("TXM/SPMT", yesNo(status.isTXMPresent))
                } header: {
                    Text("Device")
                } footer: {
                    Text("Built-in StikJIT needs iOS 17.4 or later, the get-task-allow entitlement, and LocalDevVPN connected. TXM/SPMT devices cannot use JIT with UTM yet.")
                }
            }
            .navigationTitle("JIT")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Close") {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.propertyList, .data], onCompletion: importPairingFile)
            .alert("Cannot Import Pairing File", isPresented: isShowingError) {
                Button("OK", role: .cancel) {
                    errorMessage = nil
                }
            } message: {
                Text(errorMessage ?? "")
            }
        }.navigationViewStyle(.stack)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
        }
    }

    private func yesNo(_ value: Bool) -> String {
        value ? "Yes" : "No"
    }

    private var isShowingError: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { newValue in
            if !newValue {
                errorMessage = nil
            }
        })
    }

    private func importPairingFile(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else {
                return
            }
            try UTMJITController.importPairingFile(from: url)
            status = UTMJITStatus.current()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct JITStatusView_Previews: PreviewProvider {
    static var previews: some View {
        JITStatusView()
    }
}
#endif
