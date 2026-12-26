# DogTags' printers

DogTags prints on any printer macOS can print to, through the printer's own macOS driver: card printers, inkjets and
laser printers alike. It sets the paper to the card's size for the printer, using the printer's own paper of that size
when it has one and otherwise a custom paper the size of the card with no margins, so badges print at their real size.
In File ▸ Print Badges… (⌘P), the print panel's DogTags section chooses whose badges print, the sides and whether the
artwork runs into the bleed.

File ▸ Print on Sheets… (⌥⌘P) is for office printers. It lays badges out on name badge stock, labels or plain paper at
their real size, from any place on a sheet that's been started, with backs behind their fronts. A printer that prints a
little to one side can be corrected there with Align…: DogTags prints a test page, and four numbers read off it move the
badges. The correction is kept on this Mac, for that printer and that size of paper. A PDF of the sheets isn't corrected.

File ▸ Print History lists what's been sent to a printer from a badge. macOS doesn't say whether each card came out
right, so a card that jammed can be marked there as not printed, or printed again.

## DogTags' own drivers

For some card printers DogTags has a driver of its own. It speaks to the printer directly, in the printer's own language, with
nothing from the maker installed. That's for printers whose maker has no driver for your Mac, or whose driver leaves something
out, such as writing a magnetic stripe. The maker's driver stays the usual way to print where there is one.

These drivers were written from what others have published about the printers' languages. Until someone prints a card with one
and looks at it, DogTags says that it hasn't been tried on a real printer. If you have one of these printers, trying it helps
everyone: print one card, look at it, and say what you see.

## What DogTags knows about printers

DogTags comes with a catalog of card printers. For a printer in it, DogTags can offer the driver's ribbon, black and clear
coat settings in plain words, draw a badge the way the printer prints it, say which driver it needs, and open the maker's
page to get it. DogTags never downloads or installs a driver.

A printer that isn't in the catalog still prints, with its driver's own settings. DogTags just can't say anything about it.

The catalog holds only what's been read in a driver or in something the maker published. Many printers in it have a name, a
maker's page and nothing about their settings, because nobody has read their driver yet. If you have one of them, you can add
what's missing. You don't have to be a programmer, only careful.

## The makers' files

Each maker has a file in `Packages/DogTagsKit/Sources/DogTagsKit/Resources/Printers`, named after it: `idp.json`,
`magicard.json`. Any text editor opens them, though one for plain text is best (TextEdit changes the quotation marks).

A file has the maker's names, then its **drivers**, then its **models**. This one is complete:

```json
{
  "id": "acme",
  "name": "Acme",
  "matches": ["Acme", "Acme Cards"],
  "drivers": [
    { "id": "swift", "name": "Acme Swift", "page": "https://www.example.com/drivers" }
  ],
  "models": [
    { "id": "swift-1", "name": "Swift 1", "matches": ["Swift 1"], "driver": "swift" }
  ]
}
```

The rules of the format are few, and strict:

- Names and text go in straight quotation marks: `"Acme"`. Numbers, `true` and `false` don't.
- Things in a list go in square brackets with commas between them, and none after the last.
- Everything has a name in front of it, spelled exactly as it is here.
- Leave out what you don't know. Makers and models need an `id`, a `name` and `matches`, drivers an `id` and a `name`, and
  settings a `role`, a `keyword` and `choices`.

A file with a mistake in it is left out of the app, so check it as described at the end.

### The maker

| Property | What it is | Example |
|---|---|---|
| `id` | The file's name without `.json`. | `"idp"` |
| `name` | The maker's name as people know it. | `"IDP"` |
| `matches` | The names drivers and printers use for the maker. Capitals, spaces and hyphens don't matter, but only whole words count. | `["Entrust", "Datacard"]` |
| `usbVendors` | The maker's number on USB, to recognize a printer that's plugged in with no driver. System Information shows it under USB as the Vendor ID. | `["0x0C1F"]` |
| `alsoMakesOtherPrinters` | `true` for a maker of office or label printers too. Only the printers listed in the file are then taken for card printers. | `true` |
| `drivers` | The maker's macOS drivers, described next. | |
| `direct` | DogTags' own drivers for the maker's printers, described further down. | |
| `models` | The maker's printers, described after the drivers. | |

