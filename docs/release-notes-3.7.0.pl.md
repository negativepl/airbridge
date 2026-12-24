AirBridge 3.7.0 skupia się na aplikacji na Maca. Pierwsza konfiguracja jest prostsza, wyspa pod notchem porusza się inaczej i można ją dopasować do siebie, a baterie telefonu i połączonych z nim urządzeń są zawsze widoczne, także w nowym widżecie.

## Wyspa

- **Jedna sprężyna zamiast kilku.** Wcześniej wysokość i szerokość miały osobne sprężyny (0,26 s z odbiciem 0,18 oraz 0,24 s z odbiciem 0,1), a wyspa razem z tekstem powiększała się od 62% wysokości i 88% szerokości. Półka otwierana z notcha miała jeszcze inną: 0,3 s z odbiciem 0,1. Teraz każdym otwarciem steruje jedna sprężyna: 0,3 s z odbiciem 0,2. Notch najpierw się rozszerza, potem opada, czerń przechodzi w szkło, a treść pojawia się na końcu, gdy ma już miejsce. Tekst nie rozciąga się już ze spłaszczonego kształtu.
- **Zamykanie to otwieranie wstecz.** Najpierw znika treść, szkło wraca do czerni, a wyspa chowa się w notch. Krzywa Béziera (0,35, 0, 0,5, 0,95) i czas, 0,22 s lub 0,26 s dla półki, zostały takie jak w 3.6.0. Nowe jest to, że ruch można zawrócić: jeśli w trakcie zamykania pojawi się nowy plik lub użyjesz skrótu, wyspa otworzy się z miejsca, w którym właśnie była. Wcześniej trzeba było poczekać, aż zniknie.
- **Gradient na krzywej G2.** Przejście z czerni w szkło składało się z dwóch prostych odcinków: od 100% do 62% i od 62% do 18% krycia. W miejscu ich połączenia było widać poziomą linię. Teraz to jedna krzywa piątego stopnia o ciągłej krzywiźnie (G2), tak jak zaokrąglenia narożników wyspy. Zaczyna się i kończy bez załamania, więc linia zniknęła.
- **Węższa wyspa.** Domyślnie ma teraz najwyżej 360 pt szerokości zamiast 560 pt, więc zasłania mniej ikon i menu na pasku. Długie nazwy plików w ofercie łamią się na dwie linie.
- **Ustawienia wyspy.** Szerokość od 360 do 560 pt, tło (szkło, ciemne szkło lub czarne) i czas wyświetlania: 3, 5 lub 10 sekund.
- **Podgląd.** Dziesięć sytuacji, między innymi przychodzący plik, połączenie telefoniczne i nieudane przesyłanie, na prawdziwej wyspie z przykładową treścią.

## Pierwsza konfiguracja na Macu

- **Przeprojektowane cztery kroki:** co robi AirBridge, jak działa połączenie, uprawnienia i parowanie. Okno ma stały rozmiar, w którym każdy krok mieści się bez przewijania, a na koniec płynnie rozszerza się w okno główne.
- **Uprawnienia widoczne od razu.** Wcześniej AirBridge prosił o ponowne uruchomienie po przyznaniu Dostępności i nie zauważał nagrywania ekranu włączonego w Ustawieniach systemowych. Teraz stan sprawdza osobny, świeży proces, więc zgoda jest zwykle widoczna bez ponownego uruchamiania.
- **Mniej pytań o zgody.** macOS pyta dopiero wtedy, gdy przyznajesz uprawnienie lub używasz funkcji, która go wymaga. Skrót Quick Drop nie potrzebuje już Dostępności.
- **Powód zamiast czarnego ekranu.** Jeśli Mac nie ma zgody na nagrywanie ekranu, telefon wyświetla o tym informację.
- **Ikona w Docku** jest domyślnie włączona. Można ją ukryć w Ustawieniach.

## Baterie i połączone urządzenia

- **Widżet Baterie** na biurko i do Centrum powiadomień, mały i średni, z telefonem i połączonymi z nim urządzeniami.
- **Nie tylko zegarek.** Telefon przekazuje wszystkie połączone urządzenia Bluetooth, które podają poziom baterii. Zegarek jest widoczny od razu, a pozostałe włączasz w Ustawieniach. Pojawiają się wtedy w menu, na Głównej i w widżecie. Możesz też wskazać, czym jest dane urządzenie: zegarkiem, słuchawkami, głośnikiem, padem, klawiaturą, myszą lub samochodem.

## Główna, zdjęcia, pliki i ekran

