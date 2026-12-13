# Ověření první verze

Ověřeno 2. prosince 2026 na Apple Silicon, macOS 27.2 a Swift 6.4.2. Minimální macOS 14 je nastavený jako deployment target; samostatný běh na macOS 14 ani Intel Macu zatím ověřený není.

## Automatické testy

`./scripts/test.sh --disable-sandbox` — 8 testů prošlo.

- Kopie a přesun skutečných souborů v izolovaných dočasných složkách, zachování obsahu a původního souboru při konfliktu.
- Odmítnutí operace do sebe/podsložky včetně cesty přes symlink.
- Částečně úspěšná dávka se samostatným výsledkem pro každou položku.
- Validace názvů, nové soubory/složky a konfliktní přejmenování.
- Ochrana neplatného symlinku před přepsáním a jeho zobrazení ve složce.
- ZIP round trip s českými názvy a mezerami, odmítnutí existujícího cíle a archivu uvnitř balené složky.
- Odmítnutí nebezpečných cest a reálného archivu obsahujícího symlink.
- Skryté soubory, přirozené řazení se složkami prvními, rekurzivní hledání a limit výsledků.

Testy nesahají na uživatelovy soubory. Test Koše není automatizovaný, aby sada nevkládala testovací položky do uživatelova Koše.

## Sestavení

Release balíček byl vytvořen přes `./scripts/build-app.sh --build-system native --disable-sandbox`, protože výchozí Xcode backend v omezeném prostředí nemohl spustit generování dSYM. Náhradní SwiftPM backend sestavení dokončil. `Info.plist` prošel kontrolou `plutil` a podpis kontrolou `codesign --verify --deep --strict`.

## Ruční kontrola běžící aplikace

Přes přístupnost a skutečné klávesové události bylo ověřeno:

- Nezávislé zadání cesty v obou panelech a načtení položek.
- F3 otevírá náhled obsahu vybraného souboru, Escape jej zavře.
- Tab přepne panel, šipka vybere položku v druhém panelu.
- Cmd+T otevře tab, Cmd+W zavře tab při zachování okna.
- Přepnutí seznamu na ikony a výběr položky.
- Vícenásobný výběr ikon s Cmd; stavová lišta potvrdila dvě současně vybrané položky.
- Aktivace správného panelu při změně pohledu a obnova otevřených cest po restartu.
- Cmd+Shift+F vyhledá soubor v podsložce a zobrazí jeho cestu.
- F5 otevře dialog s cílem předvyplněným podle druhého panelu; dialog byl zrušen bez zásahu do dat.

Zbývá širší UI regresní sada, testy Koše, oprávnění, externího editoru a svazků, včetně odpojení během operace, plného disku a rozsáhlých adresářů. Podrobnosti priorit jsou v `ROADMAP.md`.

## Úprava rozvržení podle obrazové předlohy

Po změně rozvržení všech 8 testů opět prošlo. Release sestavení a lokální podpis byly znovu vytvořeny.

V běžící aplikaci ověřeno kompaktní společné ovládání, bílé seznamy bez pruhování, sloupec práv vlastníka, přepínání aktivního panelu a aktualizace titulku/cesty okna. Nová tabulka používá AppKit a nepřepisuje probíhající výběr při aktivaci panelu. První kliknutí do druhého panelu vybralo soubor; Cmd+klik rozšířil výběr na dva soubory a F5 otevřelo dialog pro dvě položky se správným cílem. Dialog byl zrušen bez kopírování dat.

Dále ověřeno filtrování seznamu na jeden soubor a dvojklik na řádek `..`, který přešel do nadřazené složky. Filtr je volitelný přes Cmd+F; taby se zobrazují pod cestou při otevření více tabů. Souborové operace zůstávají stejné jako v první verzi.

Ve finálním sestavení Cmd+F rovnou zaměřilo pole filtru, napsaný výraz zúžil seznam na jeden soubor a Escape filtr zavřelo. Cmd+T zobrazilo taby pod cestou. Řazení kliknutím na Datum změnilo pořadí položek a Název obnovil řazení podle jména. Závěrečný snímek ověřil souvislý modrý výběr s bílým textem přes celou šířku řádku, neaktivní druhý panel a celkový vzhled proti předloze.

## Výběr a zaměření po otevření složky

Po navigaci se automaticky vybere řádek `..` (mimo kořen disku) a aktivní seznam dostane zaměření. Během načítání se seznam nenahrazuje jiným pohledem. V nově sestavené aplikaci ověřeno otevření `docs` dvojklikem i přes Enter, následná šipka dolů bez dalšího kliknutí vybrala `ROADMAP.md`. Šipka nahoru a Enter na `..` vrátily nadřazenou složku s opět vybraným řádkem `..`.

## Drobné funkce pro každodenní práci — 3. prosince 2026

`./scripts/test.sh --disable-sandbox`: všech 11 testů ve dvou sadách prošlo. Tři nové testy ověřují kompatibilitu původního formátu session, přenos nezávislého řazení/pohledu/připnutí obou panelů přes JSON a bezpečné výchozí hodnoty pro chybějící či neznámý způsob řazení.

V release aplikaci ověřeno:

- Cmd+L označilo cestu aktivního panelu; vložení jiné cesty a Enter otevřely požadovanou složku.
- Cmd+D přidalo složku do nabídky hvězdy. Oblíbená cesta se zachovala po restartu a její výběr otevřel danou složku.
- Připnutí zobrazilo špendlík; Cmd+W zachovalo připnutý tab i okno a zobrazilo vysvětlení.
- Ctrl+Tab přešlo na jiný tab stejného panelu.
- Nabídka Soubory otevřela vybranou složku v novém tabu a zvlášť ve druhém panelu.
- Po restartu se zachoval aktivní pravý panel, jeho tab, ikonový pohled, sestupné řazení podle data i připnutí jiného tabu. Sestupné řazení potvrdila nabídka s akcí „Řadit vzestupně“.
- Nepřipnutý testovací tab šel zavřít. Testovací oblíbená položka, připnutí i změněné cesty byly po ověření odstraněny nebo vráceny do původního stavu.

