AirBridge 3.8.0 pokazuje dostawy i przejazdy z telefonu na pasku menu Maca, znacznie przyspiesza Wiadomości, pozwala zaznaczyć wiele zdjęć w Galerii i kopiować z nich tekst oraz uspokaja ruch wyspy. Naprawia też wiele błędów w Plikach i Wiadomościach.

## Aktywności na żywo

- **Dostawy i przejazdy na pasku menu Maca.** Gdy aplikacja na telefonie pokazuje aktywność na żywo (Live Update), na przykład dostawę jedzenia, Mac wyświetla ją natywnie: ikonę aplikacji i „4 min” na pasku menu, a po kliknięciu tytuł, szczegóły i postęp. Zmienia się razem z telefonem i znika wtedy, gdy znika na nim.
- **Stoper i minutnik.** Działa też aplikacja Zegar z telefonu. Na Androidzie 17 jej czas biegnie na żywo na pasku menu.
- **Na początku** wyspa pokazuje ją przez kilka sekund.
- **Wymagania.** Na telefonie Android 16 QPR1 lub nowszy. Aktywności na pasku menu wymagają macOS 27.3, a na starszych wersjach ich listę pokazuje menu AirBridge. Funkcję można wyłączyć w Ustawieniach, w całości lub dla wybranych aplikacji.
- **Przetestowane tylko na czystym Androidzie** (Pixel 11 Pro). Na telefonach innych producentów może nie działać, zwłaszcza na Samsungach, które mają własną wersję tej funkcji.

## Wiadomości

- **Lista wczytuje się znacznie szybciej.** Telefon pytał bazę SMS-ów o każdą rozmowę osobno, około 90 razy na stronę, i lista pojawiała się po 2–5 sekundach. Teraz liczy wszystko w jednym przebiegu i zapamiętuje nazwy kontaktów. Na Pixelu 11 Pro z około 6000 wiadomości zapytania trwają około 0,2 sekundy.
- **Nowe wiadomości pojawiają się same.** Telefon informuje Maca, gdy wiadomość nadejdzie, zostanie wysłana, przeczytana lub usunięta.
- **Wyszukiwanie obejmuje wszystkie wiadomości w telefonie.** Wcześniej sprawdzało tylko nazwy kontaktów, numery i ostatnią wiadomość w rozmowach, które były już wczytane.
- **Niewysłane wiadomości są oznaczone.** Odpowiedź uchodziła za wysłaną nawet wtedy, gdy telefon nie miał zasięgu. Teraz widać powód i można ją wysłać ponownie.
- **Powrót do tego samego miejsca.** Po krótkim rozłączeniu wraca ta sama rozmowa i pisana odpowiedź.
- **Dostęp do SMS-ów.** Jeśli telefon nie pozwala AirBridge czytać wiadomości, Mac o tym informuje, zamiast czekać na odpowiedź.
- **Mniej pracy w tle.** Mac pyta o wiadomości tylko wtedy, gdy Wiadomości są na ekranie, a nie przy każdym ponownym połączeniu.

## Galeria

- **Zaznaczanie wielu zdjęć.** Działa z `⌘`, `⇧` i strzałkami, tak jak w Finderze. Zaznaczone zdjęcia można razem pobrać lub usunąć. Usuwane zdjęcia od razu przygasają, a nagłówek pokazuje, ile ich zostało.
- **Tekst na zdjęciach.** Na otwartym zdjęciu można zaznaczyć i skopiować tekst, także po obróceniu. Rozpoznawanie odbywa się na Macu.
- **Otwórz w Podglądzie.** Przycisk pobiera oryginał z telefonu i otwiera go w Podglądzie, na przykład żeby coś na nim zaznaczyć.

## Pliki

- **Miniatury pionowych zdjęć są ustawione prosto.** Wcześniej leżały na boku.
- **Otwarty folder się nie zmienia.** Spóźniona odpowiedź telefonu mogła podmienić folder otwarty w międzyczasie.
- **Powrót do tego samego miejsca.** Po krótkim rozłączeniu wraca ten sam folder razem z historią Wstecz i Dalej.
- **Podglądy i pobrane pliki nie mylą się ze sobą.** Pliki były rozpoznawane po nazwie, więc dwa o tej samej nazwie mogły się pomylić, a podgląd zamknięty zbyt wcześnie trafiał do odebranych plików. Teraz każde żądanie ma własny identyfikator.
- **Usuwanie kilku plików** zdejmuje je z listy razem, bez wczytywania folderu po każdym z nich.
- **Odświeżanie długiego folderu** zachowuje wszystko, co było wczytane, zamiast wracać na początek.
- **Foldery upuszczone na Pliki** są wysyłane jako jeden plik ZIP każdy, tak jak z Findera.
- **Zaznaczanie w widoku ikon** działa jak w Galerii, a klawisz Delete usuwa zaznaczone pliki po potwierdzeniu.
- **Bez mrugania.** Poziomy pasek przewijania nie mruga już podczas chowania i pokazywania paska bocznego.