### Drivers

| Property | What it is | Example |
|---|---|---|
| `id` | A short name of your own, used by the models below. | `"smart51"` |
| `name` | The driver's name. | `"IDP SMART-21, 31 and 51"` |
| `page` | The maker's own page to get it from. It has to start with `https://`. Open it before you add it, and never use a reseller's page. | `"https://www.example.com/drivers"` |
| `version` | The version you looked at: the `FileVersion` in its description file, not the installer's. A shorter one stands for all that start with it, so `"1.4"` is 1.4.0 and 1.4.1. | `"1.25.353"` |
| `architectures` | What it runs on: `"arm64"` for Apple silicon, `"x86_64"` for Intel. A driver for Intel only needs Rosetta. | `["x86_64"]` |
| `minimumSystem`, `maximumSystem` | The oldest and newest macOS the maker lists. | `"14"`, `"15.4"` |
| `evidence` | How you know: `"printed"` if cards were printed and looked at, `"driver"` if you read it in the driver itself, `"guide"` if the maker says so. | `"driver"` |
| `settings` | The driver's options and what they mean, described below. | |
| `resin` | How the driver decides what prints in resin black. A dot does when its red, green and blue are all at or below the threshold, from 0 (pure black alone) to 254. Leave it out unless you're sure. | `{ "threshold": 55 }` |
| `oneSided`, `twoSided` | The options that make it print one side of a card, and both. Leave them out if you don't know them: the driver's own settings then decide. | `{ "UTDuplex": "1Both" }` |
| `reportsSupplies` | `false` when the ribbon levels the driver reports are made up, so DogTags doesn't repeat them. | `false` |
| `notes` | Things worth knowing that DogTags can't find out by itself: what a setting doesn't do, or why a choice is left out. Each is shown as a heading, so write one short sentence. | `["The driver can’t write a magnetic stripe."]` |

### Models

| Property | What it is | Example |
|---|---|---|
| `id` | A short name of your own. No two in a file are the same. | `"smart-51"` |
| `name` | The printer's name as it's shown. | `"SMART-51"` |
| `brand` | The name on the printer when it isn't its maker's. The printer is then found by this name instead. | `"AlphaCard"` |
| `matches` | What the driver or the printer calls this model. A name that's only a number needs the maker's with it: `"Magicard 300"`. When two models fit, the longer name wins. | `["SMART-51", "SMART-51D"]` |
| `kind` | `"card"` for a card printer, or `"inkjetTray"` for an inkjet with a tray for cards. Left out, it's `"card"`. | `"inkjetTray"` |
| `method` | How it prints: `"dyeSublimation"`, `"retransfer"` (onto a film first), `"resin"` (black or one color only), `"rewritable"` or `"inkjet"`. Left out, it's `"dyeSublimation"`. | `"retransfer"` |
| `dotsPerInch` | Its resolution. Left out, it's 300. | `600` |
| `sides` | `2` if it always turns cards over by itself. Left out, it's 1. | `2` |
| `sidesVary` | `true` if the same printer is sold both one-sided and two-sided and its driver doesn't say which it is. DogTags then goes by what the person printing says. Leave `sides` at 1. | `true` |
| `cards` | The card sizes it takes: `"cr80"` (the usual one), `"cr79"`, `"cr100"`, `"cr50"`, `"id2"`, `"id3"`. Left out, it's `"cr80"`. | `["cr80", "cr79"]` |
| `margin` | The edge it can't print on, in millimeters. Left out, it prints to the edge. | `3` |
| `driver` | The `id` of its driver, above. Leave it out only if the maker has no macOS driver for it, because that's what DogTags will say. | `"smart51"` |
| `direct` | How DogTags prints to it with its own driver, described under *DogTags' own drivers for a maker*. Leave it out if it can't. | `{ "driver": "enduro" }` |
| `evidence`, `notes` | As for drivers. | |

