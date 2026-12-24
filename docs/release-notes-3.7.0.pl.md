AirBridge 3.7.0 skupia się na aplikacji na Maca. Konfiguracja jest prostsza dla nowych użytkowników, wyspę pod notchem można dopasować do siebie, a baterie telefonu i połączonych z nim urządzeń są zawsze widoczne, teraz także w widżecie.

## Konfiguracja na Macu

- **Nowy pierwszy start.** Cztery krótkie kroki wyjaśniają, co robi AirBridge, proszą o uprawnienia i parują telefon. Okno konfiguracji płynnie rozszerza się potem w okno główne.
- **Uprawnienia działają od razu.** Zgoda udzielona w Ustawieniach systemowych jest rozpoznawana natychmiast, bez ponownego uruchamiania aplikacji. macOS pyta o każdą dopiero wtedy, gdy ją przyznajesz lub używasz funkcji, która jej wymaga, a wszystkie można pominąć.
- **Jasny komunikat, gdy czegoś brakuje.** Jeśli Mac nie ma zgody na nagrywanie ekranu, telefon podaje powód, zamiast pokazywać pusty obraz.
- **AirBridge jest domyślnie widoczny w Docku.** Można to wyłączyć w Ustawieniach.

## Wyspa

- **Nowa animacja.** Notch rozszerza się, opada i przechodzi w szkło, a zamyka się tą samą drogą.
- **Więcej miejsca na pasku menu.** Wyspa jest węższa, więc zasłania mniej menu i ikon.
- **Ustawienia wyspy.** Szerokość, tło (szkło, ciemne szkło lub czarne) i czas wyświetlania.
- **Podgląd.** Dowolna sytuacja, na przykład nadchodzący plik lub połączenie, na prawdziwej wyspie z przykładową treścią.

## Baterie i połączone urządzenia

- **Widżet Baterie** na biurko i do Centrum powiadomień, w dwóch rozmiarach, z telefonem i połączonymi z nim urządzeniami.
- **Wybór widocznych urządzeń.** Telefon przekazuje teraz wszystkie połączone urządzenia Bluetooth, które podają poziom baterii, a nie tylko zegarek. W Ustawieniach decydujesz, które są widoczne i czym są: zegarkiem, słuchawkami, kontrolerem do gier lub czymś innym.

## Główna, zdjęcia i pliki

- **Nowa Główna.** Przyciski wysyłania pliku, dzwonienia telefonem, robienia zdjęcia i skanowania dokumentu, a pod nimi ostatnie zdjęcia, baterie i pamięć. Osobna zakładka Wyślij została usunięta.
- **Płynniejsze zdjęcia.** Otwierane zdjęcie nie pokazuje na chwilę poprzedniego, a ikony na pasku zmieniają się systemową animacją.
- **Własny folder na odebrane pliki.** Domyślnie `~/AirBridge` lub dowolny wybrany folder. Plik o zajętej nazwie dostaje numer, zamiast zastępować poprzedni.
- **Jeden dźwięk na serię.** Odebranie dziesięciu zdjęć to jeden dźwięk zamiast dziesięciu.

## Schowek i powiadomienia

- **Wklejanie z telefonu.** Skopiuj tekst na telefonie, naciśnij `⌃⌥⌘V` na Macu, a pojawi się w miejscu kursora. Telefon musi być odblokowany, a skrót można zmienić w Ustawieniach.
- **Szybsze udostępnianie z Androida.** Tekst udostępniony do AirBridge trafia od razu na połączonego Maca.
- **Aplikacje w powiadomieniach.** Lista w Ustawieniach ma ikony z telefonu i działa szybciej.

## Poprawki

- Tworzenie kodu parowania nie zawiesza już aplikacji na Macu po nowej instalacji.
- Tekst skopiowany na Macu tuż po odebraniu tekstu z telefonu jest znowu wysyłany.
- Wyspa nie zamyka się nad nową ofertą pliku, a każdy plik z serii pokazuje własny postęp.
- Przerwany lub uszkodzony transfer nie zostaje na wyspie.
- Przełączanie słuchawek nie jest już oznaczone jako beta.

## Aktualizacja

Zaktualizuj obie aplikacje do wersji 3.7.0. Lista połączonych urządzeń i wklejanie z telefonu wymagają nowej wersji po obu stronach.

Jeśli Google Play Protect zablokuje pobrany plik APK, zainstaluj go przez ADB. Kroki są w [README](https://github.com/negativepl/airbridge#if-google-play-protect-blocks-the-installation).
