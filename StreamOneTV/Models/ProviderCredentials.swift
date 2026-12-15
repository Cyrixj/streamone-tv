import Foundation

struct ProviderCredentials: Codable, Equatable {
    let serverURL: String
    let username: String
    let password: String
}
