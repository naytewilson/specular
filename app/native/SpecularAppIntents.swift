import AppIntents
import Foundation

// C bridge implemented by the Specular host runtime (linked into Specular.app).
// Signature:
//   int32_t specular_host_invoke_app_intent(
//       const char *intent_name,
//       const char *idem_key,
//       const char *arg1,
//       const char *arg2,
//       char *out_buf,
//       size_t out_cap
//   );
// Returns 0 on success (out_buf contains UTF-8 JSON result), non-zero on failure.
@_silgen_name("specular_host_invoke_app_intent")
private func specularHostInvokeAppIntent(
    _ intentName: UnsafePointer<CChar>,
    _ idemKey: UnsafePointer<CChar>,
    _ arg1: UnsafePointer<CChar>,
    _ arg2: UnsafePointer<CChar>,
    _ outBuf: UnsafeMutablePointer<CChar>,
    _ outCap: Int
) -> Int32

public enum SpecularIntentError: Error, CustomLocalizedStringResourceConvertible {
    case bridgeFailed(code: Int32, detail: String)

    public var localizedStringResource: LocalizedStringResource {
        switch self {
        case .bridgeFailed(let code, let detail):
            return "Specular intent failed (code \(code)): \(detail)"
        }
    }
}

private func invokeSpecularBridge(
    intentName: String,
    idemKey: String?,
    arg1: String,
    arg2: String
) throws -> String {
    let resolvedKey = (idemKey?.isEmpty == false) ? idemKey! : UUID().uuidString
    let outCap = 16384
    var outBuf = [CChar](repeating: 0, count: outCap)
    let rc: Int32 = intentName.withCString { cIntent in
        resolvedKey.withCString { cKey in
            arg1.withCString { cArg1 in
                arg2.withCString { cArg2 in
                    outBuf.withUnsafeMutableBufferPointer { buf in
                        specularHostInvokeAppIntent(
                            cIntent,
                            cKey,
                            cArg1,
                            cArg2,
                            buf.baseAddress!,
                            outCap
                        )
                    }
                }
            }
        }
    }
    let output = String(cString: outBuf)
    if rc != 0 {
        throw SpecularIntentError.bridgeFailed(
            code: rc,
            detail: output.isEmpty ? "host returned non-zero status" : output
        )
    }
    return output.isEmpty ? "{\"ok\":true}" : output
}

@available(macOS 15.0, *)
public struct SpecularRunActionIntent: AppIntent {
    public static var title: LocalizedStringResource = "Run Specular Action"
    public static var description = IntentDescription("Executes a registered Specular action on a local file path.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Action ID", description: "Specular action identifier (for example strip-metadata or ocr-text).")
    public var actionId: String

    @Parameter(title: "Input Path", description: "Absolute path to the input file.")
    public var inputPath: String

    @Parameter(title: "Output Path", description: "Optional destination path for action output.")
    public var outputPath: String?

    @Parameter(title: "Idempotency Key", description: "Optional caller key to deduplicate retries.")
    public var idempotencyKey: String?

    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let arg1 = "\(actionId)\n\(inputPath)"
        let arg2 = outputPath ?? ""
        let result = try invokeSpecularBridge(
            intentName: "run_action",
            idemKey: idempotencyKey,
            arg1: arg1,
            arg2: arg2
        )
        return .result(value: result)
    }
}

@available(macOS 15.0, *)
public struct SpecularRedactPDFIntent: AppIntent {
    public static var title: LocalizedStringResource = "Redact PDF PII"
    public static var description = IntentDescription("Irreversibly redacts detected PII spans from a local PDF.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Input PDF Path", description: "Absolute path to the source PDF.")
    public var inputPath: String

    @Parameter(title: "Output PDF Path", description: "Absolute path for the redacted PDF.")
    public var outputPath: String

    @Parameter(title: "Idempotency Key", description: "Optional caller key to deduplicate retries.")
    public var idempotencyKey: String?

    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let result = try invokeSpecularBridge(
            intentName: "redact_pdf",
            idemKey: idempotencyKey,
            arg1: inputPath,
            arg2: outputPath
        )
        return .result(value: result)
    }
}

