# Horní nabídky podle předloh

Nabídky **File, Mark, View, Go, Bookmarks** přebírají členění a názvy z dodaných obrázků. Původní souborové operace zůstávají v `File → File operations`, ovládání tabů je v `Window`. Kopírování, vložení a výběr všeho respektují zaměřené textové pole. Dialogy a spodní příkazová lišta zůstávají česky.

Šedé plánované položky jsou zakázaná tlačítka s prázdnou akcí. Nic nespouštějí, nemění data a nemají aktivní klávesovou zkratku. Ostatní položky mohou být dočasně šedé také kvůli výběru (například rozbalení bez vybraného ZIPu).

## Základní funkce

| Nabídka | Implementováno |
| --- | --- |
| File | Nový tab/soubor/složka, otevření v aplikaci, otevření nativně přes macOS, výběr aplikace, nový tab/druhý panel/oba panely, Finder, hledání, ZIP, vlastnosti vybrané položky, původní operace F2–F9, zavření okna F10. |
| Mark | Označit/odznačit mezerníkem, masky `*` a `?` a více masek přes `;`, označit vše, odznačit vše, podle přípony a inverze. Kopírování souborů, názvů, názvů bez přípony a celých cest. Vložení souborů do aktivní složky se stejným průběhem a zastavením jako F5. Při kolizi lze pro celou dávku přeskočit nebo ponechat obě; cíle se nepřepisují. |
| View | Prohození a sjednocení panelů, složky první, skryté soubory a nadřazený řádek, jeden/dva panely, seznam/ikony, řazení podle přípony/názvu/velikosti/data/práv vlastníka, obrácení pořadí, volitelné sloupce a automatická šířka, výpočet velikosti výběru/aktuální složky s průběhem a zastavením, skrytí horní/stavové/příkazové lišty. |
| Go | Historie zpět/vpřed, nadřazená složka v aktivním/druhém/obou panelech, kořen, domov, upravení cesty, rychlé seznamy historie/tabů/záložek a aktuálně připojené viditelné svazky. Názvy disků jsou načtené ze systému, nikoliv pevně opsané z obrázku. |
| Bookmarks | Přidání existující složky zadáním cesty, editor s přidáním více složek, odebráním a změnou pořadí, otevření vybrané záložky a přímé položky uložených cest. Explore otevře tentýž přehled. |

Maska se porovnává bez ohledu na velikost písmen a respektuje složené/rozložené české znaky. `*.*` znamená všechny názvy včetně souborů bez přípony. Označování pracuje s právě viditelnými položkami; také odpovídající složky lze označit. `..` nikdy nepatří do souborových operací. Práva jsou zatím pouze zobrazovaná oprávnění vlastníka, nikoliv kompletní POSIX režim nebo ACL.

Kopírování a vložení v textových polích zůstává textové. V seznamu se do schránky zapisují systémové souborové URL, takže lze soubory vložit také ve Finderu. Při vložení z Finderu aplikace soubory kopíruje; přesun přes schránku zatím není podporovaný.

## Zachované a nové zkratky

Předlohy mají některé zkratky obsazené jinak než dosavadní aplikace. Zachováváme Cmd+L pro cestu, Cmd+F pro filtr, Cmd+Shift+F pro hledání, Cmd+D pro rychlou záložku, Cmd+Shift+C pro cesty, Cmd+Delete pro Koš a Cmd+= pro sjednocení panelů.

