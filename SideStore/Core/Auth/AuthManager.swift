//
//  AuthManager.swift
//  SideStore
//
//  Created by Magesh K on 1/8/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

@preconcurrency import UIKit
import Foundation
import SideSign
import CoreData

public final class AuthManager: @unchecked Sendable {
    public static let shared = AuthManager()
    
    private var portalProxy: DeveloperPortalProxyWithAuth {
        DeveloperPortalProxy.shared as! DeveloperPortalProxyWithAuth
    }
    
    private init() {}
    
    private var team: ALTTeam?
    private var session: ALTAppleAPISession?
    private var teamsByAccountID: [String: ALTTeam] = [:]
    private var sessionsByAccountID: [String: ALTAppleAPISession] = [:]

    public var accounts: [AccountRecord] {
        Keychain.shared.getAccountRecords()
    }

    public var activeAccountID: String? {
        Keychain.shared.activeAccountRecord()?.accountID
    }

    public func isAuthenticated(accountID: String) -> Bool {
        let hasEmail = Keychain.shared.appleID(for: accountID) != nil || Keychain.shared.accountRecord(for: accountID) != nil
        let hasPassword = Keychain.shared.password(for: accountID) != nil
        let hasToken = Keychain.shared.xcodeToken(for: accountID) != nil
        return hasEmail && (hasPassword || hasToken)
    }

    public var isAuthenticated: Bool {
        let hasEmail = Keychain.shared.appleIDEmailAddress != nil
        let hasPassword = Keychain.shared.appleIDPassword != nil
        let hasToken = Keychain.shared.appleIDXcodeToken != nil
        return hasEmail && (hasPassword || hasToken)
    }
    
    public var currentAppleID: String? {
        get { Keychain.shared.appleIDEmailAddress }
        set { Keychain.shared.appleIDEmailAddress = newValue }
    }
    
    public var password: String? {
        get { Keychain.shared.appleIDPassword }
        set { Keychain.shared.appleIDPassword = newValue }
    }
    
    public var adsid: String? {
        get { Keychain.shared.appleIDAdsid }
        set { Keychain.shared.appleIDAdsid = newValue }
    }
    
    public var xcodeToken: String? {
        get { Keychain.shared.appleIDXcodeToken }
        set { Keychain.shared.appleIDXcodeToken = newValue }
    }
    
    public var hasStoredPassword: Bool {
        return Keychain.shared.appleIDPassword != nil
    }
    
    public var hasStoredXcodeToken: Bool {
        return Keychain.shared.appleIDXcodeToken != nil
    }
    
    public func signOut(
        keepCertificate: Bool = false,
        keepAnisetteData: Bool = true,
        keepAnisetteHeaders: Bool = true,
        keepSideSignHeaders: Bool = true
    ) async {
        self.session = nil
        self.team = nil
        if !keepCertificate {
            debugLog("[AuthManager] Clearing signing certificate in cert manager and keychain.")
            CertificateManager.shared.clearActiveCertificate()
            debugLog("[AuthManager] Cleared signing certificate in cert manager and keychain.")

        } else {
            debugLog("[AuthManager] Preserved signing certificate in cert manager and keychain.")
        }
        debugLog("[AuthManager] Clearing account and team info in database.")
        await DatabaseManager.shared.deactivateActiveAccountAndTeam()
        debugLog("[AuthManager] Cleared account and team info in database.")

        debugLog("[AuthManager] Clearing sign-in info from keychain.")
        Keychain.shared.clearSignInInfo(keepAnisetteData: keepAnisetteData)
        debugLog("[AuthManager] Cleared sign-in info from keychain.")

        if !keepAnisetteHeaders {
            debugLog("[AuthManager] Resetting Anisette header customizations to defaults.")
            AnisetteConfigManager.shared.resetToDefaults()
        }

        if !keepSideSignHeaders {
            debugLog("[AuthManager] Resetting SideSign header customizations to defaults.")
            SideSignConfigManager.shared.resetToDefaults()
        }

        if let activeID = self.activeAccountID {
            self.sessionsByAccountID.removeValue(forKey: activeID)
            self.teamsByAccountID.removeValue(forKey: activeID)
            Keychain.shared.removeAccountRecord(accountID: activeID, keepAnisetteData: keepAnisetteData)
        }

        AnisetteDataManager.shared.clearCache()
    }

