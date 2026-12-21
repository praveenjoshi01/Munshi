import AppKit
import AuthenticationServices
import CryptoKit

/// Google sign-in (OAuth 2 + PKCE, no client secret). Used for identity only:
/// the user's name and email are kept locally, no tokens are stored, and no text is ever sent.
final class GoogleAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = GoogleAuth()

    /// OAuth client ID of type "iOS" from Google Cloud, baked into Info.plist by scripts/build.sh.
    var clientID: String? {
        let id = Bundle.main.object(forInfoDictionaryKey: "MunshiGoogleClientID") as? String
        return (id?.isEmpty ?? true) ? nil : id
    }
    var isConfigured: Bool { clientID != nil }

    var email: String? { UserDefaults.standard.string(forKey: "userEmail") }
    var name: String? { UserDefaults.standard.string(forKey: "userName") }
    var isSignedIn: Bool { email != nil }

    private var session: ASWebAuthenticationSession?
    private var anchor: NSWindow?

    func signOut() {
        UserDefaults.standard.removeObject(forKey: "userEmail")
        UserDefaults.standard.removeObject(forKey: "userName")
    }

    func signIn(completion: @escaping (Error?) -> Void) {
        guard let clientID else { return completion(AuthError("Google sign-in is not configured in this build.")) }
        let scheme = clientID.split(separator: ".").reversed().joined(separator: ".")
        let redirect = "\(scheme):/oauth2redirect"
        let verifier = Self.randomString()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.randomString()

        var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        url.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: "openid email profile"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
        ]

        let session = ASWebAuthenticationSession(url: url.url!, callbackURLScheme: scheme) { callback, error in
            guard let callback,
                  let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems,
                  items.first(where: { $0.name == "state" })?.value == state,
                  let code = items.first(where: { $0.name == "code" })?.value else {
                return DispatchQueue.main.async { completion(error ?? AuthError("Sign-in was cancelled.")) }
            }
            self.exchange(code: code, verifier: verifier, clientID: clientID, redirect: redirect, completion: completion)
        }
        session.presentationContextProvider = self
        self.session = session
        NSApp.activate(ignoringOtherApps: true)
        session.start()
    }

    private func exchange(code: String, verifier: String, clientID: String, redirect: String,
                          completion: @escaping (Error?) -> Void) {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "code", value: code),
            .init(name: "code_verifier", value: verifier),
            .init(name: "grant_type", value: "authorization_code"),
            .init(name: "redirect_uri", value: redirect),
        ]
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)

        URLSession.shared.dataTask(with: request) { data, _, error in
            var failure: Error? = error ?? AuthError("Google did not return an identity.")
            if let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let idToken = json["id_token"] as? String,
               let claims = Self.claims(of: idToken),
               let email = claims["email"] as? String {
                // The token came straight from Google over TLS, so its claims are trusted as-is.
                UserDefaults.standard.set(email, forKey: "userEmail")
                UserDefaults.standard.set(claims["name"] as? String ?? email, forKey: "userName")
                failure = nil
            }
            DispatchQueue.main.async { completion(failure) }
        }.resume()
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if anchor == nil { anchor = NSWindow() }
        return anchor!
    }

    private static func claims(of jwt: String) -> [String: Any]? {
        let parts = jwt.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func randomString() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

struct AuthError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
