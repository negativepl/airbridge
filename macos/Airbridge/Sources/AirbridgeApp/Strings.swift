import Foundation

// MARK: - Localization

/// Simple locale-aware string provider for Polish and English.
enum L10n {
    static var locale: String { Locale.current.language.languageCode?.identifier ?? "en" }
    static var isPL: Bool { locale == "pl" }

    static var connected: String { isPL ? "Połączono" : "Connected" }
    static var notConnected: String { isPL ? "Brak połączenia" : "Not connected" }
    static var connectedTo: String { isPL ? "Połączono z" : "Connected to" }
    static var searching: String { isPL ? "Szukam urządzeń..." : "Searching for devices..." }
    static var sendFile: String { isPL ? "Wyślij plik..." : "Send File..." }
    static var pairDevice: String { isPL ? "Sparuj urządzenie" : "Pair Device" }
    static var disconnect: String { isPL ? "Rozłącz" : "Disconnect" }
    static var settings: String { isPL ? "Ustawienia..." : "Settings..." }
    static var quit: String { isPL ? "Zakończ AirBridge" : "Quit AirBridge" }
    static var lastSynced: String { isPL ? "Ostatnio zsynchronizowano:" : "Last synced:" }
    static var clipboardSynced: String { isPL ? "Schowek zsynchronizowany" : "Clipboard synced" }
    static var pairTitle: String { isPL ? "Sparuj z Androidem" : "Pair with Android" }
    static var pairDesc: String { isPL ? "Otwórz AirBridge na telefonie i zeskanuj ten kod QR" : "Open AirBridge on your phone and scan this QR code" }
    static var close: String { isPL ? "Zamknij" : "Close" }
    static var cancel: String { isPL ? "Anuluj" : "Cancel" }
    static var launchAtLogin: String { isPL ? "Uruchom przy logowaniu" : "Launch at login" }
    static var showNotifications: String { isPL ? "Pokaż powiadomienia" : "Show notifications" }
    static var downloadFolder: String { isPL ? "Folder pobierania:" : "Download folder:" }
    static var change: String { isPL ? "Zmień..." : "Change..." }
    static var pairedWith: String { isPL ? "Sparowano z:" : "Paired with:" }
    static var noDevicePaired: String { isPL ? "Brak sparowanego urządzenia" : "No device paired" }
    static var sendToAndroid: String { isPL ? "Wyślij do Androida" : "Send to Android" }
    static var fileReceived: String { isPL ? "Otrzymano plik:" : "File received:" }
    static var reconnect: String { isPL ? "Połącz ponownie" : "Reconnect" }
    static var fileTransfer: String { isPL ? "Transfer plików" : "File Transfer" }
    static var connection: String { isPL ? "Połączenie" : "Connection" }
    static var general: String { isPL ? "Ogólne" : "General" }
    static var status: String { isPL ? "Status" : "Status" }
    static var pairedDevice: String { isPL ? "Sparowane urządzenie" : "Paired Device" }
    static var localIP: String { isPL ? "Lokalny IP" : "Local IP" }
    static var receivedFilesSaved: String { isPL ? "Otrzymane pliki będą zapisane w tym folderze" : "Received files will be saved to this folder" }
    static var device: String { isPL ? "Urządzenie" : "Device" }
    static var sending: String { isPL ? "Wysyłanie..." : "Sending..." }
    static var pairingFailed: String { isPL ? "Nie udało się wygenerować kodu parowania" : "Failed to generate pairing payload" }
    static var qrFailed: String { isPL ? "Generowanie QR nie powiodło się" : "QR generation failed" }
    static var settingsTitle: String { isPL ? "Ustawienia AirBridge" : "AirBridge Settings" }
    static var sendFiles: String { isPL ? "Wyślij pliki" : "Send Files" }
    static var openAirbridge: String { isPL ? "Otwórz AirBridge" : "Open AirBridge" }
    static var connectedToDevice: String { isPL ? "Połączono z" : "Connected to" }
    static var dropFileHere: String { isPL ? "Upuść plik tutaj" : "Drop file here" }
    static var shelfTitle: String { isPL ? "Półka" : "Shelf" }
    static var shelfClear: String { isPL ? "Wyczyść" : "Clear" }
    static var shelfEmpty: String { isPL ? "Przeciągnij pliki tutaj" : "Drag files here" }
    static var shelfReleaseToAdd: String { isPL ? "Upuść, aby dodać do półki" : "Release to add to the shelf" }
    static var shelfSend: String { isPL ? "Wyślij na telefon" : "Send to Phone" }
    static var shelfSetting: String { isPL ? "Półka na pliki pod notchem" : "File shelf under the notch" }
    static var shelfSettingFooter: String {
        isPL ? "Wyspa na środku górnej krawędzi ekranu. Najedź na nią lub użyj skrótu, aby otworzyć półkę."
             : "The island at the centre of the top edge of the screen. Hover over it or press the shortcut to open the shelf."
    }
    static var remove: String { isPL ? "Usuń" : "Remove" }
    static func filesCount(_ n: Int) -> String {
        guard isPL else { return n == 1 ? "1 file" : "\(n) files" }
        let mod10 = n % 10, mod100 = n % 100
        if n == 1 { return "1 plik" }
        if (2...4).contains(mod10) && !(12...14).contains(mod100) { return "\(n) pliki" }
        return "\(n) plików"
    }
    static var shelfFilesTitle: String { isPL ? "Pliki" : "Files" }
    static var clipboardHistoryTitle: String { isPL ? "Schowek" : "Clipboard" }
    static var clipboardHistoryEmpty: String { isPL ? "Skopiowane teksty i obrazy pojawią się tutaj" : "Copied text and images appear here" }
    static var clipboardHistoryCopy: String { isPL ? "Kopiuj" : "Copy" }
    static var clipboardHistoryCurrent: String { isPL ? "Obecnie w schowku" : "Currently on the clipboard" }
    static var clipboardHistoryFromMac: String { isPL ? "Z Maca" : "From the Mac" }
    static var clipboardHistoryFromPhone: String { isPL ? "Z telefonu" : "From the phone" }
    static var clipboardHistoryNow: String { isPL ? "teraz" : "now" }
    static var clipboardHistoryYesterday: String { isPL ? "wczoraj" : "yesterday" }
    static func clipboardHistoryMinutes(_ n: Int) -> String { "\(n) min" }
    static func clipboardHistoryCount(_ n: Int) -> String {
        guard isPL else { return n == 1 ? "1 item" : "\(n) items" }
        let mod10 = n % 10, mod100 = n % 100
        if n == 1 { return "1 wpis" }
        if (2...4).contains(mod10) && !(12...14).contains(mod100) { return "\(n) wpisy" }
        return "\(n) wpisów"
    }
    static var basketDropHere: String { isPL ? "Upuść tutaj" : "Drop Here" }
    static var basketSetting: String { isPL ? "Koszyk po potrząśnięciu plikiem" : "Basket on shaking a file" }
    static var basketSettingCaption: String {
        isPL ? "Potrząśnij przeciąganym plikiem w dowolnym miejscu ekranu, aby odłożyć go na półkę"
             : "Shake a dragged file anywhere on screen to put it on the shelf"
    }
    static var clipboardHistorySetting: String { isPL ? "Historia schowka na wyspie" : "Clipboard history on the island" }
    static var clipboardHistorySettingCaption: String {
        isPL ? "Prawa strona notcha otwiera ostatnie 20 wpisów z Maca i z telefonu, przechowywane tylko w pamięci, bez haseł"
             : "The right side of the notch opens the last 20 items from the Mac and the phone, kept in memory only, never passwords"
    }
    static var noDeviceConnected: String { isPL ? "Brak połączenia z\u{00A0}urządzeniem" : "No device connected" }

