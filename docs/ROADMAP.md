# Další fáze

## Rozhodnutí pro první verzi

Prioritou je macOS, proto první verze používá SwiftUI, AppKit, Quick Look a systémový Koš. Přináší běžné chování Macu bez závislosti na webovém runtime. Aktuální implementace je určena pro macOS; Windows není součástí tohoto sestavení.

Základní funkce požadované v `prace.md` jsou implementované. Nad rámec zadání přibyly historie složek, filtr, rekurzivní hledání, přejmenování, prázdný soubor, skryté soubory, inverze výběru, obnova tabů a kopírování cest.

## Fáze 2 — pohodlná každodenní práce

1. **Částečně hotovo:** kopírování, přesun a vložení ze schránky mají průběh po bajtech, průměrnou rychlost, odhad času, bezpečné zastavení a úklid částečných kopií. Dokončené položky se zveřejňují atomicky bez přepsání cíle; běžné ukončení aplikace počká na úklid. Zbývá fronta více dávek, pozastavení a rozšíření na archivy.
2. **Částečně hotovo:** přeskočit nebo ponechat obě položky s číslováním; volba platí pro celou dávku, včetně složek. Existující cíle se nepřepisují ani při souběžném vzniku kolize. Zbývá nahrazení, rozhodování pro jednotlivé kolize a sloučení složek s přehledem změn před potvrzením.
3. Automatická obnova pomocí sledování souborového systému, včetně odpojení disku a síťových výpadků.
4. Přetahování souborů mezi panely a Finderem. **Hotovo:** kopírování/vložení souborů přes systémovou schránku, včetně kompatibility s Finderem; vložení kopíruje a nepřepisuje cíle.
5. **Hotovo:** oblíbená místa, připnuté taby chráněné před zavřením, obnova pohledu a řazení pro každý tab. Oblíbené jsou dostupné v liště i nabídce míst a mají editor přidání/odebrání/pořadí. Navíc Cmd+L, Ctrl+Tab / Ctrl+Shift+Tab a otevření složky v novém tabu či druhém panelu. Přejmenování uživatelských názvů záložek nebo zamknutí cesty tabu zůstává na další rozšíření.
6. Editor zkratek, přístupnost a důkladná práce pouze z klávesnice; detailní UI testy zaměření panelů a výběru.
7. Výpočet velikostí složek na požádání, kešování ikon a metadat, virtualizace pro statisíce položek.
8. Podepsaná a notarizovaná aplikace, vlastní ikona, DMG, automatické aktualizace a testování na podporovaných verzích macOS.

Hotovo, až je běžná práce s velkými dávkami přehledná, přerušitelná a otestovaná na externích i síťových discích. Testy rozšířit o plný disk, odpojení svazku, oprávnění a obnovu po chybě; nic takového první sada unit testů nesimuluje.

Konkrétní neaktivní položky horních nabídek a jejich další plán jsou v [MENU_PLAN.md](MENU_PLAN.md).

## Fáze 3 — pokročilé nástroje

- Porovnání souborů i adresářů, náhled rozdílů, kontrolní součty SHA-256 a ověření kopií.
- Jednosměrná a obousměrná synchronizace s náhledem a explicitním řešením konfliktů.
- Hromadné přejmenování s číslováním, regulárními výrazy a náhledem výsledku.
- Pokročilé hledání podle data, velikosti, typu a obsahu, Spotlight, uložené dotazy a globy.
- Archivy jako virtuální složky, 7z/tar/gzip, šifrování, limit rozbaleného objemu a ochrana proti zahlcení disku.
- Vlastnosti souborů: oprávnění, vlastník, extended attributes, tagy, symbolické odkazy a aliasy.
- Integrovaný terminál v aktuální složce, uživatelské příkazy a více profilů editorů.
- Podrobné logy operací, aplikační undo tam, kde lze spolehlivě zachovat původní data.

## Fáze 4 — vzdálené zdroje a rozšíření

- SFTP/SSH, WebDAV, případně FTP/FTPS podle reálné potřeby. Připojené SMB svazky lze už nyní procházet jako lokální složky; vlastní správce SMB připojení zatím není.
- Cloudová úložiště přes poskytovatele souborů; práce s nedostupnými/offline položkami.
- Uložená připojení a bezpečné ukládání tajemství do Keychainu.
- Rozhraní poskytovatelů souborů (lokální, archiv, síť) a teprve poté pluginy.

## Windows: kolik práce navíc

Windows není jen další kompilace tohoto UI. SwiftUI a AppKit se tam nepřenášejí; jiné jsou Koš, náhledy, disky, atributy, oprávnění i spouštění editorů. Část čisté doménové logiky a testovacích scénářů je znovupoužitelná, systémové operace a UI vyžadují druhou implementaci.

Pokud se podpora Windows stane prioritou před další větší investicí, dává smysl společný backend (například Rust) a samostatné systémové adaptéry, případně společné UI přes Tauri/React, Qt nebo Avalonia. Taková změna znamená migraci první verze. Pro nejlepší nativní chování na obou systémech zůstává alternativou samostatné macOS a Windows UI nad společným backendem.

Hrubý plánovací odhad pro zkušeného vývojáře, bez závazku: dotažení současné macOS verze pro každodenní používání několik týdnů; přidání srovnatelného Windows klienta a sjednocení architektury další týdny až měsíce. Největší nejistota je ve frontě operací, konfliktech, síťových zdrojích, distribuci a množství kombinací k testování. Přesnější odhad má smysl po vyzkoušení první verze a určení priorit fáze 2.
