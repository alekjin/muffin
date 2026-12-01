import Foundation

/// Windows User Experience options. Port of Rufus' CreateUnattendXml() (src/wue.c).
/// Options that need a Windows host (copy host locale/timezone, offline registry
/// editing, 2023-signed bootloader swap) are not ported.
public struct UnattendOptions: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    // Bit values match Rufus' UNATTEND_* flags.
    public static let bypassSecureBootTPMRAM = UnattendOptions(rawValue: 0x00001)
    public static let noOnlineAccount        = UnattendOptions(rawValue: 0x00004)
    public static let noDataCollection       = UnattendOptions(rawValue: 0x00008)
    public static let offlineInternalDrives  = UnattendOptions(rawValue: 0x00010)
    public static let setUser                = UnattendOptions(rawValue: 0x00040)
    public static let disableBitLocker       = UnattendOptions(rawValue: 0x00080)
    public static let forceSMode             = UnattendOptions(rawValue: 0x00100)
    public static let applySkuSiPolicy       = UnattendOptions(rawValue: 0x00400)
    public static let silentInstall          = UnattendOptions(rawValue: 0x00800)
    public static let qolEnhancements        = UnattendOptions(rawValue: 0x01000)

    /// Rufus' UNATTEND_DEFAULT_SELECTION_MASK
    public static let rufusDefault: UnattendOptions = [.bypassSecureBootTPMRAM, .noOnlineAccount, .offlineInternalDrives]

    static let winPE: UnattendOptions = [.bypassSecureBootTPMRAM, .silentInstall]
    static let specialize: UnattendOptions = [.noOnlineAccount, .qolEnhancements]
    static let oobeShell: UnattendOptions = [.noDataCollection, .setUser, .silentInstall]
    static let oobe: UnattendOptions = oobeShell.union([.disableBitLocker, .applySkuSiPolicy, .qolEnhancements])
    static let offlineServicing: UnattendOptions = [.offlineInternalDrives, .forceSMode]

    /// Does this answer file need to go inside boot.wim (windowsPE pass)?
    public var needsWinPE: Bool { !intersection(Self.winPE).isEmpty }
}

public struct Unattend: Sendable {
    public enum Arch: String, Sendable { case x86, amd64, arm, arm64 }

    public var options: UnattendOptions
    public var arch: Arch = .amd64
    public var username: String = ""
    /// For silent install: language from boot.wim (e.g. "en-US") and install.wim edition index.
    public var uiLanguage: String = "en-US"
    public var editionIndex: Int = 1

    public init(options: UnattendOptions, arch: Arch = .amd64, username: String = "") {
        self.options = options
        self.arch = arch
        self.username = username
    }

    static let disallowedAccountNames = [
        "Administrator", "Järjestelmänvalvoja", "Administrateur", "Rendszergazda", "Administrador", "Администратор", "Administratör",
        "Guest", "DefaultAccount", "WDAGUtilityAccount", "HelpAssistant", "KRBTGT", "Local", "NONE", "SYSTEM",
    ]
    /// Rufus' USERNAME_INVALID_CHARS plus `@` (SAM rejects UPN-style names)
    static let invalidUsernameChars = Set("/\\[]:;|=,+*?<>\"@")

