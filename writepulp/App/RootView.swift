//
//  RootView.swift
//  writepulp

import SwiftUI

enum AppRoute: Equatable {
    case splash
    case onboarding
    case auth(AuthStart)
    case main
    /// Started without a connection: downloads only.
    case offline
}

@MainActor
struct RootView: View {
    let dependencies: AppDependencies

    @Environment(SessionStore.self) private var session
    @Environment(AppPreferences.self) private var preferences
    @State private var route: AppRoute = .splash

    var body: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()

            switch route {
            case .splash:
                SplashView {
                    withAnimation(.easeInOut(duration: 0.28)) { route = startRoute }
                }
                 .transition(.asymmetric(insertion: .identity,
                                        removal: .scale(scale: 0.94).combined(with: .opacity)))
            case .onboarding:
                OnboardingView(
                    onGetStarted: { finishOnboarding(then: .auth(.signUp)) },
                    onSkipOrLogin: { finishOnboarding(then: .auth(.login)) }
                )
                .transition(.opacity)
            case .auth(let start):
                AuthFlowView(start: start, authService: dependencies.authService) {
                    withAnimation(.easeInOut(duration: 0.28)) { route = .main }
                }
                .transition(.opacity)
            case .main:
                MainView(dependencies: dependencies)
                    .transition(.opacity)
            case .offline:
                OfflineRootView(dependencies: dependencies) {
                    withAnimation(.easeInOut(duration: 0.28)) { route = .main }
                }
                .transition(.opacity)
            }
        }
        // Signed out from inside the app (logout, guest → login): back to login.
        // An expired session waits for the alert.
        .onChange(of: session.isLoggedIn || session.isLoggedInAsGuest) { _, isSignedIn in
            if !isSignedIn, route == .main, !session.didSessionExpire {
                withAnimation { route = .auth(.login) }
            }
        }
        .task {
            ReaderEventTracker.shared.configure(api: dependencies.apiClient)
            PushNotifications.shared.configure(api: dependencies.apiClient, session: dependencies.storage.session)
            await dependencies.readerService.syncPendingProgress()
        }
        // Progress and reading time recorded offline go out as soon as there's a connection.
        .onChange(of: dependencies.networkMonitor.isOnline) { _, isOnline in
            if isOnline { Task { await dependencies.readerService.syncPendingProgress() } }
        }
        .toast(Binding(
            get: { dependencies.readerService.offlineReading.syncMessage },
            set: { dependencies.readerService.offlineReading.syncMessage = $0 }
        ))
        .onChange(of: session.didSessionExpire) { _, didExpire in
            if didExpire { Task { await PushNotifications.shared.forgetToken() } }
        }
        .alert("session_expired_title", isPresented: .constant(session.didSessionExpire)) {
            Button("ok") {
                session.acknowledgeSessionExpired()
                withAnimation { route = .auth(.login) }
            }
        } message: {
            Text("session_expired_message")
        }
    }

    private func finishOnboarding(then next: AppRoute) {
        preferences.setFirstTimeCompleted()
        withAnimation(.easeInOut(duration: 0.28)) { route = next }
    }

    private var startRoute: AppRoute {
        if preferences.isFirstTime { return .onboarding }
        // Nothing but downloads works without a connection; checked only at launch.
        if session.isLoggedIn, !dependencies.networkMonitor.isOnline { return .offline }
        if session.isLoggedIn || session.isLoggedInAsGuest { return .main }
        return .auth(.login)
    }
}

#Preview {
    let dependencies = AppDependencies()
    return RootView(dependencies: dependencies)
        .writePulpTheme(dependencies.storage.app)
        .localStorage(dependencies.storage)
        .environment(dependencies.networkMonitor)
}
