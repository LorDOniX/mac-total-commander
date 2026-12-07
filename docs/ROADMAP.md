# Další fáze

## Rozhodnutí pro první verzi

Prioritou je macOS, proto první verze používá SwiftUI, AppKit, Quick Look a systémový Koš. Přináší běžné chování Macu bez závislosti na webovém runtime. Aktuální implementace je určena pro macOS; Windows není součástí tohoto sestavení.

Základní funkce požadované v `prace.md` jsou implementované. Nad rámec zadání přibyly historie složek, filtr, rekurzivní hledání, přejmenování, prázdný soubor, skryté soubory, inverze výběru, obnova tabů a kopírování cest.

## Fáze 2 — pohodlná každodenní práce

1. **Hotovo pro souborové přenosy.** Kopírování, přesuny a vložení mají bajtový průběh, zastavení, pozastavení a samostatného správce fronty. Další dávky čekají při chybě. Po restartu lze obnovit čekající dávky i zbývající položky přerušené dávky. Fronta ukáže rozpracovanou položku ke kontrole. Přesun přes dočasnou kopii ověří její obsah před odstraněním zdroje. Přenosy archivů mohou frontu využít v další fázi.
2. **Hotovo pro jednotlivé kolize.** U každé kolize lze přeskočit položku, ponechat obě nebo nahradit běžný soubor. Nahrazení zveřejní kompletní kopii atomickou výměnou. Pro celou dávku zůstávají volby přeskočit a ponechat obě. Slučování složek s přehledem změn je další samostatná funkce.
3. **Základ hotový:** zobrazené složky sledují FSEvents, dávky změn se slučují a výběr se zachovává podle URL. Sledování se přepíná s taby/panely, odpojené či odstraněné cesty se automaticky zkoušejí znovu, síťové svazky mají navíc záložní obnovu po osmi sekundách. Při nepodporovaném sledování se použije stejná záložní obnova. Opětovné načtení nezačne souběžně s předchozím čtením. Zbývá ověřit fyzické odpojení zařízení, konkrétní síťové filesystémy a dlouhé blokování systémových volání; automatické přepojení na přejmenovanou cestu zatím není podporované.
4. **Částečně hotovo:** přetažení celého výběru ze seznamu do druhého panelu/Finderu a příjem hotových souborových URL z Finderu do seznamu i ikon. Přetažení kopíruje do otevřené složky, používá stávající přenos s průběhem/zastavením a rozhodováním při jednotlivých kolizích. Pro přesun je F6. Kopírování/vložení souborů přes systémovou schránku rovněž funguje s Finderem. Nativní příjem a kopírování ověřují integrační testy, dokončení celého gesta myší v UI/Finderu zatím nebylo potvrzeno (viz VALIDATION.md). Zbývá odchozí přetahování z ikon, cílení na podsložku, spring-loaded navigace a file promises.
5. **Hotovo:** oblíbená místa, připnuté taby chráněné před zavřením, obnova pohledu a řazení pro každý tab. Oblíbené jsou dostupné v liště i nabídce míst a mají editor přidání/odebrání/pořadí. Navíc Cmd+L, Ctrl+Tab / Ctrl+Shift+Tab a otevření složky v novém tabu či druhém panelu. Přejmenování uživatelských názvů záložek nebo zamknutí cesty tabu zůstává na další rozšíření.
6. Klávesové přepínání panelů, výběr a přístupné popisy jsou součástí aktuálního ovládání. Editor zkratek a průchod s VoiceOverem zůstávají dalšími kroky.
7. **Částečně hotovo:** výpočet logických velikostí vybraných položek nebo aktuální složky na požádání (View → Calculate size…, Cmd+Shift+I, kontextové nabídky seznamu i ikon). Přehled nabízí počty souborů/složek/odkazů, zastavení, nový výpočet, kopírování výsledku a označení neúplného součtu při chybách. Skryté soubory a balíčky se počítají, symbolické odkazy se neprocházejí, vnořené svazky se vynechávají. Zbývá integrace naměřených velikostí do sloupců s bezpečnou invalidací keše, kešování ikon/metadat a virtualizace pro statisíce položek.
8. **Hotovo:** vlastní ikona aplikace. Podepsaná a notarizovaná aplikace, DMG, automatické aktualizace a testování na podporovaných verzích macOS zůstávají v plánu.

