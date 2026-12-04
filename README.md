# Mac Commander

První funkční verze dvoupanelového správce souborů pro macOS, vycházející ze zadání v `prace.md`. Nativní SwiftUI a AppKit, bez externích balíčků. Vyžaduje macOS 14 nebo novější. Výchozí jazyk je čeština.

## Sestavení a spuštění

Je potřeba Xcode s macOS SDK a Swift 6 nebo novější. V kořeni projektu:

```sh
./scripts/build-app.sh
open "dist/Mac Commander.app"
```

Výsledná aplikace je lokálně podepsaná (ad hoc), určená pro vlastní použití. Pro veřejnou distribuci bude potřeba Developer ID a notarizace. Balíček lze také otevřít v Xcode přes `Package.swift`. Pro rychlé vývojové spuštění slouží `swift run MacCommander`.

Testy:

```sh
./scripts/test.sh
```

Skripty ukládají build a cache do `.build`. Pokud prostředí Codexu blokuje vnořený sandbox SwiftPM, lze testy spustit jako `./scripts/test.sh --disable-sandbox`. Pokud omezené prostředí blokuje také `dsymutil` výchozího Xcode buildu, lokální balíček lze sestavit přes `./scripts/build-app.sh --build-system native --disable-sandbox`. Tento záložní backend je v nových Swift toolchainech označený jako zastaralý; běžné sestavení používá výchozí backend.

## Co funguje

