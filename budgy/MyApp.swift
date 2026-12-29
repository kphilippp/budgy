import SwiftUI
import SwiftData
import UIKit

@main struct BudgyApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var sync = SyncService()
    @State private var lock = BiometricLock()
    @State private var accounts = AccountStore()

    let container: ModelContainer

    /// Unit tests launch the app to run inside it; it shouldn't sync or touch an account meanwhile.
    private static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    init() {
        do {
            container = try ModelContainer(for: Schema(BudgySchema.models))
        } catch {
            fatalError("Could not open Budgy's database: \(error)")
        }
        Self.configureNavigationTitles()
    }

    /// Navigation titles in New York, matching Budgy's serif display type and mineral ink.
    private static func configureNavigationTitles() {
        let ink = UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xE6EEEA) : UIColor(hex: 0x13201C) }
        func serif(_ style: UIFont.TextStyle, weight: UIFont.Weight) -> UIFont {
            let base = UIFont.preferredFont(forTextStyle: style).fontDescriptor
            let descriptor = (base.withDesign(.serif) ?? base)
                .addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
            return UIFont(descriptor: descriptor, size: 0)
        }
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [.font: serif(.largeTitle, weight: .semibold), .foregroundColor: ink]
        bar.titleTextAttributes = [.font: serif(.headline, weight: .semibold), .foregroundColor: ink]
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(sync)
                .environment(lock)
                .environment(accounts)
                .task {
                    guard !Self.isRunningTests else { return }
                    let context = container.mainContext
                    let store = accounts
                    sync.api = store.api
                    sync.currentUserID = { store.currentUser.flatMap { $0.isLocalDemo ? nil : $0.id } }
                    sync.watchForEdits(in: context)
                    SampleData.ensureDefaultCategories(context: context)
                    #if DEBUG
                    // `-BudgyDevLogin <name>` with BUDGY_DEV_LOGIN_SECRET in the launch environment signs a
                    // simulator in to the dev server as a test user, for sync testing without Sign in with Apple.
                    if let name = UserDefaults.standard.string(forKey: "BudgyDevLogin"),
                       let secret = ProcessInfo.processInfo.environment["BUDGY_DEV_LOGIN_SECRET"],
                       accounts.currentUser?.appleUserID != "dev:\(name)" {
                        if !ServerConfig.usesDevServer { await accounts.switchServer(toDev: true) }
                        if let isNew = try? await accounts.signInForTesting(name: name, secret: secret), let user = accounts.currentUser {
                            AccountSetup.prepare(for: user, isNewUser: isNew, context: context, sync: sync)
                            accounts.completeOnboarding()
                        }
                    }
                    // `-BudgyDemo YES` skips onboarding with a local demo profile and the Demo Bank (design review, screenshots).
                    if UserDefaults.standard.bool(forKey: "BudgyDemo") && !accounts.hasCompletedOnboarding {
                        accounts.useLocalDemoProfile()
                        await sync.connectDemoBank(context: context)
                        SyncService.performHousekeeping(context: context)
                        accounts.completeOnboarding()
                    }
                    #endif
                    await lock.unlock()
                    await refresh()
                }
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            guard !Self.isRunningTests else { return }
            switch phase {
            case .background:
                lock.lockIfNeeded()
                // Send any last edits; iOS gives a backgrounded app a few seconds for this.
                let task = UIApplication.shared.beginBackgroundTask(withName: "Budgy sync")
                Task {
                    await sync.pushNow(context: container.mainContext)
                    UIApplication.shared.endBackgroundTask(task)
                }
            case .active:
                Task {
                    if !lock.isUnlocked { await lock.unlock() }
                    await refresh()
                }
            default:
                break
            }
        }
    }

    /// On launch and whenever Budgy comes back: confirm the Apple ID still allows Budgy, finish any
    /// setup a past launch couldn't, then refresh bank data.
    private func refresh() async {
        let context = container.mainContext
        await accounts.checkAppleCredential()
        if accounts.isSignedIn && !accounts.isFinishingSetup {
            await AccountSetup.resume(api: accounts.api, context: context, sync: sync)
        }
        await sync.sync(context: context)
    }
}