    /// Sanitized local account name (max 20 SAM chars, no trailing dots), or nil if unusable.
    public static func sanitizedUsername(_ raw: String) -> String? {
        var name = raw.trimmingCharacters(in: .whitespaces)
        while name.hasSuffix(".") { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return nil }
        name = String(name.map { invalidUsernameChars.contains($0) ? "_" : $0 }.prefix(20))
        while name.hasSuffix(".") { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty || disallowedAccountNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { return nil }
        return name
    }

    static let bypassNames = ["BypassTPMCheck", "BypassSecureBootCheck", "BypassRAMCheck"]

    private func component(_ name: String) -> String {
        "    <component name=\"\(name)\" processorArchitecture=\"\(arch.rawValue)\" language=\"neutral\" "
            + "xmlns:wcm=\"http://schemas.microsoft.com/WMIConfig/2002/State\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" "
            + "publicKeyToken=\"31bf3856ad364e35\" versionScope=\"nonSxS\">\n"
    }

    public func xml() -> String {
        var f = options
        if f.contains(.forceSMode) && f.contains(.noOnlineAccount) {
            f.remove(.noOnlineAccount)
        }
        let validUser = f.contains(.setUser) ? Self.sanitizedUsername(username) : nil
        if validUser == nil {
            f.remove(.setUser)
        }
        var x = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<unattend xmlns=\"urn:schemas-microsoft-com:unattend\">\n"

        if !f.intersection(UnattendOptions.winPE).isEmpty {
            x += "  <settings pass=\"windowsPE\">\n"
            x += component("Microsoft-Windows-Setup")
            // WinPE will complain if we don't provide a product key. *Any* product key.
            x += "      <UserData>\n        <AcceptEula>true</AcceptEula>\n        <ProductKey>\n          <Key />\n        </ProductKey>\n      </UserData>\n"
            if f.contains(.silentInstall) {
                x += "      <DiskConfiguration>\n        <WillShowUI>OnError</WillShowUI>\n"
                if f.contains(.disableBitLocker) {
                    x += "        <DisableEncryptedDiskProvisioning>true</DisableEncryptedDiskProvisioning>\n"
                }
                // Forces the disk selection UI when more than the target disk is present
                // (prevents scratching the install media). See Rufus #2960.
                x += """
                        <Disk wcm:action="modify">
                          <DiskID>1</DiskID>
                          <ModifyPartitions>
                            <ModifyPartition wcm:action="modify">
                              <Order>1</Order>
                              <PartitionID>2</PartitionID>
                              <Label>MUFFIN_BOOT</Label>
                            </ModifyPartition>
                          </ModifyPartitions>
                        </Disk>
                        <Disk wcm:action="add">
                          <DiskID>0</DiskID>
                          <WillWipeDisk>true</WillWipeDisk>
                          <CreatePartitions>
                            <CreatePartition wcm:action="add">
                              <Order>1</Order>
                              <Type>EFI</Type>
                              <Size>260</Size>
                            </CreatePartition>
                            <CreatePartition wcm:action="add">
                              <Order>2</Order>
                              <Type>MSR</Type>
                              <Size>16</Size>
                            </CreatePartition>
                            <CreatePartition wcm:action="add">
                              <Order>3</Order>
                              <Type>Primary</Type>
                              <Extend>true</Extend>
                            </CreatePartition>
                          </CreatePartitions>
                          <ModifyPartitions>
                            <ModifyPartition wcm:action="add">
                              <Order>1</Order>
                              <PartitionID>1</PartitionID>
                              <Label>EFI</Label>
                              <Format>FAT32</Format>
                            </ModifyPartition>
                            <ModifyPartition wcm:action="add">
                              <Order>2</Order>
                              <PartitionID>3</PartitionID>
                              <Label>Windows</Label>
                              <Letter>C</Letter>
                              <Format>NTFS</Format>
                            </ModifyPartition>
                          </ModifyPartitions>
                        </Disk>
                      </DiskConfiguration>
                      <ImageInstall>
                        <OSImage>
                          <WillShowUI>OnError</WillShowUI>
                          <InstallFrom>
                            <MetaData wcm:action="add">
                              <Key>/IMAGE/INDEX</Key>
                              <Value>\(editionIndex)</Value>
                            </MetaData>
                          </InstallFrom>
                          <InstallTo>
                            <DiskID>0</DiskID>
                            <PartitionID>3</PartitionID>
                          </InstallTo>
                        </OSImage>
                      </ImageInstall>

                """
            }
            if f.contains(.bypassSecureBootTPMRAM) {
                x += "      <RunSynchronous>\n"
                for (i, name) in Self.bypassNames.enumerated() {
                    x += "        <RunSynchronousCommand wcm:action=\"add\">\n          <Order>\(i + 1)</Order>\n"
                    x += "          <Path>reg add HKLM\\SYSTEM\\Setup\\LabConfig /v \(name) /t REG_DWORD /d 1 /f</Path>\n"
                    x += "        </RunSynchronousCommand>\n"
                }
                x += "      </RunSynchronous>\n"
            }
            x += "    </component>\n"
            if f.contains(.silentInstall) {
                x += component("Microsoft-Windows-International-Core-WinPE")
                x += "      <UILanguage>\(xmlEscape(uiLanguage))</UILanguage>\n    </component>\n"
            }
            x += "  </settings>\n"
        }

        if !f.intersection(UnattendOptions.specialize).isEmpty {
            var commands: [String] = []
            // From https://github.com/AveYo/MediaCreationTool.bat (incompatible with S-Mode)
            if f.contains(.noOnlineAccount) {
                commands.append("reg add \"HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\OOBE\" /v BypassNRO /t REG_DWORD /d 1 /f")
            }
            if f.contains(.qolEnhancements) {
                commands += [
                    "reg add \"HKLM\\Software\\Policies\\Microsoft\\Windows\\OneDrive\" /v DisableFileSyncNGSC /t REG_DWORD /d 1 /f",
                    "PowerShell -NonInteractive -WindowStyle Hidden -Command \"Remove-Item -Path $env:SystemRoot\\System32\\OneDriveSetup.exe -Force -Confirm:$false; Remove-Item -Path $env:SystemRoot\\SysWOW64\\OneDriveSetup.exe -Force -Confirm:$false;\"",
                    "PowerShell -NonInteractive -WindowStyle Hidden -Command \"Get-AppxProvisionedPackage -Online | Where-Object {$_.PackageName -like '*Outlook*'} | Remove-AppxProvisionedPackage -Online\"",
                    "PowerShell -NonInteractive -WindowStyle Hidden -Command \"Get-AppxPackage -AllUsers *Outlook* | Remove-AppxPackage -AllUsers\"",
                    "PowerShell -NonInteractive -WindowStyle Hidden -Command \"Get-AppxProvisionedPackage -Online | Where-Object {$_.PackageName -like '*Teams*'} | Remove-AppxProvisionedPackage -Online\"",
                    "PowerShell -NonInteractive -WindowStyle Hidden -Command \"Get-AppxPackage -AllUsers *Teams* | Remove-AppxPackage -AllUsers\"",
                ]
            }
            x += "  <settings pass=\"specialize\">\n" + component("Microsoft-Windows-Deployment")
            x += commandList(commands, outer: "RunSynchronous", inner: "RunSynchronousCommand", field: "Path")
            x += "    </component>\n  </settings>\n"
        }

        if !f.intersection(UnattendOptions.oobe).isEmpty {
            x += "  <settings pass=\"oobeSystem\">\n"
            if !f.intersection(UnattendOptions.oobeShell.union([.applySkuSiPolicy, .qolEnhancements])).isEmpty {
                var commands: [String] = []
                x += component("Microsoft-Windows-Shell-Setup")
                if !f.intersection([.noDataCollection, .silentInstall]).isEmpty {
                    x += "      <OOBE>\n        <HideEULAPage>true</HideEULAPage>\n        <ProtectYourPC>3</ProtectYourPC>\n"
                    if f.contains(.silentInstall) {
                        x += "        <HideOnlineAccountScreens>true</HideOnlineAccountScreens>\n        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>\n"
                    }
                    x += "      </OOBE>\n"
                }
                if f.contains(.setUser), let user = validUser {
                    // Empty password: Microsoft wants the Base64 UTF-16 string "Password" for that.
                    x += """
                          <UserAccounts>
                            <LocalAccounts>
                              <LocalAccount wcm:action="add">
                                <Name>\(xmlEscape(user))</Name>
                                <DisplayName>\(xmlEscape(user))</DisplayName>
                                <Group>Administrators;Power Users</Group>
                                <Password>
                                  <Value>UABhAHMAcwB3AG8AcgBkAA==</Value>
                                  <PlainText>false</PlainText>
                                </Password>
                              </LocalAccount>
                            </LocalAccounts>
                          </UserAccounts>

                    """
                    // Blank password: ask the user to change it at next logon.
                    commands.append(xmlEscape("net user \"\(user)\" /logonpasswordchg:yes"))
                    commands.append("net accounts /maxpwage:unlimited")
                }
                if f.contains(.applySkuSiPolicy) {
                    commands.append("cmd /c mountvol S: /S &amp;&amp; copy %WINDIR%\\system32\\SecureBootUpdates\\SkuSiPolicy.p7b S:\\EFI\\Microsoft\\Boot &amp;&amp; mountvol S: /D")
                }
                if f.contains(.qolEnhancements) {
                    commands += [
                        "reg add \"HKLM\\System\\CurrentControlSet\\Control\\Session Manager\\Power\" /v HiberbootEnabled /t REG_DWORD /d 0 /f",
                        "reg add \"HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced\" /v ShowCopilotButton /t REG_DWORD /d 0 /f",
                        "reg add \"HKLM\\Software\\Policies\\Microsoft\\Windows\\WindowsCopilot\" /v TurnOffWindowsCopilot /t REG_DWORD /d 1 /f",
                        "reg add \"HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Search\" /v SearchboxTaskbarMode /t REG_DWORD /d 1 /f",
                        "reg add \"HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Search\" /v SearchboxTaskbarModeCache /t REG_DWORD /d 1 /f",
                        "reg add \"HKLM\\Software\\Policies\\Microsoft\\Windows\\CloudContent\" /v DisableWindowsConsumerFeatures /t REG_DWORD /d 1 /f",
                        "reg add \"HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\ContentDeliveryManager\" /v SystemPaneSuggestionsEnabled /t REG_DWORD /d 0 /f",
                        "reg add \"HKCU\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Search\" /v BingSearchEnabled /t REG_DWORD /d 0 /f",
                        "reg add \"HKLM\\Software\\Policies\\Microsoft\\Windows\\Device Metadata\" /v PreventDeviceMetadataFromNetwork /t REG_DWORD /d 1 /f",
                        "reg add \"HKLM\\Software\\Policies\\Microsoft\\Dsh\" /v AllowNewsAndInterests /t REG_DWORD /d 0 /f",
                        "reg add \"HKLM\\Software\\Policies\\Microsoft\\Windows\\Windows Feeds\" /v EnableFeeds /t REG_DWORD /d 0 /f",
                        "reg add \"HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\Communications\" /v ConfigureChatAutoInstall /t REG_DWORD /d 0 /f",
                        "reg add \"HKLM\\Software\\Policies\\Microsoft\\Windows\\CloudContent\" /v DisableCloudOptimizedContent /t REG_DWORD /d 1 /f",
                        "reg add \"HKLM\\Software\\Policies\\Microsoft\\Edge\" /v HideFirstRunExperience /t REG_DWORD /d 1 /f",
                        "reg add \"HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced\" /v Start_Layout /t REG_DWORD /d 1 /f",
                        "PowerShell -NonInteractive -WindowStyle Hidden -Command \"Set-ItemProperty -Path 'Registry::HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Start' -Name 'VisiblePlaces' -Value $([convert]::FromBase64String('ztU0LVr6Q0WC8iLm6vd3PC+zZ+PeiVVDv85h83sYqTe8JIoUDNaJQqCAbtm7okiCRIF1/g0IrkKL2jTtl7ZjlEqwvXRK+WhPi9ZDmAcdqLyGCHNSqlFDQp97J3ZYRlnU')) -Type 'Binary'\"",
                        "reg add \"HKCU\\Software\\Classes\\CLSID\\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\\InprocServer32\" /ve /t REG_SZ /d \"\" /f",
                    ]
                }
                x += commandList(commands, outer: "FirstLogonCommands", inner: "SynchronousCommand", field: "CommandLine")
                x += "    </component>\n"
            }
            if f.contains(.disableBitLocker) {
                x += component("Microsoft-Windows-SecureStartup-FilterDriver")
                x += "      <PreventDeviceEncryption>true</PreventDeviceEncryption>\n    </component>\n"
                x += component("Microsoft-Windows-EnhancedStorage-Adm")
                x += "      <TCGSecurityActivationDisabled>1</TCGSecurityActivationDisabled>\n    </component>\n"
            }
            x += "  </settings>\n"
        }

        if !f.intersection(UnattendOptions.offlineServicing).isEmpty {
            x += "  <settings pass=\"offlineServicing\">\n"
            if f.contains(.offlineInternalDrives) {
                x += component("Microsoft-Windows-PartitionManager") + "      <SanPolicy>4</SanPolicy>\n    </component>\n"
            }
            if f.contains(.forceSMode) {
                x += component("Microsoft-Windows-CodeIntegrity") + "      <SkuPolicyRequired>1</SkuPolicyRequired>\n    </component>\n"
            }
            x += "  </settings>\n"
        }
        return x + "</unattend>\n"
    }

    private func commandList(_ commands: [String], outer: String, inner: String, field: String) -> String {
        guard !commands.isEmpty else { return "" }
        var x = "      <\(outer)>\n"
        for (i, c) in commands.enumerated() {
            x += "        <\(inner) wcm:action=\"add\">\n          <Order>\(i + 1)</Order>\n          <\(field)>\(c)</\(field)>\n        </\(inner)>\n"
        }
        return x + "      </\(outer)>\n"
    }
}

func xmlEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
}