Kontextové nabídky obsahují stejné akce pro otevření složky; jejich automatické ověření pravým kliknutím narazilo na timeout nástroje pro ovládání UI. Akce byly úspěšně ověřeny přes hlavní nabídku Soubory. Nedostupné disky a oblíbené cesty nebyly v této UI kontrole simulovány.

## Horní nabídky a tlačítko F2 — 3. prosince 2026

Všech **13 testů ve třech sadách prošlo**. Přibylo ověření masek včetně českých znaků v Unicode NFC/NFD, více přípon, literalů regulárních výrazů a názvů bez přípony a test vypnutí přednosti složek při řazení. Release sestavení dokončeno, podpis a Info.plist ověřeny.

Na izolovaných souborech pod `.build` bylo v běžící aplikaci ověřeno:

- Pořadí File → Mark → View → Go → Bookmarks; standardní Edit s nativními textovými příkazy zůstává vedle Window a Help. File, Mark, View a Go obsahují položky z předloh a neimplementované položky jsou zakázané.
- Do dialogu masky šlo vložit `*.txt` přes schránku. Z dvojice `alpha.txt` / `beta.md` se označila jen první položka. Nativní Edit a směrování textových zkratek chrání zadávací pole i v modálních dialozích před souborovými příkazy.
- Nové spodní tlačítko **Přejmenovat [F2]**, umístěné vedle **Náhled [F3]**, otevřelo přejmenování vybrané položky. Dialog byl zrušen.
- Cmd+C a Cmd+V vložily vybraný soubor do jiné složky. Následná kontrola skutečného cíle potvrdila shodu všech 26 bajtů a nepřítomnost nevybraného `beta.md`.
- Option+Enter zobrazilo cestu, typ, přesnou velikost, data, vlastníka, skupinu a práva vybraného souboru.
- Single panel view skrylo neaktivní panel a opětovné přepnutí obnovilo dva panely.
- Cmd+B přidalo testovací záložku; Cmd+Shift+B otevřelo editor. Výběr a odebrání testovací položky fungovaly.

Testovací záložka a soubory byly odstraněny, původní cesty obou panelů obnoveny. Nevznikly změny uživatelských souborů. Síťové služby, aplikace třetích stran, kompletní kombinace voleb sloupců a všechny formy systémové schránky nebyly v této UI kontrole testovány. Plánované položky viz [MENU_PLAN.md](MENU_PLAN.md).

## Přenosy s průběhem, zastavením a řešením kolizí — 3. prosince 2026

`./scripts/test.sh --disable-sandbox`: všech **21 testů ve čtyřech sadách prošlo**. Osm nových testů pokrývá rekurzivní bajtový průběh, skryté soubory, zachování práv/data/xattr a relativních i neplatných symbolických odkazů, zastavení před začátkem i během zápisu, zachování dříve dokončené položky, úklid již dokončených adresářů s omezenými právy před zveřejněním, přeskočení/nekolizní číslování souborů a složek, kolizi vytvořenou jiným procesem až během kopírování, duplikaci ve stejné složce, ochranu před kopírováním do potomka a odmítnutí FIFO bez zablokování zbytku dávky.

Release sestavení `./scripts/build-app.sh --build-system native --disable-sandbox` dokončeno. Lokální podpis, Info.plist a `git diff --check` prošly. Upozornění SwiftPM na zastarávající přepínač sestavovacího systému zůstává stejné jako při minulém sestavení.

V běžící release aplikaci na izolovaných souborech v `.build` ověřeno:

- F5 obsahuje cílovou cestu druhého panelu a volbu pro celou dávku. „Ponechat obě“ vytvořilo `alpha (2).txt` se stejnými 26 bajty jako zdroj; původní 16bajtový cíl zůstal beze změny.
- Cmd+C / Cmd+V nabídlo řešení kolize a „Ponechat obě“ vytvořilo shodné `alpha (3).txt`.
- F6 s volbou „Přeskočit existující“ ohlásilo jednu přeskočenou položku a zachovalo zdroj i existující cíl.
- U složky se 16 000 soubory (69,1 MB logických dat) se zobrazil název právě kopírovaného souboru, bajtový průběh, průměrná rychlost a zbývající čas. Snímek potvrdil čitelnost panelu a rozvržení.
- Se skrytým stavovým řádkem zůstalo tlačítko Zastavit dostupné. Zastavení během kopírování ohlásilo nula dokončených položek a nula chyb; cílová složka nebyla zveřejněna.
- Při druhém kopírování stejné složky Cmd+Q ukončilo aplikaci po zastavení a úklidu. Aplikace byla následně znovu spuštěna.
- Kontrola skutečných souborů po obou zastaveních potvrdila všech 16 000 zdrojových souborů, nepřítomnost cílové složky i dočasných `.commander-transfer-*` složek a shodu obou dokončených kopií malého souboru. Testovací data byla odstraněna, cesty obou panelů i stavová lišta vráceny do původního stavu.

Přesun mezi různými svazky, plný disk, odpojení zařízení, síťový výpadek a vynucené ukončení procesu nebyly simulovány. Průběh počítá logické bajty; rychlý přesun na stejném svazku nevyjadřuje propustnost disku. Fronta více dávek, pozastavení, nahrazení a slučování zůstávají v plánu.

## Automatická obnova panelů — 3. prosince 2026

Všech **26 testů v pěti sadách prošlo**. Nové integrační testy používají skutečná oznámení FSEvents pro vytvoření souboru, zápis do existujícího inode, přejmenování, odstranění, zmizení a znovuvytvoření složky, vznik původně chybějící vnořené cesty a sledování přes symbolický odkaz. Další testy ověřují hranice cest/hloubku změny a zachování výběru podle URL včetně odebrání vybrané položky.

