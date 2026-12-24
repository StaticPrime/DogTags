/// Common names, places and office words of some languages, which show how each uses its accented letters (see
/// `AccentedLetters`). Only words with an accent count.
struct AccentedWords {
    enum Alphabet { case western, centralEuropean, turkish }

    let alphabet: Alphabet
    /// The language's code, which says how its small letters become capitals.
    let language: String
    /// How much the language counts among those that share its alphabet.
    let weight: Double
    /// Separated by commas, with nothing around them.
    let words: String

    static let all: [AccentedWords] = [
        // Polish
        AccentedWords(alphabet: .centralEuropean, language: "pl", weight: 1, words: """
            Wiśniewska,Kamiński,Szymański,Kozłowska,Pawłowska,Jabłoński,Stępień,Górska,Wróblewska,Zając,Bąk,Włodarczyk,\
            Sokołowski,Urbańska,Szczepański,Kaźmierczak,Czerwińska,Cieślak,Głowacka,Kołodziej,Ziółkowska,Brzeziński,Michał,\
            Łucja,Bartłomiej,Mirosława,Przemysław,Radosław,Jarosław,Władysława,Elżbieta,Mikołaj,Żaneta,Życie,Świętokrzyskie,\
            Śląsk,Białystok,Częstochowa,Rzeszów,Toruń,Wrocław,Dział,Główny księgowy,Imię,Sprzątaczka,Mężczyzna,Zastępca,\
            Obsługa,Kąt,Ćwik,Gęś,Sędzia,Wąs,Kądziela,Trąba,Pięta,Dębska,Kępa
            """),
        // Czech
        AccentedWords(alphabet: .centralEuropean, language: "cs", weight: 1, words: """
            Novák,Svobodová,Novotný,Procházka,Kučera,Veselý,Horák,Pokorný,Pospíšil,Hájková,Jelínek,Král,Růžičková,Sedláček,\
            Doležalová,Kolář,Navrátil,Čermák,Vaněk,Blažek,Kříž,Kovář,Bartoš,Vlček,Kopecký,Konečný,Malý,Štěpánek,Staněk,\
            Dostál,Šimek,Šťastná,Mareš,Sýkora,Tichý,Vávra,Matoušek,Bláha,Ševčík,Hruška,Mašek,Dušek,Pavlíček,Bureš,Hrubý,\
            Müller,Kratochvíl,Liška,Beránek,Machač,Říha,Janoušek,Bednář,Kašpar,Havlíček,Tůma,Vítek,Tomášek,Žák,Škoda,Čech,\
            Přibyl,Křivánek,Jindřich,Bedřich,Oldřich,Přemysl,Miloš,Luboš,Vojtěch,Alžběta,Markéta,Šimon,Aleš,Rudolfová,\
            Růžena,Drahomíra,Jiřina,Děčín,Ústí nad Labem,Kroměříž,Zlín,Příjmení,Jméno,Oddělení,Výroba,Ředitel,Řidič,Údržba,\
            Nákup,Účetnictví,Třída,Měsíc,Město,Číslo,Pětka,Ondřejová,Dvořáček,Němec
            """),
        // Slovak
        AccentedWords(alphabet: .centralEuropean, language: "sk", weight: 0.8, words: """
            Kováčová,Tóthová,Balážová,Molnár,Szabó,Lukáč,Novákova,Polák,Gajdoš,Krajčí,Hudáková,Oravcová,Švec,Kučerák,Žilka,\
            Ďuriš,Ľuboš,Ľudovít,Ružena,Božena,Žofia,Štefánia,Matúš,Tomáš,Lukáš,Mičko,Bartoš,Sokolík,Vlčko,Hraško,Žitňan,\
            Poľský,Kráľová,Zemplín,Žilina,Trenčín,Banská Bystrica,Piešťany,Ľubovňa,Lučenec,Riaditeľ,Učiteľka,Údržbár,\
            Účtovník,Nákupca,Výroba,Vodič,Zákazník,Hodnôt,Môj,Stĺp,Dĺžka,Päť,Mäso,Kôň,Šťastie
            """),
        // Hungarian
        AccentedWords(alphabet: .centralEuropean, language: "hu", weight: 1, words: """
            Kovács,Tóth,Szabó,Horváth,Molnár,Németh,Takács,Juhász,Mészáros,Oláh,Rácz,Szilágyi,Török,Fehér,Balázs,Gál,Szűcs,\
            Pintér,Orsós,Lukács,Gulyás,Biró,Király,László,Bogdán,Sándor,Váradi,Fülöp,Hegedűs,Deák,Bálint,Pál,Illés,Szőke,\
            Vörös,Bognár,Bodnár,Jónás,Szücs,Hajdú,Halász,Máté,Székely,Gáspár,Pásztor,Dudás,Virág,Orbán,Hegedüs,Novák,Soós,\
            Tamás,Faragó,Borbély,Péter,Márton,Győri,Kőműves,Erdős,Szegő,Hernádi Ernő,Jenő,Dezső,Gergő,Rezső,Bendegúz,Zoltán,\
            István,József,János,Mária,Éva,Erzsébet,Győrgy,Lőrinc,Ödön,Özséb,Őze,Székesfehérvár,Nyíregyháza,Kecskemét,\
            Gyöngyös,Igazgató,Osztály,Beosztás,Név,Szám,Raktáros,Pénztáros,Értékesítő,Gépkezelő,Műszakvezető,Főnök,Tűzoltó,\
            Művezető,Szerelő,Felügyelő
            """),
        // Romanian
        AccentedWords(alphabet: .centralEuropean, language: "ro", weight: 0.8, words: """
            Rădulescu,Gheorghiţă,Şerban,Niţă,Tănase,Drăgulescu,Călinescu,Pârvu,Mănescu,Gavrilă,Neaţă,Căpăţână,Ştefănescu,\
            Crăciun,Cîrstea,Mihăilă,Cătălina,Mădălina,Ştefania,Răzvan,Ionuţ,Luminiţa,Iaşi,Piteşti,Ploieşti,Galaţi,Constanţa,\
            Târgu Mureş,Bacău,Buzău,Brăila,Învăţător,Vânzător,Secţie,Producţie,Numărul,Funcţie,Şofer,Înainte,Întreţinere,\
            Achiziţii
            """),
        // Croatian, Serbian, Bosnian and Slovenian
        AccentedWords(alphabet: .centralEuropean, language: "hr", weight: 1, words: """
            Kovačević,Babić,Marić,Jurić,Kovačić,Knežević,Vuković,Marković,Petrović,Matić,Tomić,Pavlović,Kovač,Božić,\
            Blažević,Grgić,Pavić,Radić,Perić,Filipović,Šarić,Lovrić,Vidović,Perković,Popović,Bošnjak,Jukić,Barišić,Šimić,\
            Đurić,Jovanović,Nikolić,Milošević,Stojanović,Đorđević,Ilić,Stanković,Pešić,Živković,Savić,Todorović,Čović,\
            Hadžić,Begić,Mujić,Hodžić,Delić,Žunić,Ćosić,Ćurić,Šukić,Mešić,Zupančič,Kovačič,Potočnik,Žnidaršič,Božič,Rožman,\
            Žagar,Štrukelj,Jurčič,Miloš,Uroš,Aleš,Matjaž,Blaž,Tomaž,Anže,Špela,Maša,Nataša,Saša,Dušan,Željka,Snježana,Đuro,\
            Vlč,Varaždin,Niš,Čačak,Šabac,Užice,Pančevo,Računovođa,Čistačica,Vozač,Tehničar,Održavanje,Služba,Učitelj,\
            Inženjer,Službenik,Računalništvo,Tajništvo
            """),
        // Turkish
        AccentedWords(alphabet: .turkish, language: "tr", weight: 1, words: """
            Yılmaz,Çelik,Şahin,Yıldız,Yıldırım,Öztürk,Aydın,Özdemir,Doğan,Kılıç,Çetin,Koç,Özkan,Şimşek,Karataş,Çakır,\
            Erdoğan,Güler,Şen,Aktaş,Yalçın,Güneş,Ünal,Gül,Özer,Işık,Avcı,Sarı,Taş,Köse,Yüksel,Ateş,Uçar,Çiftçi,Coşkun,Tunç,\
            Güven,Ertürk,Sönmez,Balcı,Karakuş,Başaran,Ağaoğlu,Eroğlu,Hacıoğlu,Kocaoğlu,Müezzinoğlu,Hüseyin,İsmail,İbrahim,\
            Ömer,Süleyman,Ayşe,Şerife,Özlem,Büşra,Tuğba,Çiğdem,Gülşah,Sıla,Işıl,Nurgül,Uğur,Çağlar,Barış,Oğuz,Gökhan,Şükrü,\
            Rıza,Sıtkı,Yiğit,Doğukan,Beşiktaş,Üsküdar,Kadıköy,Muğla,Ağrı,Iğdır,Çanakkale,Çankırı,Kırşehir,Kütahya,Şanlıurfa,\
            Gümüşhane,Elazığ,Niğde,Tekirdağ,Adı,Soyadı,Bölüm,Görevi,Satın Alma,Üretim,Şoför,Öğretmen,Öğrenci,Bilgi İşlem,\
            Mühendis,Başkan,İnsan Kaynakları,Sağlık,Bakım,Temizlik Görevlisi,Yönetici,Sınıf,Şube,Kayıt,Çalışan
            """),
        // French
        AccentedWords(alphabet: .western, language: "fr", weight: 1, words: """
            Lefèvre,Dupré,André,Hervé,Rémy,Rémi,Andrée,Bénédicte,Céline,Désirée,Édouard,Émilie,Étienne,Frédéric,Geneviève,\
            Gérard,Grégoire,Hélène,Irène,Joël,Léa,Léon,Mickaël,Michèle,Noémie,Raphaël,Régis,René,Sébastien,Stéphane,Théo,\
            Thérèse,Valérie,Véronique,Zoé,Aurélie,Amélie,Agnès,Aimée,Barthélémy,Clémence,Cédric,Danièle,Gisèle,Inès,Jérémy,\
            Mélanie,Solène,Loïc,Maël,Gaël,Maïté,Héloïse,Eloïse,François,Françoise,Besançon,Alençon,Garçon,Leçon,Français,\
            Façade,Bérard,Béranger,Lemaître,Benoît,Forêt,Hôtel,Côté,Rhône,Drôme,Dépôt,Contrôle,Goût,Août,Sûreté,Bûche,\
            Hôtesse,Boîte,Maître,Île,Évry,Nîmes,Saint-Étienne,Sète,Fréjus,Mâcon,Châteauroux,Prévost,Fête,Tête,Crêpe,Être,\
            Employée,Salarié,Société,Sécurité,Qualité,Ingénieur,Secrétaire,Matériel,Réception,Prénom,Numéro,Département,\
            Gérante,Création,Président,Trésorier,Infirmière,Bibliothèque,Ouvrière,Première,Conseillère,Modèle,Règle,Naïma,\
            Aïcha,Noël,Citroën,Cœur,Sœur,Où,Déjà,Voilà,À,Là,Çà,Reçu
            """),
        // German
        AccentedWords(alphabet: .western, language: "de", weight: 1, words: """
            Müller,Schröder,Schäfer,Köhler,Krüger,König,Möller,Krämer,Günther,Böhm,Jäger,Schütz,Förster,Döring,Schöne,\
            Köster,Löffler,Büttner,Hübner,Kühn,Grün,Rößler,Weiß,Strauß,Groß,Preuß,Kreß,Süß,Voß,Bößmann,Jürgen,Günter,Björn,\
            Jörg,Sören,Jörn,Käthe,Bärbel,Götz,Rüdiger,Zürich,Nürnberg,Würzburg,Tübingen,Göttingen,Köthen,Lübeck,Münster,\
            Saarbrücken,Osnabrück,Mönchengladbach,Fürth,Gießen,Straße,Büro,Prüfer,Schüler,Geschäftsleitung,Gebäude,\
            Schlüssel,Äpfel,Ärztin,Öffnung,Überstunden,Übung,Größe,Maß,Fuß,Spaß,Außendienst,Führung,Vertriebsaußendienst,\
            Fräser,Bäcker,Händler,Käufer,Verkäuferin,Näherin,Fahrdienst für Gäste,Tätigkeit,Nächste,Zuständig,Küche,Kürzel,\
            Behörde,Löhne,Österreicher,März
            """),
        // Spanish
        AccentedWords(alphabet: .western, language: "es", weight: 1, words: """
            García,Rodríguez,González,Fernández,López,Martínez,Sánchez,Pérez,Gómez,Martín,Jiménez,Hernández,Díaz,Álvarez,\
            Muñoz,Gutiérrez,Domínguez,Vázquez,Ramírez,Suárez,Núñez,Méndez,Márquez,Ibáñez,Cortés,Garzón,Durán,Beltrán,Galván,\
            Román,Marín,Rincón,Ordóñez,Yáñez,Peña,Zúñiga,Cañas,Acuña,Avilés,José,María,Jesús,Ángel,Ángela,Raúl,Andrés,Ramón,\
            Joaquín,Agustín,Sebastián,Adrián,Iván,Rubén,Víctor,Óscar,Álvaro,Inés,Belén,Asunción,Concepción,Rocío,Mónica,\
            Verónica,Sofía,Lucía,Estefanía,Begoña,Íñigo,Iñaki,Málaga,Córdoba,Cáceres,Jaén,Almería,A Coruña,Logroño,España,\
            México,Bogotá,Medellín,Perú,Panamá,Teléfono,Número,Código,Producción,Administración,Recepción,Técnico,Almacén,\
            Compañía,Oficina de atención,Niño,Año,Señor,Señora,Mañana,Médico,Público,Básico,Más,Está,Sí,Ningún,Algún,\
            Capitán,Subdirección,Pingüino,Agüero,Electrónica
            """),
        // Portuguese
        AccentedWords(alphabet: .western, language: "pt", weight: 1, words: """
            João,Simão,Conceição,Assunção,Gonçalves,Araújo,Magalhães,Guimarães,Simões,Paixão,Brandão,Falcão,Galvão,Leão,\
            Romão,Estêvão,Cristóvão,Sebastião,Brás,Tomás,Nicolás,André,José,Zé,Inês,Mércia,Lúcia,Cláudio,Flávia,Fábio,\
            Patrícia,Letícia,Vinícius,Júlia,Antônia,António,Mônica,Verônica,Ângela,Ângelo,Sérgio,Rogério,Glória,Vitória,\
            Zélia,Célia,Amélia,Noémia,Benício,Açores,Bragança,Lourenço,Moçambique,França,Praça,Serviço,Preço,Segurança,\
            Direção,Recepção,Funções,Operações,Informações,Relações,Eleições,Ações,Situação,Manutenção,Gestão,Condução,\
            Produção,Alimentação,Número,Código,Matrícula,Técnico,Funcionário,Secretária,Escritório,Armazém,Você,Português,\
            Três,Mês,Avô,Avó,Bebê,Saúde,Baú,País,Juíza,Construção,Irmã,Maçã,Manhã,São,Mãe,Pão,Cão,Não,Câmara,Trânsito,\
            Estância,Distância,Ciência,Gerência,Agência,Às
            """),
        // Italian
        AccentedWords(alphabet: .western, language: "it", weight: 0.7, words: """
            Niccolò,Nicolò,Mosè,Noè,Forlì,Cantù,Donà,Carrà,Città,Università,Attività,Contabilità,Società,Qualità,Novità,\
            Libertà,Possibilità,Papà,Lunedì,Martedì,Mercoledì,Giovedì,Venerdì,Così,Però,Può,Farò,Sarà,Più,Virtù,Gioventù,\
            Perché,Poiché,Né,Sé,Caffè,Tè,È,Cioè,Cefalù,Corfù,Patanè,Cirò,Scirè,Barillà,Calabrò,Macrì,Zappalà,Colì,Lodà,\
            Bertè
            """),
        // Danish and Norwegian
        AccentedWords(alphabet: .western, language: "da", weight: 1, words: """
            Sørensen,Jørgensen,Møller,Kjær,Østergaard,Nørgaard,Bøgh,Højer,Løvstrøm,Lønborg,Nygård,Søndergård,Kærgaard,Bæk,\
            Bækgaard,Klæbel,Mørk,Ågård,Åge,Åse,Søren,Jørgen,Jørn,Bjørn,Bjørk,Torbjørn,Asbjørn,Børge,Gøran,Håkon,Håvard,Pål,\
            Kåre,Tårn,Øystein,Øyvind,Øivind,Kjærsti,Sæther,Sætre,Bråten,Strøm,Strømme,Haugsbø,Bø,Rød,Rødland,Ødegård,\
            Ødegaard,Solhøy,Høyland,Tønnesen,Tømmer,Bodø,Tromsø,Ålesund,Tønsberg,Hønefoss,Nærøy,Østfold,Malmø,Køge,\
            Helsingør,Hillerød,Rønne,Næstved,Ålborg,Løn,Køber,Sælger,Lærer,Værksted,Kørsel,Afdeling for økonomi,Økonomi,\
            Rådgiver,Årsløn,Få,Må,På,Også,Første,Fødselsdag,Prøve,Færøerne,Søndag,Lørdag,Rengøring,Tømrer,Kontrollør,\
            Ingeniør,Direktør,Chauffør,Frisør,Blåbær,Æble,Småøer,Smørrebrød,Norsk språk,Sjømann,Høyskole,Skjærgård,\
            Områdeleder,Høyde,Døgnvakt,Nøkkel,Børnehave,Bygård
            """),
        // Swedish and Finnish
        AccentedWords(alphabet: .western, language: "sv", weight: 1, words: """
            Tšaikovski,Åberg,Åkerlund,Åström,Åkesson,Öberg,Östberg,Öhman,Österlund,Sjöberg,Sjögren,Björk,Björklund,Nyström,\
            Engström,Söderberg,Lindström,Löfgren,Nordström,Hägglund,Hedström,Holmström,Bäckström,Strömberg,Fältskog,\
            Håkansson,Mårtensson,Pålsson,Ståhl,Gård,Sandgård,Blåberg,Göran,Björn,Jörgen,Håkan,Mårten,Pär,Sören,Kåre,Åke,Åsa,\
            Märta,Västerås,Örebro,Linköping,Norrköping,Jönköping,Malmö,Göteborg,Gävle,Borås,Umeå,Luleå,Östersund,Skövde,\
            Växjö,Försäljning,Lön,Ekonomiavdelning för inköp,Inköp,Säkerhet,Vård,Sjuksköterska,Lärare,Chaufför,Ingenjör,\
            Städare,Företag,Måndag,Lördag,Söndag,Första,År,Går,Härmed,Känner,Mäkelä,Hämäläinen,Mäkinen,Järvinen,Väisänen,\
            Pöllänen,Räsänen,Leppänen,Hänninen,Kähkönen,Pääkkönen,Särkkä,Jyväskylä,Hämeenlinna,Seinäjoki,Töölö,Päivi,Päivä,\
            Jäsen,Työntekijä,Myyjä,Tehtävä,Yö,Nähtävyys,Käyttäjä,Hyvää,Sähköasentaja
            """),
        // Icelandic and Faroese
        AccentedWords(alphabet: .western, language: "is", weight: 0.6, words: """
            Jónsson,Sigurðsson,Guðmundsson,Björnsson,Gunnarsdóttir,Ólafsson,Magnúsdóttir,Þorsteinsson,Þórsdóttir,\
            Kristjánsson,Stefánsdóttir,Árnason,Pálsson,Guðrún,Sigríður,Ingibjörg,Margrét,Kristín,Jóhann,Þór,Þórunn,\
            Þorgerður,Þröstur,Friðrik,Hörður,Ásta,Ásdís,Örn,Ægir,Sæmundur,Snæfríður,Viðar,Davíð,Hafnarfjörður,Starfsmaður,\
            Maður,Bílstjóri,Verslunarmaður,Þjónn,Sýslumaður,Bæjarstjóri,Nýja,Fríða,Nína,Einarsdóttir,Óðinn,Þórhallur,Týr,\
            Hjúkrunarfræðingur,Lýðveldið,Kýpur,Þýskaland,Eþíópía,Býur,Dýrlæknir,Nýr,Sýning,Skýrsla,Víetnam,Malasía,Jákup,\
            Jógvan,Tórshavn,Føroyar,Klaksvík,Høgni,Rúni,Súsanna,Sjúrður,Bárður,Páll,Eyðun,Tummas á Heygum,Norðoyar,Suðuroy,\
            Miðvágur,Vágar,Íþrótt
            """),
        // Catalan
        AccentedWords(alphabet: .western, language: "ca", weight: 0.4, words: """
            Núria,Mercè,Ramón,Àngels,Òscar,Gàmez,Solà,Farré,Ferré,Bové,Català,València,Història,Glòria,Mònica,Sònia,Víctor,\
            Júlia,Josep Lluís,Fàbregas,Gràcia,Plaça,Força,Barça,Françesc,Lleó,Ramírez,Direcció,Producció,Administració,\
            Atenció,Número,Telèfon,Càrrec,Tècnic,Sèrie,Anglès,Francès,Interès,Més,Demà,Això,Però,Pagès,Raïm,Veïna,Països,\
            Llengües,Qüestió,Següent,Ciència,Potència,Agència
            """),
        // Dutch
        AccentedWords(alphabet: .western, language: "nl", weight: 0.4, words: """
            Daniël,Joël,Michaël,Raphaël,Gabriëlle,Daniëlle,Rafaëla,Noëlle,Chloé,Loïs,Zoë,België,Italië,Azië,Coördinator,\
            Coöperatie,Geïnteresseerd,Reünie,Patiënt,Cliënt,Ruïne,Financiën,Industriële,Beëdigd,Één,Hé,Café,Privé,Crèche,\
            Scène,Enquête,André,René,Müller,Özil
            """),
        // Estonian
        AccentedWords(alphabet: .western, language: "et", weight: 0.4, words: """
            Eesti ja Šveits,Tšehhi,Fidži,Šokolaad,Žürii,Azerbaidžan,Tšekki,Šakki,Tõnu,Jõgi,Kõrgõzstan,Võrk,Nõuandja,Mõis,\
            Sõprus,Lõuna,Põhja,Rõuge,Lõpetaja,Mägi,Pärn,Õunapuu,Sõber,Põld,Võsu,Kõiv,Lõhmus,Rõõm,Ülle,Jüri,Küllike,Märt,\
            Pärnu,Võru,Põlva,Jõhvi,Töötaja,Õpetaja,Müüja,Käsper,Tänav,Kärt,Külli,Sünni,Õie,Vändra,Rätsep
            """),
        // Breton
        AccentedWords(alphabet: .western, language: "br", weight: 0.3, words: """
            Fañch,Viêt Nam,Frañs,Stadoù-Unanet,Gwenaël,Poloñia,Españ,Skolioù,Kêr,Rouañ,Dañvez,Bugalé,Tiegezhioù,Traoù
            """),
        // Friulian
        AccentedWords(alphabet: .western, language: "fur", weight: 0.3, words: """
            Ufizi centrâl,Regjonâl,Citât,Universitât,Ladìn,Perù,Paîs,Israêl,Mês,Pês,Dî,Lûs,Nâf,Generâl,Nazionâl,Culturâl
            """),
        // Albanian
        AccentedWords(alphabet: .western, language: "sq", weight: 0.3, words: """
            Çela,Gëzim,Ilirë,Shpëtim,Përparim,Durrës,Vlorë,Korçë,Tiranë,Shkodër,Prishtinë,Emër,Mbiemër,Punëtor,Shqipëri,\
            Kosovë,Është,Për,Një,Përgjegjës,Zyrë,Çmim,Çdo,Shitës,Sigurimi i jashtëm,Arbër,Zëri,Bëjmë
            """),
        // Irish and Gaelic
        AccentedWords(alphabet: .western, language: "ga", weight: 0.3, words: """
            Seán,Siobhán,Sinéad,Róisín,Pádraig,Ó Briain,Ní Bhriain,Mac Giolla Phádraig,Áine,Éamon,Máire,Tomás,Ciarán,\
            Caoimhín,Dáithí,Gráinne,Órla,Éire,Baile Átha Cliath,Dún Laoghaire,Dónal,Séamus,Úna,Fionnuala Ní Chonaill,Àdhamh,\
            Màiri,Iain Mòr,Sìne,Èirinn,Innis Tìle,Tìr,Sgìre,Rìoghachd,Cìs,Lìn,Eilean Ì,Poblachd na Sìne,Dòmhnall,Mòrag,\
            Seònaid,Ùna
            """),
    ]
}
