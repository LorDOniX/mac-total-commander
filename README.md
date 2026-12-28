# Mac Commander

První funkční verze dvoupanelového správce souborů pro macOS, vycházející ze zadání v `prace.md`. Nativní SwiftUI a AppKit s terminálovým emulátorem SwiftTerm. Vyžaduje macOS 14 nebo novější. Výchozí jazyk je čeština.

## Sestavení a spuštění

Je potřeba Xcode s macOS SDK a Swift 6 nebo novější. V kořeni projektu:

```sh
./scripts/build-app.sh
open "dist/Mac Commander.app"
```

Výsledná aplikace je lokálně podepsaná (ad hoc), určená pro vlastní použití. Pro veřejnou distribuci bude potřeba Developer ID a notarizace. Balíček lze také otevřít v Xcode přes `Package.swift`. Pro rychlé vývojové spuštění slouží `swift run MacCommander`.

Lokální instalační obraz vytvoří `./scripts/package-dmg.sh --disable-sandbox`. Výsledek v `dist` obsahuje aplikaci a odkaz na Aplikace. Název obrazu uvádí verzi, architekturu a druh podpisu. **File → New window** otevře samostatné panely a frontu. **File → Send by email…** vytvoří koncept s vybranými místními soubory.

Pro veřejnou distribuci spusťte stejný skript s proměnnými `DEVELOPER_ID` (identita Developer ID Application) a `NOTARY_PROFILE` (název profilu pro notarytool). Skript pošle sestavenou aplikaci a následně DMG k notarizaci u Apple, připojí potvrzení a ověří obraz. Hostování zajišťuje vydavatel.

