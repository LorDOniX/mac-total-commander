# Další fáze

## Rozhodnutí pro první verzi

Prioritou je macOS, proto první verze používá SwiftUI, AppKit, Quick Look a systémový Koš. Přináší běžné chování Macu bez závislosti na webovém runtime. Aktuální implementace je určena pro macOS; Windows není součástí tohoto sestavení.

Základní funkce požadované v `prace.md` jsou implementované. Nad rámec zadání přibyly historie složek, filtr, rekurzivní hledání, přejmenování, prázdný soubor, skryté soubory, inverze výběru, obnova tabů a kopírování cest.

## Fáze 2 — pohodlná každodenní práce

1. **Částečně hotovo:** kopírování, přesun a vložení ze schránky mají průběh po bajtech, průměrnou rychlost, odhad času, bezpečné zastavení a úklid částečných kopií. Dokončené položky se zveřejňují atomicky bez přepsání cíle; běžné ukončení aplikace počká na úklid. **Hotovo navíc:** fronta více dávek kopírování/přesunu/vložení, zachování zdroje/cíle/kolizní volby, odebrání čekající dávky, pozastavení dalších dávek, zastavení všeho, historie posledních 20 výsledků a zastavení fronty při chybě. Zbývá pozastavení uvnitř aktivní dávky, trvalé uložení fronty a rozšíření na archivy.
2. **Částečně hotovo:** přeskočit nebo ponechat obě položky s číslováním; volba platí pro celou dávku, včetně složek. Existující cíle se nepřepisují ani při souběžném vzniku kolize. Zbývá nahrazení, rozhodování pro jednotlivé kolize a sloučení složek s přehledem změn před potvrzením.
3. **Základ hotový:** zobrazené složky sledují FSEvents, dávky změn se slučují a výběr se zachovává podle URL. Sledování se přepíná s taby/panely, odpojené či odstraněné cesty se automaticky zkoušejí znovu, síťové svazky mají navíc záložní obnovu po osmi sekundách. Při nepodporovaném sledování se použije stejná záložní obnova. Opětovné načtení nezačne souběžně s předchozím čtením. Zbývá ověřit fyzické odpojení zařízení, konkrétní síťové filesystémy a dlouhé blokování systémových volání; automatické přepojení na přejmenovanou cestu zatím není podporované.
4. **Částečně hotovo:** přetažení celého výběru ze seznamu do druhého panelu/Finderu a příjem hotových souborových URL z Finderu do seznamu i ikon. Přetažení kopíruje do otevřené složky, používá stávající přenos s průběhem/zastavením a volbou přeskočit/ponechat obě. Pro přesun je F6. Kopírování/vložení souborů přes systémovou schránku rovněž funguje s Finderem. Nativní příjem a kopírování ověřují integrační testy, dokončení celého gesta myší v UI/Finderu zatím nebylo potvrzeno (viz VALIDATION.md). Zbývá odchozí přetahování z ikon, cílení na podsložku, spring-loaded navigace a file promises.
5. **Hotovo:** oblíbená místa, připnuté taby chráněné před zavřením, obnova pohledu a řazení pro každý tab. Oblíbené jsou dostupné v liště i nabídce míst a mají editor přidání/odebrání/pořadí. Navíc Cmd+L, Ctrl+Tab / Ctrl+Shift+Tab a otevření složky v novém tabu či druhém panelu. Přejmenování uživatelských názvů záložek nebo zamknutí cesty tabu zůstává na další rozšíření.
6. Editor zkratek, přístupnost a důkladná práce pouze z klávesnice; detailní UI testy zaměření panelů a výběru.
7. **Částečně hotovo:** výpočet logických velikostí vybraných položek nebo aktuální složky na požádání (View → Calculate size…, Cmd+Shift+I, kontextové nabídky seznamu i ikon). Přehled nabízí počty souborů/složek/odkazů, zastavení, nový výpočet, kopírování výsledku a označení neúplného součtu při chybách. Skryté soubory a balíčky se počítají, symbolické odkazy se neprocházejí, vnořené svazky se vynechávají. Zbývá integrace naměřených velikostí do sloupců s bezpečnou invalidací keše, kešování ikon/metadat a virtualizace pro statisíce položek.
8. Podepsaná a notarizovaná aplikace, vlastní ikona, DMG, automatické aktualizace a testování na podporovaných verzích macOS.

Hotovo, až je běžná práce s velkými dávkami přehledná, přerušitelná a otestovaná na externích i síťových discích. Testy rozšířit o plný disk, odpojení svazku, oprávnění a obnovu po chybě; nic takového první sada unit testů nesimuluje.

Konkrétní neaktivní položky horních nabídek a jejich další plán jsou v [MENU_PLAN.md](MENU_PLAN.md).

## Fáze 3 — pokročilé nástroje

- **Částečně hotovo:** kontrolní součty SHA-256/SHA-512 vybraných souborů, streamování, průběh, zastavení, porovnání jednoho souboru s vloženým součtem a export úplných výsledků pro `shasum`, načtení a hromadné ověření manifestu. Zbývá automatické ověřování kopií.
- **Částečně hotovo:** Mark → Compare folders porovná metadata přímých položek, volitelně také bajty běžných souborů, a umožní vybrat viditelné rozdíly v panelech. Zbývá rekurzivní porovnání složek a náhled konkrétních rozdílů v obsahu.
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
