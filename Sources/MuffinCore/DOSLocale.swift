import Carbon
import Foundation

/// Rufus' SetDOSLocale() (src/dos_locale.c, GPLv3+) for FreeDOS: CONFIG.SYS + AUTOEXEC.BAT that load the
/// keyboard layout and code page of this Mac, with plain US as the second menu choice.
public enum DOSLocale {
    /// Keyboard codes in FreeDOS' KEYBOARD.SYS, KEYBRD2.SYS, KEYBRD3.SYS and KEYBRD4.SYS, and their default code pages.
    static let drivers: [(file: String, defaultCP: Int, keyboards: Set<String>)] = [
        ("keyboard.sys", 437, ["be", "br", "cf", "co", "cz", "dk", "dv", "fr", "gr", "hu", "it", "jp", "la", "lh", "nl",
                               "no", "pl", "po", "rh", "sf", "sg", "sk", "sp", "su", "sv", "uk", "us", "yu"]),
        ("keybrd2.sys", 850, ["bg", "ce", "gk", "is", "ro", "ru", "rx", "tr", "tt", "yc"]),
        ("keybrd3.sys", 850, ["az", "bl", "et", "fo", "hy", "il", "ka", "kk", "ky", "lt", "lv", "mk", "mn", "mt", "ph",
                              "sq", "tj", "tm", "ur", "uz", "vi"]),
        ("keybrd4.sys", 853, ["ar", "bn", "bx", "fx", "ix", "kx", "ne", "ng", "px", "sx", "ux"]),
    ]

    /// macOS keyboard layout (com.apple.keylayout.<name>) -> DOS keyboard code.
    static let macLayouts: [String: String] = [
        "US": "us", "ABC": "us", "USExtended": "us", "USInternational-PC": "us", "Canadian": "us", "Australian": "us",
        "British": "uk", "British-PC": "uk", "Irish": "uk", "IrishExtended": "uk",
        "Dvorak": "dv", "Dvorak-Left": "lh", "Dvorak-Right": "rh", "DVORAK-QWERTYCMD": "dv",
        "French": "fr", "French-PC": "fr", "French-numerical": "fr", "ABC-AZERTY": "fr", "Belgian": "be",
        "Canadian-CSA": "cf", "CanadianFrench-PC": "cf", "Swiss French": "sf", "SwissFrench": "sf",
        "German": "gr", "Austrian": "gr", "ABC-QWERTZ": "gr", "Swiss German": "sg", "SwissGerman": "sg",
        "Italian": "it", "Italian-Pro": "it", "Spanish": "sp", "Spanish-ISO": "sp", "LatinAmerican": "la",
        "Portuguese": "po", "Brazilian": "br", "Brazilian-ABNT2": "br", "Brazilian-Pro": "br",
        "Dutch": "nl", "Danish": "dk", "Norwegian": "no", "NorwegianExtended": "no", "Swedish": "sv", "Swedish-Pro": "sv",
        "Finnish": "su", "FinnishExtended": "su", "Icelandic": "is",
        "Polish": "pl", "PolishPro": "pl", "Czech": "cz", "Czech-QWERTY": "cz", "Slovak": "sk", "Slovak-QWERTY": "sk",
        "Hungarian": "hu", "Hungarian-QWERTY": "hu", "Croatian": "yu", "Croatian-PC": "yu", "Slovenian": "yu",
        "Serbian-Latin": "yu", "Serbian": "yc", "Romanian": "ro", "Romanian-Standard": "ro", "Bulgarian": "bg",
        "Bulgarian-Phonetic": "bg", "Russian": "ru", "RussianWin": "ru", "Russian-Phonetic": "ru", "Ukrainian": "ur",
        "Ukrainian-PC": "ur", "Byelorussian": "bl", "Greek": "gk", "GreekPolytonic": "gk",
        "Turkish": "tr", "Turkish-QWERTY": "tr", "Turkish-QWERTY-PC": "tr", "Turkish-Standard": "tr",
        "Hebrew": "il", "Hebrew-QWERTY": "il", "Hebrew-PC": "il", "Lithuanian": "lt", "Latvian": "lv", "Estonian": "et",
        "Armenian-HMQWERTY": "hy", "Georgian-QWERTY": "ka", "Macedonian": "mk", "Kazakh": "kk", "Albanian": "sq",
        "Maltese": "mt", "Faroese": "fo", "Vietnamese": "vi",
    ]

    /// DOS keyboard -> OEM code page (Windows' OEM code page of that language, which Rufus uses).
    static func codePage(for kb: String) -> Int {
        switch kb {
        case "us", "dv", "lh", "rh": return 437
        case "pl", "cz", "sk", "hu", "yu", "ro", "sq": return 852
        case "ru", "bg", "ur", "bl", "yc", "mk", "kk": return 866
        case "gk": return 737
        case "tr", "az": return 857
        case "il": return 862
        case "lt", "lv", "et": return 775
        default: return 850
        }
    }

