//
//  AccountsView.swift
//  SideStore
//
//  Created by SideStore Multi-Account on 21/12/26.
//

import SwiftUI
import UIKit

struct AccountsView: View {
    @State private var accounts: [AccountRecord] = AuthManager.shared.accounts
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var accountPendingRemoval: AccountRecord?

    weak var presentingViewController: UIViewController?
    var onAccountsChanged: (() -> Void)?

    var body: some View {
        List {
            accountsSection
            addAccountSection
        }
        .navigationTitle(NSLocalizedString("Accounts", comment: ""))
        .alert(
            NSLocalizedString("Remove Account?", comment: ""),
            isPresented: isShowingRemoveAlert,
            presenting: accountPendingRemoval,
            actions: removeAlertActions,
            message: removeAlertMessage
        )
        .alert(
            NSLocalizedString("Account Error", comment: ""),
            isPresented: isShowingErrorAlert,
            actions: errorAlertActions,
            message: errorAlertMessage
        )
        .onAppear {
            reloadAccounts()
        }
    }

    private var accountsSection: some View {
        Section {
            if accounts.isEmpty {
                Text(NSLocalizedString("No Apple ID accounts signed in.", comment: ""))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(accounts) { record in
                    accountRow(for: record)
                }
            }
        } header: {
            Text(NSLocalizedString("Apple ID Accounts", comment: ""))
        } footer: {
            Text(NSLocalizedString("Tap an account to make it the default for new installs. Existing apps continue refreshing with the account that signed them.", comment: ""))
        }
    }

    private func accountRow(for record: AccountRecord) -> some View {
        SwiftUI.Button {
            guard !record.isActive else { return }
            setActive(record)
        } label: {
            HStack(spacing: 12) {
                accountStatusIcon(isActive: record.isActive)
                accountDetails(for: record)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            SwiftUI.Button(role: .destructive) {
                accountPendingRemoval = record
            } label: {
                Label(NSLocalizedString("Remove", comment: ""), systemImage: "trash")
            }
        }
    }

    private func accountStatusIcon(isActive: Bool) -> some View {
        let symbolName = isActive ? "checkmark.circle.fill" : "circle"
        let tint: Color = isActive ? .accentColor : .secondary
        return Image(systemName: symbolName)
            .foregroundStyle(tint)
            .font(.title3)
    }

    private func accountDetails(for record: AccountRecord) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(record.appleID)
                .foregroundStyle(.primary)
                .font(.body)

            HStack(spacing: 6) {
                if record.isActive {
                    Text(NSLocalizedString("Active", comment: ""))
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundStyle(Color.accentColor)
                }
                if let teamID = record.teamID, !teamID.isEmpty {
                    Text(teamID)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var addAccountSection: some View {
        Section {
            SwiftUI.Button {
                addAccount()
            } label: {
                HStack {
                    Image(systemName: "plus.circle.fill")
                    Text(NSLocalizedString("Add Apple ID", comment: ""))
                    if isWorking {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isWorking)
        }
    }

    private var isShowingRemoveAlert: Binding<Bool> {
        Binding<Bool>(
            get: { accountPendingRemoval != nil },
            set: { newValue in
                if !newValue {
                    accountPendingRemoval = nil
                }
            }
        )
    }

    private var isShowingErrorAlert: Binding<Bool> {
        Binding<Bool>(
            get: { errorMessage != nil },
            set: { newValue in
                if !newValue {
                    errorMessage = nil
                }
            }
        )
    }

    @ViewBuilder
    private func removeAlertActions(_ record: AccountRecord) -> some View {
        SwiftUI.Button(NSLocalizedString("Remove", comment: ""), role: .destructive) {
            remove(record)
        }
        SwiftUI.Button(NSLocalizedString("Cancel", comment: ""), role: .cancel) {}
    }

    private func removeAlertMessage(_ record: AccountRecord) -> some View {
        let format = NSLocalizedString("Sign out and remove %@ from this device?", comment: "")
        return Text(String(format: format, record.appleID))
    }

    @ViewBuilder
    private func errorAlertActions() -> some View {
        SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
    }

    private func errorAlertMessage() -> some View {
        Text(errorMessage ?? "")
    }

    private func reloadAccounts() {
        self.accounts = AuthManager.shared.accounts
        self.onAccountsChanged?()
    }

    private func setActive(_ record: AccountRecord) {
        isWorking = true
        Task {
            do {
                try await AuthManager.shared.switchActiveAccount(to: record.accountID)
                await MainActor.run {
                    reloadAccounts()
                    isWorking = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isWorking = false
                }
            }
        }
    }

    private func addAccount() {
        isWorking = true
        Task {
            do {
                _ = try await AuthManager.shared.signIn(presentingViewController: presentingViewController)
                await MainActor.run {
                    reloadAccounts()
                    isWorking = false
                }
            } catch {
                await MainActor.run {
                    if !(error is CancellationError) {
                        errorMessage = error.localizedDescription
                    }
                    isWorking = false
                }
            }
        }
    }

    private func remove(_ record: AccountRecord) {
        isWorking = true
        Task {
            await AuthManager.shared.signOut(accountID: record.accountID)
            await MainActor.run {
                reloadAccounts()
                isWorking = false
            }
        }
    }
}