- Dva nezávislé panely, nastavitelná šířka, taby v každém panelu. Obnova cest, aktivního panelu/tabů, řazení, pohledu a připnutí po restartu. Nový tab převezme řazení a pohled současného tabu.
- Připnuté taby chráněné před zavřením (nabídka Window nebo pravé tlačítko na tabu). Připnutí neblokuje procházení složek. Zavření ostatních tabů zachová všechny připnuté taby.
- Oblíbené složky přes hvězdu v horní liště, nabídku Oblíbené nebo nabídku míst v panelu. Cmd+D přidá/odebere současnou složku; uložené složky zůstávají po restartu a lze je jednotlivě odstranit. Nedostupná oblíbená složka se ohlásí chybou bez změny současné cesty.
- Upravitelná cesta (absolutní, relativní i `~`), historie zpět/vpřed, nadřazená složka, domů a nabídka disků a běžných míst.
- Kompaktní rozvržení ve stylu klasického Commanderu: společná horní lišta, řádek míst a cest, taby pod cestou při více otevřených tabech, plochá spodní tlačítka. Světlé rozhraní s bílými seznamy, malými zlatými ikonami složek a souvislým modrým výběrem.
- Seznam s řazením přes záhlaví, řádkem `..` pro nadřazenou složku a sloupcem práv vlastníka (`drwx`, `-rw-` atd.), ikonový pohled, filtr aktuální složky přes Cmd+F a přepínání skrytých souborů. Složky jsou při řazení vždy první.
- Přirozené řazení názvů, řazení podle typu, velikosti a data. Formát velikosti a data lze nastavit.
- Výběr více souborů přes Cmd/Shift, vybrat vše a invertovat výběr v kontextové nabídce. Společná stavová lišta ukazuje výběr v aktivním panelu, součet velikostí souborů a volnou/celkovou kapacitu disku. Obsah složek lze spočítat na požádání v samostatném přehledu přes View → Calculate size… (Cmd+Shift+I) nebo kontextovou nabídku.
- Otevření souboru výchozí aplikací, náhled Quick Look, editace externí aplikací (výchozí TextEdit, vlastní editor v Nastavení).
- Kopírování a přesun s předvyplněným cílem z druhého panelu, průběhem po bajtech, průměrnou rychlostí, odhadem času a tlačítkem Zastavit. Při shodě názvu lze pro celou dávku přeskočit existující nebo ponechat obě položky s číslovaným názvem. Stejný přenos používá vložení souborů ze schránky. Nová složka, nový prázdný soubor, přejmenování a přesun do Koše s potvrzením.
- ZIP vybraných položek do druhého panelu, rozbalení ZIPu do nové složky v druhém panelu. Před rozbalením se kontrolují cesty a odmítají symbolické odkazy. Používají se systémové nástroje `zip`, `zipinfo` a `ditto`, bez shellové interpretace názvů.
- Kontrolní součty SHA-256 a SHA-512 jednoho nebo více vybraných souborů přes File → Calculate checksum… nebo kontextovou nabídku seznamu i ikon. Výpočet na pozadí s průběhem, zastavením a opakováním; u jednoho souboru porovnání s vloženým součtem. Kopírování a export dokončených výsledků pro systémový `shasum`.
- File → Verify checksum manifest… načte seznam součtů, ukáže cesty k souborům a po spuštění ověření zobrazí shodu, neshodu nebo chybu čtení u každé položky.
- Mark → Compare folders porovná přímé položky otevřených složek podle přesného názvu. Režim Údaje zohledňuje velikost a čas změny, režim Obsah souborů porovnává bajty a hlásí případné chyby při čtení. U odkazů se porovnává jejich cíl. Výsledek lze použít k výběru viditelných rozdílů v obou panelech. Podsložky jsou v přehledu uvedené jako samostatné položky.
- Rekurzivní hledání podle části názvu, zastavení hledání, přechod do nalezené složky. Limit 2 000 výsledků, skryté soubory volitelně; balíčky aplikací a symbolické odkazy do složek se rekurzivně neprocházejí. Nepřístupné položky se hlásí počtem.
- Prohození panelů, sjednocení cesty obou panelů, kopírování cest a ukázání ve Finderu.
- Otevření vybrané složky v novém tabu nebo ve druhém panelu z nabídky Soubory a kontextové nabídky seznamu i ikon.
- Automatická obnova zobrazených složek při vytvoření, úpravě, přejmenování nebo odstranění souborů z Finderu či jiné aplikace. Zachovává výběr podle cest, slučuje dávky změn a odkládá obnovu během souborových operací a modálních dialogů. Obnova po aktivaci aplikace a po dokončení operace; ruční obnova F9 zůstává dostupná.
- Horní nabídky File, Mark, View, Go a Bookmarks podle dodaných předloh. Původní operace zůstávají v File → File operations a taby v Window. Funkční a plánované položky rozlišuje [docs/MENU_PLAN.md](docs/MENU_PLAN.md); plánované položky jsou šedé a bez akce.
- Přetažení jednoho nebo více označených souborů ze seznamu do druhého panelu nebo Finderu. Příjem souborů z Finderu funguje v seznamu i ikonovém pohledu. Přetažení kopíruje do právě otevřené složky panelu, s průběhem, zastavením a řešením kolizí jako vložení ze schránky. Přetažení ze seznamu nikdy neexportuje řádek `..`.
- Označování maskou (`*`, `?`, alternativy přes `;`), podle přípony a mezerníkem, odznačení všeho. Kopírování souborů do systémové schránky a vložení do aktivní složky (také z/do Finderu), kopírování názvů a názvů bez přípony.
- Vlastnosti vybrané položky, výběr aplikace pro otevření, otevření v obou panelech, historie a připojené svazky v Go, editor pořadí a obsahu záložek v Bookmarks.
- Výpočet logické velikosti vybraných položek (bez výběru aktuální složky), přesné bajty, počty souborů/složek/odkazů, zastavení, opakování a kopírování výsledku. Zahrnuje skryté soubory a obsah balíčků. Nepřístupné položky a přerušení označí výsledek jako neúplný.
- Volitelné předřazení složek, zobrazení `..`, jeden/dva panely, sloupce velikosti/data/práv a automatické šířky. Horní, stavovou a spodní příkazovou lištu lze skrýt a znovu zobrazit v menu View.

## Ovládání

