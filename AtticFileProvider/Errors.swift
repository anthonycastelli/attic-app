import AtticAPI
import AtticKit
import FileProvider

/// Turns API errors into the errors the File Provider knows how to show and retry.
enum ProviderError {
    static func map(_ error: any Error) -> any Error {
        if let error = error as? NSFileProviderError { return error }
        if error is CancellationError { return CocoaError(.userCancelled) }
        if error is URLError { return NSFileProviderError(.serverUnreachable) }
        guard let error = error as? AtticClientError else { return error }
        switch error {
        case .notSignedIn, .differentServer: return NSFileProviderError(.notAuthenticated)
        case .offline: return NSFileProviderError(.serverUnreachable)
        case .invalidResponse: return NSFileProviderError(.serverUnreachable)
        case let .api(code, reason, _, _):
            switch code {
            case .notAuthenticated, .twoFactorRequired: return NSFileProviderError(.notAuthenticated)
            case .notFound: return NSFileProviderError(.noSuchItem)
            case .nameTaken: return NSFileProviderError(.filenameCollision)
            case .quotaExceeded, .volumeFull: return NSFileProviderError(.insufficientQuota)
            case .anchorExpired: return NSFileProviderError(.syncAnchorExpired)
            case .forbidden: return CocoaError(.fileWriteNoPermission, userInfo: [NSLocalizedDescriptionKey: reason])
            case .invalidName: return CocoaError(.fileWriteInvalidFileName, userInfo: [NSLocalizedDescriptionKey: reason])
            case .rateLimited, .internalError: return NSFileProviderError(.serverUnreachable)
            default: return NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue,
                                    userInfo: [NSLocalizedDescriptionKey: reason])
            }
        }
    }
}