    /// Rufus' fd_get_ega(), for the code pages above.
    static func ega(for cp: Int) -> String? {
        switch cp {
        case 437, 850, 852, 853, 857, 858: return "ega.cpx"
        case 775, 859, 1116, 1117, 1118, 1119: return "ega2.cpx"
        case 771, 772, 808, 855, 866, 872: return "ega3.cpx"
        case 848, 849, 1125, 1131, 3012, 30010: return "ega4.cpx"
        case 113, 737, 851, 869: return "ega5.cpx"
        case 860, 861, 863, 865, 867: return "ega9.cpx"
        case 862, 864: return "ega17.cpx"
        default: return nil
        }
    }

    static let keyboardNames = [
        "us": "US-English", "uk": "UK-English", "dv": "US-Dvorak", "lh": "US-Dvorak (LH)", "rh": "US-Dvorak (RH)",
        "fr": "French", "be": "Belgian-French", "cf": "CA-French", "sf": "Swiss-French", "gr": "German", "sg": "Swiss-German",
        "it": "Italian", "sp": "Spanish", "la": "Latin-American", "po": "Portuguese", "br": "Brazilian", "nl": "Dutch",
        "dk": "Danish", "no": "Norwegian", "sv": "Swedish", "su": "Finnish", "is": "Icelandic", "pl": "Polish",
        "cz": "Czech", "sk": "Slovak", "hu": "Hungarian", "yu": "YU-Latin", "yc": "YU-Cyrillic", "ro": "Romanian",
        "bg": "Bulgarian", "ru": "Russian", "ur": "Ukrainian", "bl": "Belarusian", "gk": "Greek", "tr": "Turkish",
        "il": "Hebrew", "lt": "Lithuanian", "lv": "Latvian", "et": "Estonian", "hy": "Armenian", "ka": "Georgian",
        "mk": "Macedonian", "kk": "Kazakh", "sq": "Albanian", "mt": "Maltese", "fo": "Faeroese", "vi": "Vietnamese",
        "az": "Azeri",
    ]
    static let codePageNames = [
        437: "US-English", 737: "Greek (DOS)", 775: "Baltic Rim", 850: "Western-European", 852: "Central-European",
        857: "Turkish", 858: "Western-European (Euro)", 862: "Hebrew", 866: "Cyr-Russian",
    ]

    /// The DOS keyboard for the Mac's current keyboard layout ("us" for layouts DOS doesn't have,
    /// and for input methods such as Korean 2-Set, which type on a US layout).
    public static func currentKeyboard() -> String {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "us" }
        let id = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
        return macLayouts[id.replacingOccurrences(of: "com.apple.keylayout.", with: "")] ?? "us"
    }

    /// (file name, contents) to write at the root of the FreeDOS drive, like Rufus' SetDOSLocale().
    public static func files(keyboard: String) -> [(String, Data)] {
        var kb = keyboard
        var driver = drivers.firstIndex { $0.keyboards.contains(kb) }
        if driver == nil { kb = "us"; driver = 0 }
        var cp = codePage(for: kb)
        var egaFile = ega(for: cp)
        if egaFile == nil {
            cp = drivers[driver!].defaultCP
            egaFile = "ega.cpx"
        } else if cp == 850 {
            cp = 858   // FreeDOS: Latin-1 with the Euro sign
        }
        let kbName = keyboardNames[kb] ?? kb, cpName = codePageNames[cp] ?? "\(cp)"
        func dos(_ s: String) -> Data { Data(s.replacingOccurrences(of: "\n", with: "\r\n").utf8) }

        if cp == 437 && kb == "us" {
            return [("AUTOEXEC.BAT", dos("@echo off\nset PATH=.;\\;\\LOCALE\necho Using US-English keyboard with US-English codepage [437]\n"))]
        }
        // CONFIG.SYS menu: 1) this Mac's layout, 2) US. The rule line is CP437 box drawing (0xCD).
        var config = dos("!MENUCOLOR=7,0\nMENU\nMENU   FreeDOS Language Selection Menu\nMENU   ")
        config.append(Data(repeating: 0xCD, count: 31))
        config.append(dos("\nMENU\nMENUDEFAULT=1,5\n"
            + "MENU 1) Use \(kbName) keyboard with \(cpName) codepage [\(cp)]\n"
            + "MENU 2) Use US-English keyboard with US-English codepage [437]\n"
            + "MENU\n12?\n"))
        let autoexec = dos("@echo off\nset PATH=.;\\;\\LOCALE\ndisplay con=(ega,,1)\nGOTO %CONFIG%\n:1\n"
            + "mode con codepage prepare=((\(cp)) \\locale\\\(egaFile!)) > NUL\n"
            + "mode con codepage select=\(cp) > NUL\n"
            + "keyb \(kb),,\\locale\\\(drivers[driver!].file)\n:2\n")
        return [("CONFIG.SYS", config), ("AUTOEXEC.BAT", autoexec)]
    }
}
