PART ATTACHER - bet kokia detale ant bet kokios masinos (BeamNG.drive 0.40)
===========================================================================
Mod author: Kavencki - Giedrius P.        Versija: 1.6 beta
English: README_EN.txt
(c) 2026 Kavencki. Visos teises saugomos. Platinti, perkelti ar skelbti kaip
savo be autoriaus leidimo draudziama.


KALBA / LANGUAGE
-----------------
Lango apacioje "Language / Kalba": English (numatyta), Lietuviu, Deutsch,
Espanol, Italiano, rusu, kinu arba japonu kalba.
Pasirinkimas issaugomas (settings/partAttacher/settings.json).
At the bottom of the window: "Language / Kalba" - English (default), Lithuanian,
German, Spanish, Italian, Russian, Chinese or Japanese.
Vertimai: lua/ge/extensions/partAttacher/lang*.lua
"UI dydis" salia - lango raidziu ir mygtuku dydis (x0.80 - x2.00, pritaikoma
paleidus slankikli; "x1" grazina). Langas visada atsidaro normalaus dydzio.
Didesnis dydis pirma klausia mazame lange ekrano viduryje: per 15 s spausk
"PATVIRTINTI SI DYDI", kitaip grizta ankstesnis dydis.

Kaip naudoti
------------
Lango dalys yra korteles (tabs) virsuje: Detale (1 ir 2 dalys), Idiegta (3),
Pavaros (4), Pakaba (5), Elektronika (6), Pjovimas (7), Kebulas (8), Issaugota (9), Salonas (10), Svoris (11).
Atsiradus perziurai, jos pozicija
(2 dalis) rodoma toje pacioje Detale korteleje virsuje - nieko spausti nereikia.

ATSAUKTI / GRAZINTI (Undo / Redo): lango virsuje, po masinos pavadinimu.
"< Atsaukti" grazina masina, kokia ji buvo pries paskutini mod'o pakeitima
(prideta ar nuimta detale, swap, pjuvis, svoris, elektronika...), "Grazinti >"
ta pakeitima padaro vel. Uzvedus pele matosi, kas bus atsaukta ar grazinta.
Kiekvienai masinai prisimenama iki 30 pakeitimu (kol zaidimas neisjungtas).
Naujas pakeitimas po atsaukimo isvalo "Grazinti" sarasa. Atsaukus "Perkelti",
detale grizta i masina, o jos perziura lieka - ja istrink.

1. Isek i masina, ant kurios nori deti detale.
2. Spausk  Ctrl + Shift + Y  arba ESC > Mods > Part Attacher > "ATIDARYTI PART
   ATTACHER" (arba konsoleje:  partAttacher.toggleWindow() ).
   Klavisa galima pakeisti: Options > Controls > Gameplay > "Part Attacher".
