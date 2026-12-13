# Další fáze

## Rozhodnutí pro první verzi

Prioritou je macOS, proto první verze používá SwiftUI, AppKit, Quick Look a systémový Koš. Přináší běžné chování Macu bez závislosti na webovém runtime. Aktuální implementace je určena pro macOS; Windows není součástí tohoto sestavení.

Základní funkce požadované v `prace.md` jsou implementované. Nad rámec zadání přibyly historie složek, filtr, rekurzivní hledání, přejmenování, prázdný soubor, skryté soubory, inverze výběru, obnova tabů a kopírování cest.

## Fáze 2 — pohodlná každodenní práce

1. **Hotovo pro souborové přenosy.** Kopírování, přesuny a vložení mají bajtový průběh, zastavení, pozastavení a samostatného správce fronty. Další dávky čekají při chybě. Po restartu lze obnovit čekající dávky i zbývající položky přerušené dávky. Fronta ukáže rozpracovanou položku ke kontrole. Přesun přes dočasnou kopii ověří její obsah před odstraněním zdroje. Přenosy archivů mohou frontu využít v další fázi.
2. **Hotovo pro jednotlivé kolize.** U každé kolize lze přeskočit položku, ponechat obě nebo nahradit běžný soubor. Nahrazení zveřejní kompletní kopii atomickou výměnou. Pro celou dávku zůstávají volby přeskočit a ponechat obě. Mark → Merge folders… připraví náhled sloučení místních panelů a zařadí kopie do fronty. Společné složky se procházejí po větvích. Jednotlivé kolize řeší stejný dialog jako F5.
3. **Základ hotový:** zobrazené složky sledují FSEvents, dávky změn se slučují a výběr se zachovává podle URL. Sledování se přepíná s taby/panely, odpojené či odstraněné cesty se automaticky zkoušejí znovu, síťové svazky mají navíc záložní obnovu po osmi sekundách. Při nepodporovaném sledování se použije stejná záložní obnova. Opětovné načtení nezačne souběžně s předchozím čtením. Zbývá ověřit fyzické odpojení zařízení, konkrétní síťové filesystémy a dlouhé blokování systémových volání; automatické přepojení na přejmenovanou cestu zatím není podporované.
4. **Hotovo pro přetažení souborových URL.** Přetahování v seznamu podporuje celý výběr. Z ikon lze přetahovat jednotlivé položky. V obou pohledech lze pustit soubor přímo na cílovou podsložku. Při puštění na volnou plochu je cílem otevřená složka. Otevírání složek při podržení a soubory poskytované až po puštění zůstávají v plánu.
5. **Hotovo:** oblíbená místa, připnuté taby chráněné před zavřením, obnova pohledu a řazení pro každý tab. Oblíbené jsou dostupné v liště i nabídce míst a mají editor přidání/odebrání/pořadí. Navíc Cmd+L, Ctrl+Tab / Ctrl+Shift+Tab a otevření složky v novém tabu či druhém panelu. Přejmenování uživatelských názvů záložek nebo zamknutí cesty tabu zůstává na další rozšíření.
6. **Hotovo pro souborové akce.** Editor příkazové lišty mění výběr a pořadí tlačítek a umožňuje přiřadit F1–F12. Klávesové přepínání panelů, výběr a přístupné popisy fungují také ve výchozím nastavení.
7. **Částečně hotovo:** výpočet logických velikostí vybraných položek nebo aktuální složky na požádání (View → Calculate size…, Cmd+Shift+I, kontextové nabídky seznamu i ikon). Přehled nabízí počty souborů/složek/odkazů, zastavení, nový výpočet, kopírování výsledku a označení neúplného součtu při chybách. Skryté soubory a balíčky se počítají, symbolické odkazy se neprocházejí, vnořené svazky se vynechávají. Volitelný sloupec počítá velikosti viditelných místních složek na pozadí a při změnách potomků obnoví výsledky. Seznam recykluje buňky a ikony ukládá do omezené keše. Měření na statisících položek zůstává otevřené.
8. **Hotovo:** vlastní ikona aplikace. Distribuční skript připravuje DMG, podporuje podpis Developer ID, notarizaci a volitelný Sparkle. Veřejné vydání, publikování aktualizací a ověření na dalších podporovaných verzích macOS zůstávají otevřené.

Přesun mezi svazky, plný disk a odpojení během kopírování byly ověřeny na dočasném diskovém obrazu. Automatické testy pokrývají také oprávnění a obnovu dávky. Výpadek síťového čtení byl ověřen na místním připojení WebDAV. Ověření na fyzickém externím zařízení a dalších síťových filesystémech zůstává otevřené.

Členění nabídek včetně samostatných oken a příloh e-mailu popisuje [MENU_PLAN.md](MENU_PLAN.md).

## Fáze 3 — pokročilé nástroje