## Wyspa

- **Bez odbicia na końcu.** Sprężyna otwierania trwa teraz 0,22 s i ma odbicie 0, wcześniej było to 0,3 s i odbicie 0,2. Wyspa szybciej rusza i zatrzymuje się bez przeskoku. Zmiany stanów też już się nie odbijają.
- **Upuszczone pliki lecą na swoje miejsce.** Plik przesuwa się z miejsca upuszczenia na półkę lub do koszyka, od początku ze swoją miniaturą. Usuwany plik rozsypuje się w pył.
- **Spokojniejsze ikony.** Po przesłaniu pliku znacznik wyboru pojawiał się za duży i dopiero się zmniejszał. Teraz wyrasta w miejscu strzałki i nigdy nie jest większy niż na końcu. Pozostałe ikony na wyspie już nie podskakują.
- **Bez błysku.** Zielone lub czerwone światło po przesłaniu pliku rozbłyskiwało i od razu gasło. Teraz łagodnie się podnosi, raz lekko się rozjaśnia i zostaje do zamknięcia wyspy.
- **Stała szerokość.** Wyspa ma tę samą szerokość od oczekiwania do wyniku, więc pierścień postępu i nazwa pliku się nie przesuwają. „100%” mieści się też w jednej linii.
- **Wyspa czeka na Ciebie.** Nie zamyka się już, gdy wskaźnik jest na niej.
- **Linki mogą czekać na wyspie.** W Ustawieniach wybierz „Nie otwieraj, pokaż na wyspie” w opcji „Otwieraj linki z telefonu w”. Link udostępniony z telefonu czeka wtedy na wyspie z przyciskiem Kopiuj, a schowek Maca się nie zmienia, dopóki go nie klikniesz.
- **Zakładki zmieniają tylko przyciski.** Najechanie na połowę wycięcia przełączało przypadkiem między plikami a schowkiem.

## Mac

- **Menu na pasku nadąża za wskaźnikiem.** Podświetlenie się spóźniało, bo wyspa nasłuchiwała każdego ruchu myszy w systemie i do okien aplikacji trafiał mniej więcej co piąty ruch. Teraz wyspa reaguje tylko na obszar przy wycięciu. Menu zamyka się też po wybraniu pozycji.
- **Ostatnie pliki na Głównej.** Trzy ostatnio wysłane lub odebrane pliki otwierają się jednym kliknięciem. Pamięć telefonu jest teraz pod przyciskiem informacji.
- **Powrót systemowego paska bocznego.** Pasek zwijany do ikon, dodany w 3.7.1, został usunięty. Przycisk u góry lub skrót `⌃⌘S` chowa teraz cały pasek, tak jak w innych aplikacjach na Macu.
- **Klawiatura.** `⌘R` odświeża Pliki, Galerię i Wiadomości, `⌘,` otwiera Ustawienia, a skróty takie jak `⌘A` działają od razu po zmianie zakładki.
- **VoiceOver** ma więcej opisów, między innymi daty zdjęć.

## Android

- **Płynne otwieranie zdjęć z Maca.** Miniatura od razu wypełnia ekran, a ostra wersja pojawia się w tym samym miejscu, bez osobnego ekranu wczytywania.

## Aktualizacja

Zaktualizuj obie aplikacje do wersji 3.8.0. Aktywności na żywo, linki czekające na wyspie oraz większość zmian w Wiadomościach i Plikach wymagają nowej wersji po obu stronach. Sparowane telefony pozostają sparowane.

Jeśli Google Play Protect zablokuje pobrany plik APK komunikatem „App blocked to protect your device”, zainstaluj go przez ADB. Kroki są w [README](https://github.com/negativepl/airbridge#if-google-play-protect-blocks-the-installation).