### Settings

A setting ties one of the driver's options to something DogTags understands:

```json
{
  "role": "black",
  "keyword": "SmartResinExtraction",
  "choices": [
    { "id": "BlackDots", "title": "Resin over color", "black": "resinOverColor" },
    { "id": "BlackDotsOnly", "title": "Resin only", "black": "resinOnly" }
  ]
}
```

`keyword` is the driver's word for the option, and each choice's `id` is the driver's word for that choice. Both have to be
exactly what the driver has, capitals included. `title` is what people see, in plain words.

`role` says what the option is for. A driver has each role once at most:

| Role | What it's for | What its choices have to say |
|---|---|---|
| `ribbon` | The ribbon in the printer. | `front` and `back`: what it prints on each side |
| `backColors` | What prints on the back, for a driver that asks about it apart from the front. | `back` |
| `ribbonGrade` | The make of ribbon, when the driver matches colors to it. | |
| `black` | How black prints. | `black` |
| `frontCoat`, `backCoat` | Where the clear coat goes. | `bare`: what it leaves uncoated |
| `quality` | Finer or faster. | |
| `watermark` | The maker's own watermark, printed with the clear coat. | |
| `tray` | Where cards are fed from. | |
| `material` | What the card is made of, for inkjets. | |
| `track1`, `track2`, `track3` | The text for a magnetic stripe. | Nothing: a track has no choices |

What a choice can say:

| Property | What it is | Example |
|---|---|---|
| `front`, `back` | What the ribbon puts on that side: `"color"`, `"resinBlack"`, `"dyeBlack"`, `"overlay"` (the clear coat), `"uv"`, `"metallic"`. | `["color", "resinBlack", "overlay"]` |
| `ink` | About what color a ribbon’s resin is, when it isn’t black. The previews show it. | `"#C4212F"` |
| `black` | `"resinOverColor"`, `"resinOnly"`, or `"color"` when black is mixed from the colors. | `"resinOnly"` |
| `bare` | `"magneticStripe"`, `"chip"` or `"everything"`. An empty list, `[]`, coats the whole card. | `["chip"]` |
| `also` | Other options of the driver that have to be set along with this choice. | `{ "ColorModel": "Premium" }` |

Only the choices in the file are offered, and only those the installed driver has too. If a choice doesn't work, leave it out
and say why in the driver's `notes`.

### DogTags' own drivers for a maker

The programs that speak to printers are part of DogTags. The maker's file only says which printers they're for, and what can be
chosen. So a printer can be added here when it speaks a language DogTags already knows, but a new language can't.

A maker's `direct` list has the drivers. Each is written like one of the maker's macOS drivers above, with one more property:

| Property | What it is | Example |
|---|---|---|
| `language` | The language it speaks: `"magicard"` or `"evolis"`. Every driver in `direct` needs one, and the drivers in `drivers` never have one. | `"magicard"` |

Its `settings` have the same roles as any other driver's. The difference is in the words: each `keyword` and each choice's `id` is
DogTags' own, not the maker's, and the program looks for exactly those. Copy them from another driver in the same file. One that's
made up is taken for the usual choice. The first choice of each setting is the one that's used until someone chooses another. Such a
driver has no `page`, `version` or `resin`, because there's nothing to download and DogTags decides itself what prints in resin.

A model says that DogTags can print to it with its own `direct`:

```json
{
  "id": "rio-pro", "name": "Rio Pro", "matches": ["Rio Pro"], "sidesVary": true, "driver": "ultra",
  "direct": { "driver": "rio-pro", "dialect": "rio-pro", "writesStripe": true, "evidence": "driver" }
}
```