| Klávesa | Akce |
| --- | --- |
| F2 | Přejmenování (také spodní tlačítko vedle F3) |
| F3 | Náhled první vybrané položky |
| Mezerník | Označit/odznačit aktuální položku |
| F4 | Editace vybraných souborů |
| F5 | Kopírování |
| F6 | Přesun |
| F7 | Nová složka |
| F8 | Přesun do Koše |
| F9 | Obnovení panelů |
| Tab | Přepnutí panelu, mimo textová pole |
| Enter | Otevření vybrané položky |
| Backspace | Nadřazená složka |
| Cmd+T / Cmd+W | Nový / zavřít tab (poslední tab zůstane) |
| Ctrl+Tab / Ctrl+Shift+Tab | Další / předchozí tab aktivního panelu |
| Cmd+L | Zaměřit cestu aktivního panelu a označit ji k přepsání |
| Escape v poli cesty | Vrátit původní cestu a zaměřit seznam |
| Cmd+D | Přidat/odebrat současnou složku z oblíbených |
| Cmd+N / Cmd+Shift+N | Nový soubor / složka |
| Cmd+R | Přejmenování |
| Cmd+U | Prohození panelů |
| Cmd+= | Stejná cesta ve druhém panelu |
| Cmd+Shift+F | Hledání v podsložkách |
| Cmd+F | Zobrazení/skrytí filtru aktuální složky |
| Cmd+Shift+R | Obnova |
| Cmd+Shift+. | Skryté soubory |
| Cmd+Shift+C | Kopírování vybraných cest |
| Cmd+Delete | Přesun do Koše |
| Cmd+C / Cmd+V | Kopírovat/vložit soubory; v textových polích zůstává standardní textové chování |
| Cmd+A / Cmd+Shift+A | Označit vše / odznačit vše |
| Cmd+Option+C / Cmd+Option+Shift+C | Kopírovat názvy / názvy bez přípony |
| Cmd+Enter / Cmd+O / Cmd+Shift+O | Otevřít složku v novém tabu / druhém / obou panelech |
| Option+Enter | Vlastnosti vybrané položky |
| Cmd+Shift+I | Spočítat velikost výběru; bez výběru aktuální složky |
| Cmd+B / Cmd+Shift+B | Přidat záložku / přehled záložek |
| F10 | Zavřít okno (mimo probíhající souborovou operaci) |

Na Macu může být pro F-klávesy potřeba Fn, případně změna nastavení funkčních kláves v systému. V textových polích zůstávají standardní textové klávesy. Dvojklik otevírá položky. Nastavení aplikace otevřete přes ozubené kolo nebo Cmd+čárka.

## Omezení a další fáze

Přenosy běží na pozadí po jedné dávce. Během kopírování nebo přesunu lze přes F5/F6, schránku nebo přetažení přidat další dávky do fronty. Cesty zdrojů, cíle a volba při kolizi se zachovají z okamžiku zadání. Fronta ukazuje čekající položky s možností odebrání, pozastavení dalších dávek a zastavení všeho; stejné ovládání je ve File → Transfer queue. Tlačítko Zastavit u průběhu přeruší pouze aktuální dávku, následující mohou pokračovat. Při chybě se další dávky pozastaví do kontroly výsledku a ručního spuštění. Posledních 20 výsledků včetně podrobností zůstává v přehledu do skrytí nebo ukončení aplikace. Fronta se neukládá přes restart a nedrží soubory zamčené; před spuštěním další dávky se zdroj může změnit.

Kopie vzniká v soukromé dočasné složce v cíli; dokončená položka se zveřejní atomicky bez přepsání existujícího cíle. Zastavení nebo chyba odstraní nedokončenou kopii, dokončené položky zůstávají. Pokud úklid selže, aplikace oznámí přesnou cestu. Přesun na stejném svazku je rychlé přejmenování, mezi svazky se nejprve dokončí kopie a teprve poté odstraní zdroj. Tlačítko Zastavit je dostupné i při skrytém stavovém řádku; běžné ukončení aplikace zruší čekající dávky a počká na zastavení a úklid aktivního přenosu. Nejde o ochranu před vynuceným ukončením, výpadkem napájení či odpojením disku.

Objem a zbývající čas jsou odhady podle předem načteného obsahu, počítají logické bajty souborů; metadata a symbolické odkazy objem nezvyšují. U rychlého přesunu na jednom svazku nejde o rychlost čtení disku. Zdroj během kopírování neměňte. Systémová operace na nedostupném disku může zastavení zdržet. Pozastavení právě probíhající dávky, nahrazení existujícího cíle, slučování složek a aplikační undo zatím chybí. Přesun do Koše lze obnovit ve Finderu. ZIP a rozbalení mají indikátor práce, ale nepoužívají zatím bajtový průběh ani zastavení. U velkých složek může načtení všech metadat a ikon trvat déle.