    public func signOut(
        accountID: String,
        keepCertificate: Bool = false,
        keepAnisetteData: Bool = true
    ) async {
        self.sessionsByAccountID.removeValue(forKey: accountID)
        self.teamsByAccountID.removeValue(forKey: accountID)

        if !keepCertificate {
            CertificateManager.shared.clearCertificate(for: accountID)
        }

        let wasActive = (self.activeAccountID == accountID)
        Keychain.shared.removeAccountRecord(accountID: accountID, keepAnisetteData: keepAnisetteData)

        if wasActive {
            self.session = nil
            self.team = nil
            if let nextActive = Keychain.shared.activeAccountRecord() {
                try? await self.switchActiveAccount(to: nextActive.accountID)
            } else {
                await DatabaseManager.shared.deactivateActiveAccountAndTeam()
            }
        }
        AnisetteDataManager.shared.clearCache()
    }

    @discardableResult
    public func saveAuthenticatedAccount(
        account: ALTAccount,
        session: ALTAppleAPISession,
        password: String?,
        team: ALTTeam? = nil,
        makeActive: Bool = true
    ) -> AccountRecord {
        let existing = Keychain.shared.accountRecord(for: account.identifier)
            ?? Keychain.shared.accountRecord(forAppleID: account.appleID)
        let accountID = existing?.accountID ?? account.identifier

        Keychain.shared.setAppleID(account.appleID, for: accountID)
        if let password = password {
            Keychain.shared.setPassword(password, for: accountID)
        }
        Keychain.shared.setAdsid(session.dsid, for: accountID)
        Keychain.shared.setXcodeToken(session.authToken, for: accountID)

        let record = AccountRecord(
            accountID: accountID,
            appleID: account.appleID,
            adsid: session.dsid,
            teamID: team?.identifier ?? existing?.teamID,
            isActive: makeActive || (existing?.isActive ?? Keychain.shared.getAccountRecords().isEmpty),
            createdAt: existing?.createdAt ?? Date()
        )
        let saved = Keychain.shared.upsertAccountRecord(record)

        self.sessionsByAccountID[accountID] = session
        if let team = team {
            self.teamsByAccountID[accountID] = team
        }
        if saved.isActive {
            self.session = session
            if let team = team {
                self.team = team
            }
        }
        return saved
    }

    public func switchActiveAccount(to accountID: String) async throws {
        guard Keychain.shared.accountRecord(for: accountID) != nil else {
            throw OperationError.notAuthenticated
        }
        Keychain.shared.setActiveAccount(accountID: accountID)
        self.session = self.sessionsByAccountID[accountID]
        self.team = self.teamsByAccountID[accountID]
        _ = try? CertificateManager.shared.loadActiveCertificate()

        let bgContext = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        let targetAppleID = Keychain.shared.appleID(for: accountID) ?? Keychain.shared.accountRecord(for: accountID)?.appleID
        let targetTeamID = Keychain.shared.accountRecord(for: accountID)?.teamID

        await bgContext.perform {
            let accounts = Account.all(in: bgContext)
            for acc in accounts {
                acc.isActiveAccount = (acc.identifier == accountID) || (targetAppleID != nil && acc.appleID.lowercased() == targetAppleID!.lowercased())
            }
            let teams = Team.all(in: bgContext)
            for team in teams {
                if let targetTeamID = targetTeamID {
                    team.isActiveTeam = (team.identifier == targetTeamID)
                } else {
                    team.isActiveTeam = team.account.isActiveAccount
                }
            }
            try? bgContext.save()
        }
        await DatabaseManager.shared.viewContext.perform {
            DatabaseManager.shared.viewContext.processPendingChanges()
            DatabaseManager.shared.viewContext.refreshAllObjects()
        }
    }
    
