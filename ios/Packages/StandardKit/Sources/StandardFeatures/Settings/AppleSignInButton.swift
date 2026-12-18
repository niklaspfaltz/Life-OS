import AuthenticationServices
import SwiftUI

enum AppleSignInResult {
    case success(identityToken: String)
    case failure(AppleSignInFailure)
    case cancelled
}

struct AppleSignInFailure: Error {
    let message: String
}

/// Sign in with Apple. Returns only the identity token; the STANDARD server verifies it with
/// Apple. No name or email is requested.
struct AppleSignInButton: View {
    let colorScheme: ColorScheme
    let completion: (AppleSignInResult) -> Void

    var body: some View {
        SignInWithAppleButton(.signIn) { request in
            request.requestedScopes = []
        } onCompletion: { result in
            switch result {
            case .success(let authorization):
                guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                      let data = credential.identityToken, let token = String(data: data, encoding: .utf8) else {
                    completion(.failure(AppleSignInFailure(message: "Apple did not return a sign-in token. Please try again.")))
                    return
                }
                completion(.success(identityToken: token))
            case .failure(let error):
                if let authorizationError = error as? ASAuthorizationError, authorizationError.code == .canceled {
                    completion(.cancelled)
                } else {
                    completion(.failure(AppleSignInFailure(message: error.localizedDescription)))
                }
            }
        }
        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
        // The button does not restyle in place when the appearance changes.
        .id(colorScheme)
    }
}
