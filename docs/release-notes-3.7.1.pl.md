AirBridge 3.7.1 naprawia parowanie na starszych wersjach Androida. Jest też dostępny w dziewięciu językach, wysyła pliki na telefon prosto z Findera i ma pasek boczny zwijany do ikon.

## Parowanie i starsze wersje Androida

- **Parowanie działa od Androida 10.** AirBridge korzystał z rodzaju klucza szyfrującego, którego Android 10 i 12 nie udostępniają, więc telefon nie wysyłał żądania parowania, a Mac niczego nie pokazywał. Aplikacja ma teraz własną implementację i nie zależy od wersji Androida. Sparowane telefony pozostają sparowane.
- **Jednoznaczny wynik.** Telefon informuje o udanym parowaniu dopiero po potwierdzeniu z Maca. Jeśli parowanie się nie powiedzie, podaje powód i proponuje ponowne zeskanowanie kodu. Mac odpowiada teraz także wtedy, gdy kod stracił ważność, więc telefon nie czeka do końca limitu czasu.
- **Uprawnienia na Androidzie 12 i starszych.** Ekran konfiguracji pokazywał uprawnienia jako przyznane, choć o nie nie pytał.
- **Pliki i zdjęcia na Androidzie 10.** Działa odbieranie i przeglądanie plików, lista zdjęć oraz usuwanie ich z Maca.
- **Udostępnianie ekranu.** AirBridge nie wymusza już ustawienia wideo, które kodery i dekodery starszych telefonów mogą odrzucać.
- **Pasek stanu na Androidzie 12.** W jasnym motywie zegar i ikony nad ekranem głównym były białe na jasnym tle. Teraz są ciemne.
- **Komputery Mac, które nie przyjmowały połączeń.** Mniej więcej jedna na 200 nowych instalacji tworzyła certyfikat zabezpieczający, którego macOS nie potrafi użyć, i go zachowywała. Z takim Makiem nie mógł połączyć się żaden telefon. AirBridge sprawdza teraz certyfikat i zastępuje nieprzydatny nowym.

## Języki

- **Siedem nowych języków.** Obok polskiego i angielskiego obie aplikacje są dostępne po niemiecku, francusku, hiszpańsku, włosku, portugalsku (Brazylia), ukraińsku i czesku. Używają języka systemu, a na Androidzie 13 i nowszych można wybrać osobny język dla AirBridge w ustawieniach systemowych.
- **Połączenia.** Odbieranie i odrzucanie połączeń z Maca rozpoznaje przyciski aplikacji telefonu w tych językach.
- **Liczby i jednostki** również są zgodne z językiem, na przykład rozmiary plików po francusku w Mo i Go.
- **W pozostałych językach angielski.** Na Macu ustawionym na inny język część pytań systemowych pojawiała się po polsku.

Poprawki do tłumaczeń można zgłaszać w [Issues](https://github.com/negativepl/airbridge/issues).

## Mac

- **Wyślij na telefon w Finderze.** Kliknij pliki lub foldery w Finderze prawym przyciskiem i wybierz Wyślij na telefon. Pliki są wysyłane bez zmian, a każdy folder jako jeden plik ZIP. Wyspa pokazuje pakowanie, które można przerwać.
- **Pasek boczny zwijany do ikon.** Służy do tego przycisk na dole paska lub skrót `⌃⌘S`.
- **Nagłówek Galerii.** Tytuł i przyciski były słabo widoczne na ciemnych zdjęciach. Mają teraz systemowe tło z rozmyciem, tak jak w Finderze.

## Android

- **Samodzielne wznawianie połączenia.** AirBridge wznawia połączenie po aktualizacji aplikacji i po ponownym uruchomieniu telefonu. Wcześniej Mac nie widział telefonu do czasu otwarcia aplikacji. Jeśli rozłączysz się na telefonie lub wyłączysz w Ustawieniach opcję „Łącz automatycznie”, telefon poczeka na otwarcie aplikacji.

## Aktualizacja

Zainstaluj wersję 3.7.1 na Macu i na telefonie. Jeśli wcześniej parowanie się nie udawało, otwórz ekran parowania na Macu i zeskanuj nowy kod QR w aplikacji AirBridge. Sparowane już telefony nie wymagają żadnych działań.

Jeśli Google Play Protect zablokuje pobrany plik APK komunikatem „App blocked to protect your device”, zainstaluj go przez ADB. Kroki są w [README](https://github.com/negativepl/airbridge#if-google-play-protect-blocks-the-installation).