    // Clipboard receipt shown in the transfer popup
    static var clipboardReceivedTitle: String { isPL ? "Skopiowano z telefonu" : "Copied from phone" }
    static var clipboardReceivedLinkTitle: String { isPL ? "Link z telefonu" : "Link from phone" }
    static var clipboardReceivedImage: String { isPL ? "Obraz" : "Image" }
    static var linkBrowserSetting: String { isPL ? "Otwieraj linki z telefonu w" : "Open links from phone in" }
    static var linkBrowserInUse: String { isPL ? "Przeglądarce w użyciu" : "Browser in use" }
    static var linkBrowserSystemDefault: String { isPL ? "Przeglądarce domyślnej" : "Default browser" }
    static var callIncoming: String { isPL ? "Połączenie przychodzące" : "Incoming call" }
    static var callUnknownCaller: String { isPL ? "Nieznany numer" : "Unknown caller" }
    static var callAnswer: String { isPL ? "Odbierz" : "Answer" }
    static var callDecline: String { isPL ? "Odrzuć" : "Decline" }
    static var callEnd: String { isPL ? "Zakończ" : "End" }
    static var callOnPhone: String { isPL ? "Rozmowa na telefonie" : "Call continues on the phone" }
    static var callHeadphonesMoved: String { isPL ? "Słuchawki przełączone na telefon" : "Headphones moved to the phone" }
    static var captureScan: String { isPL ? "Zeskanuj dokument telefonem" : "Scan Document with Phone" }
    static var capturePhoto: String { isPL ? "Zrób zdjęcie telefonem" : "Take Photo with Phone" }
    static var sendClipboard: String { isPL ? "Wyślij schowek na telefon" : "Send Clipboard to Phone" }
    static var fetchClipboard: String { isPL ? "Pobierz schowek z telefonu" : "Get Clipboard from Phone" }
    static var clipboardSensitive: String { isPL ? "Treść ukryta" : "Hidden content" }
    static var clipboardPullFailed: String { isPL ? "Nie pobrano schowka" : "Clipboard not fetched" }
    static var notSentToPhone: String { isPL ? "Nie wysłano na telefon" : "Not sent to the phone" }
    static var clipboardSection: String { isPL ? "Schowek" : "Clipboard" }
    static var clipboardSectionFooter: String {
        isPL ? "Tekst skopiowany na Macu trafia na telefon automatycznie. Tekst z telefonu pobierzesz skrótem, gdy telefon jest odblokowany."
             : "Text copied on the Mac goes to the phone automatically. Get text from the phone with the shortcut while the phone is unlocked."
    }
    static var phonePasteShortcut: String { isPL ? "Wklej z telefonu" : "Paste from Phone" }
    static var phonePasteCopiesOnly: String {
        isPL ? "Aby wklejać od razu, zezwól na sterowanie Makiem w sekcji Uprawnienia. Bez tego tekst trafia tylko do schowka."
             : "To paste right away, allow controlling the Mac under Permissions. Without it the text is only copied."
    }
    static var captureScanShort: String { isPL ? "Zeskanuj dokument" : "Scan Document" }
    static var capturePhotoShort: String { isPL ? "Zrób zdjęcie" : "Take Photo" }
    static var captureNeedsPermission: String {
        isPL ? "Telefon nie może otworzyć aparatu. Włącz w AirBridge na telefonie wyświetlanie nad innymi aplikacjami lub powiadomienia."
             : "The phone cannot open the camera. In AirBridge on the phone, allow display over other apps or notifications."
    }
    static var captureScanWaiting: String { isPL ? "Skanowanie dokumentu" : "Scanning a document" }
    static var capturePhotoWaiting: String { isPL ? "Zdjęcie" : "Photo" }
    static var captureOnPhone: String { isPL ? "Dokończ na telefonie" : "Continue on your phone" }
    static var clipboardOpenLink: String { isPL ? "Otwórz" : "Open" }
    static var clipboardReceiptSetting: String {
        isPL ? "Pokazuj odebraną zawartość schowka" : "Show received clipboard content"
    }
    static var quickDropShortcut: String { "Quick Drop" }
    static var pressNewShortcut: String { isPL ? "Naciśnij nowy skrót..." : "Press new shortcut..." }
    static var resetToDefault: String { isPL ? "Przywróć domyślny" : "Reset to default" }
}