3. "Modelis" - pasirink masina, IS KURIOS imsi detale (bet kuri masina ar mod'as).
   Detales suskirstytos aplankais (Front Bumper, Rear Bumper, Hood...). Arba ieskok.
   Pazymejus "Visose masinose" paieska eina per VISU masinu (ir mod'u) detales:
   pvz. "diffuser" ar "rear seat" (turi buti visi zodziai), prie kiekvienos parasyta
   jos masina. Paspaudus detale pasirenkama jos masina ir ji pati. Pirma karta
   sarasas sudaromas truputi ilgiau (matosi procentai), po to issaugomas ir kita
   karta atsiranda iskart (is naujo skaitomi tik pasikeite failai).
   Megstamos detales: desiniu peles mygtuku ant detales sarase ("Prideti prie
   megstamu") arba tokiu pat mygtuku po sarasu detale idedama i aplanka "Megstamos
   detales" saraso virsuje - bet kurios masinos ar mod'o detales kartu; paspaudus ten
   pasirenkama jos masina ir ji pati. Desiniu peles mygtuku ten (ar mygtuku) isimama.
   Saugoma settings/partAttacher/favorites.json.
   Palaikyk pele ant detales sarase - mazame lange matysi jos issaugota vaizda
   ("Detales vaizdas uzvedus pele"). Nauji vaizdai daromi TIK pazymejus "Daryti
   detaliu vaizdus" (po sarasu; numatyta isjungta, nes fotografavimas strigineja):
   tada uzkraunamos kelios pasirinktos masinos gamyklines konfiguracijos (kiekviena -
   trumpas strigtelejimas) ir nufotografuojamos visos ju detales, o detale be vaizdo
   nufotografuojama uzvedus ant jos pele. Eiga rodoma po sarasu, "Stabdyti" sustabdo.
   "Istrinti vaizdus" istrina issaugotus. Multiplayer'e rodomi tik jau issaugoti vaizdai.
   Detales, kurios ant masinos nieko nedarytu (lemputes, ECU nustatymai - be savo tasku,
   modelio ir irenginiu), sarase nerodomos. Detales be modelio, bet su irenginiais
   (pvz. sunkvezimio oro kompresorius) pazymetos "[tik duomenys]", uzvedus pele
   parasoma, ka jos prideda.
4. "Sukurti detale" - atsiras PERZIUROS detale, kabanti ore virs tavo masinos.
5. Stumdyk X/Y/Z ir pasukimo slankiklius (tiksli reiksme - laukelyje salia
   slankiklio, -/+ = mazas zingsnis). "Donoro vieta" - ten, kur detale butu ant savo originalios masinos.
   Arba pele: "Gizmo (pele)" - Perkelti / Sukti / Dydis uzdeda World Editor'iaus
   gizmo ant perziuros. Tempk jo rodykles (isilgai masinos: sonas, pirmyn / atgal,
   aukstis), ziedus (sukti apie detales asis) ar kubelius (dydis pagal asi, vidurinis
   - viso) kairiuoju peles mygtuku; slankikliai juda kartu. Naujas dydis
   pritaikomas atleidus pele (perziura persikrauna). Jei gizmo nesimato - pazymek
   "Paprastas gizmo": jis nupiesia savo (storos linijos virs visko). Kol gizmo
   rodomas, kairysis peles mygtukas netempia masinu.
6. "PRITVIRTINTI (idiegti i masina)" - perziuros objektas dingsta, o tavo masina
   persikrauna SU ta detale savo jbeam'e. Detale tampa tikra masinos dalimi
   (ne atskira "masina"), privirinama prie artimiausiu tvirtu kebulo tasku sijomis
   tokio ilgio, koks yra tarpas - todel niekas netraukiama ir nelamdoma.
   Po R (reset) detale islieka.
7. "3. Idiegtos detales": "Perkelti" - nuima detale ir vel leidzia ja stumdyti,
   "Nuimti" - pasalina is masinos.

ENGINE SWAP (variklio keitimas)
-------------------------------
1. Isek i masina, kurios varikli nori pakeisti.
2. "Modelis" - masina, IS KURIOS imsi varikli. Sarase atsidaryk aplanka
   ">> VARIKLIO SWAP" - ten visi to modelio varikliai su ~kW, max rpm ir kuru.
   (kW - bazine kreive; turbo / ECU / internals detales prideda daugiau.)
3. "ENGINE SWAP - perziura" - naujas variklis atsiras toje vietoje, kur yra
   senasis (variklio centrai sulyginti). Pastumk / pasuk, jei reikia.
4. "ATLIKTI ENGINE SWAP" - LOGIC SWAP: tavo variklio fizika (blokas, pagalves,
   jungtys su pavaru deze) lieka gamykline, todel niekas nesulus ir nenuskris.
   Is donoro perkeliami visi variklio duomenys: galios / sukimo momento kreive,
   apsukos, inercija, turbo / kompresorius, ECU, internals, garsas (paimti is
   pilnai uzkrautos perziuros). Donoro variklio modelis pakeicia tavo variklio
   modeli (galima isjungti). Pavaru deze lieka tavo, kuras - tavo bako.
   TIUNINGAS: iprastame Parts meniu po varikliu atsiranda DONORO variklio
   slotai (ECU, internals, intake / turbo, kompresorius, N2O) su savo tikrais
   pavadinimais, o Engine eiluteje rodomas donoro variklio pavadinimas - rinkis
   kaip iprastai. Jie ikeliami be fizikos (tik duomenys, garsas ir modelis).
   Pavaru deze, ismetimas, variklio pagalves ir karteris lieka tavo (jie laiko
   bloka).
   Donoro dirzeliu skriemuliai (ir kompresoriaus skriemulys) ateina kartu su
   modeliu ir sukasi pagal apsukas. Jei perziuroje varikli pasuki ar padidini,
   jie ateina kaip nejudantys modeliai (pasukti ir padidinti kartu su varikliu).
   DYDIS: variklio perziuroje yra "Dydis (scale)" / "Dydis atskirai X / Y / Z"
   kaip detalei - didinamas tik modelis (su skriemuliais ir tiuningo
   detalemis), fizika lieka tavo variklio. Idiegta korteleje rodomas dydis.
   "Galia (kW / Nm) pagal dydi" (ijungta, po dydziu): didesnis variklis -
   didesnis turis, sukimo momentas ir galia keiciasi kartu su variklio turiu
   (plotis x ilgis x aukstis: x1.30 = x2.20, x0.80 = x0.51; daugiausia x25).
   Turbo / kompresorius didina kartu, N2O lieka savo galios. Variklio trintis
   ir variklio stabdymas keiciasi kartu, kad mazas variklis vis tiek veiktu
   tusciaja eiga. Isjungus - lieka donoro galia, koks bebutu dydis.
6. ANTRAS VARIKLIS ("PRIDETI KAIP ANTRA VARIKLI" po engine swap mygtuku):
   tavo variklis lieka, pasirinktas atsiranda salia kaip antras (kaip detale su
   fizika: pastumk, pakeisk dydi, PRITVIRTINK). Zaidimo pavaros neleidzia
   dviem varikliams sukti vieno veleno, todel antro variklio sukimo momentas
   (jo kreive su jo ECU, intake, internals) pridedamas prie tavo variklio - abu
   sukasi kartu tomis paciomis apsukomis, tad susideda ir Nm, ir kW (kW = Nm x
   apsukos). Jo trintis, variklio stabdymas ir inercija prisideda irgi.
   Parts meniu jis rodomas kaip "Second engine N" su savo slotais (ECU,
   intake, internals, deze...) - keisk kaip iprastai. Jo turbo / kompresorius,
   N2O ir garsas atskirai neveikia (tavo variklio turbo didina abu), jo deze -
   tik modelis. "Galia pagal dydi" veikia ir jam. Nereikalingas sub detales
   (deze...) nuimk perziuros "Kartu su" sarase.
5. "3. Idiegtos detales": "Perkelti" - grazina sena varikli ir leidzia nauja
   pastumdyti; "Grazinti originalu" - atsaukia swap'a.

GEARBOX SWAP (pavaru dezes keitimas)
------------------------------------
1. "Modelis" - masina, IS KURIOS imsi deze. Aplankas ">> PAVARU DEZES SWAP"
   (rodomas tipas: manual / automatic / dct / cvt / sequential).
2. "GEARBOX SWAP - perziura" -> pastumk, jei reikia -> "ATLIKTI GEARBOX SWAP".
3. "Kartu ijungti universalias pavaras" (rekomenduojama) - kad galia tikrai
   pasiektu ratus su bet kokia deze.
4. DYDIS: perziuroje "Dydis (scale)" / "Dydis atskirai X / Y / Z" - deze ir
   detales po ja (skirstymo deze...) padideja / sumazeja, modelis ir fizika.
   Idiegta korteleje rodomas dydis.

AUTO VIETA IR VEIDRODIS
-----------------------
- "Auto vieta" (1 dalis, ijungta): nauja detale atsiranda ten, kur stovi tavo
  masinos tokia pati detale (buferis ant buferio, kapotas ant kapoto) - slotai
  lyginami be modelio vardo (pickup_bumper_F ~ etk800_bumper_F). 2 dalyje
  mygtukas "Kaip mano masinos detale" grazina i ta vieta.
- "Veidrodine kopija" (2 dalis) ir "Veidrodis" (3 dalis): ta pati detale kitoje
  masinos puseje. Jei donoras turi kitos puses detale (door_FL -> door_FR,
  mirror_L -> mirror_R), imama ji; jei ne - ta pati, pastatyta veidrodiskai.
  Atsiranda perziura: pastumdyk, jei reikia, ir PRITVIRTINK.

DYDIS (scale)
-------------
- 2 dalyje "Dydis (scale)": detale sumazinama arba padidinama (slankikliu x0.1 -
  x5, laukelyje iki x10). Didinama / mazinama apie savo centra - ir modelis, ir
  fizika. "Dydis atskirai X / Y / Z" - plotis, ilgis ir aukstis atskirai (pvz.
  platesnis buferis, bet ne aukstesnis). Atleidus slankikli ar laukeli perziura
  persikrauna; "Tikras dydis" grazina x1. 3 dalyje rodomas dydis (pvz. x1.50
  arba x1.20 / 0.90 / 1.00), Perkelti / Veidrodis / Kopija ji islaiko. Zibintu
  sviesa keiciasi kartu: didesnis zibintas sviecia stipriau (pagal plota), toliau ir
  su didesniu blyksniu. Kiti "props" (pvz. besisukantis svyturelio modelis) lieka
  savo dydzio.
- "Kopija" (2 ir 3 dalyje): dar viena tokia pati detale kaip nauja perziura toje
  pacioje vietoje, tos pacios padeties ir dydzio - pastumdyk ir PRITVIRTINK. 3
  dalyje idiegta detale lieka ant masinos.
- "Kartu su" (2 dalis, po perziura): detales sub-detales (jos slot'u detales) su
  varnelemis. Nuimta varnele - ta detale ir viskas po ja neatvaziuoja nei
  perziuroje, nei masinoje. "Jokiu" - tik pati detale: pvz. remas (frame) be
  kebulo, variklio ir pakabos, o ne visa masina. "Atnaujinti perziura" parodo
  pakeitimus. Veikia ir subframe swap'ui (pvz. be baku ar kablio).
- "Pjauti sia detale" (2 dalis, po perziura): nupjauk perziuros dali plokstuma -
  pvz. atspawnink visa visureigio rema ir palik tik jo prieki. Vieta nuo priekio,
  "Palikti PRIEKI" / "Palikti GALA", galima pasukti; pjuviai susideda (nupjauk ir
  prieki, ir gala - lieka vidurys). Per pjuvi einantys modeliai perpjaunami
  tikrai. Tada stumdyk ir PRITVIRTINK - i masina ateina tik likusi dalis.
  "Nuimti" / "Atkurti visa detale" grazina. Perkelta / nukopijuota detale pjuvi
  islaiko. Galima ir skyle: "Kvadratas", "Apvalus", "Vamzdis" -
  isplaunama tik tai, kas oranzines formos viduje; vieta (nuo priekio, apacios, i
  sona), dydis ir pasukimas nustatomi slankikliais.

DUSLINTUVAS (exhaust)
---------------------
- Pritvirtintas duslintuvas veikia tikrai: dumai, sprogimai (afterfire) ir
  duslintuvo garsas eina is jo galu kaip is tavo masinos savo - kiek ju bebutu
  (ir 2-3 skirtingi vienu metu). last_load.log rasoma "exhaust on mainEngine".

LIVERY (kitos masinos detalems)
-------------------------------
- Tavo masinos livery uzsideda tik ant jos pacios detaliu: kitos masinos detales
  ir priekio swapas jos neturi (ju modeliai savi). Todel 2 dalyje (perziurai) ir
  8 dalyje (priekiui) yra "Livery (donoro)" - donoro masinos savo livery, o 3
  dalyje prie idiegtos detales mygtukas "Livery" (masina persikrauna). Rodoma
  tik jei donoras turi liveriu. last_load.log rasoma "livery ... on N meshes".

SNORKELIS
---------
- Pritvirtintas snorkelis (ar bet kuri detale su oro paemimo taskais) veikia
  tikrai: variklis ima ora ir per ji, todel uzlieja tik tada, kai po vandeniu
  atsiduria ir snorkelio virsus (veikia ir kaip "Tik modelis"). last_load.log
  rasoma "the engine takes its air through it too".

TIK MODELIS (be fizikos, "static mesh")
--------------------------------------
- Varnele "Tik modelis (be fizikos)" 1 dalyje: detale atsiras tik kaip modelis -
  nesveria, nesimusa, nelusta, tik juda kartu su masina. Stumdyk kaip iprasta
  (X/Y/Z, pasukimas) ir spausk PRITVIRTINTI.
- Detales, kuriu modelis kabo ant savo masinos kebulo (radiatorius ir pan.),
  taip rodomos automatiskai - kitaip ju perziura butu nematoma.
- 3 dalyje tokia detale pazymeta "[tik modelis]". Mygtukas "Su fizika" ja
  toje pacioje vietoje pavercia detale su fizika (virtualus tvirtinimas),
  "Tik modelis" - atvirksciai.
- 2 dalyje rodomas perziuros rezimas (TIK MODELIS / su fizika) ir mygtukas jam
  pakeisti. Varnele "Tik modelis" 1 dalyje lieka pazymeta, kol jos nenuimi.
- "Be logikos" (prie idiegtos detales 3 dalyje): lieka tik detales fizika,
  modelis ir kabliukai. Jos valdikliai, pavaru irenginiai, energijos saugyklos ir
  mygtukai nekeliauja i masina - pvz. tempimo strypas is masinos, kuri gaza
  perduoda prikabintai (Trackmaster), nebeperima tavo vilkiko gazo. Kabinasi L
  klavisu kaip ir anksciau. "Su logika" grazina; detale pazymeta "[be logikos]".
  last_load.log rasoma "no logic - left out ..." ir kas buvo palikta.
- Prietaisai: rodykles kabo ant triju tasku; tasku, kuriuos prietaisu detale ima
  is savo masinos panelio ar kebulo, atkeliauja kartu - ten, kur jie buvo toje
  masinoje (last_load.log: "prop nodes of its car brought along"). Atskiras
  prietaisu skydelis (bluebuck_gauges, bolide_gauges...: jis neturi savo tasku,
  tad atsiranda kaip "tik modelis") pasilieka rodykles ir prietaisu ekrana, o
  skaitmeninis ekranas (Vivace Race Gauges digidash) veikia su savo programa ir
  rodomas jau perziuroje (anksciau - "no texture").
- Judancios prideto detales dalys (props: radiatoriaus ventiliatoriai, rodykles,
  svirtys) yra ir juda kartu su detale, kad ir kur ja padetum (zaidimas jas
  piesdavo ten, kur detale yra savo masinoje). last_load.log: "props of added
  parts: N placed". Ekraniniai
  prietaisai (ETK, Lansdale, Bastion...) prideto panelio gauna savo varda, tad
  veikia ir jie, ir tavo masinos savieji, o ju duomenu moduliai (apsukos,
  kuras...) vel randami - ir kebulo ar priekio swap.
- Kabliai is priekabu ar sunkvezimiu, kurie ima valdyma is prie ju prikabintos
  masinos (pvz. B-Series priekinis tempimo kablys: "importInputs" - gazas,
  stabdziai, rankinis - ir "importElectrics" - sviesos, posukiai), ant tavo
  masinos ju visada netenka: kas bebutu prikabinta, tavo masinos nevaldo.
  last_load.log rasoma "coupler input / electrics imports left out".

KABLIAI (fifth wheel, pintle, tow hitch)
---------------------------------------
- Pritvirtintas kablys veikia kaip ant savo masinos: sunkvezimio balnas
  ("Fifth Wheel", us_semi) prikabina puspriekabe, kai po ja privaziuoji atbulas,
  "Pintle Hitch" ir kiti kabliai jungiasi zaidimo kablio mygtuku (L).
  Atkabinti - balno rankena arba radialinis meniu.
- Kablys laikosi ant virtualaus tvirtinimo tik savo tvirtinimo taskuose (bego,
  remo vietose), todel balno plokste pasvyra ir slankioja, kaip ant donoro.
  last_load.log rasoma "hitch fifthwheel_v2, held at its N mount points".
- Kablys veikia tik su fizika: "Tik modelis" detale kablio tasko neturi.
- Gooseneck kabliai (Bolide, MD serija) turi tik 2 savo taskus, o ju modelis
  kabo ant savo masinos remo / platformos tasku. Tokiai detalei modas atsinesa
  kelis tuos taskus (lengvus, nesimusancius), kad modelis matytusi.
- Sunki priekaba tempia per kablio suvirinimus: jei atplysta, pakelk
  "Stiprumas" 2 dalyje arba pazymek "Nesulauzoma".

AERODINAMIKA (sparnai, spoileriai, lupos, spliteriai, difuzoriai)
-----------------------------------------------------------------
- Pritvirtintos detales prispaudimas ir pasipriesinimas veikia kaip ant jos
  masinos: jos aerodinamikos trikampiai lieka.
- Daug BeamNG detaliu dali (kartais visa) prispaudimo turi paslepta ant savo
  masinos kebulo tasku (Scintilla bigwing - ant galinio remo ir priekinio
  buferio, Pessima / Wendover / Midsize bigsplitter, ETKI small spoiler,
  lupos, difuzoriai). Modas tuos taskus atsinesa (po 1 kg, nesimusancius) ir
  privirina prie tavo masinos kebulo toje vietoje - prispaudimas eina i masina
  ten, kur ejo ant donoro.
- Taskas, kuris yra toliau nei 1.2 m nuo tavo masinos kebulo (pvz. sparno
  priekinis balansas uz trumpos masinos nosies), prispaudimo neduoda.
  last_load.log rasoma "downforce points welded to the car".
- "Tik modelis" detale aerodinamikos neturi.

TIK DUOMENYS (be modelio)
-------------------------
- Detales be savo modelio ir tasku, kurios turi tik duomenis (pvz. sunkvezimio
  oro kompresorius - "Air Compressor"), perziuros neturi: paspaudus mygtuka jos
  iskart idiegiamos i masina. Ju irenginiai prijungiami prie tavo variklio
  (variklis gauna reikiamus isejimus). 3 dalyje pazymetos "[tik duomenys]",
  jas galima tik nuimti.
- Kompresoriui reikia oro bako: pridek ir tos pacios masinos "Air Tanks",
  kitaip ekrane parasoma, ko truksta.

TURBO / KOMPRESORIUS (logic)
----------------------------
- Aplankas ">> TURBO / KOMPRESORIUS (logic)": bet kurios masinos turbinos ir
  kompresoriai (pasirink modeli 1 dalyje, pvz. bastion, etk, pickup...).
- "PRITAIKYTI TURBO / KOMPRESORIU": tavo varikliui perkeliami jo duomenys
  (slegis, wastegate, inercija, kreive) ir garsas (svilpimas, BOV, whine).
  Imama ir is jo pod-detaliu (twin turbo ijungiamas kolektoriuje).
- Donoro nustatymai (pvz. Wastegate Pressure) atsiranda iprastame Tuning meniu.
- Veikia ir ant swap'into variklio. Atsaukti: 3 dalyje "Grazinti originalu".

RADIATORIUS (ausinimas, logic)
------------------------------
- Radiatorius beveik vien duomenys (2 mazgai ir modelis, kabantis ant savo
  masinos kebulo), todel atskirai jo atspawninti negalima - perziura nematoma.
- Aplankas ">> RADIATORIUS (ausinimas, logic)": pasirink ir spausk
  "PRITAIKYTI RADIATORIU". Tavo radiatorius ir modelis lieka, varikliui
  perkeliami donoro ausinimo duomenys: plotas, efektyvumas, ausinimo skyscio
  kiekis, ventiliatorius, termostatas. Atsaukti: 3 dalyje "Grazinti originalu".
- Veikia tik varikliams, kuriems skaiciuojama temperatura (thermals).

PAKABA LOGIC (saugiau) - 5 dalis lange
----------------------------------------------
Tavo pakabos geometrija ir fizika lieka (niekas nelus), keiciasi charakteris:
- Pakabu aplanke pasirink donoro pakaba ir spausk "LOGIC: perkelti tik
  charakteri" (paprastas mygtukas po oranziniu) - perkeliami donoro spyruokliu, amortizatoriu ir stabilizatoriaus
  standumai (vidurkiai is jo jbeam, su numatytais kintamaisiais).
- 5 dalyje priekiui ir galui atskirai: prosvaisa (-20..+60 cm, kartu
  prailginami ir amortizatoriu eigos ribotuvai), spyruokles x, amortizatoriai x,
  stabilizatorius x (iki x6; amortizatoriai dar ribojami pagal mazgu mase -
  sunkvezimio amortizatoriai ant lengvos masinos sprogdindavo fizika). "PRITAIKYTI PAKABA" / "Atstatyti".
- Pastaba: lingines spyruokles (tiltai su lingemis) nera "bounded" spyruokles,
  joms prosvaisa / standumas gali neveikti - amortizatoriai ir stabilizatorius veikia.

PAKABOS SWAP (priekine / galine) - tikras geometrijos swap (oranzinis mygtukas)
--------------------------------
1. "Modelis" - masina, IS KURIOS imsi pakaba. Aplankai
   ">> PRIEKINE PAKABA" ir ">> GALINE PAKABA".
2. "... SWAP - perziura" - nauja pakaba atsiras ten, kur yra senoji.
   Pastumk (pvz. Y - kad ratai butu arkose, Z - aukstis).
3. "ATLIKTI PAKABOS SWAP" - sena pakaba su visais savo ratais, stebulemis,
   amortizatoriais, stabdziais ir vairavimu dingsta, idedama nauja.
   Kartu "atsinesami" donoro remo taskai, prie kuriu pakaba buvo prisukta
   (amortizatoriu virsus, lingiu kabliai, vairo deze, diferencialo laikikliai)
   - jie privirinami prie tavo kebulo. Svirtys, tiltas ir amortizatoriai lieka
   judantys, vairo hydros veikia.
   Visas naujos pakabos medis gauna unikalius mazgu ir begiu vardus
   (nesusipina su kebulu) ir nesimusa su savo kebulu - todel nesprogsta.
   Senesne versija padarytam swap'ui 3 dalyje yra mygtukas "PATAISYTI".
4. Jei naujos pakabos velenai nerastu tavo masinos pavaru - automatiskai
   ijungiamos universalios pavaros (pagal 4 dalies nustatymus). Tai ypac
   svarbu LIVE AXLE (tiltams): tilto diferencialas iesko donoro kardano,
   kurio tavo masina neturi.
5. "3. Idiegtos detales": "Perkelti" / "Grazinti originalia".
- ANTRA GALINE ASIS (6 ratai): galines pakabos aplanke spausk "PRIDETI KAIP
  ANTRA GALINE ASI". Tavo galine pakaba lieka, nauja asis atsiranda uz jos ant
  savo virtualaus remo (2 dalyje pastumk Y). Jos ratai gauna savo vardus, o abi
  galines asys varomos universaliomis pavaromis (tarp ju - tarpasinis
  diferencialas; uzrakinamas su "Galinis" locker).
   Anksciau padarytam swap'ui spausk "PATAISYTI" - ijungs ir pavaras, jei reikia.
- DAUGIAU ASIU: po antros galines asies tas pats mygtukas prideda trecia, ketvirta
  ir penkta (iki 5 galiniu asiu, kiekviena dar 1,3 m toliau). Priekines pakabos
  aplanke - "PRIDETI KAIP ANTRA PRIEKINE ASI" (pvz. 8x4 sunkvezimis): ji sukasi su
  vairu savo vairo cilindrais, varoma tik su FWD ar AWD. Jei asis toli uz masinos
  kebulo, ji gali kabeti ir ant pridetos detales su fizika (pvz. ilgo remo) ar
  ant kitos pridetos asies remo. "Grazinti originalia" (3 dalis) nuima kiekviena.
- PRIEKINE KAIP GALINE: priekines pakabos aplanke "NAUDOTI KAIP GALINE PAKABA" -
  pvz. visureigio nepriklausoma pakaba (pickup_desert_suspension_IFS) vietoj
  galinio tilto bekelei. Jos ratai tampa galiniais (RL / RR) ir varomi kaip
  galiniai, vairo cilindrai uzrakinami tiesiai; ijungiamos universalios pavaros.
  Tame paciame aplanke - "PRIDETI KAIP KITA GALINE ASI (..., priekine kaip galine)":
  ta pati pakaba kaip antra, trecia... galine asis (iki 5).
- PAKABOS DYDIS: pakabos perziuroje yra "Dydis (scale)" (arba "Dydis atskirai
  X / Y / Z") - pakaba (svirtys, amortizatoriai, stebules) padideja / sumazeja, o
  ratai ir stabdziai lieka savo dydzio ir tik pasislenka kartu su stebulemis.
  Pvz. tik X - platesne vaze, tik Z - aukstesne pakaba (monster truck). Installed
  sarase prie pakabos rasys jos dydi (pvz. x1.30); "Perkelti" ji pasilieka.
- SUBFRAME SWAP: aplankai ">> PRIEKINIS SUBFRAME" / ">> GALINIS SUBFRAME" -
  visas donoro subframe su viskuo, kas ant jo (pakaba, stebules, ratai), vietoj
  tavo subframe, su visa savo logika. Donoro variklis (vidurinio variklio
  masinos) nededamas - naujus ratus suka tavo variklis per universalias pavaras
  ("Kartu su" sarase ji galima pazymeti - tada atvaziuoja tik kaip detale, neveikia).
  Jei subframe nuemei per Parts meniu, pirma ji grazink. Po to i ta subframe dar
  galima swapinti kitos masinos pakaba (pakabos aplankas) - ji kabinasi ant
  naujojo subframe. Nuemus subframe swap, ir pakaba jame dingsta.
  (Subframe nededamas kaip atskira detale - tada ratai islaksto.)
- Stabilumas: atsinesti donoro remo taskai islaiko donoro mase; jei i ta pati
  kebulo taska eina daug suvirinimu, ju standumas automatiskai sumazinamas
  pagal mazgo mase, o per lengviems mazgams pridedama mases tiek, kiek reikia
  (kitaip fizika "sprogsta" - Instability detected).
- Naujos pakabos spyruokles issitempia per 0,5 s (ne smugiu spawn'o metu).
- Donoro remo taskai ieskomi VISOSE donoro detalese (pvz. desert pakaba
  kabo ant pickup_desert_frame tasku, kuriu iprastas remas neturi). Jei kokio
  tasko nerasta, konsoleje: "donor nodes not found, rows on them dropped".
- HOOK'AI: pakabos taskai, kuriuos donoro remas PRISUKES - laiko bent 3
  paprastos sijos i 3 skirtingus remo taskus (pvz. pickup 4-link svirciu
  priekiniai galai rx1l / rx1r, amortizatoriu virsus rs2l). Tos tvirtinimo
  sijos ir ju remo taskai neatsinesami - hook'a laiko virtualus remas.
  Taskai, laikomi tik 1-2 sijomis (skersine traukle, svirtys), JUDA - ju sijos
  atsinesamos su tiksliu remo tasku, kaip donore. Taip pat atsinesamos
  "darbines" remo sijos (atsokos buferiai, ribotuvai).
- Pakabos perziura suklijuojama standziai (nebesisuka, ratai neskraido).
- VIRTUALUS REMAS (kiekvienam pakabos swap'ui): 8 sunkus nauji mazgai (deze
  aplink hook'us). Visi hook'ai ir atsinesti donoro taskai laikomi visu 8
  kampu, ir TIK sie 8 kampai privirinami prie tavo kebulo (kiekvienas prie
  ~8 kebulo tasku). Pakaba kabo ant savo remo, ne ant kebulo. Remas nematomas (tik fizika),
  pamatyti galima su Ctrl+B (sijos). Pati pakaba (be padangu) ir kebulo
  zona aplink tvirtinimo taskus NIEKADA nesilanksto ir nelusta - svetimo tilto
  svoris nebesuplesys kebulo. Senam swap'ui - "PATAISYTI".
- Naujos pakabos padangos nesimusa su savo kebulu (didesni donoro ratai
  dazniausiai lenda i arkas). Su zeme - kaip iprastai.

UNIVERSALIOS PAVAROS (4 dalis lange)
------------------------------------
Viskas, kas yra UZ pavaru dezes (kardanas, skirstymo deze, diferencialai,
pusasiai), ismetama ir sugeneruojama is naujo pagal tikras ratu vietas:
- Varomi ratai: RWD / FWD / AWD (su centriniu diferencialu ir galios
  paskirstymu priekis/galas).
- Diferencialo tipas: open / lsd / viscous / locked.
- Uzrakinami (locker): priekinis, galinis, centrinis (AWD). Toks diferencialas
  turi 2 rezimus - pasirinktas tipas ir "locked" (abi puses sukasi vienodai).
  Perjungiama vaziuojant: 4 dalyje "Perjungti vaziuojant" (Priekinis / Galinis /
  Centrinis / Visi), zaidimo klavisu "Toggle differential mode" arba zaidimo
  powertrain UI mygtukais.
- Perjungiamas 2WD / 4WD (part-time, tik AWD): vietoj centrinio diferencialo -
  skirstymo deze kaip visureigiuose: 2WD (galas) arba 4WD (priekis ir galas
  sujungti 50 / 50). Pradzioje 2WD. Ant sauso asfalto 4WD posukiuose "stringa".
- Zemoji pavara (low range): papildoma deze po pavaru deze, High (1:1) arba Low
  (santykis 1.5 - 4.5, numatyta 2.72) - letai, bet labai stipriai.
- Viska perjungi vaziuojant: 4 dalyje "Perjungti vaziuojant" - 2WD / 4WD,
  High / Low, Priekinis / Galinis / Centrinis, Visi diferencialai.
- Galutine pavara (final drive). "Nuskaityti dabartine" - paima, kokia yra dabar.
- Veikia su 3 asiu sunkvezimiais (tandem) ir dvigubais ratais (dually).
- Masinos ratu velenai (spindle) prijungiami prie nauju diferencialu.
Taip BET KOKS variklis + BET KOKIA deze + BET KOKIA masina varo ratus.
Pastaba: tai fizika, ne modelis - naujo kardano meso nesimato.

9 DALIS - ISSAUGOTOS MASINOS (kortele "Issaugota")
-----------------------------------------------
- Irasyk pavadinima ir spausk "ISSAUGOTI SIA MASINA": visa masina su viskuo, ka
  pridejai (detales, swap'ai, pavaros, elektronika, spalvos), issaugoma i
  settings/partAttacher/cars/<pavadinimas>.json.
- Sarase apacioje: "Atspawinti" pakeicia masina, kurioje sedi, sia issaugota
  (bet kuriame map'e), "Trinti" (spausti du kartus) istrina.

10 DALIS - SALONAS (kortele "Salonas")
--------------------------------------
Bet kuris vairas, pavaru rankena ar sedyne is bet kurios masinos - i tavo.
1. Kortele "Salonas": pasirink savo vaira, rankena ar sedyne.
2. Sarase apacioje - tokios detales is VISU masinu (ir mod'u), prie kiekvienos jos
   masina. "Filtras" - irasyk masinos ar detales varda (pvz. "etk" ar "sport"). Paspausk
   detale - masina persikrauna su ja. Masinos 1 dalyje rinktis nereikia. Pirma karta
   sarasas sudaromas truputi ilgiau (matosi procentai), po to issaugomas.
Tavo detale lieka - jos taskai, vieta ir logika (vairas sukasi su vairavimu, rankena
juda su pavaromis, sedi ten pat), tik su donoro modeliais, perkeltais i tavo detales
vieta. Donoro vairas pats pasukamas pagal tavo vairo kolonele (sunkvezimio plokscias
vairas lengvojoje stoja kaip tavo vairas). Jei stovi kiek ne ten - pasirink ja dar karta:
"Pataisyti X / Y / Z" pastumia, "Pasvirimas (X)", "Pokrypis (Y)", "Pasukimas (Z)" pasuka
(laipsniais, aplink jos vieta), tada "Pritaikyti vieta". "Grazinti savo" - atsaukia.

MULTIPLAYER (BeamMP)
--------------------
- Modo zip idek i serverio Resources/Client aplanka: is ten ji gauna visi
  zaidejai.
- ServerConfig.toml nustatyk MaxCars = 2 ar daugiau: kol detale statai, jos
  perziura yra atskira masina.
- Kiti zaidejai mato tavo perziuras ir baigta masina (detales, swap'us, pavaras)
  kaip bet kuria pakeista masina.
- Pries jungdamasis Mod Manager isjunk savo vietine Part Attacher kopija, jei ja
  turi (serverio kopija turi tuos pacius failus).

MASINOS ISSAUGOJIMAS
--------------------
- Veikia ir zaidimo iprastas issaugojimas (Vehicle Config > Save): kartu issaugoma
  VISKAS, ka padare mod'as - detales, engine / gearbox / pakabos swap'ai,
  universalios pavaros, logic pakaba, tiuningas, saugos elektronika, spalva.
  Uzsikrauna bet kuriame map'e.
- Svarbu: Part Attacher mod'as turi buti ijungtas (be jo swap'ai neuzsikrauna).

RAKETA (JATO)
-------------
1 dalyje mygtukas "Raketa (JATO)" - pikapo JATO raketa atsiranda kaip perziura: pastatyk,
"Dydis" padidink ar sumazink (didesne raketa stumia stipriau - pagal purkstuko plota - ir
degina ilgiau) ir PRITVIRTINK. Ugnis: laikyk Alt+J (keiciama Options > Controls) arba
Powertrain meniu "JATO". Kuras - kelios sekundes, R (reset) ji papildo.
Reaktyvine masina (4 dalis lange, apacioje - "Reaktyvine masina (raketa su W)"): raketa
dirba nuo gazo kaip 50-uju reaktyvinese masinose - kuo labiau spaudi W, tuo stipriau stumia
(su priekine pavara ar neutralia, atbuline - ne), kartu su varikliu. Nustatyk kura sekundemis
pilna trauka (5 - 600) ir spausk "IJUNGTI / ATNAUJINTI". Alt+J vis tiek uzdega pilnai, R
kura papildo.

LOWRIDER HIDRAULIKA (5 dalis lange, apacioje)
---------------------------------------------
Prie kiekvieno rato atsiranda hidraulinis cilindras salia spyruokles. Nustatyk eiga (cm),
greiti ir standuma, spausk "IJUNGTI / ATNAUJINTI". Vaziuojant: Alt + Numpad 8/2 - priekis
aukstyn / zemyn, 9/3 - galas, 4/6 - pakrypti i kaire / desine, 5/0 - visa masina, Alt +
Space - suolis (visi cilindrai issiskleidzia, kol laikai), Alt + Numpad 7 arba "Maybach
sokis (5 s)" - masina 5 sekundes soka kaip aktyvi pakaba "free driving" rezimu, lygiai,
sklandzia banga mazdaug karta per sekunde (paspaudus dar karta - sustoja). Visi kampai gauna vienoda eiga
ir greiti (nustato trumpiausias cilindras), tad masina kyla ir leidziasi lygiai. Klavisai keiciami Options >
Controls. "Atstatyti auksti" ir R (reset) grazina i vidury.
Zemyn cilindras eina daugiausia puse savo ilgio (trumpas, kaip Sunburst priekyje - maziau
nei nustatyta eiga). Jis turi apsaugini voztuva: niekada nestumia ir netraukia stipriau nei
mazdaug 2,4 karto savo kampo svoris, tad eigos gale (ratas ant atmusejo, kebulas ant zemes)
jis pasiduoda, o ne meto masina atgal aukstyn.
Garsas - zaidimo paties lowrider hidraulikos (Bluebuck, Grand Marshal): kylant uzia siurblys,
leidziantis snypscia isleidimo voztuvas - is bagazines.

EV SWAP - ELEKTROS VARIKLIS (4 dalis lange, apacioje)
----------------------------------------------------
Vidaus degimo variklis tampa zaidimo paties elektros varikliu. Pasirink galia (kW) ir
baterija (kWh), spausk "PADARYTI ELEKTRINE". Visas sukimo momentas iki 35 % didziausiu
apsuku, toliau pastovi galia iki tiek apsuku, kiek turejo senas variklis. Sankaba ir
pavaru deze lieka, kuro bakus pakeicia baterija. Kas dar sukosi nuo variklio
(sunkvezimio oro kompresorius, hidraulinis siurblys) gauna po maza savo elektros
varikli is tos pacios baterijos; N2O, anti-lag ir variklinis stabdys nuimami. "Grazinti vidaus degimo
varikli" viska atstato.

NESUNAIKINAMAS VARIKLIS, SANKABA, RADIATORIUS (4 dalis lange, apacioje)
----------------------------------------------------------------------
Pazymek kuriuos nori ir spausk PRITAIKYTI (masina persikrauna); nuimk varnele ir
PRITAIKYTI - atsaukia.
- "Variklis niekada nesugenda": nei nuo per dideliu apsuku, nei nuo per didelio sukimo
  momento, vandens (hydrolock), perkaitimo (tarpine, ziedai, guoliai, issilydes
  blokas), alyvos trukumo ar smugio. Jo blokas nebesilanksto ir nelusta. Be kuro ar
  isjungus uzdegima jis vis tiek sustoja. Veikia ir elektros varikliui (EV swap).
- "Sankaba niekada neslysta ir nesudega": sankaba atlaiko tris kartus didesni sukimo
  momenta nei stipriausias variklis gali duoti (su galia pagal dydi, antru varikliu ir
  turbo) ir niekada neikaista, nesidevi, nesugenda; pedalu ji vis tiek atsijungia. DCT
  sankabos irgi. Automato hidrotransformatorius slysta kaip iprastai - taip automatas
  pajuda is vietos.
- "Ekstremalus radiatorius - niekada neperkaista": skystis, alyva, blokas ir cilindrai
  niekada neikaista daugiau nei sveikas siltas variklis (skystis 95 C), kad ir kokia
  apkrova, sugadintas radiatorius ar istekejes skystis.

11 DALIS - SVORIS (skirtukas "Svoris")
--------------------------------------
"Viso" - kiek masina sveria (be kuro ir krovinio), kg ir lbs, ir kas ta svori atnese:
tavo masinos detales (atsidaro - sunkiausios pirmos; paslepto savo kebulo detales
irgi sveria), kiekviena prideta detale, kiekvienas swap'as (su savo ratais, stebulem,
stabdziais ir donoro remo taskais), modo pagalbiniai taskai, ir kiek mases pridejo
stabilumo taisymas.
"Pridetos ir pakeistos detales lengvesnes (proc.)" (is karto 40, daugiausia 60):
viskas, ka modas prideda ar pakeicia (pridetos detales, pakabos ir subframe swap'ai,
pavaru dezes swap) - 0 yra donoro svoris. "Tavo masinos detales lengvesnes (proc.)"
(is karto 0, daugiausia 50): detales, kurias masina turejo (kebulas, variklis,
salonas...) - ji greiciau isibegeja ir sustoja; jos pakaba (stebules, svirtys,
spyruokles, amortizatoriai, stabdziai) lieka kaip buvo, todel lengvesne masina sedi
truputi auksciau ir kieciau, kaip tikra masina isemus is jos svori. Abiem atvejais
taskai lengvesni, o sijos tarp ju tiek pat minkstesnes, todel viskas juda taip pat ir
lieka stabilu; padangos ir stebuliu asys lieka savo svorio.
PRITAIKYTI - masina persikrauna; "Grazinti tikra svori" - abu i 0.

ISMETIMAS - DUMAI IR GARSAS (4 dalis lange, apacioje)
----------------------------------------------------
Greiciausiai: nuimk varnele "Originalaus variklio dumai" ir spausk PRITAIKYTI -
tavo masinos savo variklio ismetimas nebeleidzia dumu ir garso, prideti duslintuvai
lieka. Detaliau ("Visi ismetimai (detaliai)"):
kiekvienas masinos ismetimas (nuo variklio, ir kiekvienas prideto duslintuvo) yra
sarase su varnele ir galu skaiciumi. Nuimk varnele nuo to, is kurio nenori dumu ir
garso - pvz. variklio savo ismetimo, kai uzdejai kitus duslintuvus ir dumai ejo ir
is po variklio - ir spausk PRITAIKYTI (masina persikrauna). "Rodyti angas ant
masinos": zalios - ijungti galai, raudonos - isjungti, uzvedus pele ant eilutes jos
galai didesni. Isjungus visus dumu nebus, ismetimo garsas eis is variklio.

GALINIU RATU VAIRAVIMAS (4WS, 5 dalis lange, apacioje)
------------------------------------------------------
Kaip Ibishu Pessima 2.0 ZX AWS: galiniai ratai sukasi kartu su priekiniais. Kiekvienas
galinis ratas su disku gauna savo sukimo asi (kingpin) ir hidraulini vairo strypa,
pakaba ar tiltas lieka vietoje; strypa valdo zaidimo paties "rear wheel steering"
valdiklis. Rezimai: pagal greiti (letai priesinga kryptimi -
mazesnis posukio ratas, greitai ta pacia - stabiliau), kaip Pessima (pagal vairo
kampa), visada priesinga kryptimi arba visada ta pacia (krabas). "Didziausias
kampas" - kiek daugiausia pasisuka galiniai ratai (iki 45 laipsn.; rezimas pagal
greiti greitai vaziuojant ji riboja iki keliu laipsniu). Veikia ir su tiltu, ir su
swap'inta galine pakaba.

SKIRTINGI RATAI KIEKVIENAM KAMPUI (5 dalis lange, apacioje)
-----------------------------------------------------------
Spausk "IJUNGTI" - masina persikrauna, o zaidimo Parts meniu (ESC > Vehicle Config)
prie "Front Wheels" ir "Rear Wheels" atsiranda "- left" ir "- right". Kiekvienam ratui
pasirink savo ratlanki ir padanga (skirtingo dydzio ratai masina pakreips).
"Isjungti" grazina iprastus slotus.

SAUGOS ELEKTRONIKA (6 dalis lange)
----------------------------------
Pazymek, ko reikia, ir spausk "IDIEGTI / ATNAUJINTI" (masina persikrauna):
- ABS - stabdant ratai neuzsiblokuoja (visi ratai).
- Traction control (TC) - nukerta gaza / pristabdo buksuojanti rata.
- Stabilumo kontrole (ESC) - pristabdo ratus, kad masina neslystu ir nesisuktu.
  Nustatymai bendri (ne pagal konkrecia masina).
- 2-step (launch control) - startui laiko pasirinktus apsisukimus: stovint
  laikyk stabdi + pilna gaza, atleisk stabdi.
- Line lock - laiko priekinius stabdzius, galiniai ratai buksuoja (burnout).
Vaziuojant: TC / ESC rezimai (ESC + TC / TC / Off), 2-step ir line lock
ijungiami radialiniame meniu (Vehicle features) arba Options > Controls
klavisais ("Toggle ESC mode", "Toggle Two-Step", "Toggle Line Lock").
Ko masina jau turi pati (savo ESC / TC, 2-step), lieka jos - mod'as to nekeicia.

APSAUGA NUO SUDAUZYMO (nusistovejimas)
--------------------------------------
"Apsauga nuo sudauzymo pirmas 2.5 s" (ijungta pagal nutylejima): po kiekvieno
spawn'o / persikrovimo / R visos masinos sijos 2,5 s nesilanksto ir nelusta,
kol naujos detales nusistovi. Po to grazinama iprasta zalos fizika
(konsoleje: "settle time over, damage back on").

Virtualus tvirtinimas (detales su fizika)
-----------------------------------------
- Detale niekada nevirinama tiesiai prie tavo masinos tasku. Aplink ja
  sukuriami 8 lengvi remo taskai, kurie laiko kiekviena detales taska, ir tik
  jie privirinami prie masinos strukturos (chassis / frame / body, isskirstyta,
  standumas pagal tasku mase). Detale turi savo svori, sijas ir susidurimus -
  bullbar veikia kaip bullbar.
- Detales sijos ir trikampiai i donoro masinos kebula (remas, buferis) ismetami:
  jie nebegali prisikabinti prie tavo masinos tasku tokiais paciais vardais.
- Detales trikampiai, kurie atsiranda kebulo viduje, kebulo nestumia.
- Toli nuo kebulo esanti detale (pvz. balnas ant pakeistos sunkvezimio galines
  pakabos remo) laikosi ir ant pakeistos pakabos remo tasku (jos virtualaus
  remo, atsinesto donoro remo) bei ant anksciau pridetu detaliu su fizika -
  pirma visada ant masinos kebulo, jei jis pasiekiamas. Niekada ant pakabos
  judanciu daliu (asiu, svirciu, ratu). Jei detale niekur nepasiekia, ekrane
  parasoma, kad ji nukris.

Nustatymai
----------
- Suvirinimo tasku: viso suvirinimu; vienam remo taskui - sis skaicius / 3.
- Maks. tarpas: kiek toli detales taskas gali buti nuo kebulo tasko (m).
  Jei rodo "Per toli" - priartink detale arba padidink si skaiciu. Remas
  privirinamas 3 kartus toliau (bent 1 m).
- Stiprumas (N): vienos suvirinimo sijos jega, nuo kurios ji nutruksta;
  lankstytis pradeda nuo puses. Numatyta 40000 (BeamNG savo buferi tvirtina
  28000 N sijomis). "Nesulauzoma" - niekada.
- Be susidurimu: detale nesimus su kitomis masinomis (tik dekoracija).
- Masinos spalva: detale nudazoma tavo masinos spalva.

7 DALIS - MASINOS PJOVIMAS (experimental)
----------------------------------------
Nupjauk dali savo masinos per plokstuma skersai jos:
- "Pjovimo vieta nuo priekio (m)": kur eina plokstuma (ji rodoma oranzine ant
  masinos, raudona rodykle rodo puse, kuri nuimama).
- "Palikti PRIEKI" / "Palikti GALA", tada PJAUTI. Masina persikrauna.
- Kas uz plokstumos, nuimama: sijos, susidurimai, ratai ir detales, kurios visos
  uz jos. Ratas nuimamas arba lieka visas - pagal jo stebule.
- Per pjuvi einantys modeliai (kebulas, salonas) perpjaunami tikrai: modas
  perskaito masinos modelio faila, nuima kas uz plokstumos ir issaugo perpjauta
  modelius i BeamNG.drive/current/settings/partAttacher/cutmeshes/
  <modelis>/<pjuvis>/ tavo vartotojo aplanke (pirmas pjuvis toje vietoje uztrunka sekunde-dvi).
  Pjuvis atviras - matosi kebulo vidus, kaip tikrai perpjautos masinos. Bendro
  aplanko modelis, kurio negalima perpjauti, lieka visas arba nuimamas, jei
  didesne jo dalis uz plokstumos. Tuos failus galima bet kada istrinti.
- Likusius ratus suka universalios pavaros (4 dalis).
- "Ka pjauti": "Visa masina" (kaip iki siol) arba "Tik pasirinktas detales" -
  sarase pazymek detales (pvz. tik buferi ar tik dureles; "Filtras" - pagal
  varda), ir pjuvis paims tik jas. Visa kita lieka sveika, net jei yra uz
  pjuvio. Pjuviai susideda: kiekvienas su savo detalemis (sarase - "(tik N
  detales)", uzvedus pele matosi kurios).
- Pridetos detales ir pakeistos pakabos nepjaunamos: prie pjuvio pridek kitos
  masinos pakaba ar detales. "Atkurti visa masina" atsaukia pjuvi.
- SKYLES: vietoj "Plokstuma" pasirink "Kvadratas", "Apvalus" (rutulys) ar
  "Vamzdis" (pilnaviduris cilindras): viskas formos viduje isplaunama, likusi
  masina lieka (apvali skyle duryse, kvadratas is stogo, vamzdis kiaurai per
  visa kebula). Vieta - "Vieta nuo priekio / nuo apacios / i sona", dydis -
  "Plotis / Ilgis / Aukstis" (kvadratas) arba "Skersmuo" (ir "Vamzdzio ilgis" bei
  kryptis: skersai, isilgai ar statmenai). Oranzinis konturas ant masinos ja
  rodo. Ratas isplaunamas, jei jo centras viduje. Modeliai pjaunami pagal forma
  (apvali skyle lieka apvali), net ir panele, kurios visi taskai uz mazos
  skyles.
- Pasukimas: "Pasukimas aplink vertikale", "Polinkis pirmyn / atgal" ir
  "Pasvirimas i sona" (laipsniais) pasuka kvadrata ar vamzdi aplink jo centra;
  plokstuma sukasi aplink masinos vidury ties pjuviu (du pasukimai: istrizas
  pjuvis). Rutuliui nereikia.
- Keleiviai (zaidimo sedintys zmones) ir kroviniai, perpjauti pusiau, ten kur
  pjauna, isimami is zaidimo krovinio sistemos: ji po puses sekundes vel
  nustatydavo ju spyruokles ir svori ir susprogdindavo masina.
- Modeliu ieskoma masinos aplanke ir bendruose aplankuose, kuriuos zaidimas jai
  ikele (ETK kebulas yra vehicles/common/etk).
- Pjuviai susideda: kiekvienas PJAUTI prideda dar viena (plokstumas ir skyles,
  kiek nori: dvi plokstumos palieka tik vidury). Sarasas po mygtuku juos rodo;
  "Nuimti" nuima viena, "Atkurti visa masina" - visus. Modeliai pjaunami visais
  is karto.
- Skyle per pakabos tvirtinima (amortizatoriaus virsu): rato sukimo taskai, kurie
  ten buvo, perkeliami i artimiausia likusi kebulo taska, tad stabdziai ir
  pavaros vis dar stumia masina (anksciau stume nupjauta taska ir ja susprogdino).
  Pakabos spyruokle ir amortizatorius ten nupjaunami kartu - tas kampas nusileidzia.
- last_load.log rasoma "car cutter: N nodes of the car beyond y ..." arba
  "... inside the hole box / sphere / cyl ...".

8 DALIS - PRIEKIO / KEBULO SWAP (kortele "Kebulas")
-------------------------------------------------
"Tik priekis" - visas kitos masinos priekis ant tavo:
- "Masina (donoras)" pasirink masina. Jos priekio detales surandamos is jos
  standartiniu detaliu (priekinis buferis, jo atrama, sparnai, kapotas, zibintai,
  groteles, ruko zibintai, priekio fascia, radiatoriaus atrama...) - nuimk
  varneles, ko nereikia.
- "SPAWN FRONT END": visos atsiranda kaip VIENA perziura, kiekviena savo vietoje
  kaip ant savo masinos, su savo lempomis ir smulkiomis detalemis. Ji pastatoma
  tavo masinos centre, priekis prie tavo masinos priekio, o su "Auto dydis" -
  tokio pat plocio kaip tavo masinos priekis. Detale korteleje pastumdyk,
  pakeisk dydi ir PRITVIRTINK.
- Idiegiama kaip viena detale ant vieno virtualaus tvirtinimo. "Nuimti savo
  masinos priekio detales" (ijungta) istustina tavo buferio, sparnu, kapoto,
  zibintu ir groteliu vietas kaip Parts meniu; nuemus prieki Idiegta korteleje
  jos grizta. "Perkelti" vel vercia ja perziura.
- Jis gadinasi kaip ant savo masinos: tvirtinimas laiko tik tas vietas, kur jo
  detales buvo prisuktos prie donoro kebulo, todel buferis, sparnai ir kapotas
  avarijoje lankstosi ir lusta. "Stiprumas" 2 dalyje - kaip stipriai laikosi.

"Visas kebulas (body swap)" - visas kitos masinos kebulas ant tavo vaziuokles:
- Isvardijamos jos kebulo detales (kebulas, durys, kapotas, bagazine, buferiai,
  sparnai, zibintai, stiklai, salonas...) - be jos ratu, pakabos, variklio,
  dezes, remo ir bako, kurie lieka nuosalyje.
- Po kiekviena kebulo detale isvardijamos jos detales (durys, kapotas,
  bagazine, buferiai, zibintai, stiklai, salonas...): nuimk varnele nuo
  nereikalingu - jos neatsiras.
- "SPAWN BODY": viena perziura tavo kebulo centre, o su "Auto dydis" - tokio
  pat ilgio ir plocio (ilgis ir plotis atskirai). Detale korteleje pastumdyk,
  pakeisk dydi ir PRITVIRTINK.
- "Paslepti savo masinos kebula" (ijungta): tavo kebulas ir jo detales lieka tik
  kaip remas po nauju - nematomi ir nesimusa; ratai, pakaba, variklis ir vairas
  matosi ir veikia.
- Naujas kebulas laikosi tose vietose, kur ji laike donoro pakaba, variklis ir
  remas, todel lankstosi ir lusta kaip ant savo masinos. Jo zibintai dega su
  tavo masinos sviesomis. Nuemus ji Idiegta korteleje, tavo kebulas vel matosi.

Pastabos
--------
- Automatinis atsaukimas: jei per 20 s po mod'o pakeitimo masina tampa nestabili
  (sprogsta fizika), pakeitimas iskart atsaukiamas ir masina grazinama kokia
  buvo, pastatyta ten, kur stovejo.
- Pritvirtinant masina persikrauna (kaip keiciant detales Parts meniu) -
  sutaisoma ir lieka toje pacioje vietoje.
- Kai kurios detales neturi savo mazgu (tik vizualios, pvz. lipdukai) -
  jas atskirai sukurti negalima, modas apie tai pranes.
- Ratu mazgai suvirinimui nenaudojami.
- Kiti modai: zaidimas visu modu masinos krovimo ir atnaujinimo koda kviecia
  vienas po kito, todel vienas sugedes modas anksciau sustabdydavo visus kitus
  (masina neuzsikrauna, swap'ai nieko nedaro). Dabar Part Attacher tokias
  klaidas sugauna, kad zaidimas veiktu toliau, ir pasako, kuris modas kaltas:
  viena karta zinute, po lango pavadinimu "Klaidingi kiti modai: ..." (uzvedus
  pele - kiekvieno failas ir klaida) ir eilute beamng.log. Jei kas neveikia,
  isjunk ta moda. "Tavo masina neuzsikrove" ten reiskia, kad jos krovima
  sugadino kitas modas.
- Kito modo detale, kurios negalima perskaityti (blogai parasyti duomenys, pvz.
  sugadintas "slotType"), praleidziama atskirai - detaliu sarasas ir swap
  aplankai vis tiek sudaromi - ir jos modas pavadinamas taip pat ("Modo ...
  detale ... sugadinta"). Klaida paciame lange kuri laika rodoma raudonai po
  pavadinimu ("Part Attacher klaida: ..." - atsiusk beamng.log autoriui).
