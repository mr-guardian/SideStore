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
            Section {
                if accounts.isEmpty {
                    Text(NSLocalizedString("No Apple ID accounts signed in.", comment: ""))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(accounts) { record in
                        Button {
                            guard !record.isActive else { return }
                            setActive(record)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: record.isActive ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(record.isActive ? Color.accentColor : Color.secondary)
                                    .font(.title3)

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

                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                accountPendingRemoval = record
                            } label: {
                                Label(NSLocalizedString("Remove", comment: ""), systemImage: "trash")
                            }
                        }
                    }
                }
            } header: {
                Text(NSLocalizedString("Apple ID Accounts", comment: ""))
            } footer: {
                Text(NSLocalizedString("Tap an account to make it the default for new installs. Existing apps continue refreshing with the account that signed them.", comment: ""))
            }

            Section {
                Button {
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
        .navigationTitle(NSLocalizedString("Accounts", comment: ""))
        .alert(
            NSLocalizedString("Remove Account?", comment: ""),
            isPresented: Binding(
                get: { accountPendingRemoval != nil },
                set: { if !$0 { accountPendingRemoval = nil } }
            ),
            presenting: accountPendingRemoval
        ) { record in
            Button(NSLocalizedString("Remove", comment: ""), role: .destructive) {
                remove(record)
            }
            Button(NSLocalizedString("Cancel", comment: ""), role: .cancel) {}
        } message: { record in
            Text(String(format: NSLocalizedString("Sign out and remove %@ from this device?", comment: ""), record.appleID))
        }
        .alert(
            NSLocalizedString("Account Error", comment: ""),
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear {
            reloadAccounts()
        }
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