    @discardableResult
    public func getAuthenticatedSession() async throws -> ALTAppleAPISession {
        if let activeID = self.activeAccountID {
            return try await self.getAuthenticatedSession(for: activeID)
        }
        return try await TaskChainCoalescer.shared.coalesce(key: "apple_auth_session") {
            guard let adsid = self.adsid,
                  let xcodeToken = self.xcodeToken else
            {
                debugLog("[AuthManager] No stored tokens found.")
                throw OperationError.notAuthenticated
            }
            let anisetteData = try await AnisetteProvider.fetch()
            let xcodeVersion = await AnisetteConfigManager.shared.resolvedXcodeVersion()

            let session = ALTAppleAPISession(
                dsid: adsid,
                authToken: xcodeToken,
                anisetteData: anisetteData,
                xcodeVersion: xcodeVersion
            )
            self.session = session
            return session
        }
    }

    @discardableResult
    public func getAuthenticatedSession(for account: ALTAccount) async throws -> ALTAppleAPISession {
        let accountID = Keychain.shared.accountRecord(for: account.identifier)?.accountID
            ?? Keychain.shared.accountRecord(forAppleID: account.appleID)?.accountID
            ?? account.identifier
        return try await self.getAuthenticatedSession(for: accountID)
    }

    @discardableResult
    public func getAuthenticatedSession(for accountID: String) async throws -> ALTAppleAPISession {
        return try await TaskChainCoalescer.shared.coalesce(key: "apple_auth_session_\(accountID)") {
            guard let adsid = Keychain.shared.adsid(for: accountID) ?? (self.activeAccountID == accountID ? self.adsid : nil),
                  let xcodeToken = Keychain.shared.xcodeToken(for: accountID) ?? (self.activeAccountID == accountID ? self.xcodeToken : nil) else
            {
                debugLog("[AuthManager] No stored tokens found for accountID: \(accountID).")
                throw OperationError.notAuthenticated
            }
            let anisetteData = try await AnisetteProvider.fetch(accountID: accountID)
            let xcodeVersion = await AnisetteConfigManager.shared.resolvedXcodeVersion()

            let session = ALTAppleAPISession(
                dsid: adsid,
                authToken: xcodeToken,
                anisetteData: anisetteData,
                xcodeVersion: xcodeVersion
            )
            self.sessionsByAccountID[accountID] = session
            if self.activeAccountID == accountID {
                self.session = session
            }
            return session
        }
    }

    public func getAuthenticatedTeam() async throws -> ALTTeam {
        if let activeID = self.activeAccountID,
           let team = self.teamsByAccountID[activeID] {
            return team
        }
        if let team = self.team {
            return team
        }

        let team = try await self.resolveActiveTeam()
        self.team = team
        if let activeID = self.activeAccountID {
            self.teamsByAccountID[activeID] = team
        }
        return team
    }

    public func getAuthenticatedTeam(for account: ALTAccount) async throws -> ALTTeam {
        let accountID = Keychain.shared.accountRecord(for: account.identifier)?.accountID
            ?? Keychain.shared.accountRecord(forAppleID: account.appleID)?.accountID
            ?? account.identifier
        return try await self.getAuthenticatedTeam(for: accountID)
    }