Testy odhalily odlišné zápisy cest `/var` a `/private/var` v oznámeních podle toho, zda položka ještě existuje. Monitor nyní eviduje logickou i fyzickou cestu a neprovádí filesystemové rozlišení zmizelé cesty v callbacku. Identita sledované adresářové URL má explicitní příznak adresáře a při zmizení se nemění.

Příkaz `./scripts/test.sh --disable-sandbox` byl pro integrační testy spuštěn s přístupem k systémové službě FSEvents mimo nástrojový sandbox; bez tohoto přístupu služba odmítla spustit stream. Nešlo o selhání testů souborových operací. Aplikace spuštěná běžným způsobem tuto službu používala úspěšně.

Release sestavení dokončeno, lokální podpis a Info.plist ověřeny. V běžící aplikaci na izolovaných souborech pod `.build` ověřeno bez F9 a bez přepnutí do jiné aplikace:

- Vytvoření `aaa-new.txt`, přejmenování `other.txt`, odstranění souboru ve druhém panelu a vytvoření jiného se samy promítly do obou seznamů.
- Zápis do označeného `selected.txt` změnil zobrazenou velikost ze 16 bajtů na 8 KB. Výběr zůstal na stejném souboru i po vložení řádku před něj; následná šipka nahoru fungovala bez dalšího kliknutí.
- Odstranění označeného souboru převedlo výběr na `..`; šipka dolů následně vybrala první položku.
- Přesunutí adresáře pravého panelu mimo původní cestu zobrazilo informaci o nedostupnosti a automatickém opakování. Vrácení na původní cestu obnovilo seznam včetně nového `restored.txt` bez zásahu do UI.
- Změna v neaktivním tabu se načetla při návratu přes Ctrl+Shift+Tab. Nadbytečný testovací tab byl zavřen.

Testovací data byla ověřena a odstraněna, původní cesty, počet tabů a aktivní levý panel obnoveny. Fyzické odpojení disku, výpadek konkrétního síťového filesystému a dlouhé blokování systémového čtení nebyly simulovány. Pro nedostupné cesty, síťové svazky nebo nedostupnou službu sledování je implementována záložní obnova po osmi sekundách; zablokované systémové volání nelze tímto intervalem zkrátit.

## Velikosti složek na požádání — 3. prosince 2026

Všech **32 testů v šesti sadách prošlo**. Šest nových testů ověřuje přesné logické bajty a počty souborů/složek/odkazů, započtení skrytých souborů a obsahu balíčků, počítání pevných odkazů za každý název, neprocházení symbolických odkazů včetně cyklu a neplatného cíle, odstranění překrývajících se kořenů z výpočtu, zastavení před začátkem i během procházení, omezení detailů chyb na 20 cest, pokračování přes nepřístupné položky, zachování oprávnění a bezpečné vynechání FIFO bez blokujícího čtení.

Testy běžely přes `./scripts/test.sh --disable-sandbox` s přístupem k systémové službě FSEvents potřebným pro stávající integrační sadu. Release sestavení dokončeno; lokální podpis, Info.plist a `git diff --check` ověřeny.

V běžící release aplikaci na izolovaných souborech v `.build` ověřeno:

- Cmd+Shift+I s vybraným `..` spočítalo aktuální složku, nikoli nadřazený adresář. Přehled včetně snímku ukázal přesně 33 B, pět souborů, čtyři složky včetně kořene a tři symbolické odkazy. Do součtu patřil skrytý soubor i obsah `.app` balíčku, odkazy ven a cyklus se neprocházely.
- Zkopírovaný výsledek byl vložen do textového pole bez odeslání; obsahoval přesný součet, počty i původní cestu. Pole bylo poté vráceno do původního stavu.
- Nepřístupný podadresář vedl k oranžovému „Neúplný výsledek“, součtu 5 B, jedné chybě čtení a konkrétní cestě. Snímek ověřil čitelnost chyb i dostupnost ovládacích tlačítek.
- Po obnovení oprávnění a změně souboru tlačítko „Spočítat znovu“ v témže přehledu zobrazilo nových 110 B ve dvou souborech a stav „Dokončeno“.
- Výběr dvou souborů přes Cmd+klik spočítal pouze tyto položky: 13 B, dva soubory, nula složek.
- View obsahuje aktivní položku „Calculate size…“. Cmd+Shift+I otevřelo přehled opakovaně a Escape ho zavřelo.
- Zkušební složka se 100 000 prázdnými soubory se dokončila se správným počtem 100 000 souborů a 501 složek. Nástroj pro UI vrátil stav až po dokončení, proto zastavení uprostřed výpočtu dokládá deterministický test jádra, nikoli tato UI kontrola.

Testovací data byla ověřena a odstraněna, dočasně změněná oprávnění obnovena. Původní cesty, taby a výběr `photo-enhance.js` v levém panelu byly obnoveny. Nevznikly změny uživatelských souborů. Vynechání skutečně připojeného vnořeného svazku a dlouhé blokování síťového čtení nebyly simulovány. Naměřené hodnoty se zatím neukládají do sloupců ani do keše; jde o samostatný přehled s novým čtením při každém výpočtu.

## Přetahování souborů — 3. prosince 2026

Všech **40 testů v devíti sadách prošlo** (36 testů CommanderCore a čtyři integrační testy MacCommander). Sestavení testů používá přístup k systémovým službám mimo nástrojový sandbox kvůli FSEvents a nativní schránce.

Nové testy pokrývají:

