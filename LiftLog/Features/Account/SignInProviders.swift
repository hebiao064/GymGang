import AuthenticationServices
import CryptoKit
import UIKit

/// 弹出系统的 Apple 登录
@MainActor
final class AppleSignIn: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<ASAuthorizationAppleIDCredential, Error>?

    static func credential(nonce: String) async throws -> AccountAPI.Credential {
        let flow = AppleSignIn()
        let result = try await withCheckedThrowingContinuation { continuation in
            flow.continuation = continuation
            let request = ASAuthorizationAppleIDProvider().createRequest()
            request.requestedScopes = [.fullName, .email]
            request.nonce = nonce
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = flow
            controller.presentationContextProvider = flow
            controller.performRequests()
        }
        guard let token = result.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else { throw AccountError(code: "invalid_identity") }
        var fields = ["token": token, "nonce": nonce]
        fields["code"] = result.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        let name = result.fullName.map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) } ?? ""
        return .init(provider: "apple", fields: fields, name: name)
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        if let credential = authorization.credential as? ASAuthorizationAppleIDCredential { finish(.success(credential)) } else { finish(.failure(AccountError(code: "invalid_identity"))) }
    }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        finish(.failure((error as? ASAuthorizationError)?.code == .canceled ? CancellationError() : AccountError(code: "apple_failed")))
    }
    private func finish(_ result: Result<ASAuthorizationAppleIDCredential, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor { .current }
}

/// Google 登录：官方网页授权（OAuth + PKCE），不需要 Google 的 SDK
@MainActor
final class GoogleSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    static func credential(nonce: String) async throws -> AccountAPI.Credential {
        let client = AccountConfig.googleClientID
        // Google 规定的回调地址：客户端 ID 倒过来
        let scheme = client.split(separator: ".").reversed().joined(separator: "."), redirect = "\(scheme):/oauth2redirect"
        let verifier = random(), state = random()
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = ["client_id": client, "redirect_uri": redirect, "response_type": "code", "scope": "openid email", "state": state, "nonce": nonce,
                                 "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).base64URL, "code_challenge_method": "S256", "prompt": "select_account"]
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        let callback = try await authorize(components.url!, scheme: scheme)
        let reply = Dictionary((URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        if reply["error"] == "access_denied" { throw CancellationError() }
        guard reply["state"] == state, let code = reply["code"] else { throw AccountError(code: "invalid_identity") }
        return .init(provider: "google", fields: ["token": try await exchange(code, client: client, verifier: verifier, redirect: redirect), "nonce": nonce])
    }

    private static func authorize(_ url: URL, scheme: String) async throws -> URL {
        let context = GoogleSignIn()
        var session: ASWebAuthenticationSession?
        defer { session = nil }
        return try await withCheckedThrowingContinuation { continuation in
            session = ASWebAuthenticationSession(url: url, callback: .customScheme(scheme)) { url, error in
                if let url { continuation.resume(returning: url) } else {
                    continuation.resume(throwing: (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin ? CancellationError() : AccountError.offline)
                }
                withExtendedLifetime(context) {}
            }
            session?.presentationContextProvider = context
            session?.start()
        }
    }

    private static func exchange(_ code: String, client: String, verifier: String, redirect: String) async throws -> String {
        struct Reply: Decodable { var id_token: String }
        var form = URLComponents()
        form.queryItems = ["code": code, "client_id": client, "code_verifier": verifier, "redirect_uri": redirect, "grant_type": "authorization_code"].map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // 加号在表单里表示空格，要转义
        request.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        guard let (data, _) = try? await URLSession(configuration: .ephemeral).data(for: request) else { throw AccountError.offline }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw AccountError(code: "invalid_identity") }
        return reply.id_token
    }

    private static func random() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64URL }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { .current }
}

private extension Data {
    var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}

private extension ASPresentationAnchor {
    @MainActor static var current: ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow ?? ASPresentationAnchor()
    }
}
