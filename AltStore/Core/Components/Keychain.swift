//
//  Keychain.swift
//  AltStore
//
//  Created by Riley Testut on 6/4/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import Foundation
private import KeychainAccess
import SideSign

@propertyWrapper
public struct KeychainItem<Value>
{
    public let key: String
    
    public var wrappedValue: Value? {
        get {
            switch Value.self
            {
            case is Data.Type: return try? Keychain.shared.keychain.getData(self.key) as? Value
            case is String.Type: return try? Keychain.shared.keychain.getString(self.key) as? Value
            default: return nil
            }
        }
        set {
            switch Value.self
            {
            case is Data.Type: Keychain.shared.keychain[data: self.key] = newValue as? Data
            case is String.Type: Keychain.shared.keychain[self.key] = newValue as? String
            default: break
            }
        }
    }
    
    public init(key: String)
    {
        self.key = key
    }
}

public struct AccountRecord: Codable, Identifiable, Equatable, Sendable
{
    public var id: String { self.accountID }
    public let accountID: String
    public var appleID: String
    public var adsid: String?
    public var teamID: String?
    public var isActive: Bool
    public let createdAt: Date

    public init(
        accountID: String = UUID().uuidString,
        appleID: String,
        adsid: String? = nil,
        teamID: String? = nil,
        isActive: Bool = false,
        createdAt: Date = Date()
    ) {
        self.accountID = accountID
        self.appleID = appleID
        self.adsid = adsid
        self.teamID = teamID
        self.isActive = isActive
        self.createdAt = createdAt
    }
}

public class Keychain
{
    public static let shared = Keychain()
    
    fileprivate let keychain = KeychainAccess.Keychain(service: Bundle.Info.appbundleIdentifier)
                                            .accessibility(.afterFirstUnlock)
                                            .synchronizable(true)
    
    @KeychainItem(key: "appleIDEmailAddress")
    public var appleIDEmailAddress: String?
    
    @KeychainItem(key: "appleIDPassword")
    public var appleIDPassword: String?
    
    @KeychainItem(key: "appleIDAdsid")
    public var appleIDAdsid: String?
    
    @KeychainItem(key: "appleIDXcodeToken")
    public var appleIDXcodeToken: String?
    
    @KeychainItem(key: "signingCertificate")
    public var signingCertificate: Data?
    
    @KeychainItem(key: "signingCertificatePassword")
    public var signingCertificatePassword: String?
    
    // TODO: mahee96: remove legacy keys in later versions after 0.6.4 coz by now our migrations should be effectively moved all
    // Legacy
    @KeychainItem(key: "signingCertificatePrivateKey")
    public var signingCertificatePrivateKey: Data?
    
    // TODO: mahee96: remove legacy keys in later versions after 0.6.4 coz by now our migrations should be effectively moved all
    // Legacy
    @KeychainItem(key: "signingCertificateSerialNumber")
    public var signingCertificateSerialNumber: String?
    
    @KeychainItem(key: "identifier")
    public var identifier: String?
    
    @KeychainItem(key: "adiPb")
    public var adiPb: String?

    @KeychainItem(key: "deviceUDID")
    public var deviceUDID: String?

    // MARK: - Dynamic Imported Certificates Storage

    public subscript(certificateSerial serial: String) -> Data? {
        get { try? self.keychain.getData("importedCert_" + serial) }
        set {
            if let data = newValue {
                try? self.keychain.set(data, key: "importedCert_" + serial)
            } else {
                try? self.keychain.remove("importedCert_" + serial)
            }
        }
    }
    
    private init()
    {
        self.migrateLegacyKeychainItems()
        self.migrateSingleAccountToMultiAccountIfNeeded()
    }
    
    private func migrateLegacyKeychainItems()
    {
        let signingCertificateKey   = "signingCertificate"
        let privateKeyKey           = "signingCertificatePrivateKey"
        let serialNumberKey         = "signingCertificateSerialNumber"
        
        // 1. Check if signingCertificate contains data and is NOT a PKCS#12 archive
        guard let certData = try? self.keychain.getData(signingCertificateKey), !certData.isPKCS12 else { return }
        
        // 2. Check if we have the private key
        guard let privateKey = try? self.keychain.getData(privateKeyKey) else { return }
        
        // 3. Load the raw certificate and pair with private key
        guard let x509 = ALTX509Certificate(data: certData) else { return }
        let cert = ALTCertificate(x509: x509, privateKey: privateKey)
        
        // 4. Create PKCS12 data structure
        do {
            let p12Data = try cert.unencryptedP12Data()
            // 5. Store the new PKCS12 format in signingCertificate slot
            try self.keychain.set(p12Data, key: signingCertificateKey)
            try self.keychain.set("", key: "signingCertificatePassword")
            
            // 6. Clear legacy keys
            try self.keychain.remove(privateKeyKey)
            try self.keychain.remove(serialNumberKey)
            
            debugLog("[Keychain] Successfully migrated legacy certificate and private key to PKCS12 format and cleared legacy keys.")
        } catch {
            debugLog("[Keychain] Failed to migrate legacy certificate to PKCS12 format: \(error)")
        }
    }
    
