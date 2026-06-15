import Foundation
import WebKit
import Observation

@MainActor
@Observable
final class AccountModel {
    private(set) var isSignedIn: Bool
    var showLogin = false
    var promptReason: String?

    @ObservationIgnored private let signedInKey = "decryptDaySignedIn"

    let loginURL = URL(string: "https://decrypt.day/login")!

    init() {
        isSignedIn = UserDefaults.standard.bool(forKey: signedInKey)
    }

    func requestLogin(reason: String? = nil) {
        promptReason = reason
        showLogin = true
    }

    func completeLogin() async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let cookies: [HTTPCookie] = await withCheckedContinuation { continuation in
            store.getAllCookies { continuation.resume(returning: $0) }
        }
        var sawSession = false
        for cookie in cookies {
            HTTPCookieStorage.shared.setCookie(cookie)
            if cookie.domain.contains("decrypt.day") { sawSession = true }
        }
        isSignedIn = sawSession
        UserDefaults.standard.set(isSignedIn, forKey: signedInKey)
        showLogin = false
        promptReason = nil
    }

    func signOut() {
        isSignedIn = false
        UserDefaults.standard.set(false, forKey: signedInKey)
        for cookie in HTTPCookieStorage.shared.cookies ?? [] where cookie.domain.contains("decrypt.day") {
            HTTPCookieStorage.shared.deleteCookie(cookie)
        }
        let store = WKWebsiteDataStore.default().httpCookieStore
        Task {
            let cookies: [HTTPCookie] = await withCheckedContinuation { continuation in
                store.getAllCookies { continuation.resume(returning: $0) }
            }
            for cookie in cookies where cookie.domain.contains("decrypt.day") {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    store.delete(cookie) { continuation.resume() }
                }
            }
        }
    }
}