@available(macOS 15.0, *)
public struct SpecularSearchMemoryIntent: AppIntent {
    public static var title: LocalizedStringResource = "Search Specular Memory"
    public static var description = IntentDescription("Queries local Specular memory using SQLite FTS5 by default.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Query", description: "Search query text.")
    public var query: String

    @Parameter(title: "Ranker", description: "Optional ranker: fts5 (default), lexical, or hybrid.")
    public var ranker: String?

    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let chosenRanker = (ranker?.isEmpty == false) ? ranker! : "fts5"
        let result = try invokeSpecularBridge(
            intentName: "search_memory",
            idemKey: nil,
            arg1: query,
            arg2: chosenRanker
        )
        return .result(value: result)
    }
}

@available(macOS 15.0, *)
public struct SpecularRestoreWorkspaceIntent: AppIntent {
    public static var title: LocalizedStringResource = "Restore Specular Workspace"
    public static var description = IntentDescription("Restores a saved Continuum workspace profile by ID.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Profile ID", description: "Continuum workspace snapshot identifier.")
    public var profileId: String

    @Parameter(title: "Idempotency Key", description: "Optional caller key to deduplicate retries.")
    public var idempotencyKey: String?

    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let result = try invokeSpecularBridge(
            intentName: "restore_workspace",
            idemKey: idempotencyKey,
            arg1: profileId,
            arg2: ""
        )
        return .result(value: result)
    }
}

@available(macOS 15.0, *)
public struct SpecularShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SpecularRunActionIntent(),
            phrases: [
                "Run a Specular action in \(.applicationName)",
                "Execute Specular action with \(.applicationName)"
            ],
            shortTitle: "Run Action",
            systemImageName: "wand.and.stars"
        )
        AppShortcut(
            intent: SpecularRedactPDFIntent(),
            phrases: [
                "Redact a PDF with \(.applicationName)",
                "Remove PII from PDF in \(.applicationName)"
            ],
            shortTitle: "Redact PDF",
            systemImageName: "doc.badge.gearshape"
        )
        AppShortcut(
            intent: SpecularSearchMemoryIntent(),
            phrases: [
                "Search \(.applicationName) memory",
                "Find in \(.applicationName)"
            ],
            shortTitle: "Search Memory",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: SpecularRestoreWorkspaceIntent(),
            phrases: [
                "Restore workspace in \(.applicationName)",
                "Open Continuum profile in \(.applicationName)"
            ],
            shortTitle: "Restore Workspace",
            systemImageName: "rectangle.3.group"
        )
    }
}

private let kSpecularIntentsCatalogJSON: StaticString = """
{"ok":true,"version":"3.1.0","intents":[{"id":"run_action","swift_type":"SpecularRunActionIntent","title":"Run Specular Action","parameters":[{"name":"actionId","type":"String","required":true},{"name":"inputPath","type":"String","required":true},{"name":"outputPath","type":"String","required":false},{"name":"idempotencyKey","type":"String","required":false}]},{"id":"redact_pdf","swift_type":"SpecularRedactPDFIntent","title":"Redact PDF PII","parameters":[{"name":"inputPath","type":"String","required":true},{"name":"outputPath","type":"String","required":true},{"name":"idempotencyKey","type":"String","required":false}]},{"id":"search_memory","swift_type":"SpecularSearchMemoryIntent","title":"Search Specular Memory","parameters":[{"name":"query","type":"String","required":true},{"name":"ranker","type":"String","required":false}]},{"id":"restore_workspace","swift_type":"SpecularRestoreWorkspaceIntent","title":"Restore Specular Workspace","parameters":[{"name":"profileId","type":"String","required":true},{"name":"idempotencyKey","type":"String","required":false}]}]}
"""

// C ABI: const char *specular_app_intents_catalog_json(void);
@_cdecl("specular_app_intents_catalog_json")
public func specularAppIntentsCatalogJSON() -> UnsafePointer<CChar> {
    return kSpecularIntentsCatalogJSON.utf8Start.withMemoryRebound(
        to: CChar.self,
        capacity: kSpecularIntentsCatalogJSON.utf8CodeUnitCount + 1
    ) { ptr in
        ptr
    }
}
