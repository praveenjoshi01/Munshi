import Foundation
import AppKit
import AuthenticationServices
import CryptoKit
import MunshiCore

struct Account: Codable { let name: String; let email: String }

/// Google sign-in: OAuth 2 authorisation code + PKCE (S256) in the system web-authentication session.
/// Only name and email are kept (in `<home>/account.json`); no tokens are stored.
final class SignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    let clientID: String
    private var session: ASWebAuthenticationSession?

    init(clientID: String) { self.clientID = clientID }

    var isRequired: Bool { !clientID.isEmpty }

    var account: Account? {
        guard let d = try? Data(contentsOf: Env.store.accountURL) else { return nil }
        return try? JSONDecoder().decode(Account.self, from: d)
    }

    var isSatisfied: Bool { !isRequired || account != nil }

    func signOut() { try? FileManager.default.removeItem(at: Env.store.accountURL) }

    private var reversedClientID: String { clientID.split(separator: ".").reversed().joined(separator: ".") }
    private var redirect: String { "\(reversedClientID):/oauth2redirect" }

    private static func b64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// Call on the main thread.
    func start(completion: @escaping (Result<Account, Error>) -> Void) {
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = SignIn.b64url(Data(bytes))
        let challenge = SignIn.b64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        var sb = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, sb.count, &sb)
        let state = SignIn.b64url(Data(sb))

        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: "openid email profile"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
        ]
        let s = ASWebAuthenticationSession(url: c.url!, callbackURLScheme: reversedClientID) { [weak self] url, error in
            guard let self = self else { return }
            self.session = nil
            if let error = error { return DispatchQueue.main.async { completion(.failure(error)) } }
            guard let url = url,
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  items.first(where: { $0.name == "state" })?.value == state,
                  let code = items.first(where: { $0.name == "code" })?.value else {
                return DispatchQueue.main.async { completion(.failure(RefineError("Sign-in was not completed."))) }
            }
            self.exchange(code: code, verifier: verifier, completion: completion)
        }
        s.presentationContextProvider = self
        s.prefersEphemeralWebBrowserSession = false
        session = s
        if !s.start() {
            session = nil
            completion(.failure(RefineError("Sign-in could not be started.")))
        }
    }

    private func exchange(code: String, verifier: String, completion: @escaping (Result<Account, Error>) -> Void) {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            .init(name: "code", value: code), .init(name: "client_id", value: clientID),
            .init(name: "code_verifier", value: verifier), .init(name: "redirect_uri", value: redirect),
            .init(name: "grant_type", value: "authorization_code"),
        ]
        req.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        URLSession.shared.dataTask(with: req) { data, _, _ in
            func fail() { DispatchQueue.main.async { completion(.failure(RefineError("Sign-in failed."))) } }
            guard let data = data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let idToken = obj["id_token"] as? String else { return fail() }
            let parts = idToken.split(separator: ".")
            guard parts.count >= 2 else { return fail() }
            var p = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while p.count % 4 != 0 { p += "=" }
            guard let pd = Data(base64Encoded: p),
                  let claims = try? JSONSerialization.jsonObject(with: pd) as? [String: Any],
                  let email = claims["email"] as? String else { return fail() }
            let account = Account(name: (claims["name"] as? String) ?? email, email: email)
            do {
                try FileManager.default.createDirectory(at: Env.store.home, withIntermediateDirectories: true)
                try JSONEncoder().encode(account).write(to: Env.store.accountURL, options: .atomic)
            } catch { return fail() }
            DispatchQueue.main.async { completion(.success(account)) }
        }.resume()
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
    }
}
