import dnssd
import Foundation
import Network

struct ResolvedBonjourService: Sendable, Equatable {
    let hostname: String
    let port: UInt16
    let records: [String: String]
    var interfaceIndex: UInt32 = 0
}

/// Resolves SRV/TXT records without opening a connection to the advertised service.
final class BonjourResolver: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "NetUtils.scanner.bonjour.resolve")
    private let service: BonjourService
    private var reference: DNSServiceRef?
    private var continuation: CheckedContinuation<ResolvedBonjourService, Error>?
    private var deadline: DispatchWorkItem?
    private var cancelled = false
    private var completed = false

    init(service: BonjourService) {
        self.service = service
    }

    func resolve() async throws -> ResolvedBonjourService {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                Self.queue.async {
                    self.continuation = continuation
                    if self.cancelled { self.finish(.failure(CancellationError())) } else { self.start() }
                }
            }
        } onCancel: {
            Self.queue.async {
                self.cancelled = true
                if self.continuation != nil { self.finish(.failure(CancellationError())) }
            }
        }
    }

    private func start() {
        let status = DNSServiceResolve(&reference, 0, service.interfaceIndex, service.name, service.type,
                                       service.domain, { _, _, interfaceIndex, error, _, hostname, port, length, record, context in
                                           guard let context else { return }
                                           let resolver = Unmanaged<BonjourResolver>.fromOpaque(context).takeUnretainedValue()
                                           guard error == kDNSServiceErr_NoError, let hostname else {
                                               resolver.finish(.failure(resolver.error(code: error)))
                                               return
                                           }
                                           let data = record.map { Data(bytes: $0, count: Int(length)) } ?? Data()
                                           resolver.finish(.success(ResolvedBonjourService(hostname: String(cString: hostname),
                                                                                           port: UInt16(bigEndian: port), records: BonjourService.txtRecords(NWTXTRecord(data)),
                                                                                           interfaceIndex: interfaceIndex == 0 ? resolver.service.interfaceIndex : interfaceIndex)))
                                       }, Unmanaged.passUnretained(self).toOpaque())
        guard status == kDNSServiceErr_NoError, let reference else {
            finish(.failure(error(code: status)))
            return
        }
        let queueStatus = DNSServiceSetDispatchQueue(reference, Self.queue)
        guard queueStatus == kDNSServiceErr_NoError else { finish(.failure(error(code: queueStatus))); return }
        let deadline = DispatchWorkItem { [weak self] in
            self?.finish(.failure(URLError(.timedOut)))
        }
        self.deadline = deadline
        Self.queue.asyncAfter(deadline: .now() + 8, execute: deadline)
    }

    private func error(code: DNSServiceErrorType) -> Error {
        NSError(domain: "NetUtils.Bonjour", code: Int(code), userInfo: [NSLocalizedDescriptionKey:
                code == kDNSServiceErr_PolicyDenied ? "Allow Local Network access in Settings to resolve this service."
                : "Couldn’t resolve this Bonjour service (\(code)). It may no longer be available."])
    }

    private func finish(_ result: Result<ResolvedBonjourService, Error>) {
        guard !completed else { return }
        completed = true
        deadline?.cancel()
        deadline = nil
        // DNS-SD requires deallocation on the queue used for callbacks.
        if let reference { DNSServiceRefDeallocate(reference) }
        reference = nil
        let completion = continuation
        continuation = nil
        completion?.resume(with: result)
    }
}