- Zachování pořadí a úplných cest, deduplikaci totožné URL, české znaky, mezery a doslovné procentní sekvence v názvech.
- Odmítnutí prázdné dávky, webových/relativních URL, vzdáleného hostitele v `file:` URL, stejné složky a cíle uvnitř přetahované položky. Podobný prefix sousední složky se nepovažuje za potomka.
- Kopírování položek stejného názvu z různých složek s číslováním; zdroje a původní cíl zůstávají zachované.
- Skutečné `NSItemProvider` s objekty `NSURL`: načtení celé dávky, následné kopírování, zachování původního cíle při přepnutí tabu během načítání a odmítnutí celé dávky při nečitelném poskytovateli.
- Odmítnutí nového příjmu při již probíhající operaci.
- Nativní `NSPasteboard` a přijímací `NSScrollView`: deklarace operace copy, příprava, převzetí URL, dokončení kopie a zachování zdroje. Zdroj nabízející pouze move se odmítne.

Release sestavení `./scripts/build-app.sh --build-system native --disable-sandbox` dokončeno. Lokální podpis, Info.plist a `git diff --check` prošly. Upozornění na zastarávající backend SwiftPM zůstává stejné.

V běžícím release sestavení bylo na izolovaných souborech ověřeno označení více položek a zahájení nativní relace přetahování: AppKit si vyžádal URL skutečných souborů a stavová lišta zobrazila jejich název. Řádek `..` neposkytuje objekt pro přetažení. Zrušení relace se zobrazí ve stavovém řádku.

**Omezení UI ověření:** pokusy o dokončení gesta pomocí nástroje pro ovládání počítače nevyvolaly dokončený přenos do druhého panelu. End-to-end gesto myší, přetažení mezi okny Finderu a příjem do ikonového pohledu proto nejsou touto kontrolou potvrzené. Integrační testy příjmu z nativní schránky a poskytovatelů URL skutečné kopie provedly a ověřily jejich obsah. Ruční kontrola celého gesta zůstává otevřená; samotné integrační testy ji nenahrazují.

Přijímač seznamu je registrovaný na celé rolovací ploše, včetně místa pod posledním řádkem. Ikonový pohled načítá poskytovatele asynchronně. V obou případech zůstává cílem původně otevřená složka. Kolize a přenos používají společné zpracování s vložením ze schránky. Přetažení deklaruje pouze kopírování; přesun zůstává na F6. Odchozí přetahování z ikon, cílení na řádek podsložky a file promises zůstávají v plánu.

Po kontrole zůstaly oba zdroje i původní obsah kolizního cíle zachované. Testovací soubory byly odstraněny. Původní cesty obou panelů, seznamový pohled pravého panelu, vzestupné řazení levého panelu a výběr `photo-enhance.js` byly obnoveny. Nevznikly změny uživatelských souborů.

## Fronta přenosů a ověření ovládacího nástroje — 3. prosince 2026

Všech **46 testů v deseti sadách prošlo** (36 testů CommanderCore a deset testů MacCommander). Šest nových testů fronty používá řízené zahájení prvního workeru a skutečné následné souborové operace. Ověřují pořadí dávek, nepřekrývání workerů, zachování zdroje/cíle/kolizní volby po změně tabu, pozastavení pouze dalších dávek, ruční pokračování po chybě se zachováním jejího výsledku, odebrání čekající dávky, zastavení všech přenosů a pokračování následující dávky po zrušení pouze aktivní. Probíhající jiná operace novou dávku nepřijme.

V release aplikaci na izolovaných souborech pod `.build` ověřeno:

- File → Transfer queue → Pause next batches zobrazilo frontu ještě před spuštěním práce. F5 i F6 nabídly tlačítko „Zařadit do fronty“ a zachovaly cestu druhého panelu.
- Ve frontě se zobrazily tři samostatné dávky s názvy zdrojů, druhem operace, pořadím a cílem. Snímek ověřil čitelnost celého přehledu. Tlačítko Odebrat odstranilo třetí dávku před spuštěním.
- Spuštění zbylých dávek nejprve zkopírovalo `first.txt` a poté přesunulo `second.txt`. Kontrola skutečných souborů potvrdila shodu obsahu, zachování kopírovaného zdroje a odstranění zdroje přesunu. Odebraný `third.txt` zůstal na místě a v cíli chyběl.
- Historie obsahovala obě úspěšné dávky i odebranou dávku se stavem zastavení.
- Další dvě dávky byly pozastaveny. Zdroj první z nich byl mimo aplikaci odstraněn jako součást testu. Spuštění ohlásilo jednu chybu s konkrétní cestou a ponechalo druhou dávku ve frontě. Potvrzení chybového dialogu samo frontu nespustilo. Tlačítko Spustit frontu dokončilo zbývající `third.txt`; jeho obsah byl ověřen.
- Zastavit vše vyprázdnilo další pozastavenou frontu a zapsalo zrušenou dávku do výsledků. Skrýt výsledky odstranilo přehled po dokončení práce.

Výsledky zůstávají v paměti nejvýše pro 20 dávek. Jejich detaily mají omezený výpis zdrojů a chyb. Při chybě se fronta pozastaví; běžné ukončení aplikace zruší čekající dávky a zastaví aktivní přenos s úklidem. Pozastavení dalších dávek nezastaví právě běžící kopírování. Fronta ani historie se neukládají přes restart a zdrojové soubory se nezamykají. Přidávání během aktivního přenosu a souběh řízené testy ověřily deterministicky; krátké UI dávky byly spouštěné z předem pozastavené fronty.

Původní cesty obou panelů, taby, řazení, pohled a výběr `photo-enhance.js` byly obnoveny. Testovací fronta a historie byly vyčištěny, vlastní testovací data odstraněna. Nevznikly změny uživatelských souborů. Síťové výpadky a fyzické odpojení zařízení nebyly simulovány.

### Dodatečná kontrola přetahování

Stejné gesto bylo vyzkoušeno i ve standardním Finderu: vlastní testovací `seed.txt` se měl přesunout do vlastní složky `moved`. Souřadnice cíle byly potvrzeny samostatným kliknutím, ale nástroj nedokončil ani toto standardní gesto. Kontrola skutečných souborů potvrdila, že zdroj zůstal na místě a cílová složka byla prázdná. Nově otevřené testovací okno Finderu bylo zavřeno, původní okno s jeho taby zůstalo zachované.