    public func clearCertificates()
    {
        // Legacy
        self.signingCertificatePrivateKey = nil
        self.signingCertificateSerialNumber = nil

        self.signingCertificate = nil
        self.signingCertificatePassword = nil
        
        debugLog("[Keychain] Cleared signing certificate & private key from Keychain.")
    }
    
    public func clearSignInInfo(keepAnisetteData: Bool = true)
    {
        debugLog("[Keychain] Clearing sign-in info from Keychain (keepAnisetteData: \(keepAnisetteData))...")
        
        self.appleIDEmailAddress = nil
        self.appleIDPassword = nil
        self.appleIDAdsid = nil
        self.appleIDXcodeToken = nil
        debugLog("[Keychain] Cleared Apple ID credentials & tokens (email, password, adsid, xcodeToken).")

        if !keepAnisetteData {
            self.adiPb = nil
            debugLog("[Keychain] Cleared Anisette ADI data (adiPb).")
        } else {
            debugLog("[Keychain] Preserved Anisette ADI data (adiPb).")
        }
        
        debugLog("[Keychain] Cleared sign-in info from Keychain.")
    }

    public func clearAll()
    {
        debugLog("[Keychain] Clearing all Keychain items related to this instance...")
        try? self.keychain.removeAll()
        debugLog("[Keychain] All Keychain items cleared.")
    }

    // MARK: - Multi-Account Storage (Isolated per accountID)

    private static let accountRecordsKey = "multiAccountRecords"

    private func scopedKey(for accountID: String, name: String) -> String {
        return "account_\(accountID)_\(name)"
    }

    public func getAccountRecords() -> [AccountRecord] {
        guard let data = try? self.keychain.getData(Self.accountRecordsKey),
              let records = try? JSONDecoder().decode([AccountRecord].self, from: data) else {
            return []
        }
        return records
    }