| Akce | Zkratka |
| --- | --- |
| Označit/odznačit | Mezerník (dřívější náhled zůstává na F3) |
| Označit vše / odznačit vše | Cmd+A / Cmd+Shift+A |
| Označit maskou / odznačit maskou / inverze | `+` / `-` / `*` (zejména numerická klávesnice; dostupné vždy i přes menu) |
| Kopírovat soubory / vložit soubory | Cmd+C / Cmd+V |
| Kopírovat názvy / názvy bez přípony | Cmd+Option+C / Cmd+Option+Shift+C |
| Otevřít nativně | Shift+Enter |
| Otevřít složku v novém tabu / druhém / obou panelech | Cmd+Enter / Cmd+O / Cmd+Shift+O |
| Ukázat ve Finderu | Cmd+Shift+L |
| Vlastnosti | Option+Enter |
| Zpět / vpřed | Cmd+[ / Cmd+] |
| Nadřazená složka v druhém / obou panelech | Cmd+Option+Delete / Cmd+Option+Shift+Delete |
| Kořen | Shift+Delete |
| Přidat záložku / přehled záložek | Cmd+B / Cmd+Shift+B |
| Spočítat velikost výběru / aktuální složky | Cmd+Shift+I |
| Řadit: přípona, název, velikost, datum, práva | Cmd+F3 až Cmd+F7 |
| Zavřít okno | F10 |

## Neaktivní položky a další práce

Odhady níže jsou relativní pracnost, ne časový závazek. Každá položka je v menu přítomná jako neaktivní placeholder.

| Nabídka / položka | Co zbývá | Pracnost |
| --- | --- | --- |
| File / New window | Nezávislé modely oken, správná vazba menu na aktivní okno, ukládání více relací. | Střední |
| File / Toggle Terminal | PTY, terminálový emulátor, změny pracovní složky, interaktivní procesy a jejich životní cyklus. | Vysoká |
| File / Send by email… | Systémový editor zprávy s přílohami a chybami poskytovatelů. Odeslání musí provést uživatel. | Střední |
| File / Batch rename… | Náhled změn, masky/číslování, kolize, bezpečné pořadí a zotavení po chybě. | Vysoká |
| File / Split… a Combine… | Části velkých souborů, průběh, kontrola integrity a chybějících částí, úklid po přerušení. | Střední až vysoká |
| File / Calculate checksum… | Streamování a volba algoritmu, více souborů, export/ověření součtů, přerušení výpočtu. | Střední |
| File / Change permissions… | POSIX režimy a ACL, symlinky, rekurze, náhled zásahů, oprávnění a částečné chyby. | Vysoká |
| File / Change date… | Vytvoření/změna/přístup, časová pásma, dávky a explicitní náhled výsledku. | Střední |
| Mark / Compare folders | Pravidla porovnání, výsledky v panelech, práce s chybějícími a změněnými soubory. | Střední až vysoká |
| View / Show tree view | Líné načítání stromu, synchronizace s tabem, symlinky, přístupnost a velké adresáře. | Vysoká |
| View / Sort by Owner a Group | Načítání a kešování identit, chování na síťových svazcích a úplné sloupce. | Střední |
| View / Customize command bar… | Registr akcí, editor pořadí, zkratky a ukládání konfigurace. | Střední |
| Go / Connect to server… | Protokoly a připojení, autentizace, chybové stavy a ukládání tajemství. Připojené systémové svazky již procházet lze. | Vysoká |
| Go / Show open connections… | Správce spojení, odpojování a synchronizace se systémovými mounty. | Střední až vysoká |
| Go / Android | MTP nebo jiný přenosový backend, zařízení, autorizace a přenosy. | Vysoká |
| Go / Bonjour services | Objevování služeb v lokální síti a návazné protokoly/připojení. | Střední až vysoká |
| Bookmarks / Edit credentials… | Keychain a datový model pro síťová připojení; žádná hesla v běžných preferencích. | Střední až vysoká |

Navazuje [ROADMAP.md](ROADMAP.md). Základní menu nepřidává trvalé mazání, automatické odesílání zpráv ani přepisování existujících cílových souborů.

## Fronta přenosů

File → Transfer queue ovládá pozastavení dalších dávek, zastavení všech přenosů a vyčištění výsledků. Během kopírování/přesunu zůstávají F5, F6 a vložení dostupné pro přidávání do fronty. Další dávky lze odebrat ještě před spuštěním; výsledky posledních 20 dávek jsou v přehledu. Pozastavení fronty nechává právě běžící přenos pokračovat. Přejmenování, mazání a archivy zůstávají během aktivního přenosu zakázané.
