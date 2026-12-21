import AppKit
import AuthenticationServices
import CryptoKit

final class Auth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = Auth()

    var clientID: String {
        (Bundle.main.object(forInfoDictionaryKey: "MunshiGoogleClientID") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var required: Bool { !clientID.isEmpty }
    var name: String? { UserDefaults.standard.string(forKey: "userName") }
    var email: String? { UserDefaults.standard.string(forKey: "userEmail") }
    var signedIn: Bool { !required || email != nil }
    private var session: ASWebAuthenticationSession?

    private var redirectScheme: String { clientID.split(separator: ".").reversed().joined(separator: ".") }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? ASPresentationAnchor()
    }

    private func b64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func signIn(completion: @escaping (String?) -> Void) {
        guard required else { completion(nil); return }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = b64url(Data(bytes))
        let challenge = b64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        let redirect = "\(redirectScheme):/oauth2redirect"
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: "openid email profile"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
        ]
        let s = ASWebAuthenticationSession(url: c.url!, callbackURLScheme: redirectScheme) { url, err in
            self.session = nil
            if let err = err { DispatchQueue.main.async { completion("Sign-in failed: \(err.localizedDescription)") }; return }
            guard let url = url,
                  let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else {
                DispatchQueue.main.async { completion("Sign-in failed: no authorization code") }; return
            }
            self.exchange(code: code, verifier: verifier, redirect: redirect, completion: completion)
        }
        s.presentationContextProvider = self
        session = s
        s.start()
    }

    private func exchange(code: String, verifier: String, redirect: String, completion: @escaping (String?) -> Void) {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            .init(name: "client_id", value: clientID), .init(name: "code", value: code),
            .init(name: "code_verifier", value: verifier), .init(name: "grant_type", value: "authorization_code"),
            .init(name: "redirect_uri", value: redirect),
        ]
        req.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        URLSession.shared.dataTask(with: req) { data, _, err in
            var msg: String? = "Sign-in failed"
            if let data = data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let idt = obj["id_token"] as? String {
                let parts = idt.split(separator: ".")
                if parts.count > 1 {
                    var p = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                    while p.count % 4 != 0 { p += "=" }
                    if let d = Data(base64Encoded: p),
                       let claims = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                       let email = claims["email"] as? String {
                        // Only name and email are kept; the tokens are discarded.
                        UserDefaults.standard.set(email, forKey: "userEmail")
                        UserDefaults.standard.set(claims["name"] as? String ?? email, forKey: "userName")
                        msg = nil
                    }
                }
            } else if let err = err { msg = "Sign-in failed: \(err.localizedDescription)" }
            DispatchQueue.main.async { completion(msg) }
        }.resume()
    }

    func signOut() {
        UserDefaults.standard.removeObject(forKey: "userEmail")
        UserDefaults.standard.removeObject(forKey: "userName")
    }
}
