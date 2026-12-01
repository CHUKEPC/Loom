import Foundation
import Security
import LoomAssetWire
import LoomServiceSandbox

public final class LoomCMSVerifier: NSObject, NSXPCListenerDelegate, LoomCMSVerifierProtocol {
    private let lock = NSLock()
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]
    private var active = false
    private let worker = DispatchQueue(label: "loom.cms-verifier")
    private let watchdog = DispatchQueue(label: "loom.cms-verifier.watchdog")

    public static func run() -> Never {
        let service = LoomCMSVerifier()
        let listener = NSXPCListener.service()
        listener.delegate = service
        listener.resume()
        exit(EXIT_FAILURE)
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard LoomServiceSandbox.isActive else { return false }
        let id = ObjectIdentifier(connection)
        lock.lock()
        guard connections.count < LoomCMSVerifierInterface.maxRequests else { lock.unlock(); return false }
        connections[id] = connection
        lock.unlock()
        connection.exportedInterface = LoomCMSVerifierInterface.make()
        connection.exportedObject = self
        connection.interruptionHandler = { [weak connection] in connection?.invalidate() }
        connection.invalidationHandler = { [weak self] in self?.remove(id) }
        connection.resume()
        return true
    }

    private func remove(_ id: ObjectIdentifier) {
        lock.lock()
        connections.removeValue(forKey: id)
        lock.unlock()
    }

    public func verify(_ signature: Data, digest: Data, certificate: Data, reply: @escaping (Data?) -> Void) {
        guard LoomServiceSandbox.isActive, LoomCMSVerifierInterface.acceptable(signature, digest: digest, certificate: certificate) else {
            reply(nil)
            return
        }
        lock.lock()
        guard !active else { lock.unlock(); reply(nil); return }
        active = true
        lock.unlock()
        let timeout = DispatchWorkItem { exit(EXIT_FAILURE) }
        watchdog.asyncAfter(deadline: .now() + LoomCMSVerifierInterface.serviceTimeout, execute: timeout)
        worker.async {
            let record = Self.verifySignature(signature, digest: digest, certificate: certificate)
                ? LoomCMSSignerExtractor.record(signature)?.encoded : nil
            timeout.cancel()
            self.lock.lock()
            self.active = false
            self.lock.unlock()
            reply(record)
        }
    }

    public static func verifySignature(_ signature: Data, digest: Data, certificate: Data) -> Bool {
        guard LoomCMSVerifierInterface.acceptable(signature, digest: digest, certificate: certificate) else { return false }
        var decoder: CMSDecoder?
        guard CMSDecoderCreate(&decoder) == errSecSuccess, let decoder,
              signature.withUnsafeBytes({ bytes in
                  guard let address = bytes.baseAddress else { return errSecParam }
                  return CMSDecoderUpdateMessage(decoder, address, bytes.count)
              }) == errSecSuccess,
              CMSDecoderFinalizeMessage(decoder) == errSecSuccess else { return false }
        var count = 0
        var content: CFData?
        var signer: SecCertificate?
        var trust: SecTrust?
        var status = CMSSignerStatus.unsigned
        return CMSDecoderGetNumSigners(decoder, &count) == errSecSuccess && count == 1 &&
            CMSDecoderCopyContent(decoder, &content) == errSecSuccess && (content as Data?) == digest &&
            CMSDecoderCopySignerStatus(decoder, 0, SecPolicyCreateBasicX509(), false, &status, &trust, nil) == errSecSuccess &&
            status == .valid &&
            CMSDecoderCopySignerCert(decoder, 0, &signer) == errSecSuccess &&
            signer.map { SecCertificateCopyData($0) as Data } == certificate
    }
}