Přesun mezi svazky, plný disk a odpojení během kopírování byly ověřeny na dočasném diskovém obrazu. Automatické testy pokrývají také oprávnění a obnovu dávky. Výpadek síťového čtení byl ověřen na místním připojení WebDAV. Ověření na fyzickém externím zařízení a dalších síťových filesystémech zůstává otevřené.

Konkrétní neaktivní položky horních nabídek a jejich další plán jsou v [MENU_PLAN.md](MENU_PLAN.md).

## Fáze 3 — pokročilé nástroje

- **Hotovo v základní podobě:** kontrolní součty SHA-256/SHA-512 vybraných souborů, streamování, průběh, zastavení, porovnání jednoho souboru s vloženým součtem a export úplných výsledků pro `shasum`, načtení a hromadné ověření manifestu. U kopírování přes F5 lze zapnout ověření obsahu a struktury před zveřejněním cíle.
- **Hotovo v základní podobě:** Mark → Compare folders porovná údaje nebo bajty běžných souborů a umožní vybrat viditelné rozdíly v panelech. Volitelně projde páry podsložek a ukáže relativní cesty. Náhled vybrané dvojice textových souborů v UTF-8 ukáže změny po řádcích.
- Jednosměrná a obousměrná synchronizace s náhledem a explicitním řešením konfliktů.
- **Hotovo:** hromadné přejmenování s maskami, čítačem, regulárními výrazy, náhledem a kontrolou kolizí. Při chybě během dávky se aplikace pokusí vrátit přesunuté položky na původní názvy.
- **Hotovo:** plochý výpis souborů z aktuálního tabu a všech jeho podsložek se sloupcem relativní cesty a sledováním změn.
- **Částečně hotovo:** rekurzivní hledání podle části názvu nebo masky, typu položky, rozsahu velikosti a data změny. Hledání podle obsahu podporuje doslovný text v UTF-8 a ukazuje první odpovídající řádek. Zbývá Spotlight a uložené dotazy.
- **Hotovo:** balení a rozbalení ZIP, 7z a TAR včetně GZIP, BZIP2 a XZ, rozbalení RAR, kontrola cest a dostupného místa. Archivy jako virtuální složky, šifrování a uživatelsky nastavitelný limit rozbaleného objemu jsou další rozšíření.
- Vlastnosti souborů: oprávnění, vlastník, extended attributes, tagy, symbolické odkazy a aliasy.
- **Hotovo:** rozbalovací strom místních a vzdálených složek v tabu a integrovaný terminál v aktuální místní složce. Uživatelské příkazy a více profilů editorů zůstávají v plánu.
- Podrobné logy operací, aplikační undo tam, kde lze spolehlivě zachovat původní data.

## Fáze 4 — vzdálené zdroje a rozšíření

- **Hotovo:** SFTP, FTP a explicitní FTPS s uloženými profily, hesly v Klíčence, výpisem v panelech, přesuny, kopírováním, mazáním a úpravami přes pracovní kopii. WebDAV a vlastní správce SMB připojení zůstávají plánované. Připojené SMB svazky lze procházet jako lokální složky.
- Cloudová úložiště přes poskytovatele souborů; práce s nedostupnými/offline položkami.
- Rozhraní poskytovatelů souborů (lokální, archiv, síť) a teprve poté pluginy.

## Windows: kolik práce navíc

Windows není jen další kompilace tohoto UI. SwiftUI a AppKit se tam nepřenášejí; jiné jsou Koš, náhledy, disky, atributy, oprávnění i spouštění editorů. Část čisté doménové logiky a testovacích scénářů je znovupoužitelná, systémové operace a UI vyžadují druhou implementaci.

Pokud se podpora Windows stane prioritou před další větší investicí, dává smysl společný backend (například Rust) a samostatné systémové adaptéry, případně společné UI přes Tauri/React, Qt nebo Avalonia. Taková změna znamená migraci první verze. Pro nejlepší nativní chování na obou systémech zůstává alternativou samostatné macOS a Windows UI nad společným backendem.

Hrubý plánovací odhad pro zkušeného vývojáře, bez závazku: dotažení současné macOS verze pro každodenní používání několik týdnů; přidání srovnatelného Windows klienta a sjednocení architektury další týdny až měsíce. Největší nejistota je ve frontě operací, konfliktech, síťových zdrojích, distribuci a množství kombinací k testování. Přesnější odhad má smysl po vyzkoušení první verze a určení priorit fáze 2.
