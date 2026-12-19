//
//  ProteinTrackerApp.swift
//  ProteinTracker
//
//  Created by Tim Mateosian on 12/8/26.
//

import SwiftData
import SwiftUI
#if canImport(FirebaseAppCheck)
import FirebaseAppCheck
#endif
#if canImport(FirebaseCore)
import FirebaseCore
#endif

enum FirebaseBootstrap {
    static func configureIfNeeded() {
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
