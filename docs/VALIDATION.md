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
