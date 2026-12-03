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
