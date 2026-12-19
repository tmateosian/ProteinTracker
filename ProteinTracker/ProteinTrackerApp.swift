//
//  ProteinTrackerApp.swift
//  ProteinTracker
//
//  Created by Tim Mateosian on 12/8/26.
//

import os
import SwiftData
import SwiftUI
#if canImport(FirebaseAppCheck)
import FirebaseAppCheck
#endif
#if canImport(FirebaseCore)
import FirebaseCore
#endif

@MainActor
enum FirebaseBootstrap {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.mateosian.ProteinTracker",
        category: "FirebaseBootstrap"
    )
    private static var hasConfigured = false

    static var isConfigured: Bool {
        hasConfigured
    }

    static func configureIfNeeded() {
        #if canImport(FirebaseCore)
        guard !hasConfigured else { return }

        guard Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil else {
            logger.error("GoogleService-Info.plist not found in main bundle; skipping FirebaseApp.configure().")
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
        hasConfigured = true
        #endif
    }
}

@main
struct ProteinTrackerApp: App {
    private let modelContainer: ModelContainer

    init() {
        FirebaseBootstrap.configureIfNeeded()
        let container = ProteinModelContainerFactory.makeContainer()
        ProteinSwiftDataMapper.migrateLocalDefaultsIfNeeded(in: container.mainContext)
        self.modelContainer = container
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(modelContainer)
    }
}