Tento výsledek omezuje průkaznost automatického ověření gest myší. Kompletní přetažení v aplikaci/Finderu zůstává nepotvrzené; příjem nativních dat a následné kopírování ověřují integrační testy. Do implementace přetahování kvůli této kontrole nebyly provedeny další změny kromě přijetí dalších dávek do nové fronty.

Po UI kontrole byla upřesněna hlášení: výsledek s chybami je výslovně označen „s chybami“ a zrušení čekající fronty přepíše starou zprávu o jejím zařazení. Závěrečný běh všech 46 testů opět prošel. Nové release sestavení bylo znovu spuštěno, podpis a Info.plist ověřeny a původní výběr obnoven. Fronta ani výsledky po restartu nezůstaly otevřené, jak odpovídá jejich dočasnému ukládání v paměti.

## Kontrolní součty — 3. prosince 2026

Všech **54 testů ve dvanácti sadách prošlo** (43 CommanderCore a 11 MacCommander). Sedm nových testů jádra a jeden test modelu přehledu ověřují:

- Známé SHA-256 vektory prázdného souboru a `abc`, SHA-512 vektor `abc`, odstranění opakovaných vstupů a binární soubory přesahující 1 MiB blok.
- Shodu se systémovým `/usr/bin/shasum` pro oba algoritmy; exportované manifesty systémový nástroj skutečně ověřil přes `-c`. Zahrnuty české znaky, mezery, zpětné lomítko, nový řádek a carriage return v názvu.
- Odmítnutí složek, symbolických odkazů, FIFO, chybějících a vzdálených URL bez zablokování dalšího běžného souboru.
- Zastavení během čtení: hotový součet zůstane, aktivní soubor součet nedostane, zdrojový obsah zůstane zachovaný a neúplná dávka nejde exportovat.
- Deterministické zkrácení, prodloužení a nahrazení souboru při čtení způsobí chybu místo zveřejnění zastaralého součtu.
- Export nepřepíše existující zdroj ani neplatný symbolický odkaz a uklidí dočasný adresář.
- Očekávaný součet přijímá vnější mezery a velká písmena, vyžaduje správnou délku a ASCII hexadecimální znaky. Model rozlišuje shodu, neshodu, neplatný vstup, běžící výpočet a výsledek starého algoritmu.

V release přehledu na vlastním `abc.txt` pod `.build` ověřena aktivní položka File → Calculate checksum…, správný SHA-256, zelená shoda i červená neshoda vloženého součtu, automatický nový výpočet při přepnutí na SHA-512 a požadavek na 128 znaků. Kopírovaný manifest byl vložen do textového pole a obsahoval celý správný součet a absolutní cestu. Obsah exportu byl ověřen proti očekávanému manifestu. Vizuální kontrola vedla k pevnému dělení SHA-512 na dva řádky po 64 znacích bez automatických spojovníků.

Zastavení a změny zdrojů byly ověřeny deterministicky v testech; krátký UI výpočet zastavení nesimuloval. Soubory se nezamykají, výsledek není snapshot a zablokované systémové čtení může zastavení oddálit. Načítání a ověřování celého manifestu v aplikaci ani automatické ověření přenosů nejsou implementované. Síťové výpadky a fyzické odpojení zařízení nebyly simulovány.

Při závěrečném spuštění byl vzorkem procesu zjištěn zablokovaný hlavní vláknový zásobník v AppKit/IconServices při přiřazení `NSWindow.representedURL` pro složku Downloads. Systém kvůli titulkové ikoně synchronně procházel složku. Připojení okna nyní ukládá jen referenci na hlavní okno; cesta zůstává textovým titulkem a v poli panelu. Titulek nevyvolává toto dodatečné načítání ikony ani neposkytuje systémovou nabídku předků přes proxy ikonu; navigace Go a pole cest zůstávají dostupné. Po opravě znovu prošlo všech 54 testů.

Finální release po této opravě úspěšně otevřel okno s původními cestami. Složka Downloads zůstávala při kontrole načítaná na pozadí, ale okno reagovalo a umožnilo přechod jinam. Kontextová nabídka seznamu otevřela kontrolní součty vlastního testovacího souboru; snímek potvrdil dva úplné řádky SHA-512 po 64 znacích bez spojovníků. Nativní ukládací dialog nabídl složku zdroje, po uložení přehled potvrdil konkrétní cestu `SHA512SUMS` a systémový `shasum -a 512 -c` tento skutečný UI export úspěšně ověřil. Zdroj `abc` a prázdný soubor zůstaly nezměněné. Vlastní testovací data byla odstraněna, původní cesty (Downloads vlevo, projekt vpravo), dva pravé taby a seznamové pohledy obnoveny. Podpis, Info.plist a `git diff --check` prošly. Kompletní gesto přetahování z předchozí fáze zůstává nepotvrzené.

## Ověření manifestů — 4. prosince 2026

Prošlo všech 58 testů. Nové testy pokrývají relativní i absolutní cesty, opakované záznamy, shodu, změněné a chybějící soubory, načtení exportu SHA-512 s escapovanými znaky, odmítnutí neplatného formátu a zastavení s částečným výsledkem.

V release sestavení nativní dialog otevřel testovací `SHA256SUMS`. Před spuštěním ukázal přehled tři neověřené cesty. Ověření i jeho zopakování zobrazily jednu shodu, jednu neshodu a jednu chybu čtení. Po kontrole byly obnoveny cesty obou panelů a odstraněny vlastní testovací soubory.

## Porovnání obsahu souborů — 4. prosince 2026

Prošlo všech 61 testů. Porovnání obsahu rozpoznalo změnu až za prvním blokem i prázdné soubory. Testy dále ověřily přerušení během čtení a chybu při nahrazení souboru mezi bloky.

