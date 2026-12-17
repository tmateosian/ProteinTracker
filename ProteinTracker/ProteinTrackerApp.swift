//
//  ProteinTrackerApp.swift
//  ProteinTracker
//
//  Created by Tim Mateosian on 12/8/26.
//

import SwiftUI
#if canImport(FirebaseAppCheck)
import FirebaseAppCheck
#endif
#if canImport(FirebaseCore)
import FirebaseCore
#endif

@main
struct ProteinTrackerApp: App {
    init() {
        Self.configureFirebaseIfAvailable()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }

    private static func configureFirebaseIfAvailable() {
        #if canImport(FirebaseCore)
        guard Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil,
              FirebaseApp.app() == nil else {
            return
        }

        #if canImport(FirebaseAppCheck)
        #if DEBUG
        AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
        #else
        #if os(visionOS)
        AppCheck.setAppCheckProviderFactory(DeviceCheckProviderFactory())
        #else
        AppCheck.setAppCheckProviderFactory(AppAttestProviderFactory())
        #endif
        #endif
        #endif

        FirebaseApp.configure()
        #endif
    }
}