- **Hotovo v základní podobě:** kontrolní součty SHA-256/SHA-512 vybraných souborů, streamování, průběh, zastavení, porovnání jednoho souboru s vloženým součtem a export úplných výsledků pro `shasum`, načtení a hromadné ověření manifestu. U kopírování přes F5 lze zapnout ověření obsahu a struktury před zveřejněním cíle.
- **Hotovo v základní podobě:** Mark → Compare folders porovná údaje nebo bajty běžných souborů a umožní vybrat viditelné rozdíly v panelech. Volitelně projde páry podsložek a ukáže relativní cesty. Náhled vybrané dvojice textových souborů v UTF-8 ukáže změny po řádcích.
- **Hotovo pro místní panely:** jednosměrná i obousměrná synchronizace s náhledem obsahu, výběrem verze u rozdílných souborů a kontrolou změn od náhledu. Přidává kopie chybějících položek a nahrazuje výslovně vybrané běžné soubory.
- **Hotovo:** hromadné přejmenování s maskami, čítačem, regulárními výrazy, náhledem a kontrolou kolizí. Při chybě během dávky se aplikace pokusí vrátit přesunuté položky na původní názvy.
- **Hotovo:** plochý výpis souborů z aktuálního tabu a všech jeho podsložek se sloupcem relativní cesty a sledováním změn.
- **Částečně hotovo:** rekurzivní hledání podle části názvu nebo masky, typu položky, rozsahu velikosti a data změny. Hledání podle obsahu podporuje doslovný text v UTF-8 a ukazuje první odpovídající řádek. Dotazy lze uložit. Spotlight umožňuje hledat podle části názvu a kombinovat druh položky, velikost a datum.
- **Hotovo:** balení a rozbalení ZIP, 7z a TAR včetně GZIP, BZIP2 a XZ, rozbalení RAR, kontrola cest a dostupného místa. Procházení virtuálních složek a rozbalení jednotlivých souborů funguje v samostatném prohlížeči. ZIP podporuje tvorbu s AES-256 a rozbalení s heslem. Limit rozbaleného objemu je nastavitelný.
- **Hotovo v základní podobě:** vlastnosti zobrazují POSIX oprávnění, vlastníka, skupinu, data, názvy rozšířených atributů, tagy, symbolické odkazy a aliasy. Dávkově lze měnit POSIX práva a tři druhy data. Úprava ACL, tagů a rozšířených atributů je další rozšíření.
- **Hotovo:** dělení souborů a spojení z manifestu s ověřením SHA-256 a úklidem nedokončeného výsledku.
- **Hotovo:** rozbalovací strom místních a vzdálených složek v tabu a integrovaný terminál v aktuální místní složce. Uložené příkazy lze spouštět ve zvolené složce s argumenty a zachytit jejich výstup. Editor má uložené profily a zvolenou výchozí aplikaci.
- **Hotovo v základní podobě:** historie až 100 zaznamenaných operací přetrvává po restartu. Vrácení posledního místního přejmenování kontroluje identitu položky a volné jméno. Vrácení dalších typů operací zůstává otevřené.

## Fáze 4 — vzdálené zdroje a rozšíření

- **Hotovo:** SFTP, FTP, explicitní FTPS a WebDAV (HTTPS nebo HTTP) s profily, hesly v Klíčence, výpisem v panelech, přesuny, kopírováním, mazáním a úpravami přes pracovní kopii.
- **Hotovo:** připojení a vysunutí SMB přes macOS a vyhledávání služeb SMB, SFTP, FTP a WebDAV přes Bonjour.
- **Hotovo v základní podobě:** sdílené úložiště autorizovaného Androidu přes ADB. MTP je možné rozšíření.
- **Hotovo v základní podobě:** rychlý přístup k iCloud Drive a poskytovatelům macOS, označení souborů pouze online a požadavek na stažení. Udržování trvale dostupné kopie závisí na poskytovateli.
- **Hotovo v základní podobě:** společné rozhraní výpisu pro místní, archivní a vzdálené zdroje. Externí poskytovatelé verze 1 umožňují výpis a stahování. Formát je v [README](../README.md#externí-poskytovatelé).

## Windows: kolik práce navíc

Windows není jen další kompilace tohoto UI. SwiftUI a AppKit se tam nepřenášejí; jiné jsou Koš, náhledy, disky, atributy, oprávnění i spouštění editorů. Část čisté doménové logiky a testovacích scénářů je znovupoužitelná, systémové operace a UI vyžadují druhou implementaci.

Pokud se podpora Windows stane prioritou před další větší investicí, dává smysl společný backend (například Rust) a samostatné systémové adaptéry, případně společné UI přes Tauri/React, Qt nebo Avalonia. Taková změna znamená migraci první verze. Pro nejlepší nativní chování na obou systémech zůstává alternativou samostatné macOS a Windows UI nad společným backendem.

Hrubý plánovací odhad pro zkušeného vývojáře, bez závazku: dotažení současné macOS verze pro každodenní používání několik týdnů; přidání srovnatelného Windows klienta a sjednocení architektury další týdny až měsíce. Největší nejistota je ve frontě operací, konfliktech, síťových zdrojích, distribuci a množství kombinací k testování. Přesnější odhad má smysl po vyzkoušení první verze a určení priorit fáze 2.
