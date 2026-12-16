import XCTest
@testable import StreamOneTV

final class XtreamParsingTests: XCTestCase {
    func testAuthenticationResponseReadsUserAndServerInfo() throws {
        let data = try fixture("auth-active")
        let account = try XtreamAuthenticationParser.parse(data)

        XCTAssertEqual(account.status, "Active")
        XCTAssertNil(account.expirationDate)
        XCTAssertEqual(account.serverInfo?.host, "provider.example")
        XCTAssertEqual(account.serverInfo?.port, "8080")
    }

    func testAuthenticationSupportsTopLevelFormatAndRejectsExpiredAccounts() throws {
        let alternate = Data(#"{"auth":true,"status":"active","exp_date":"0"}"#.utf8)
        XCTAssertNoThrow(try XtreamAuthenticationParser.parse(alternate))

        let expired = Data(#"{"user_info":{"auth":"1","status":"Expired","exp_date":"1"}}"#.utf8)
        XCTAssertThrowsError(try XtreamAuthenticationParser.parse(expired)) { error in
            guard case XtreamAPIError.accountExpired = error else {
                return XCTFail("Expected an expired account error, received \(error)")
            }
        }
    }

    func testLiveCategoriesDecodeStringAndNumericIdentifiersAndOptionalFields() throws {
        let categories = try JSONDecoder().decode([LiveCategory].self, from: fixture("live-categories"))
        XCTAssertEqual(categories.count, 2)
        XCTAssertEqual(categories[0].id, "12")
        XCTAssertEqual(categories[0].name, "News")
        XCTAssertEqual(categories[0].parentID, "0")
        XCTAssertEqual(categories[1].name, "Category 13")
        XCTAssertNil(categories[1].parentID)
    }

    func testLiveChannelsDecodeOptionalFieldsSafely() throws {
        let channels = try JSONDecoder().decode([LiveChannel].self, from: fixture("live-channels"))
        XCTAssertEqual(channels.count, 2)
        XCTAssertEqual(channels[0].id, "42")
        XCTAssertEqual(channels[0].name, "Example News")
        XCTAssertEqual(channels[0].logoURL?.absoluteString, "https://provider.example/logo.png")
        XCTAssertEqual(channels[0].categoryID, "12")
        XCTAssertNil(channels[1].logoURL)
        XCTAssertEqual(channels[1].name, "Channel 43")
    }

    func testServerURLNormalizationAvoidsDuplicatedPlayerPath() throws {
        let server = try XtreamServerURL("HTTP://provider.example//portal/player_api.php/")
        XCTAssertEqual(server.baseURL.absoluteString, "http://provider.example/portal")
        XCTAssertEqual(server.playerAPIURL.absoluteString, "http://provider.example/portal/player_api.php")
        XCTAssertTrue(server.usesInsecureHTTP)

        let requestURL = try server.requestURL(username: "user name", password: "p&ss", action: "get_live_streams")
        let query = URLComponents(url: requestURL, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(query?.first(where: { $0.name == "username" })?.value, "user name")
        XCTAssertEqual(query?.first(where: { $0.name == "password" })?.value, "p&ss")
    }

    func testServerURLRejectsEmbeddedCredentialsAndQuery() {
        XCTAssertThrowsError(try XtreamServerURL("https://user:secret@provider.example"))
        XCTAssertThrowsError(try XtreamServerURL("https://provider.example?token=secret"))
    }

    func testLoginValidationReportsMissingFieldsWithoutNetworkAccess() async {
        let viewModel = await MainActor.run {
            LoginViewModel(credentialStore: EmptyCredentialStore()) { _, _ in
                XCTFail("Authentication must not run when required fields are empty.")
            }
        }

        await viewModel.connect()
        let errors = await viewModel.fieldErrors
        XCTAssertEqual(errors["server"], "Enter your provider server address.")
        XCTAssertEqual(errors["username"], "Enter your username.")
        XCTAssertEqual(errors["password"], "Enter your password.")
    }

    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }
}

private struct EmptyCredentialStore: CredentialStoring {
    func load() throws -> ProviderCredentials? { nil }
    func save(_ credentials: ProviderCredentials) throws { }
    func delete() throws { }
}