- **Nowa Główna.** Wysyłanie pliku, dzwonienie telefonem, zdjęcie i skan jednym kliknięciem, a pod nimi ostatnie zdjęcia, baterie i pamięć telefonu. Osobna zakładka Wyślij nie była już potrzebna i została usunięta.
- **Otwieranie zdjęć bez przeskoków.** Gdy ostra wersja zdjęcia docierała w trakcie animacji, przez chwilę było widać dwa zdjęcia naraz. Teraz pojawia się dopiero wtedy, gdy zdjęcie się zatrzyma.
- **Ikony na pasku galerii** przenikają się systemowym efektem Blur Replace, zamiast najpierw się zmniejszać.
- **Nowy domyślny folder.** Odebrane pliki trafiają do `~/AirBridge` zamiast `~/Downloads/AirBridge`, bo o dostęp do Pobranych macOS prosi osobno. Wcześniej odebrane pliki zostają na swoim miejscu, a folder wybrany w Ustawieniach się nie zmienia.
- **Bez nadpisywania.** Plik o nazwie zajętej już w folderze na odebrane pliki dostaje numer, na przykład (2). Wcześniej zastępował poprzedni.
- **Jeden dźwięk na serię.** Dziesięć zdjęć z telefonu to jeden dźwięk po ostatnim, a nie dziesięć po kolei.
- **HEVC w udostępnianiu ekranu.** To teraz domyślny kodek we wszystkich trzech trybach zamiast H.264, także po aktualizacji. Jest wydajniejszy, więc przy małej przepływności lepiej zachowuje szczegóły. H.264 można przywrócić osobno dla każdego trybu. Telefon bez sprzętowego kodera HEVC sam wysyła swój ekran w H.264.
- **Przycisk Zakończ na Macu.** Gdy telefon pokazuje ekran Maca lub służy jako drugi monitor, przycisk Rozpocznij zmienia się w Zakończ. Wcześniej udostępnianie kończyło się tylko na telefonie. Rozłącz również kończy teraz udostępnianie w obu kierunkach; dotąd obraz był dalej przesyłany.
- **Rozłącz rozłącza na stałe.** Dotąd telefon po chwili łączył się ponownie sam, więc przycisk sprawiał wrażenie, że nie działa. Teraz pozostaje rozłączony, dopóki nie wybierzesz Połącz ponownie na Głównej lub w pasku menu.

## Schowek i powiadomienia

- **Wklejanie z telefonu.** Skopiuj tekst na telefonie i naciśnij `⌃⌥⌘V` na Macu, a tekst pojawi się w miejscu kursora. Mac wymaga do tego zgody na Dostępność. Bez niej tekst trafia tylko do schowka i wklejasz go przez `⌘V`. Telefon musi być odblokowany i pozwalać aplikacji AirBridge na wyświetlanie nad innymi aplikacjami. Skrót można zmienić w Ustawieniach.
- **Tekst udostępniony z Androida** do AirBridge trafia od razu na połączonego Maca, bez dodatkowego potwierdzenia.
- **Lista aplikacji z powiadomieniami** pokazuje ikony z telefonu, każdą od następnego powiadomienia danej aplikacji. Włączenie lub wyłączenie jednej nie odświeża już całej strony Ustawień.

## Poprawki

- **Pierwsze kopiowanie po odebraniu tekstu.** Mac pomijał następną zmianę schowka zamiast tylko własnej. Tekst skopiowany jako pierwszy po odebraniu czegoś z telefonu nie był więc wysyłany ani zapisywany w historii.
- **Nowa oferta tuż po odrzuconej.** Po odrzuceniu pliku wyspa zawsze zamykała się po 2 sekundach, a 0,8 sekundy później kasowała nazwę pliku, nawet jeśli w tym czasie pojawił się następny. Nowa oferta znikała wtedy albo traciła nazwę.
- **Kilka plików odbieranych naraz.** Prędkość i pozostały czas następnego pliku były liczone od początku poprzedniego. Teraz każdy odbierany plik ma własny pomiar.
- **Przerwane przesyłanie.** W niektórych sytuacjach, na przykład po rozłączeniu telefonu, niedokończony plik zostawał na wyspie jako odbierany, a uszkodzony był pokazywany jako odebrany. Teraz wyspa się wtedy zamyka.
- Przełączanie słuchawek nie jest już oznaczone jako beta.
- **Obraz po ponownym połączeniu.** Po chwilowej utracie Wi-Fi stare połączenie zamykało się z opóźnieniem do 30 sekund i kończyło nowe udostępnianie ekranu. Teraz każde połączenie kończy tylko własne udostępnianie.

## Aktualizacja

Zaktualizuj obie aplikacje do wersji 3.7.0. Lista połączonych urządzeń, wklejanie z telefonu, informacja o braku zgody na nagrywanie ekranu i samoczynne przejście telefonu na H.264 wymagają nowej wersji po obu stronach.

Jeśli Google Play Protect zablokuje pobrany plik APK komunikatem „App blocked to protect your device”, zainstaluj go przez ADB. Kroki są w [README](https://github.com/negativepl/airbridge#if-google-play-protect-blocks-the-installation).