    public func saveAccountRecords(_ records: [AccountRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? self.keychain.set(data, key: Self.accountRecordsKey)
    }

    public func activeAccountRecord() -> AccountRecord? {
        let records = self.getAccountRecords()
        return records.first(where: { $0.isActive }) ?? records.first
    }

    public func accountRecord(for accountID: String) -> AccountRecord? {
        return self.getAccountRecords().first(where: { $0.accountID == accountID })
    }

    public func accountRecord(forAppleID appleID: String) -> AccountRecord? {
        let normalized = appleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return self.getAccountRecords().first {
            $0.appleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized
        }
    }

    @discardableResult
    public func upsertAccountRecord(_ record: AccountRecord) -> AccountRecord {
        var records = self.getAccountRecords()
        var updated = record
        if updated.isActive {
            for index in records.indices {
                records[index].isActive = false
            }
        }
        if let existingIndex = records.firstIndex(where: { $0.accountID == updated.accountID }) {
            records[existingIndex] = updated
        } else {
            if records.isEmpty {
                updated.isActive = true
            }
            records.append(updated)
        }
        self.saveAccountRecords(records)
        if updated.isActive {
            self.syncLegacyKeysFromActiveAccount(updated.accountID)
        }
        return updated
    }

    public func setActiveAccount(accountID: String) {
        var records = self.getAccountRecords()
        guard records.contains(where: { $0.accountID == accountID }) else { return }
        for index in records.indices {
            records[index].isActive = (records[index].accountID == accountID)
        }
        self.saveAccountRecords(records)
        self.syncLegacyKeysFromActiveAccount(accountID)
    }

    public func removeAccountRecord(accountID: String, keepAnisetteData: Bool = false) {
        var records = self.getAccountRecords()
        let wasActive = records.first(where: { $0.accountID == accountID })?.isActive ?? false
        records.removeAll { $0.accountID == accountID }

        let keysToRemove = [
            "appleIDEmailAddress",
            "appleIDPassword",
            "appleIDAdsid",
            "appleIDXcodeToken",
            "signingCertificate",
            "signingCertificatePassword"
        ]
        for name in keysToRemove {
            try? self.keychain.remove(self.scopedKey(for: accountID, name: name))
        }
        if !keepAnisetteData {
            try? self.keychain.remove(self.scopedKey(for: accountID, name: "identifier"))
            try? self.keychain.remove(self.scopedKey(for: accountID, name: "adiPb"))
        }

        if wasActive, let fallback = records.first {
            for index in records.indices {
                records[index].isActive = (records[index].accountID == fallback.accountID)
            }
            self.saveAccountRecords(records)
            self.syncLegacyKeysFromActiveAccount(fallback.accountID)
        } else {
            self.saveAccountRecords(records)
            if wasActive {
                self.clearSignInInfo(keepAnisetteData: keepAnisetteData)
                self.clearCertificates()
            }
        }
    }

    // MARK: - Per-Account Scoped Credentials & Data

    public func appleID(for accountID: String) -> String? {
        try? self.keychain.getString(self.scopedKey(for: accountID, name: "appleIDEmailAddress"))
    }
    public func setAppleID(_ value: String?, for accountID: String) {
        self.keychain[self.scopedKey(for: accountID, name: "appleIDEmailAddress")] = value
    }

    public func password(for accountID: String) -> String? {
        try? self.keychain.getString(self.scopedKey(for: accountID, name: "appleIDPassword"))
    }
    public func setPassword(_ value: String?, for accountID: String) {
        self.keychain[self.scopedKey(for: accountID, name: "appleIDPassword")] = value
    }

    public func adsid(for accountID: String) -> String? {
        try? self.keychain.getString(self.scopedKey(for: accountID, name: "appleIDAdsid"))
    }
    public func setAdsid(_ value: String?, for accountID: String) {
        self.keychain[self.scopedKey(for: accountID, name: "appleIDAdsid")] = value
    }

    public func xcodeToken(for accountID: String) -> String? {
        try? self.keychain.getString(self.scopedKey(for: accountID, name: "appleIDXcodeToken"))
    }
    public func setXcodeToken(_ value: String?, for accountID: String) {
        self.keychain[self.scopedKey(for: accountID, name: "appleIDXcodeToken")] = value
    }

    public func signingCertificate(for accountID: String) -> Data? {
        try? self.keychain.getData(self.scopedKey(for: accountID, name: "signingCertificate"))
    }
    public func setSigningCertificate(_ value: Data?, for accountID: String) {
        self.keychain[data: self.scopedKey(for: accountID, name: "signingCertificate")] = value
    }

    public func signingCertificatePassword(for accountID: String) -> String? {
        try? self.keychain.getString(self.scopedKey(for: accountID, name: "signingCertificatePassword"))
    }
    public func setSigningCertificatePassword(_ value: String?, for accountID: String) {
        self.keychain[self.scopedKey(for: accountID, name: "signingCertificatePassword")] = value
    }

    public func anisetteIdentifier(for accountID: String) -> String? {
        try? self.keychain.getString(self.scopedKey(for: accountID, name: "identifier"))
    }
    public func setAnisetteIdentifier(_ value: String?, for accountID: String) {
        self.keychain[self.scopedKey(for: accountID, name: "identifier")] = value
    }

    public func anisetteAdiPb(for accountID: String) -> String? {
        try? self.keychain.getString(self.scopedKey(for: accountID, name: "adiPb"))
    }
    public func setAnisetteAdiPb(_ value: String?, for accountID: String) {
        self.keychain[self.scopedKey(for: accountID, name: "adiPb")] = value
    }

    public func syncLegacyKeysFromActiveAccount(_ accountID: String) {
        self.appleIDEmailAddress = self.appleID(for: accountID) ?? self.accountRecord(for: accountID)?.appleID
        self.appleIDPassword = self.password(for: accountID)
        self.appleIDAdsid = self.adsid(for: accountID)
        self.appleIDXcodeToken = self.xcodeToken(for: accountID)
        self.signingCertificate = self.signingCertificate(for: accountID)
        self.signingCertificatePassword = self.signingCertificatePassword(for: accountID)
        if let id = self.anisetteIdentifier(for: accountID) {
            self.identifier = id
        }
        if let adi = self.anisetteAdiPb(for: accountID) {
            self.adiPb = adi
        }
    }

    private func migrateSingleAccountToMultiAccountIfNeeded() {
        guard self.getAccountRecords().isEmpty,
              let email = self.appleIDEmailAddress,
              !email.isEmpty else {
            return
        }

        let accountID = self.appleIDAdsid ?? UUID().uuidString
        let record = AccountRecord(
            accountID: accountID,
            appleID: email,
            adsid: self.appleIDAdsid,
            isActive: true
        )
        self.setAppleID(email, for: accountID)
        self.setPassword(self.appleIDPassword, for: accountID)
        self.setAdsid(self.appleIDAdsid, for: accountID)
        self.setXcodeToken(self.appleIDXcodeToken, for: accountID)
        self.setSigningCertificate(self.signingCertificate, for: accountID)
        self.setSigningCertificatePassword(self.signingCertificatePassword, for: accountID)
        self.setAnisetteIdentifier(self.identifier, for: accountID)
        self.setAnisetteAdiPb(self.adiPb, for: accountID)
        self.saveAccountRecords([record])
        debugLog("[Keychain] Migrated existing single-account credentials to AccountRecord (id: \(accountID)).")
    }
}