Přetažení vždy kopíruje, pro přesun použijte F6. Cílem je cesta v horním řádku panelu, i když pustíte soubory nad řádkem podsložky; zvýrazní se celý panel. Přetažení do stejné složky nebo do potomka přetahované položky se odmítne. Pro duplikaci ve stejné složce použijte F5 nebo vložení s volbou „Ponechat obě“. Odchozí přetahování z ikon, přetažení přímo do podsložky, spring-loaded složky a slíbené soubory bez hotové cesty zatím nejsou podporované; z ikon lze používat kopírování/vložení přes schránku.

Sledování změn používá systémové FSEvents pro zobrazené složky. Neaktivní tab se načte při přepnutí. Nedostupné složky, síťové svazky a případ nedostupné systémové služby mají záložní opakované načtení po osmi sekundách; zablokované systémové čtení může reakci prodloužit. Přejmenovaná nebo odpojená složka zůstává na původní cestě s chybou a obnoví se, pokud se stejná cesta znovu zpřístupní. Automatické přepojení na jiný název složky ani vlastní obnova síťového připojení zatím nejsou součástí aplikace.

Výpočet velikosti vrací součet logických délek běžných souborů v okamžiku procházení, nikoli rezervované místo na disku nebo neměnný snapshot. Pevné odkazy se počítají za každý název, symbolické odkazy se neprocházejí, vnořené připojené svazky se vynechávají. Výsledky se neukládají do sloupců ani do keše; opakovaný výpočet načte stav znovu. Chyby mají celkový počet a výpis prvních 20 cest. Zavření přehledu zruší probíhající výpočet; zablokované systémové čtení může zastavení oddálit.

Kontrolní součty se počítají po blocích po 1 MiB systémovým CryptoKit, bez načtení celého souboru do paměti. Složky, symbolické odkazy a speciální soubory se odmítají. Změna velikosti, času změny nebo identity souboru při čtení vede k chybě; soubory se nezamykají a nejde o neměnný snapshot. Při zastavení zůstávají hotové součty v přehledu, kopírování a export vyžadují celou dávku bez chyb. Zavření přehledu požádá o zastavení; zablokované systémové čtení může reakci oddálit. Export `SHA256SUMS`/`SHA512SUMS` používá absolutní cesty a escapování názvů kompatibilní se `shasum -a 256 -c SHA256SUMS` nebo `shasum -a 512 -c SHA512SUMS`. Vytvoří nový soubor, existující cíl nepřepíše. Ověření manifestu přijímá text UTF-8 s řádky LF, jeden algoritmus SHA-256 nebo SHA-512 a klasický formát názvů ze systémového `shasum`. Relativní cesty se vyhodnotí vůči složce manifestu, absolutní cesty se použijí přímo. Limit je 8 MiB a 25 000 položek. Automatické ověřování kopií je v plánu.

ZIP nepodporuje hesla, ostatní formáty ani rozbalení archivů obsahujících symbolické odkazy. Archivy musí být důvěryhodné z hlediska objemu dat; zatím není limit rozbalené velikosti. Aplikace běží s oprávněními přihlášeného uživatele; chráněné složky podléhají systémovým oprávněním macOS. Oprávnění se neobcházejí.

Podrobný další plán a vyhodnocení Windows jsou v [docs/ROADMAP.md](docs/ROADMAP.md). Výchozí zadání v `prace.md` zůstalo zachováno.

## Struktura

- `Sources/CommanderCore`: souborové operace, načítání, řazení, formátování a hledání.
- `Sources/MacCommander`: SwiftUI UI, AppKit integrace, nastavení a session.
- `Tests/CommanderCoreTests`: izolované testy skutečných operací v dočasných složkách.
- `scripts`: sestavení `.app` a testy.

Technické podklady: [Swift Package Manager](https://docs.swift.org/main/documentation/packagemanagerdocs/) a [Apple NSWorkspace](https://developer.apple.com/documentation/appkit/nsworkspace).
