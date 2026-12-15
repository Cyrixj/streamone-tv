import Foundation

enum XtreamAPIError: LocalizedError {
    case invalidServerAddress
    case invalidResponse
    case authenticationRejected
    case accountExpired
    case connectionFailed
    case providerUnavailable
    case insecureHTTPConfirmationRequired

    var errorDescription: String? {
        switch self {
        case .invalidServerAddress:
            return "Enter a valid provider server address."
        case .invalidResponse:
            return "The provider returned an unexpected response."
        case .authenticationRejected:
            return "Login failed. Check the server address, username, and password."
        case .accountExpired:
            return "This provider account is expired."
        case .connectionFailed:
            return "Couldn't reach the provider. Check the server address and network connection."
        case .providerUnavailable:
            return "The provider is unavailable right now. Try again later."
        case .insecureHTTPConfirmationRequired:
            return "Confirm the unencrypted HTTP connection before sending login details."
        }
    }
}