V release sestavení režim Údaje zobrazil dvojici s různým časem změny. Režim Obsah souborů označil jinou dvojici se stejnou velikostí a časem, ale odlišnými bajty. Při zobrazení všech položek měla dvojice s různým časem stav Shodný obsah. Výběr označil v obou panelech jen soubor s odlišným obsahem. Původní cesty a taby byly obnoveny.

## Porovnání složek — 4. prosince 2026

Prošlo všech 60 testů. Nové případy ověřují velikost a čas změny, přesné názvy, skryté soubory, kolizi druhu, rozdílné cíle odkazů, speciální položky a chybějící složku. Výběr respektuje filtr a vyžaduje původní taby.

V release sestavení příkaz Mark → Compare folders ukázal změněnou velikost a dva soubory dostupné pouze na jedné straně. Přepínač doplnil pár se shodnými údaji a pár podsložek. Výběr přenesl změněný soubor do výběru obou panelů a jednostranné soubory označil v odpovídajících panelech. Původní cesty a taby byly obnoveny.

## Rekurzivní porovnání složek — 4. prosince 2026

Prošlo všech 64 testů. Nové případy ověřily stejné názvy souborů v různých větvích, vnořené skryté soubory, zpracování symbolického odkazu na předka, jednostrannou větev, kolizi typu, chybu čtení při nahrazení složky a výběr nadřazené složky na příslušné straně.

V release sestavení přepínač Procházet podsložky zobrazil dva vnořené rozdíly s relativními cestami a jednu jednostrannou větev jako jediný řádek. V režimu Obsah souborů byl označen rozdíl v bajtech. Přenos výběru označil sdílenou složku v obou panelech a jednostrannou složku jen v pravém. Původní cesty a taby byly obnoveny.

## Náhled rozdílů v textu — 4. prosince 2026

Prošlo všech 67 testů. Nové případy ověřují čísla řádků, prázdné soubory a řádky, BOM, LF a CRLF, chybějící zakončení a odmítnutí binárního, příliš velkého nebo odkazovaného vstupu.

V sestavené aplikaci náhled zobrazil jeden odebraný a dva přidané české řádky. Přepínač zobrazil také nezměněné řádky s odpovídajícími čísly na obou stranách. Návrat zachoval vybranou dvojici i výsledek porovnání. Původní cesty a taby byly obnoveny.

## Ověřování kopií — 4. prosince 2026

Prošlo všech 69 testů. Ověření pokrývá rekurzivní kopii se skrytým souborem a symbolickými odkazy, odlišné bajty dočasné kopie, zachování existujícího cíle při chybě, zastavení během ověřování s úklidem a zachování volby při zařazení dávky do fronty.

V sestavené aplikaci byla volba v dialogu F5 nejprve vypnutá. Po zapnutí skončila dávka jako Kopírování s ověřením a hodnotami jedna dokončená položka, žádná chyba. Obsah skutečného cíle souhlasil se zdrojem. Původní cesty a taby byly obnoveny.

## Správce fronty přenosů — 4. prosince 2026

Prošlo všech 70 testů. Test fronty ověřil skutečné provedení dávek po změně pořadí při zachování původního cíle a voleb dávky. Test přenosu ověřil pauzu při čtení dočasné kopie, pokračování bez opakování dávky a zastavení s úklidem při aktivní pauze.

V sestavené aplikaci F2 v dialogu F5 i F6 zařadilo dávku a otevřelo společnou frontu v samostatném okně. Po přesunutí přesunu před kopírování se obě operace provedly v novém pořadí. Podrobnosti se otevřely v okně fronty. Kontrola cíle potvrdila shodu obou souborů a očekávaný stav zdrojů. Fungovalo také otevření přes Cmd+Shift+J. Testovací soubory byly odstraněny a původní cesty a taby obnoveny.

## Obnova fronty po restartu — 4. prosince 2026

Prošlo všech 73 testů. Nové případy ověřily zachování pořadí, cest a voleb, odebrání spuštěné dávky z uložené fronty před změnou souborů a zachování čekajících dávek při chybě zápisu. Ověřen byl také bezpečný režim při neznámé verzi uložené fronty.

Po skutečném ukončení a opětovném spuštění sestavené aplikace byly obnoveny dvě čekající dávky v upraveném pořadí včetně volby ověřit kopii. Cílová složka zůstala prázdná do ručního spuštění. Obě dávky se pak dokončily a uložená fronta byla prázdná. Testovací soubory byly odstraněny, původní cesty a taby obnoveny.

## Rozšířené hledání — 4. prosince 2026

Prošlo všech 75 testů. Nové případy ověřily kombinaci masek, typu, velikosti a data změny včetně krajních hodnot, skryté položky, hledání bez názvu a odmítnutí neplatných rozsahů.

V sestavené aplikaci maska `*.txt;*.md`, limit 5 B a rozsah data změny od dneška do dneška vrátily dva očekávané soubory včetně výsledku v podsložce. Větší textový soubor a soubor s jinou příponou se ve výsledku neobjevily.

## Hledání v obsahu — 6. prosince 2026

Prošlo všech 77 testů. Nové případy ověřily první odpovídající řádek, doslovné hledání, kombinaci s maskou, rozlišování velikosti písmen a vynechání symbolických odkazů, binárních dat i souborů nad limitem.

V sestavené aplikaci hledání našlo českou frázi ve druhém řádku souboru v podsložce a nahlásilo jeden vynechaný binární soubor. Po zapnutí rozlišování velikosti písmen stejný dotaz nevrátil shodu. Testovací soubory byly odstraněny a původní cesty obnoveny.

## Spolehlivost přenosů, kolize a ovládání — 6. prosince 2026