| Property | What it is | Example |
|---|---|---|
| `driver` | The `id` of one of the drivers in the file's `direct` list. It's the only one of these that has to be there. | `"rio-pro"` |
| `dialect` | Which variation of the language it speaks, where a maker's printers don't all speak the same one. Leave it out for the usual one. The words are DogTags' own: use one that another model in the file has. For Magicard they're `"rio-pro"` and `"360"`, and for Evolis `"tattoo"` and `"dualys"`, for those that answer fewer questions. | `"360"` |
| `usbProducts` | The numbers it has on USB, to tell it from the maker's other printers. System Information shows it under USB as the Product ID. Leave it out unless you've seen it there, or a source is sure of it: DogTags then goes by the name the printer gives. With a wrong number here, the printer isn't found. | `["0x4800"]` |
| `writesStripe` | `true` if it can have a part that writes magnetic stripes, and DogTags' driver knows how to use it. It doesn't mean that every one has the part. Left out, it's `false`, and DogTags doesn't offer to write stripes. | `true` |
| `stations` | Where in the printer a chip can be written before the card prints, if it has the part for that: `"contact"` for a chip with gold contacts, `"contactless"` for one that's read through the card. Only list one if DogTags' driver knows how to take a card there. | `["contact"]` |
| `evidence` | How sure it is that DogTags' driver works on this model, apart from what's known of the maker's: `"driver"` if the language was read in a driver for this printer, `"guide"` if it's in something the maker published, and `"printed"` only once someone has printed cards with DogTags' own driver on this very model and looked at them. DogTags says it hasn't been tried until then. | `"driver"` |

Be careful with this one. A printer that's sent the wrong language can print a page of nonsense, waste ribbon or stop until it's
turned off and on. If a printer isn't in the list, that's often on purpose: some makers sold different printers under the same name,
and DogTags can't tell which one you have.

## Finding out what a driver calls things

Once a printer is set up on a Mac, Terminal lists its options. Find the printer's name, then ask for them:

```
lpstat -e
lpoptions -p NAME -l
```

Neither command prints or changes anything. Each line has the driver's word for an option, what people see, and the choices,
with a star at the one that's set:

```
SmartResinExtraction/Resin Extraction: *BlackDots BlackDotsOnly NotUse
```

Here `SmartResinExtraction` is the `keyword`, and `BlackDots` is the `id` of a choice. The driver's description file, in
`/Library/Printers/PPDs/Contents/Resources`, has the same words, along with its `FileVersion`, the `Manufacturer` for the
maker's `matches` and the `NickName` for the model's. It may be compressed: `gunzip -c` followed by the file's name shows it.

Copy these words. Don't guess at them from another printer, even one by the same maker, and don't write down what a choice
does until you've seen it on a card or read it in the maker's own guide.

## Adding a printer

1. Look for the maker's file. If there's none, make one like the example above.
2. If the printer uses a driver that's already there, add a line to `models` with the driver's `id`, and you're done.
3. Otherwise add the driver first, with its `page`. Its settings can wait until someone has read them.
4. Check the file.

## Fixing one

- **DogTags doesn't recognize the printer.** Add what its driver calls it to the model's `matches`.
- **It's taken for another printer.** Give the right one a longer, more exact name in its `matches`.
- **A choice is missing.** Add it to the setting's `choices`, with the driver's word for it as its `id`.
- **A choice doesn't do what it says.** Correct it if you've seen on a card what it does. If it does nothing, take it out
  and add a note.
- **You've printed cards and all of it was right.** Change the driver's and the model's `evidence` to `"printed"`.
- **You've printed cards with DogTags' own driver.** Change the `evidence` inside the model's `direct`, and only for the model you
  have. Look at both sides, the edges, black text, a photo, and the stripe if you wrote one.

## Checking a file

With Xcode installed, this reads every maker's file and says what's wrong with it:

```
swift test --package-path Packages/DogTagsKit --filter PrinterFilesTests
```

A mistake is given with the file and the place in it:

```
idp.json, models › smart-51 › sides: should be from 1 to 2, not 3
```

The same check makes sure that each model's `matches` find that model and not another, that settings say what they have to,
and that notes are short. It can't tell whether a driver does what the file says. For that, print a card and look at it.
