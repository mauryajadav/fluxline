import SwiftUI

@main struct FluxlineApp: App {
    @AppStorage("appearance") private var appearance = "System"
    @StateObject private var session = Session()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Group {
                if let ledger = session.data {
                    Workspace(ledger: ledger)
                } else if session.setup {
                    NavigationStack { PairView() }
                } else {
                    VStack(spacing: 22) {
                        Image("Brand").resizable().frame(width: 80, height: 80).clipShape(.rect(cornerRadius: 20))
                        Text("Fluxline").font(.largeTitle.bold())
                        if session.canRetryAuthentication {
                            Button {
                                session.authenticate()
                            } label: {
                                Label("Try again", systemImage: "faceid")
                            }
                            .prominentGlass()
                        } else {
                            ProgressView().accessibilityLabel("Authenticating")
                        }
                    }
                }
            }
            .environmentObject(session)
            .preferredColorScheme(appearance == "System" ? nil : appearance == "Dark" ? .dark : .light)
            .tint(.flux)
            .privacySensitive()
            #if os(iOS)
                .alert("Import bank access from your Mac?", isPresented: $session.offerBankImport) {
                    Button("Import and fetch on unlock") { Task { await session.importBanks(automatic: true) } }
                    Button("Import for manual fetch") { Task { await session.importBanks(automatic: false) } }
                    Button("Cancel", role: .cancel) { BankInbox.finish("cancelled") }
                } message: {
                    Text(
                        "Fluxline will verify your linked banks with Plaid, download transactions and save credentials in this iPhone’s Keychain. Plaid advises against keeping long-lived tokens on client devices. Revoking Mac sync won’t revoke bank access."
                    )
                }
            #endif
            .overlay {
                if phase != .active {
                    Rectangle().fill(.regularMaterial).ignoresSafeArea().overlay(
                        Image(systemName: "lock.fill").font(.title))
                }
            }
            .alert(
                "Fluxline",
                isPresented: Binding(get: { session.message != nil }, set: { if !$0 { session.message = nil } })
            ) {
                Button("OK") { session.message = nil }
            } message: {
                Text(session.message ?? "")
            }
            .onChange(of: phase, initial: true) { _, next in
                if next == .background { session.lock(background: true) }
                if next == .active { session.becameActive() }
            }
        }
    }
}

extension Color {
    #if os(iOS)
        static let flux = Color(
            uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.68, green: 0.65, blue: 1, alpha: 1)
                    : UIColor(red: 0.34, green: 0.31, blue: 0.84, alpha: 1)
            })
        static let mintInk = Color(
            uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.31, green: 0.85, blue: 0.69, alpha: 1)
                    : UIColor(red: 0.02, green: 0.47, blue: 0.36, alpha: 1)
            })
    #else
        static let flux = Color.indigo
        static let mintInk = Color.green
    #endif
    static var paper: Color {
        #if os(iOS)
            Color(uiColor: .secondarySystemGroupedBackground)
        #else
            Color(nsColor: .controlBackgroundColor)
        #endif
    }
    static var canvas: Color {
        #if os(iOS)
            Color(uiColor: .systemGroupedBackground)
        #else
            Color(nsColor: .windowBackgroundColor)
        #endif
    }
}
extension View {
    @ViewBuilder func prominentGlass() -> some View {
        if #available(iOS 26, macOS 26, *) {
            self.buttonStyle(.glassProminent).controlSize(.large)
        } else {
            self.buttonStyle(.borderedProminent).controlSize(.large)
        }
    }
    @ViewBuilder func capsuleGlass() -> some View {
        if #available(iOS 26, macOS 26, *) {
            self.glassEffect(.regular, in: .capsule)
        } else {
            self.background(.thinMaterial, in: Capsule())
        }
    }
    @ViewBuilder func minimizeTabs() -> some View {
        #if os(iOS)
            if #available(iOS 26, *) { self.tabBarMinimizeBehavior(.onScrollDown) } else { self }
        #else
            self
        #endif
    }
    func panel() -> some View {
        self.padding(17).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.paper, in: .rect(cornerRadius: 22))
    }
}

func money(_ amount: Int64, _ code: String = "USD") -> String {
    (Decimal(amount) / 100).formatted(.currency(code: code))
}

struct Workspace: View {
    let ledger: Ledger
    @EnvironmentObject private var session: Session
    var body: some View {
        TabView {
            NavigationStack { Home(ledger: ledger) }
                .tabItem { Label("Overview", systemImage: "rectangle.grid.2x2") }
            NavigationStack { Trends(ledger: ledger) }.tabItem { Label("Trends", systemImage: "chart.xyaxis.line") }
            NavigationStack { Activity(ledger: ledger) }
                .tabItem { Label("Activity", systemImage: "list.bullet.rectangle") }
            NavigationStack { Budgets(ledger: ledger) }
                .tabItem { Label("Budgets", systemImage: "chart.pie") }
            NavigationStack { More(ledger: ledger) }
                .tabItem { Label("More", systemImage: "ellipsis") }
                .badge((session.book?.edits.count ?? 0) + (session.book?.conflicts.count ?? 0))
        }.minimizeTabs()
            .task {
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(90)) } catch { return }
                    await session.checkForMacChanges()
                }
            }
    }
}