Pro automatické kontroly aktualizací lze do distribuční varianty přidat Sparkle 2. Nastavte `SPARKLE_FRAMEWORK` na absolutní cestu k distribučnímu Sparkle.framework, `UPDATE_FEED_URL` na HTTPS adresu vlastního appcastu a `UPDATE_PUBLIC_KEY` na veřejný klíč EdDSA. Pro každou aktualizaci zvyšte CFBundleVersion, připravte podepsaný appcast nástrojem `generate_appcast` a zveřejněte ho spolu s balíčkem na svém serveru. [Dokumentace Sparkle](https://sparkle-project.org/documentation/)


Testy:

```sh
./scripts/test.sh
```

Skripty ukládají build a cache do `.build`. Pokud Xcode nemá volitelný kompilátor Metal pro SwiftTerm, skripty automaticky použijí nativní backend SwiftPM. Při omezení vnořeného sandboxu lze přidat `--disable-sandbox`. Pokud prostředí blokuje `dsymutil` výchozího Xcode buildu, použijte `./scripts/build-app.sh --build-system native --disable-sandbox`.

## Co funguje

- Dva nezávislé panely, nastavitelná šířka, taby v každém panelu. Obnova cest, aktivního panelu/tabů, řazení, pohledu a připnutí po restartu. Nový tab převezme řazení a pohled současného tabu.
- Připnuté taby chráněné před zavřením (nabídka Window nebo pravé tlačítko na tabu). Připnutí neblokuje procházení složek. Zavření ostatních tabů zachová všechny připnuté taby.
- Oblíbené složky přes hvězdu v horní liště, nabídku Oblíbené nebo nabídku míst v panelu. Cmd+D přidá/odebere současnou složku; uložené složky zůstávají po restartu a lze je jednotlivě odstranit. Nedostupná oblíbená složka se ohlásí chybou bez změny současné cesty.
- Upravitelná cesta (absolutní, relativní i `~`), historie zpět/vpřed, nadřazená složka, domů a nabídka disků a běžných míst.
- Kompaktní rozvržení ve stylu klasického Commanderu: společná horní lišta, řádek míst a cest, taby pod cestou při více otevřených tabech, plochá spodní tlačítka. Světlé rozhraní s bílými seznamy, malými zlatými ikonami složek a souvislým modrým výběrem.
- Seznam s řazením přes záhlaví a sloupcem práv vlastníka (`drwx`, `-rw-` atd.), ikonový pohled s miniaturami podporovaných obrázků a videí, filtr aktuální složky přes Cmd+F a přepínání skrytých souborů. Položka `..` na začátku seznamu i ikonového pohledu otevře nadřazenou složku. Složky jsou při řazení vždy první a drží pořadí podle názvu.
- Přirozené řazení názvů, řazení podle typu, velikosti, data, práv, vlastníka a skupiny. Sloupce Vlastník a Skupina se zapínají přes View → Show/Hide columns. Formát velikosti a data lze nastavit.
- Tlačítko **Soubory včetně podsložek** v horní liště přepne aktivní tab na plochý výpis souborů z aktuální složky a všech jejích potomků. Sloupec Složka ukazuje relativní cestu. Opětovné stisknutí vrátí běžný pohled. Výpis se načítá na pozadí a respektuje nastavení skrytých souborů.
- Kurzor je oddělený od označených souborů jako v Total Commanderu. Pohyb kurzoru označení neruší. Příkazy pracují s označenými položkami, bez označení s položkou pod kurzorem. Náhled, přejmenování a Enter používají vždy kurzor. Klik posune kurzor a zruší označení, Cmd+klik přepne označení, Shift+klik označí rozsah. Po návratu do nadřazené složky stojí kurzor na složce, ze které přicházíte. Patička každého panelu ukazuje označenou a celkovou velikost, soubory a složky. Mezerník na místní složce spočítá na pozadí její obsah, velikost se ukáže ve sloupci a započítá do patičky až do odchodu ze složky. Zpracované soubory po operaci ztratí označení, přeskočené a neúspěšné zůstanou označené. Společná stavová lišta ukazuje položku pod kurzorem a volnou/celkovou kapacitu disku. Obsah složek lze spočítat také v samostatném přehledu přes View → Calculate size… (Cmd+Shift+I) nebo kontextovou nabídku.
- Otevření souboru výchozí aplikací, náhled Quick Look, editace externí aplikací (výchozí TextEdit, vlastní editor v Nastavení).
- Kopírování a přesun s předvyplněným cílem z druhého panelu, průběhem po bajtech, průměrnou rychlostí, odhadem času a tlačítkem Zastavit. U každé kolize lze přeskočit položku, ponechat obě s číslovaným názvem nebo potvrdit nahrazení běžného souboru. Dotaz ukazuje velikost a datum změny obou položek a označí novější. Přeskočit vše, Nahradit vše a Nahradit starší platí do konce stejného kopírování nebo přesunu, u slučování i pro podsložky. Nahradit starší vymění jen soubory, které mají v cíli starší datum změny než ve zdroji, ostatní přeskočí. Nahrazené soubory nejdou do Koše. Když nahradit nejde nebo má víc zdrojů stejný název, aplikace se zeptá dál. V dialogu F5/F6 lze pro celou dávku předem zvolit přeskočení, ponechání obou, nahrazení existujících souborů nebo nahrazení jen starších. Volba nahrazení zůstane i u dávek obnovených po spuštění aplikace. Za cílovou složku lze u místních souborů připsat nový název jedné položky nebo masku pro celou dávku: `*.bak` změní příponu, `a*.*` přepíše první znak názvu a `?` ponechá jeden znak. Dávku, ve které by dvě položky dostaly stejný název, aplikace odmítne. Stejný přenos používá vložení souborů ze schránky. Nová složka, nový prázdný soubor, přejmenování, přesun do Koše s potvrzením a trvalé smazání mimo Koš. Složku, ve které je připojený disk, ani samotný disk trvale smazat nejde.
- **Sloučení složek** přes Mark → Merge folders… zobrazí náhled z aktivního panelu do druhého. Společné větve se procházejí, celé nové větve se kopírují a shody názvů řeší fronta. Položky existující jen v cíli zůstávají zachované. Stejně se sloučí i místní složka zkopírovaná přes F5, Cmd+V nebo přetažením a přesunutá přes F6, když v cíli už složka stejného jména je. Děje se to bez náhledu a bez dotazu na složku, u stejnojmenných souborů platí zvolený postup při shodě názvu. Po přesunu zmizí jen prázdné zdrojové složky, přeskočené soubory v nich zůstanou. Po ukončení aplikace uprostřed přesunu je potřeba prázdné složky smazat ručně. Přenosy na servery složky neslučují.
- **Příkazová lišta** přes View → Customize command bar… nabízí výběr a pořadí tlačítek i vlastní přiřazení funkčních kláves F1–F12 k souborovým akcím. Uložení zachová nastavení po restartu.
- **Velikost složky** v View → Show/Hide columns dopočítá logickou velikost viditelných místních složek na pozadí. Při změně potomků se výsledek načte znovu. Symbol ≥ označuje neúplný součet.
- **Hromadné přejmenování** vybraných položek přes File → Batch rename… nebo přes horní lištu. Masky `[N]` (název), `[E]` (přípona), `[P]` (nadřazená složka), `[C]` (čítač) a `[N1-3]` (výřez názvu) se kombinují s doslovným nebo regulárním nahrazováním včetně skupin `$1`. Čítač používá pořadí položek v panelu. Náhled ukáže kolize před potvrzením a při chybě během dávky se aplikace pokusí vrátit původní názvy.
- V dialogu F5 lze zapnout ověření obsahu kopie před dokončením. Kontrola čte zdroj i dočasnou kopii, u složek ověří také strukturu a cíle symbolických odkazů. Při chybě nebo zastavení se nedokončená položka uklidí.
- **Archivy** přes File → Pack files…, Browse archive… a Unpack files…. ZIP, 7z, TAR, TAR.GZ, TAR.BZ2 a TAR.XZ lze vytvořit i rozbalit. RAR lze rozbalit. Volitelné heslo při vytváření ZIPu zapne AES-256. Enter otevře místní archiv jako složku jen pro čtení, F3 zobrazí soubor a F5 rozbalí označené položky do druhého místního panelu. Samostatný prohlížeč zůstává v menu.
- **Přípona v samostatném sloupci** vedle názvu. Složky a názvy jako `.gitignore` zůstávají celé. Po vypnutí ve View → Show/Hide columns → Extension se vrátí celý název.
- **Rychlý náhled** přes View → Quick view nebo Ctrl+Q nahradí neaktivní panel náhledem položky pod kurzorem, u složky její velikostí. Složka skrytého panelu zůstává cílem F5 a F6. Funguje pro místní a stažené soubory, ostatní zobrazí F3. Tab náhled zavře a přepne panel.
- **Příkazový řádek** pod panely spustí příkaz v místním terminálu ve složce aktivního panelu, bez potvrzení. Když v terminálu běží jiný program, příkaz se neodešle. Příkaz `cd` přepne přímo panel, i na serveru a v archivu. Historie zůstává jen v paměti. Řádek lze skrýt v menu View.
- **Strom složek** přes View → Show tree view, ikonu v liště nebo Cmd+J. Zobrazuje se v aktivním tabu a rozbaluje větve na požádání. Kliknutí na složku zobrazí její obsah v panelu. Podporuje místní složky i připojené servery.
- **Místní terminál** přes File → Show Terminal, ikonu v liště nebo Cmd+Option+T. Nová relace začne v aktivní místní složce. Skrytí zachová běžící shell i jeho pracovní složku. Po příkazu `exit` lze spustit novou relaci.
- Kontrolní součty SHA-256 a SHA-512 jednoho nebo více vybraných souborů přes File → Calculate checksum… nebo kontextovou nabídku seznamu i ikon. Výpočet na pozadí s průběhem, zastavením a opakováním; u jednoho souboru porovnání s vloženým součtem. Kopírování a export dokončených výsledků pro systémový `shasum`.
- File → Verify checksum manifest… načte seznam součtů, ukáže cesty k souborům a po spuštění ověření zobrazí shodu, neshodu nebo chybu čtení u každé položky.
- Mark → Compare folders porovná otevřené složky podle přesného názvu. Volba Procházet podsložky projde také odpovídající větve a ukáže relativní cestu. Režim Údaje zohledňuje velikost a čas změny, režim Obsah souborů porovnává bajty a hlásí případné chyby při čtení. U odkazů se porovnává jejich cíl. Výsledek lze použít k výběru viditelných rozdílů a složek, které je obsahují.
- Náhled rozdílů v přehledu porovnání zobrazí přidané a odebrané řádky vybrané dvojice textových souborů. Podporuje UTF-8 s konci LF a CRLF, nejvýše 512 KiB a 2 000 řádků na soubor a 8 KiB na řádek.
- **Synchronizace složek** přes Mark → Synchronize folders… porovná obsah místních panelů v jednom nebo obou směrech. Náhled nabídne doplnění chybějících položek a volbu verze u rozdílných běžných souborů. Soubory změněné od náhledu se odmítnou. Cíle se doplňují kopírováním.
- **Dělení a spojování** přes File → Split… a Combine…. Části a manifest se zapisují společně do nové složky. Spojení vyžaduje manifest `parts.commander.json` a ověří SHA-256 všech částí.
- **Vlastnosti a metadata** přes File → Properties, Change permissions… a Change date…. Lze dávkově měnit POSIX práva a data vytvoření, změny a přístupu. Vlastnosti ukazují také vlastníka, skupinu, Finder tagy, názvy rozšířených atributů a cíl symbolického odkazu.
- **Uživatelské příkazy** přes File → User commands…. Příkaz má cestu k programu a jeden argument na řádek. Celý argument `%selection%` předá vybrané cesty a `%folder%` otevřenou složku. V nastavení lze uložit více editorů a určit výchozí pro F4.
- **Historie operací** přes File → Operation history… zobrazuje posledních 100 zaznamenaných operací. File → File operations → Undo last rename vrátí poslední místní přejmenování z aktuální relace, pokud položka stále odpovídá a původní jméno je volné.
- Rekurzivní hledání podle části názvu nebo masky (výjimky se píší za `|`, například `*.*|*.bak`) s filtry typu položky, velikosti a data změny. Pokročilé filtry fungují i bez názvu. Hledání lze zastavit nebo přejít do složky výsledku. Limit je 2 000 výsledků. Dotazy lze uložit a znovu načíst. Volba Použít Spotlight hledá část názvu v indexovaných místech a respektuje filtry typu, velikosti a data. Skryté soubory lze zahrnout, balíčky aplikací a symbolické odkazy do složek se při hledání neprocházejí.
- Pole Text v souboru hledá doslovnou frázi po řádcích v souborech UTF-8 do 8 MiB. Výsledek ukáže číslo a ukázku prvního odpovídajícího řádku. Volitelně rozlišuje velikost písmen. Přehled uvádí počet souborů vynechaných kvůli formátu nebo velikosti.
- Prohození panelů, sjednocení cesty obou panelů, kopírování cest a ukázání ve Finderu.
- Otevření vybrané složky v novém tabu nebo ve druhém panelu z nabídky Soubory a kontextové nabídky seznamu i ikon.
- Automatická obnova zobrazených složek při vytvoření, úpravě, přejmenování nebo odstranění souborů z Finderu či jiné aplikace. Zachovává výběr podle cest, slučuje dávky změn a odkládá obnovu během souborových operací a modálních dialogů. Obnova po aktivaci aplikace a po dokončení operace; ruční obnova F9 zůstává dostupná.
- Horní nabídky File, View, Mark, Go a Bookmarks podle dodaných předloh. Původní operace zůstávají v File → File operations a taby v Window. Funkční a plánované položky rozlišuje [docs/MENU_PLAN.md](docs/MENU_PLAN.md); plánované položky jsou šedé a bez akce.
- Přetažení jednoho nebo více označených souborů ze seznamu do druhého panelu nebo Finderu. Příjem souborů z Finderu funguje v seznamu i ikonovém pohledu. Přetažení kopíruje do právě otevřené složky panelu, s průběhem, zastavením a řešením kolizí jako vložení ze schránky. Přetažení ze seznamu nikdy neexportuje řádek `..`.
- Označování maskou (`*`, `?`, alternativy přes `;`), podle přípony a mezerníkem, odznačení všeho. Kopírování souborů do systémové schránky a vložení do aktivní složky (také z/do Finderu), kopírování názvů a názvů bez přípony.
- Vlastnosti vybrané položky, výběr aplikace pro otevření, otevření v obou panelech, historie a připojené svazky v Go, editor pořadí a obsahu záložek v Bookmarks.
- Výpočet logické velikosti vybraných položek (bez výběru aktuální složky), přesné bajty, počty souborů/složek/odkazů, zastavení, opakování a kopírování výsledku. Zahrnuje skryté soubory a obsah balíčků. Nepřístupné položky a přerušení označí výsledek jako neúplný.
- Volitelné předřazení složek, zobrazení `..`, jeden/dva panely, sloupce velikosti/data/práv a automatické šířky. Horní, stavovou a spodní příkazovou lištu lze skrýt a znovu zobrazit v menu View.

## Ovládání

| Klávesa | Akce |
| --- | --- |
| F2 | Přejmenování (také spodní tlačítko vedle F3) |
| Option+F6 | Hromadné přejmenování |
| F3 | Náhled první vybrané položky |
| Mezerník | Označit/odznačit položku pod kurzorem, u místní složky spočítat velikost |
| `/` (také Num /) | Vrátit označení z doby před poslední souborovou operací |
| Insert (na klávesnici Apple Help) | Označit/odznačit a posunout kurzor dolů |
| Shift+šipky nahoru/dolů | Označit/odznačit a posunout kurzor |
| Shift+Home / Shift+End | Označit/odznačit po začátek / konec seznamu |
| Home, End, Page Up, Page Down | Posun kurzoru |
| Shift+F6 | Přejmenování přímo v seznamu, označený je název bez přípony; Enter potvrdí, Esc nebo kliknutí jinam zruší. V zobrazení ikon se otevře dialog |
| Option+F5 / Option+F9 | Zabalit / rozbalit archiv |
| Option+F7 | Hledání v podsložkách |
| Ctrl+Page Up / Ctrl+Page Down | Nadřazená složka / otevřít složku nebo archiv |
| Ctrl+Q | Zobrazit/zavřít rychlý náhled v protějším panelu |
| Cmd+E | Přejít do příkazového řádku a zpět, text zůstane |
| Ctrl+Enter / Ctrl+Shift+Enter | Vložit do příkazového řádku název / celou cestu položky pod kurzorem |
| Ctrl+P | Vložit do příkazového řádku cestu panelu |
| Šipky nahoru/dolů a Esc v příkazovém řádku | Historie příkazů / smazat text a vrátit se do panelu |
| F4 | Editace vybraných souborů |
| Shift+F4 | Nový textový soubor otevřený v editoru |
| F5 | Kopírování |
| Shift+F5 | Kopírování s novým názvem ve stejné složce |
| Cmd+šipka doleva / doprava | Otevřít složku nebo archiv pod kurzorem ve druhém panelu, u souboru aktuální složku |
| F6 | Přesun |
| F2 v dialogu F5/F6 | Zařadit dávku a otevřít frontu |
| Cmd+Shift+J | Otevřít správce fronty přenosů |
| F7 | Nová složka; `a/b` vytvoří vnořené složky, `a\|b` více složek |
| F8 | Přesun do Koše |
| Shift+F8 | Trvalé smazání mimo Koš, vždy s dotazem; Enter i Esc dotaz zruší |
| F9 | Obnovení panelů |
| Tab | Přepnutí panelu, mimo textová pole |
| Psaní v seznamu nebo miniaturách | Posunout kurzor na první viditelnou položku podle začátku názvu, bez rozlišení velikosti písmen a diakritiky |
| Esc v panelu | Smazat napsaný text, označení zůstane |
| Enter | Otevření položky pod kurzorem. Archiv se otevře jako složka jen pro čtení, F5 z něj rozbalí vybrané položky a `..` vede zpět |
| Backspace | Při psaní smazat poslední znak, jinak přejít do nadřazené složky |
| Cmd+T / Cmd+W | Nový / zavřít tab (poslední tab zůstane) |
| Ctrl+Tab / Ctrl+Shift+Tab | Další / předchozí tab aktivního panelu |
| Option+F1 / Option+F2 | Vybrat místo nebo disk pro levý / pravý panel |
| Cmd+L | Zaměřit cestu aktivního panelu a označit ji k přepsání |
| Escape v poli cesty | Vrátit původní cestu a zaměřit seznam |
| Cmd+D | Přidat/odebrat současnou složku z oblíbených |
| Cmd+N / Cmd+Shift+N | Nový soubor / složka |
| Cmd+R | Přejmenování |
| Cmd+U | Prohození panelů |
| Cmd+= | Stejná cesta ve druhém panelu |
| Cmd+Shift+F | Hledání v podsložkách |
| Cmd+F | Zobrazení/skrytí filtru aktuální složky |
| Cmd+Option+B | Zobrazení/skrytí plochého výpisu souborů včetně podsložek |
| Cmd+J | Zobrazení/skrytí stromu složek v aktivním tabu |
| Cmd+Option+T | Zobrazení/skrytí místního terminálu |
| Cmd+F3 / F4 / F5 / F6 | Řadit podle názvu / přípony / data / velikosti, opakováním obrátit pořadí |
| Cmd+F8 / Cmd+F9 | Řadit podle vlastníka / skupiny |
| Cmd+I / Cmd+P | Vytvořit / rozbalit archiv |
| Cmd+Shift+R | Obnova |
| Cmd+Shift+. | Skryté soubory |
| Cmd+Shift+C | Kopírování vybraných cest |
| Cmd+Delete | Přesun do Koše |
| Cmd+1 / Cmd+2 / Cmd+3 | Při kolizi přeskočit / ponechat obě / nahradit soubor |
| Cmd+Option+1 / Cmd+Option+3 / Cmd+Option+4 | Při kolizi přeskočit vše / nahradit vše / nahradit starší |
| Cmd+X / Cmd+V | Vyjmout soubory a složky a přesunout je do aktivní složky, jen mezi místními složkami; ve Finderu se vyjmuté soubory zkopírují |
| Cmd+C / Cmd+V | Kopírovat/vložit soubory a složky, do textu se vloží jejich cesty; v textových polích zůstává standardní textové chování |
| Cmd+A / Cmd+Shift+A | Označit vše / odznačit vše |
| Cmd+Option+C / Cmd+Option+Shift+C | Kopírovat názvy / názvy bez přípony |
| Cmd+Enter / Cmd+O / Cmd+Shift+O | Otevřít složku v novém tabu / druhém / obou panelech |
| Option+Enter | Vlastnosti vybrané položky |
| Cmd+Shift+I | Spočítat velikost výběru; bez výběru aktuální složky |
| Cmd+B / Cmd+Shift+B | Přidat záložku / přehled záložek |
| F10 | Zavřít okno (mimo probíhající souborovou operaci) |

Na Macu může být pro F-klávesy potřeba Fn, případně změna nastavení funkčních kláves v systému. V textových polích zůstávají standardní textové klávesy. Dvojklik otevírá položky. Nastavení aplikace otevřete přes ozubené kolo nebo Cmd+čárka.

## Připojení k serveru

Přes **Go → Connect to server…**, ikonu sítě v horní liště nebo Cmd+K otevřete správu serverů. Vyberte SFTP, FTP, explicitní FTPS nebo WebDAV a zadejte adresu, port, přihlašovací údaje a počáteční složku. Volba **Uložit profil a heslo při připojení** uloží profil do nastavení aplikace a heslo do Klíčenky macOS. U SFTP při prvním připojení porovnejte otisk s údaji správce serveru. Po změně klíče vyžaduje aplikace nové ověření.

U WebDAV můžete do pole Server vložit celou adresu koncového bodu, například `https://cloud.example.org/remote.php/dav/files/uzivatel/`. Zvolte odpovídající protokol. Cesta WebDAV určuje kořen zobrazený v panelu. Počáteční složka je cesta uvnitř tohoto kořene. Pro WebDAV používejte HTTPS. FTP a WebDAV přes HTTP přenášejí data bez šifrování. [Specifikace WebDAV](https://www.rfc-editor.org/rfc/rfc4918.html)

Po připojení se soubory zobrazí v aktivním tabu. Druhý panel může zůstat místní nebo otevřít jiný server. F5 kopíruje a F6 přesouvá výběr do složky ve druhém panelu. U vzdálených přenosů lze přeskočit existující cíl nebo ponechat obě položky. Operace běží na pozadí a vzdálené dávky se spouštějí přímo. F2 přejmenuje položku, F7 vytvoří složku a F8 po potvrzení trvale maže ze serveru. Tlačítko **Odpojit server** vrátí původní místní složku.

F4 otevře pracovní kopii v nastaveném editoru. Po uložení v editoru zvolte **Nahrát změny** v přehledu **Úpravy souborů na serveru**. Aplikace ověří, že se vzdálený obsah od stažení nezměnil. Když změnu zjistí, ponechá pracovní kopii a ohlásí konflikt.

## Další zdroje souborů

- **Go → SMB shares…** připojí sdílení podle adresy `smb://server/sdileni`. Přihlášení zajišťuje macOS. Připojený svazek otevřete v panelu a používáte na něm běžné operace. Ze stejného dialogu ho lze vysunout.
- **Go → Bonjour services…** hledá v místní síti SMB, SFTP, FTP a WebDAV. Výběr služby předvyplní adresu připojení. macOS může při prvním hledání požádat o přístup k místní síti. [Oprávnění k místní síti v macOS](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)
- **Go → Android…** používá `adb` z Android SDK Platform Tools. Pokud ho aplikace nenajde, vyberte jej v dialogu. Na telefonu povolte ladění USB a potvrďte připojení tohoto Macu. Aplikace pak otevře sdílené úložiště zařízení v panelu. [Nastavení ADB](https://developer.android.com/tools/adb)
- **Go → Cloud storage…** otevře iCloud Drive nebo složku poskytovatele dostupného přes macOS. Ikona cloudu označuje soubor bez místních dat. **File → Download cloud files…** požádá macOS nebo poskytovatele o stažení vybraných souborů. Dokončení a dostupnost bez sítě závisejí na poskytovateli. [Soubory bez místních dat v macOS](https://developer.apple.com/documentation/technotes/tn3150-getting-ready-for-data-less-files?language=objc)

### Externí poskytovatelé

**Go → Connect external provider…** otevře zdroj jen pro čtení. Vyberte vlastní důvěryhodný spustitelný soubor. Aplikace jej spouští s oprávněními přihlášeného uživatele. Rozhraní verze 1 má dva příkazy. První cesta zdroje je `/`.

- `executable list /cesta` zapíše na standardní výstup UTF-8 JSON, například `{"version":1,"entries":[{"name":"example.txt","directory":false,"bytes":13,"modified":1234567890}]}`. Každý název je jedna jedinečná část cesty. Soubory vyžadují nezápornou velikost v bajtech. Čas poslední změny je volitelný, v sekundách od Unixové epochy.
- `executable download /cesta/k/souboru /absolutni/docasny/cil` zapíše přesné bajty do předané dočasné cesty. Oba příkazy vracejí kód 0 při úspěchu. Text chyby lze zapsat na standardní chybový výstup.

## Omezení a další fáze

Přenosy běží na pozadí po jedné dávce. File → Transfer queue → Open transfer manager otevře samostatné okno. Z dialogu F5 nebo F6 přidá F2 dávku a otevře stejný přehled. Čekající dávky lze přeuspořádat nebo odebrat. Aktivní přenos lze pozastavit a obnovit, případně celý zastavit. Pozastavení dalších dávek dovolí aktivnímu přenosu doběhnout. Při chybě se už čekající dávky pozastaví do kontroly výsledku, nové kopírování se spustí normálně. Čekající dávky se po restartu obnoví pozastavené. Po pádu aplikace nabídne fronta také obnovení zbývajících položek přerušené dávky. U právě zpracovávané položky ukáže zdroj, cíl a cestu k případné dočasné kopii. Po kontrole ji můžete také zařadit s dotazem u kolize. Historie posledních 20 výsledků je dostupná do skrytí nebo ukončení aplikace.

Kopie vzniká v soukromé dočasné složce v cíli a zveřejní se atomicky. Potvrzené nahrazení vymění běžný soubor až po dokončení nové kopie. Pokud se cíl při zpracování změní, aplikace nabídne nové rozhodnutí nebo ponechá původní položku v dočasné složce a oznámí její cestu. Přesun na stejném svazku bez nahrazení používá rychlé přejmenování. Ostatní přesuny odstraní zdroj až po dokončení, ověření a zveřejnění kopie. Při zastavení aplikace uklidí nedokončenou kopii, případnou chybu úklidu oznámí s cestou. Běžné ukončení počká na zastavení aktivního přenosu.

Objem a zbývající čas jsou odhady podle logických bajtů souborů. Zdroj během kopírování neměňte. Pauza a zastavení se projeví při nejbližší kontrole v přenosu. Blokující systémové volání na nedostupném disku může zastavení zdržet. Aplikační vrácení je dostupné pro poslední místní přejmenování. Přesun do Koše lze obnovit ve Finderu. Balení a rozbalení archivů mají indikátor práce. U velkých složek může první načtení metadat a řazení trvat déle. Změny výběru používají už seřazený seznam.

Přetažení kopíruje na zvýrazněný cíl. Puštěním na složku v seznamu nebo v ikonách se zkopíruje obsah přímo do ní. Volná plocha míří do otevřené složky. Seznam dovoluje přetáhnout celý výběr, ikonový pohled jednotlivou ikonu. Pro přesun použijte příkaz Přesunout. Přetažení do stejné složky nebo do potomka přetahované položky se odmítne.

Sledování změn používá systémové FSEvents pro zobrazené složky. Neaktivní tab se načte při přepnutí. Nedostupné složky, síťové svazky a případ nedostupné systémové služby mají záložní opakované načtení po osmi sekundách; zablokované systémové čtení může reakci prodloužit. Přejmenovaná nebo odpojená složka zůstává na původní cestě s chybou a obnoví se, pokud se stejná cesta znovu zpřístupní. Automatické přepojení na jiný název složky ani vlastní obnova síťového připojení zatím nejsou součástí aplikace.

Výpočet velikosti vrací součet logických délek běžných souborů v okamžiku procházení, nikoli rezervované místo na disku nebo neměnný snapshot. Pevné odkazy se počítají za každý název, symbolické odkazy se neprocházejí, vnořené připojené svazky se vynechávají. Volitelný sloupec uchovává omezený počet výsledků v paměti do další obnovy výpisu. Samostatný výpočet načte stav znovu. Chyby mají celkový počet a výpis prvních 20 cest. Zavření přehledu zruší probíhající výpočet; zablokované systémové čtení může zastavení oddálit.

Kontrolní součty se počítají po blocích po 1 MiB systémovým CryptoKit, bez načtení celého souboru do paměti. Složky, symbolické odkazy a speciální soubory se odmítají. Změna velikosti, času změny nebo identity souboru při čtení vede k chybě; soubory se nezamykají a nejde o neměnný snapshot. Při zastavení zůstávají hotové součty v přehledu, kopírování a export vyžadují celou dávku bez chyb. Zavření přehledu požádá o zastavení; zablokované systémové čtení může reakci oddálit. Export `SHA256SUMS`/`SHA512SUMS` používá absolutní cesty a escapování názvů kompatibilní se `shasum -a 256 -c SHA256SUMS` nebo `shasum -a 512 -c SHA512SUMS`. Vytvoří nový soubor, existující cíl nepřepíše. Ověření manifestu přijímá text UTF-8 s řádky LF, jeden algoritmus SHA-256 nebo SHA-512 a klasický formát názvů ze systémového `shasum`. Relativní cesty se vyhodnotí vůči složce manifestu, absolutní cesty se použijí přímo. Limit je 8 MiB a 25 000 položek.

Rozbalení kontroluje cesty, odmítá odkazy a zvláštní soubory a průběžně kontroluje dostupné místo. Výsledek se objeví v cílové složce po dokončení celé operace. Maximální rozbalený objem v GiB lze nastavit v předvolbách. Hodnota 0 používá dostupné místo. Aplikace běží s oprávněními přihlášeného uživatele a chráněné složky podléhají systémovým oprávněním macOS.

Podrobný další plán a vyhodnocení Windows jsou v [docs/ROADMAP.md](docs/ROADMAP.md). Výchozí zadání v `prace.md` zůstalo zachováno.

## Struktura

- `Sources/CommanderCore`: souborové operace, načítání, řazení, formátování a hledání.
- `Sources/MacCommander`: SwiftUI UI, AppKit integrace, nastavení a session.
- `Tests/CommanderCoreTests`: izolované testy skutečných operací v dočasných složkách.
- `scripts`: sestavení `.app` a testy.

Technické podklady: [Swift Package Manager](https://docs.swift.org/main/documentation/packagemanagerdocs/) a [Apple NSWorkspace](https://developer.apple.com/documentation/appkit/nsworkspace).