- Dočasný 40MB diskový obraz HFS+ ověřil přesun z jiného svazku, shodu obsahu a zachování symbolického odkazu. Při `ENOSPC` zůstal zdroj zachovaný a v cíli nezůstala neúplná kopie ani dočasná složka. Vynucené odpojení obrazu během kopírování zachovalo zdroj a aplikace nic nezapsala do podkladové složky přípojného bodu.
- Místní WebDAV připojení ověřilo běžnou kopii o velikosti 8 MiB a poté odpojení serveru po přenosu prvních 64 KiB druhého souboru. Po doplnění kontroly typu a velikosti se zkrácená kopie nezveřejnila. Neúplná dočasná kopie se uklidila a dávka se označila k obnově.
- Testy pokrývají také odepření zápisu, obnovu čekajících položek po přerušení a načtení formátu fronty z předchozí verze. Fronta ukáže rozpracovanou položku ke kontrole a dovolí ji zařadit s dotazem u kolize.
- Automatické testy ověřily přeskočení, ponechání obou, výměnu existujícího běžného souboru při kopírování i přesunu, zachování změněného cíle při nové kolizi a zrušení bez zveřejnění kopie.
- V sestavené aplikaci Tab přepnul panel, šipka vybrala složku a Enter ji otevřel s výběrem na `..`. Další šipka ihned vybrala první soubor. Strom přístupnosti poskytl popis nadřazené složky, panelů a akcí kolize. Načtení, vykreslení a klávesový výběr fungovaly v adresáři s 10 000 položkami.
- Integrační test ověřil export výběru ze seznamu ve formátu souborových URL, vynechání řádku `..` a příjem a kopii obou položek v druhém panelu. Automatizace spustila tažení, ale nedokončila puštění souboru. Ruční gesto mezi panely a ve Finderu zůstává nepotvrzené.
- V konečném sestavení zkratka Cmd+2 přímo z aktivního panelu vybrala Ponechat obě. Obsah nového souboru odpovídal zdroji a původní cíl byl zachovaný. Byly obnoveny původní cesty obou panelů a odstraněna testovací data.
- Závěrečný běh ověřil všech 85 testů a místní sestavení aplikace.

## Miniatury v panelu — 6. prosince 2026

V ikonovém pohledu sestavené aplikace se vykreslil obsah obrázku PNG a snímek videa MP4/H.264. Textový soubor a poškozený JPEG zobrazily systémové ikony. Podporované náhledy se načítají přes Quick Look při zobrazení dlaždice.

Položka `..` byla první a vybraná po otevření složky. Šipka doprava vybrala první podsložku, Enter ji otevřel a kliknutí na `..` v prázdné složce se vrátilo o úroveň výš. Návrat přes Enter také fungoval. V kořeni disku se položka nezobrazila. Testovací tab byl zavřen a původní výběr obnoven.

## Hromadné přejmenování a plochý výpis — 6. prosince 2026

- Ikona Soubory včetně podsložek zobrazila tři soubory ze tří úrovní v jednom panelu. Sloupec Složka ukázal relativní umístění a prázdný adresář se ve výpisu neobjevil. Cmd+Option+B obnovilo původní ikonový pohled.
- Option+F6 otevřelo přejmenování výběru. Maska `[C]_[N]`, čítač od 7 s krokem 2 a třemi číslicemi a regulární nahrazení pomocí `$1` a `$2` zobrazily `007-photo-bird.jpg`, `009-photo-cat.jpg` a `011-photo-dog.jpg`. Po potvrzení byly všechny tři soubory přejmenovány v původních složkách. Kontrola ověřila jejich obsah.
- Automatické testy pokrývají masky, Unicode, čítač, výměnu jmen, kolize a návrat ke starému názvu po selhání. Rekurzivní výpis byl ověřen pro skryté soubory a symbolický odkaz s cyklem. Testovací tab byl zavřen a původní cesty panelů obnoveny.

## SFTP a FTP — 7. prosince 2026

- Místní testovací servery SFTP a FTP ověřily přihlášení heslem, seznam, nahrání souboru, přejmenování českého názvu s mezerami, přesun na serveru, stažení a přesun složky na místní disk i rekurzivní mazání.
- SFTP odmítlo jiný klíč hostitele. Oba protokoly uložily změny pracovní kopie. Při souběžné změně na serveru aplikace zachovala vzdálenou i místní verzi a uklidila dočasný upload.
- V sestavené aplikaci Cmd+K otevřelo správu serverů. Po ověření otisku zobrazil levý panel soubory SFTP a pravý se nezávisle připojil k FTP. F5 přeneslo soubor z FTP do SFTP pod číslovaným názvem. Obsah stažené kopie se shodoval se zdrojem. Odpojení obou panelů vrátilo jejich místní složky.
- Prošlo všech 97 automatických testů včetně vytvoření, aktualizace a odstranění zkušebního hesla v Klíčence. Testovací servery byly ukončeny a jejich data odstraněna.

## Archivy, strom a terminál — 7. prosince 2026

Ověřeno na macOS 27.2. Prošlo všech 101 automatických testů a kontrola podpisu sestavené aplikace.