    public func getAuthenticatedTeam(for accountID: String) async throws -> ALTTeam {
        if let cached = self.teamsByAccountID[accountID] {
            return cached
        }
        let targetAppleID = Keychain.shared.appleID(for: accountID) ?? Keychain.shared.accountRecord(for: accountID)?.appleID
        let targetTeamID = Keychain.shared.accountRecord(for: accountID)?.teamID

        let team = try await DatabaseManager.shared.persistentContainer.performBackgroundTask { context -> ALTTeam in
            if let targetTeamID = targetTeamID {
                let pred = NSPredicate(format: "%K == %@", #keyPath(Team.identifier), targetTeamID)
                if let dbTeam = Team.first(satisfying: pred, in: context) {
                    return ALTTeam(identifier: dbTeam.identifier, name: dbTeam.name, type: dbTeam.type)
                }
            }
            if let targetAppleID = targetAppleID {
                let pred = NSPredicate(format: "%K == %@", #keyPath(Account.appleID), targetAppleID)
                if let account = Account.first(satisfying: pred, in: context),
                   let dbTeam = account.teams.first {
                    return ALTTeam(identifier: dbTeam.identifier, name: dbTeam.name, type: dbTeam.type)
                }
            }
            guard let dbTeam = DatabaseManager.shared.activeTeam(in: context) else {
                throw OperationError.notAuthenticated
            }
            return ALTTeam(identifier: dbTeam.identifier, name: dbTeam.name, type: dbTeam.type)
        }
        self.teamsByAccountID[accountID] = team
        return team
    }

    private func resolveActiveTeam() async throws -> ALTTeam {
        try await DatabaseManager.shared.persistentContainer.performBackgroundTask { context in
            guard let dbTeam = DatabaseManager.shared.activeTeam(in: context) else {
                throw OperationError.notAuthenticated
            }
            return ALTTeam(identifier: dbTeam.identifier, name: dbTeam.name, type: dbTeam.type)
        }
    }
    
    @discardableResult
    func signIn(
        presentingViewController: UIViewController? = nil,
        skipDeviceRegistration: Bool = false,
        skipCertificateProvisioning: Bool = false,
        skipResign: Bool = false,
        skipHowTos: Bool = false
    ) async throws -> SignInResult {
        let dbBackgroundContext = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        let signInFlowHandler = SignInFlowHandler(presentingViewController: presentingViewController)
        let context = StandaloneOperationContext(
            steps: .signIn,
            dbBackgroundContext: dbBackgroundContext
        )
        
        let signInOperation = try SignInOperation(
            context: context,
            signInHandler: signInFlowHandler,
            anisetteServerHandler: signInFlowHandler,
            skipDeviceRegistration: skipDeviceRegistration,
            skipCertificateProvisioning: skipCertificateProvisioning,
            skipResign: skipResign,
            skipHowTos: skipHowTos
        )
        let result = try await signInOperation.execute()
        self.team = result.team
        self.session = result.session
        return result
    }
    
    
    // Developer Portal Operations
    public func signIn(appleID: String, 
                       password: String, 
                       anisetteData: ALTAnisetteData, 
                       xcodeVersion: String, 
                       machinePassword: String? = nil,
                       accountRepairHandler: DeveloperPortal.AccountRepairHandler = DeveloperPortal.defaultAccountRepairHandler,
                       verificationHandler: DeveloperPortal.VerificationHandler?) async throws -> (ALTAccount, ALTAppleAPISession) 
    {
        return try await self.portalProxy.signIn(
            appleID: appleID, 
            password: password, 
            anisetteData: anisetteData, 
            xcodeVersion: xcodeVersion, 
            machinePassword: machinePassword,
            accountRepairHandler: accountRepairHandler, 
            verificationHandler: verificationHandler
        )
    }
}

fileprivate extension DatabaseManager {
    //TODO: this is not clean, but for now this should be fine, ie we should later make this proper async instead of blocking
    func deactivateActiveAccountAndTeam() async {
        guard self.isStarted else {
            debugLog("[AuthManager] DatabaseManager is not started. Skipping CoreData active account/team deactivation.")
            return
        }
        let bgContext = self.persistentContainer.newBackgroundContext()
        await bgContext.perform {
            if let account = self.activeAccount(in: bgContext) {
                account.isActiveAccount = false
            }
            if let team = self.activeTeam(in: bgContext) {
                team.isActiveTeam = false
            }
            do {
                try bgContext.save()
            } catch {
                debugLog("[AuthManager] Failed to save CoreData context when deactivating active account and team: \(error)")
            }
        }
        
        await self.viewContext.perform {
            self.viewContext.processPendingChanges()
            self.viewContext.refreshAllObjects()
        }
    }
}