- **Archivy.** Testy balení a rozbalení ZIP, 7z, TAR, TAR.GZ, TAR.BZ2 a TAR.XZ obsahují názvy s diakritikou. Testy ověřují také zachování existujícího cíle a úklid při odmítnutí odkazu. V aplikaci byl 7z vytvořen v druhém panelu a rozbalen zpět se stejným obsahem. Rozbalený vzorek RAR5 odpovídá očekávanému CRC32. [Vzorek libarchive](https://github.com/libarchive/libarchive/blob/v3.7.4/libarchive/test/test_read_format_rar5.c)
- **Strom složek.** Test ověřuje skryté složky a vynechání odkazů. V aplikaci Cmd+J otevřelo strom, rozbalení odhalilo podsložku a výběr zobrazil její obsah v panelu. Strom nad vzdáleným serverem nebyl ručně ověřen.
- **Terminál.** V aplikaci Cmd+Option+T otevřelo relaci v testovací podsložce. Příkaz `pwd` zobrazil správnou cestu. Skrytí a opětovné otevření zachovalo relaci a `exit` zpřístupnil nové spuštění.
## Každodenní práce — 12. prosince 2026

- **Sloučení.** V sestavené aplikaci náhled zobrazil novou položku i kolizi uvnitř společné větve. Po volbě Ponechat obě zůstala původní verze v cíli a nová přibyla s číslem v názvu. Automatické testy ověřily zachování položek existujících jen v cíli, odmítnutí nahrazené cílové složky a pozastavení zbytku fronty po zastavení slučování.
- **Ovládání.** Editor přidal tlačítko Velikost a přemapoval Náhled na F1. Klávesa otevřela náhled vybraného souboru. Kontrola stromu přístupnosti pokryla popisy ovládacích prvků. Průchod se zapnutým VoiceOverem zůstává otevřený.
- **Velikosti a seznam.** Sloupec Velikost složky se po zápisu 16 bajtů do potomka změnil z 32 na 48 bajtů. V adresáři s 50 000 soubory fungoval výběr šipkou i zobrazení posledního řádku klávesou End.
- **Přetažení.** Integrační test ověřil předání souborových URL a kopii do vybrané podsložky. Automatizace myši v aplikaci nepotvrdila puštění ikony až do cíle.
- **Prostředí.** Na testovacím Macu nebyl připojený fyzický externí disk ani svazek SMB, NFS či WebDAV. Prošlo všech 105 automatických testů na macOS 27.2.1.

## Pokročilé nástroje — 12. prosince 2026

Na macOS 27.2.1 prošlo 109 automatických testů. Sestavená aplikace prošla kontrolou podpisu.

- **Synchronizace.** Obousměrný náhled zobrazuje soubory chybějící na obou stranách a u rozdílného obsahu výchozí volbu Přeskočit. Aplikace zkopírovala tři položky včetně obou směrů. Testy ověřily výslovně povolené nahrazení i odmítnutí cíle změněného od náhledu.
- **Archivy.** V aplikaci vznikl ZIP s heslem. Prohlížeč zobrazil podsložku a rozbalil jeden její soubor do druhého panelu. Test ověřil odmítnutí špatného hesla a překročeného limitu i shodu celého rozbaleného obsahu. [Rozhraní libarchive](https://raw.githubusercontent.com/libarchive/libarchive/v3.7.4/libarchive/archive.h)
- **Části a metadata.** Rozdělení vytvořilo dvě části a manifest. Spojený obsah byl bajtově shodný. Test poškozené části potvrdil úklid nezveřejněného výsledku. V aplikaci bylo změněno oprávnění na 0640 a ověřeno vrácení názvu. Test ověřil nastavení dat vytvoření, změny i přístupu.
- **Hledání a příkazy.** Spotlight v systémové složce vrátil `TextEdit.app`. Dotaz šlo uložit a znovu načíst. Příkaz s argumentem `%folder%` vypsal cestu aktivního panelu a skončil s kódem 0. [Syntaxe dotazů Spotlightu](https://developer.apple.com/library/archive/documentation/Carbon/Conceptual/SpotlightQuery/Concepts/QueryFormat.html)

## Vzdálené zdroje a poskytovatelé — 12. prosince 2026

Na macOS 27.2.1 prošlo 115 automatických testů v 25 sadách. Release sestavení prošlo přísnou kontrolou podpisu a validací `Info.plist`.

- **WebDAV.** Test proti serveru WsgiDAV na místní smyčce ověřil přihlášení heslem, seznam u koncového bodu s vlastní cestou, nahrání, přejmenování, úpravu pracovní kopie, stažení, přesun složky na místní disk a smazání. Samostatný test ověřil odmítnutí cest mimo kolekci.
- **Poskytovatelé.** Test ověřil virtuální složky archivu a výpis, stažení a ochranu před zápisem u zkušebního externího poskytovatele.
- **SMB a Android.** Testy ověřily validaci adresy SMB a zpracování autorizace zařízení i názvů souborů Androidu. Ověření připojení ke skutečnému sdílení a fyzickému telefonu zůstává otevřené.
- **Rozhraní, Bonjour a cloud.** Automatizace okna vypršela. Hledání skutečné služby Bonjour a stažení souboru z přihlášeného cloudového účtu zůstávají bez ověření.

## Více oken, e-mail a instalační obraz — 13. prosince 2026

Na macOS 27.2.1 prošlo 118 testů ve 27 sadách se zapnutým testem Bonjour a autentizovaným WebDAV serverem WsgiDAV na Cherootu, oba omezené na tento Mac. Zkušební běh se serverem wsgiref při nahrávání vypršel. Nové testy pokrývají zachování relace samostatného okna, dostupnost e-mailové akce podle výběru a běžící operace a vyhledání dočasně registrované služby WebDAV přes skutečné Bonjour na tomto Macu. Vyřešený profil obsahoval očekávaný port a cestu z TXT záznamu.

Lokální ad hoc sestavení 0.1.1 pro arm64 prošlo kontrolou podpisu a kontrolního součtu DMG. Po připojení obrazu pro čtení byla binárka uvnitř bajtově shodná s produkčním sestavením. Varianta s aktualizacemi se zkompilovala a slinkovala s oficiálním Sparkle 2.10.1. Automatizace živého okna skončila vypršením relace. Přepnutí menu mezi dvěma skutečnými okny, vytvoření konceptu v Mailu, VoiceOver a fyzické přetažení z ikon zůstávají k ověření. Při kontrole nebylo připojeno sdílení SMB ani fyzický externí disk a nástroj ADB nebyl nalezen v podporovaných umístěních. Kořen iCloud Drive existoval, stažení souboru pouze online nebylo ověřeno. Veřejný podpis, notarizace, aktualizace z publikovaného appcastu a test dalších verzí macOS zůstávají otevřené.
