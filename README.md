# DogTags

**ID badges, designed your way.**

DogTags is an ID badge designer for the Mac. Lay out the front and back of a card with text, pictures, shapes and barcodes, stack them in layers with real transparency and blend modes, bring in your list of people, and print everyone's badge or save them as PDF and PNG.

- Front and back of the card, each with its own background, layers and zones
- Text typed right on the card, pictures, shapes and gradients, with opacity, shadows and 17 blend modes
- Snapping, smart guides, rulers and guides for lining things up
- Standard card sizes (CR80, CR79, CR100, CR50, ID-2 and ID-3), event badges and custom sizes, landscape or portrait
- Zones that mark where a magnetic stripe, a contact chip, a slot punch, a signature panel or a hologram patch goes, so artwork can keep clear of them
- Templates of DogTags' own to start from, for workplaces, events, schools and clubs
- One design for everybody: names, numbers, dates and photos kept as records and put in their places on the card
- Records from CSV, TSV, Excel (.xlsx) and OpenDocument (.ods) files, once or kept up to date with the file
- Records straight from a database, only ever reading it: PostgreSQL, MySQL, MariaDB, SQL Server and SQLite files
- Barcodes of 13 kinds, from QR Code and PDF417 to Code 128 and EAN-13
- Artwork that's hard to copy: fine-line patterns, microtext, ghost images and fills that look like a hologram, with previews of the card tilted and under a black light
- Codes signed with a key of your own, and a window that checks them with the camera or a scanner
- Photos from the camera, a file or the Photos library, cropped to the face, with the background taken away if you like, and signatures
- Printing with the card size set for the printer, or on sheets of name badges, labels or plain paper, with a history of who's been printed
- Card printers: resin black kept sharp, a preview of the card as it will print, magnetic stripe data, and a Printer Doctor that says what a printer needs
- DogTags' own drivers for many Magicard printers and older Evolis ones, with nothing to install (not yet tried on a real printer: see [Known limits](#known-limits))
- Smart cards: the chip's own number read into a field, links and text for phones, and sectors of MIFARE Classic cards or files of MIFARE DESFire ones, on a USB card reader
- Apple Wallet passes for everyone, signed with your organization's own certificate (not yet tried on a real iPhone)
- The card as the badge file's icon in the Finder, and both its sides with the space bar

It saves badges as DogTags files (.dogtags), exports badges as PDF, PNG and Apple Wallet passes, and exports records as spreadsheets and text files.

DogTags is free, needs no account and has no tracking. It runs inside Apple's app sandbox, and the only connections it makes to the internet itself are to GitHub, as it opens and when you ask, to see whether there's a new version, and to a database of yours, if you link a badge to one. It runs on Macs with Apple silicon and macOS 14 Sonoma or later. It's written in Swift with AppKit and SwiftUI, and is part of the PuggleSoft family with [PuggleDocs](https://github.com/StaticPrime/PuggleDocs), [PuggleSheets](https://github.com/StaticPrime/PuggleSheets) and [PuggleSlides](https://github.com/StaticPrime/PuggleSlides).

## Features

### Designing

- **The window.** The layers of the side you're on are listed on the left, the card is in the middle, and the inspector is on the right, under the toolbar. The toolbar has Text, Image, Shape, a Front and Back switch and Print (View ▸ Customize Toolbar… changes it), and the window's subtitle names the card and the side shown, as in "CR80 (Standard ID Card) · Front". View ▸ Show Sidebar (⌃⌘S), Show Inspector (⌥⌘I) and Show Toolbar (⌥⌘T) hide and show them. On macOS 26 and later the toolbar, the sidebar and the inspector are Liquid Glass, as macOS draws them, and so is the zoom control that floats over the canvas (on macOS 14 and 15 it's frosted glass, and with Reduce Transparency on it's solid); the card itself always stays solid, so it looks as it will print.
- **Layers.** Everything on a card is a layer: text, a picture, a shape, a barcode, a place for a photo or a signature, a pattern, microtext or a group of them. The list on the left shows the side's layers from the top down, with a group's layers indented under it and small pictures of images, shapes, barcodes, photos' places and most patterns. Select in it as in any list (⌘-click and Shift-click pick several), drag rows up and down to restack them within their group, double-click a row or press Return to rename it, and press Delete to remove what's selected. The eye and padlock on a row hide and lock its layer, and the right-click menu has Rename, Duplicate, Hide, Lock and Delete.
- **The inspector.** With nothing selected it shows the card: its size and orientation, whether it prints on both sides, the background of the side shown, its zones, and the safe area and bleed. With layers selected it shows Arrange (position, size, proportions, rotation on a dial, in 15° steps with Shift, and flips) and Layer (name, opacity, blend mode, shadow, hidden and locked), then what the kind of layer has, such as Text, Shape or Pattern, when every selected layer is that kind, and Print and Show When; a setting that differs between them shows as mixed. Lengths are in the window's units, and a field takes other units too: "1 in", "25.4 mm", "2.5 cm" or "72 pt".
- **Typing on the card.** Double-click a text layer, or select it and press Return, to type right on the card, in the layer's own font, size, color, alignment and spacing, turned as the layer is. A click elsewhere, Escape or ⌘Return finishes. While you type, Undo and Redo work on the typing; once you've finished, it's one undo step. Insert ▸ Text (⇧⌘T) adds a text box and starts typing in it straight away.
- **What prints each layer.** Print, in the inspector, sets layers and groups to print in color or with resin black, for a UV, clear coat or metallic panel, or not at all, and says what happens to them on a printer that can't. Resin black prints solid with sharp edges, which is best for small text and barcodes, and new barcodes start with it. The layers list marks the layers that don't print in color. No printer maker's Mac driver can be told about UV, clear coat or metallic artwork yet, so for now those layers are left out or printed in color, as you choose. DogTags' own driver for Evolis printers prints clear coat layers in their own shape.
- **Selecting.** Click a layer on the card to select it, and Shift-click to add a layer or take one away; a layer is outlined as the pointer passes over it. Drag from an empty part of the canvas to select every layer the box touches (with Shift, they're added). Double-click a group to select inside it, and press Escape to come back out, then again to deselect. Tab and Shift-Tab step through the layers, Edit ▸ Select All (⌘A) selects every layer that can be picked on the card and Deselect All (⇧⌘A) none, and Delete removes what's selected. Hidden and locked layers are picked in the list, not on the card, and a locked one shows a padlock instead of handles. Right-click a layer for Cut, Copy, Paste, Duplicate, Delete, Bring to Front, Send to Back, Group, Ungroup and Lock.
- **Moving, resizing and turning.** Drag a layer to move it: Shift keeps the move straight, and Option drags a copy. Drag a handle to resize it: Shift keeps its proportions (pictures and groups keep theirs anyway, and Shift frees them), and Option resizes from the middle. Drag the knob above the top edge to turn it, in 15° steps with Shift. The arrow keys nudge the selection 0.5 mm, or 5 mm with Shift, and Escape during a drag puts everything back.
- **Lining things up.** As you move a layer, or resize one that sits square to the card, it snaps to the card's edges and middle, the safe area, the guides (while they show and View ▸ Snap to Guides is on) and the edges and middles of the other layers, and pink lines show what it lines up with. Hold ⌘ while dragging to move freely. Arrange ▸ Align lines several layers up on the box around them, or one layer on the card, and Arrange ▸ Distribute spaces three or more out evenly.
- **Rulers and guides.** Rulers along the top and left of the canvas (View ▸ Show Rulers, ⌘R) measure from the card's top-left corner in millimeters or inches, and a line on each marks where the pointer is. Drag out of a ruler to make a guide, horizontal from the top ruler and vertical from the left; drag a guide to move it, and drag it back onto a ruler or off the card to remove it. A guide shows its place as you drag it, and pulls onto the card's edges and middle. Guides are saved in the badge and show on both sides. View ▸ Show Guides (⌘;) shows or hides them, Snap to Guides (⇧⌘;) turns snapping to them on or off, and Clear Guides removes them all.
- **Zoom.** Pinch, or scroll with ⌘ held, to zoom in or out around the pointer, from 25% to 1600%. View ▸ Zoom In (⌘+) and Zoom Out (⌘−) step through the zooms, Actual Size (⌘0) goes to 100%, and Zoom to Fit (⌥⌘0) shows the whole card and keeps it fitted as the window changes size. The zoom control at the bottom of the canvas does the same: −, the zoom (click it to fit) and +.
- **Text, pictures and shapes.** Insert ▸ Text (⇧⌘T), Image… (⇧⌘I) and Shape add them to the side you're on, as the toolbar's buttons do. Shapes are rectangles, rounded rectangles, ovals, lines, triangles, stars and polygons, with a fill and a stroke (solid, dashed or dotted); the inspector sets a rounded rectangle's corners, a star's points and a polygon's sides. Shapes and backgrounds take solid colors or linear and radial gradients, with stops you add and move on a bar, and Insert ▸ Gradient Background puts a gradient behind everything, out to the edge of the bleed. Text has a font and typeface, size, color, alignment across and down, line and letter spacing, case (as typed, uppercase or lowercase), underline and outline, and can shrink to fit its box, down to a minimum size.
- **Pictures.** Drag pictures onto the card from the Finder, Photos or a web page, paste them, or choose Insert ▸ Image…: PNG, JPEG, HEIC, TIFF, GIF, BMP, WebP and PDF. A picture dropped on the card lands where it's dropped (pasted and inserted ones in the middle), at most about two thirds of the card and in its own proportions, and photos stand the right way up. Hold Option as you drop a picture onto an image layer to put it in that layer's place, keeping its frame, or select the layer and click Replace Image… in the inspector. The inspector also sets how a picture sits in its frame (Fill, Fit or Stretch) and its mask (an oval or a rounded rectangle), shows its size and its resolution on the card, and says "May print soft" below 200 dpi; a PDF stays sharp at any size.
- **Transparency and blend modes.** Every layer has its own opacity and blend mode: Normal, Multiply, Screen, Overlay, Darken, Lighten, Color Dodge, Color Burn, Soft Light, Hard Light, Difference, Exclusion, Hue, Saturation, Color, Luminosity and Add (Glow). Pictures keep their own transparency, so a logo with a see-through background sits on the card as it should. A layer can cast a shadow too, with its own color, offset and blur, and a group fades, blends and casts its shadow as a whole.
- **Arranging.** Arrange ▸ Bring to Front (⇧⌘]), Bring Forward (⌥⌘]), Send Backward (⌥⌘[) and Send to Back (⇧⌘[) change the order. Group (⌥⌘G) makes layers move as one, and Ungroup (⌥⇧⌘G) takes them apart again, each still faded, shown and printed as it was in the group. Lock (⌘L) keeps a layer from being moved, resized or turned by accident, and Unlock All (⌥⌘L) frees them all; Hide hides a layer to see what's under it, and Show All Layers brings them all back. Flip Horizontally and Flip Vertically mirror the selection, and Rotate Left and Rotate Right turn it a quarter turn.
- **Copy and paste.** Edit ▸ Copy (⌘C) puts the selected layers on the clipboard three ways: as DogTags layers with their pictures, to paste into any badge; as a PNG of just those layers, for other apps; and as plain text, when there's text among them. Paste (⌘V) puts DogTags layers back where they were copied from (2 mm further on with each paste after that), pictures and picture files as image layers, and text as a text layer. Edit ▸ Duplicate (⌘D) puts copies 2 mm right and down, each just in front of its original.
- **Safe area, bleed and units.** Lines on the card show the safe area (green: where text and anything important should stay) and the bleed (red: how far edge-to-edge artwork should reach past the edge), with View ▸ Show Safe Area and Show Bleed, and the card inspector sets how wide they are. The lines, guides and zones never print. What the View menu shows (rulers, guides, snapping to them, the safe area, the bleed and zones) is kept for new windows and the next time DogTags opens. DogTags ▸ Settings… (⌘,) sets the units for every window, and View ▸ Units for the window in front and the windows opened after it.
- **VoiceOver.** VoiceOver reads the layers on the card where they're drawn, each by its name, its kind, its text and whether it's locked, and pressing one selects it.
- **Undo.** Undo and redo for every change, each named in the Edit menu. A drag is one step, recorded when the mouse comes up, and so are quick nudges in a row and a slider, color well or stepper moved through many values.

### People and their fields

- **Fields.** Fields are what a badge keeps about each person. Data ▸ Edit Fields… adds, renames, reorders and deletes them. Each is one of six kinds: text, a number, a date, a picture, a serial number (with a prefix, a suffix, a number of digits and the next number, given to each record as it's added) or computed (worked out for each person: text combined from other fields, today's date, or a date some years, months and days after another). Renaming a field renames it everywhere on the card; deleting one that's in use says where first.
- **Fields on the card.** Text shows a field by its name in braces, like {Full Name}: type it, or choose Insert Field in the inspector or Insert ▸ Field. A format can follow the name after a bar: {Full Name|upper}, {Number|0000} or {Expires|MMM d, yyyy}. Insert ▸ Photo Placeholder and Signature Placeholder add a place for a photo or a signature, which a picture field fills, square-cornered, or cut to a rounded rectangle or an oval.
- **Records.** The sidebar's Records tab lists the people, each with their photo and a mark once they've been printed. Data ▸ Add Record (⌘K) adds one and puts the keyboard in its first field; Tab goes on to the next. Select a record to see it on the card and its fields in the inspector; select several to change them all at once. Search by any value, drag records to reorder them, and duplicate or delete them from the Data menu or with a right-click.
- **Seeing each person's badge.** The control under the card, Data ▸ Show Next Record (⌥⌘→) and Show Previous Record (⌥⌘←) go through the badges one by one, and Show Design (⌥⌘D) goes back to the fields' names. Whichever is showing, changes to the card are changes to the design, for everyone.
- **Show When.** In the inspector, a layer can be shown only for some people: when a field is, isn't, contains, begins or ends with, comes before or after, or is or isn't empty, by all or any of its conditions. Layers with a rule are marked in the layers list.
- **Problems.** The inspector says what would print wrong for a person, such as an empty field, a missing photo, text that doesn't fit its box or a barcode that can't be made, and printing says it for everyone before it starts.

### Importing and exporting records

- **Import Records.** Data ▸ Import Records… (⌃⌘I), or a file dropped on the Records tab, reads CSV, TSV, Excel (.xlsx) and OpenDocument (.ods) files. A sheet shows each column with some of its values and the field it will go in, already matched by name; choose another, make a new field, or leave the column out. Rows are added as new records, or update the ones with the same value in a field you choose, such as an ID number. It says how many records will be added and changed before anything is, and it's one undo step. Text files from older apps are read in the alphabet they were most likely saved in, which the sheet names and lets you change.
- **Linked files.** Data ▸ Link to File… imports the same way and remembers the file. Refresh Records (⌥⌘R) reads it again and brings the records up to date by the field you chose, keeping their photos and print history. It happens only when you ask. If the file has moved, DogTags asks where it is; if its columns have changed, it asks where they go; and before deleting people who are no longer in it, it says who. If the file has no records in it any more, nothing changes.
- **Databases.** Data ▸ Link to Database… reads people's records straight from a PostgreSQL, MySQL, MariaDB or SQL Server database, or a SQLite file: a table, a view, or a query you type. Fill in the address, the user name and the password, or paste an address that begins with `postgres://` or `mysql://`, then choose what to read from a list that shows the first rows of each. From there on it's the same as a file: the columns are matched to fields, and Refresh Records (⌥⌘R) reads the database again when you ask. Data ▸ Unlink Records lets go of it and, when no other badge uses them, of the connection and its password; Undo brings them back. Columns with pictures or other data that isn't text are left out, and it says which. It reads up to 200,000 rows.
- **DogTags only reads from a database.** It sends one SELECT at a time, turns down what it knows could change something, and has the database refuse changes as well. It can't see what functions made in your own database do, so sign in as a user who may only read.
- **Which databases.** PostgreSQL, MySQL 5.7 and later, MariaDB 10.5 and later, SQL Server 2012 and later and Azure SQL Database, with a user name and password of the database's own, or a Windows account for SQL Server (`DOMAIN\user`). Kerberos, LDAP and Microsoft Entra sign-ins aren't supported. If another app has a SQLite file open, its latest changes may be in a second file, and DogTags asks for the folder so that it can read both.
- **Match Photos.** Data ▸ Match Photos… takes a folder of pictures, or pictures, and pairs each with the person its file is named for, by name or ID number: "Ana Silva.jpg", "silva_ana.png" or "E-00101.heic". A name that could be two people's is left for you to choose. The pairs are shown before anything is added.
- **Export Records.** Data ▸ Export Records… saves the records selected, or all of them, in the same four kinds of file. Pictures aren't in them.

### Photos and signatures

- **Take Photo.** Data ▸ Take Photo… uses the Mac's camera, one that's plugged in, or an iPhone nearby (Continuity Camera), with the photo's place on the card framed over the picture. Space takes the photo; retake it, or move and zoom it in its frame.
- **Choose Photo.** Data ▸ Choose Photo… takes a picture from a file or from the Photos library, and a picture can be dropped on a person in the list or on the photo in the inspector. Photos are framed around the face, and turned the right way up.
- **Edit Picture.** Data ▸ Edit Picture… chooses the part of a picture that shows, centers it on the face, takes its background away or puts it back, or puts another in its place.
- **Signatures.** Data ▸ Draw Signature… is a pad to sign on with a mouse, a pen tablet, or a finger on the trackpad. It's kept as black ink with nothing behind it.

### Barcodes

- **Kinds.** Insert ▸ Barcode has QR Code, Data Matrix, Aztec, PDF417, Code 128, Code 39, Code 93, Codabar, Interleaved 2 of 5, EAN-13, EAN-8, UPC-A and UPC-E. The value is text, a field, or both, and the inspector sets how much damage it can take (for the kinds that can), whether the value shows under the bars, the colors and the quiet zone.
- **Made to scan.** Bars are drawn as shapes, not pictures, and land on whole dots at the printer's resolution. When a value can't be made into the kind chosen, the inspector says why, and for how many people. A barcode that can't be made is never printed as something else.

### Cards

- **Front and back.** Card ▸ Add Back Side gives a badge a back (the item then reads Remove Back Side), as do the toolbar's Back button and the card inspector's "Print on both sides". Card ▸ Front (⌘1) and Back (⌘2) switch between the sides. Each side has its own background, layers and zones.
- **Card sizes.** Card ▸ Card Size has CR80, the standard ID card (85.6 × 53.98 mm), CR79 for adhesive-backed cards, CR100 (oversized), CR50 (key tag strips), ID-2 (A7) and ID-3, all with rounded corners, and event badges of 4 × 3 and 4 × 6 inches, with square ones. Custom Size… asks for a width and height from 10 to 300 mm, and a corner radius, in the window's units; a card taller than it is wide is designed in portrait. Card ▸ Orientation turns the card to landscape or portrait. The card inspector changes all of these too.
- **Zones.** Card ▸ Zones marks, on the side shown, where a magnetic stripe (with three or two tracks), a contact chip or a slot punch goes, each in its standard place, so artwork can keep clear of it. A side has one magnetic stripe, so choosing the other kind swaps them. A signature panel and a hologram patch start near the bottom of the card, and are moved and sized in the card inspector. Zones on the back sit where the thing really is, so a chip zone added to the back sits behind the chip; the slot punch is always centered on the top edge. View ▸ Show Zones shows or hides them.
- **Magnetic stripe.** Card ▸ Magnetic Stripe… sets what the stripe's three tracks hold, for everyone: text, fields, or both, starting from the badge's own fields if you like. It shows what each track comes to for the person on the card and how full it is, and says what can't be written, and for how many people. Whether a stripe can be written depends on the printer and its driver, and the sheet says whether one on this Mac can. When none can, the data stays in the badge and the cards print without it.
- **Smart cards.** Card ▸ Smart Card… sets what goes with each card's chip, for everyone: which field the chip's own number is read into and how it's written, links and text for a phone held to the card (on NTAG 213, 215 and 216 and MIFARE Ultralight cards), what goes in the sectors of MIFARE Classic cards, or what goes in files on MIFARE DESFire cards (EV1, EV2 and EV3), with your own keys. A badge can have messages for phones, sectors or files, one of the three. It says how much room the messages take and which cards have it.
- **Files on DESFire cards.** Newer door systems can look for something of their own in a file on a MIFARE DESFire card, which only your organization's AES keys open. DogTags makes the application and the file if they aren't there, writes each person's own words, and leaves other applications, and files it didn't make, alone. With "Give each card keys of its own", the keys of one card, if somebody gets hold of them, open no other: doors work them out with AN10922 (AES-128) from the card's 7-byte number and then the application's number, last byte first. The Smart Card sheet says which key numbers and how many bytes your doors have to read. DogTags can't put new keys on cards that already have the old ones, and it doesn't write DESFire Light, MIFARE Plus or the first DESFire cards, which have no AES.
- **Encode Smart Cards.** File ▸ Encode Smart Cards… goes through your people with a USB card reader: put a person's card on it, DogTags writes it, reads it back and says it's done, and the next person is up. It notices a card that's somebody else's, going by its number, and one taken away too soon. A DESFire card that gives another number each time is known by what was written on it, while the sheet is open, which can't tell two people with the same words apart. A used card's old messages are cleared away as it's written. For somebody who has nothing to write, the card is left as it is, so use a new one for them. A blank MIFARE Ultralight card is set up for messages the first time, and that can't be undone. DogTags never locks a chip, so anybody with a phone can read the messages on a card, and change them.
- **Chips written in the printer.** An Evolis New Pebble, Dualys, Quantum or Kiosk with a contactless card reader inside can write each card's chip just before the card prints. In Print Directly, turn on "Write each card's chip in the printer first" and choose which reader is the one in the printer. A card whose chip can't be written comes out blank, and DogTags says whose it was. With any other printer, use Encode Smart Cards, and do that first if the chip's number is on the card.
- **Wallet passes.** Card ▸ Wallet Pass… makes a copy of the badge that people keep in Apple Wallet on their iPhone, to show and to scan. Choose the colors, the logo, the photo, the code and what each line says, with fields in braces for what's each person's own, and the date it's good until. It starts from what's on the card, and shows about how the pass will look. A pass doesn't open doors by radio.
- **Exporting passes.** File ▸ Export Wallet Passes… makes a file for each person, or one file with up to 10 passes in it. DogTags doesn't send them: pass them on yourself, and people open them on their iPhone. Passes don't change by themselves, so export and send them again when something does; the new pass takes the old one's place, as long as it's made for the same record, with a certificate for the same Pass Type ID. So does one made from a copy of the badge. When somebody's pass can't be made, such as one with no date to be good until, DogTags lists who and why first.
- **The certificate.** Apple Wallet only takes passes signed with a Pass Type ID certificate, which an organization gets from Apple with a paid Apple Developer Program membership. DogTags uses one that's in your login Keychain, or adds everything in a .p12 file to it. Most are good for a year: passes that people have stay after that, but making more takes a new one. DogTags can't tell when Apple has revoked one.

### Security

These make a badge harder to copy well and easier to check. None of them makes one impossible to copy.

- **Patterns.** Insert ▸ Pattern draws fine artwork of the kind that copiers blur: Fine Lines, Rosette, Ribbon, Frame, Rays, Repeated Words and Copy Mark. The inspector sets the ink (a color, a gradient or a hologram's colors), the lines' width and spacing, how many times the pattern repeats and how far it swings, and Another Variation draws a new one with the same settings. A pattern is worked out from its settings, so it's the same every time and on every Mac, and prints as lines, not a picture. When it's too fine for the printer, Preview as Printed says so. Copy Mark hides a word in what looks like an even tint. Some copiers bring the word out, and others don't.
- **Microtext.** Insert ▸ Microtext runs type too small to read at a glance around the inside of the card or, when that would cross something, around the photo or in a line across. The inspector can run it around its frame, around an oval, along a wave or in lines. It can name fields, like {Full Name}, so each badge has its holder's own. The inspector says how many times the words fit, and Problems says when somebody's don't.
- **Ghost images.** Insert ▸ Ghost Image adds a second, small and faint copy of each person's photo, in one ink and faded at its edges. The Look section makes any picture or photo one, and sets its tone, contrast and edge.
- **Hologram Look.** Insert ▸ Hologram Look adds a shape in a hologram's colors, and any shape, background or pattern can be filled with them, in five sets of colors and four textures. It's ordinary ink that looks like a hologram: the colors move on screen, not on the card. A real hologram is a film that a printer or a person puts on, and Card ▸ Zones marks a place for one. Gradients have ready-made blends of two or three inks too, under Rainbow.
- **Black light and tilting.** View ▸ Preview in Black Light (⌃⌘B) shows the card in a dark room, with its UV layers glowing. View ▸ Preview Tilting (⌃⌘T) tilts it under a light, to see holograms move, metallic layers shine and the clear coat's gloss pass over. Both are only previews. They change nothing in the badge, or in what prints.
- **Signed codes.** Insert ▸ Signed Code… adds a barcode that carries a signature beside its value, and a last day if you like, so a changed or made-up code can be told from a real one. The inspector's Signature section chooses the key and the date field, and says how large the code has to print. A code that should be signed and can't be is left empty, never printed unsigned, and printing and exporting ask first. A signature proves that the code says what was signed. It says nothing about the card or who's holding it: a copied card has a genuine code.
- **Signing keys.** File ▸ Signing Keys makes keys, renames them, backs them up to a file locked with a password, and saves the public half for others to check with. Keys are kept in this Mac's login Keychain, never in a badge, and DogTags doesn't look there until a signature is needed. A lost key that wasn't backed up can't be recovered.
- **Verify Badge.** File ▸ Verify Badge checks a code held up to the camera, in a picture, or read by a handheld scanner that types, and says whether it's genuine, expired, not genuine, signed by a key this Mac doesn't have, or not signed at all. The camera is on only while the window is in front, and nothing it sees is kept.

### Templates

- **New from Template.** File ▸ New (⌘N) starts a blank CR80 card, landscape. File ▸ New from Template… (⇧⌘N) offers blank CR80 cards and event badges, landscape or portrait, then DogTags' own templates by category, each pictured front and back: Employee ID, Visitor Pass, Contractor and Secure Staff Badge under Workplace; Event Badge, Conference Speaker, Volunteer and Backstage Pass under Events; Student ID and Library Card under Education; and Membership Card and Season Pass under Clubs. Choose one, or double-click it, for a new untitled badge made from it, ready to make your own. The templates are drawn with shapes, gradients and text, some with patterns, microtext, ghost images and a hologram's look too, and have fields ready for the people you add or import, with places for their photos.

### Files and output

- **DogTags files.** A badge is saved as a .dogtags file with its pictures inside, so it opens the same on another Mac: the design, the fields and records with their photos, and who's been printed. DogTags saves as you work, as Mac apps do, and File ▸ Duplicate (⇧⌘S), Rename…, Move To… and Revert to Saved work as they do in other Mac apps.
- **Damaged files.** A damaged badge opens with what can still be read of it. One that can't be read at all doesn't open, and DogTags says why: the file isn't a DogTags badge, or it's too damaged to open. When a picture in a badge can't be read, the badge opens anyway, the layers that use it show a gray placeholder, and a sheet says so; Replace Image… in the inspector puts the picture back.
- **In the Finder.** A badge's icon is the front of its card, and the space bar shows both sides and how many people the badge has. Neither shows anyone's details: fields show their names, and signed codes are samples. A file that takes too long or too much memory to draw keeps a plain icon.
- **PDF and PNG.** File ▸ Export as PDF… (⌥⌘E) saves a page for the front, the back or both, with or without the bleed, with text and shapes kept as vectors. Export as PNG… saves the side shown or both sides at 300 or 600 dpi, with the card's rounded corners transparent; both sides go in a folder you choose, as "Name – Front.png" and "Name – Back.png". With records in the badge, either can save the design, the people selected or everyone: in one PDF, a PDF each, or a PNG for each person's sides, named after them. DogTags remembers the bleed and the resolution you chose.

### Printing

- **Print Badges.** File ▸ Print Badges… (⌘P) prints on any printer macOS can print to, through the printer's own macOS driver, a page for each side. DogTags sets the paper size to the card's size for the printer, so badges print at their real size instead of shrunk onto a page: the printer's own paper of that size when it has one, and otherwise a custom paper the size of the card with no margins, turned to match the card. The print panel's DogTags section chooses whose badges print (everyone, the people selected, those not printed yet, or the design on its own), the sides (front, back or both) and whether the artwork runs into the bleed, and a preset keeps the choice.
- **What's missing.** Before printing, DogTags looks for badges with something missing or that won't print right, and lists them person by person: go to one to put it right, or print them all as they are.
- **Card printers.** For a card printer DogTags knows, the print panel has a Card Printer section with the driver's own settings in plain words (the ribbon, how black prints, the clear coat), what will come out differently from the design, and choices the driver says don't go together. Each printer's choices are kept for its next print. When it's known how the driver picks out black, the pages are made at the printer's own dots, so none are blurred on the way. On a printer that doesn't turn cards over, Fronts, Then Backs prints every front, says how to put the cards back in, and prints the backs. With a driver that has settings for a magnetic stripe, each person's card goes with their own data for it; otherwise the panel says the stripe won't be written.
- **Print Directly.** File ▸ Print Directly… (⇧⌘P) prints to some card printers with DogTags' own drivers, so there's nothing to install: Magicard's Enduro and Rio Pro printers and its 100, 300, 360 and 600 families, many of the same printers sold under other names, and Evolis's Tattoo, New Pebble, Dualys, Quantum and Kiosk (and Dualys 3, in black only). [PRINTERS.md](PRINTERS.md) lists them all. It finds printers that are plugged in or already set up in macOS, those that announce themselves on your network when you turn that on, and any you add by address. (One printer can be listed twice, when macOS knows it and it also announces itself.) Choose whose badges print, the ribbon, how black prints and the clear coat, and see the first card as it will print. Each person's magnetic stripe is written in the same pass, on a printer that can. Some printers may keep a stripe from the card before, so DogTags holds back a card that would get somebody else's, and tells you whose it is. When the printer runs out of cards or ribbon and says so, the print waits, tells you what to do and goes on by itself. If a print stops partway through a card, DogTags has that card put out, or asks you to look for it, before anything else prints.
- **Preview as Printed.** View ▸ Preview as Printed (⌃⌘P) shows the card on the canvas as a card printer will make it, for the person shown, while you go on editing. The control beside the zoom chooses the printer, its ribbon and one of the ribbon's panels to look at (View ▸ Show Panel does too), and counts what will print differently from the design: click it to see what, and click a line to select the layer it's about. Zoomed far in, the printer's own dots show. The colors are a fair impression of a printed card, not an exact match.
- **Printer Doctor.** File ▸ Printer Doctor lists this Mac's printers, card printers first, and says how each one is: a driver that's missing, or needs Rosetta, or is for another printer; a printer that's unplugged, paused or out of cards; and what to do about it. Its buttons open the maker's page or System Settings, or copy a command for you to look over. DogTags never runs one or changes a printer. Print Test Card… prints a card that shows how a printer does colors, blacks, thin lines and small type, Save Test Card… keeps it as a badge or a PDF, and Copy Report copies what was found, without serial numbers, addresses or user names, for a message to someone who can help.
- **Card trays and borderless paper.** For other printers, the panel offers the papers the printer lists that are the size of a card, or have no borders, and the badge prints on them at its real size. When a printer has neither, it says what it does have.
- **Print on Sheets.** File ▸ Print on Sheets… (⌥⌘P) lays badges out on an office printer's paper: name badges, labels and business cards on US Letter and A4 sheets, named with the product numbers they fit, or plain paper to cut. Click a place in the preview to start there, on a sheet that's been started. When a printer can't reach the badges at the edges of a sheet, it says how much would be cut off. Backs print behind their fronts, whichever way the paper turns over, with crop marks if you like, and New Sheet… takes the measurements of any other sheet. Save as PDF… makes a file of the pages instead.
- **Align.** When a printer prints a little to one side, Align… prints a test page and asks for a few numbers read off it, then corrects for that printer and that size of paper from then on. Print a test page, or a sheet on plain paper held against the labels, before using good stock.
- **Print History.** File ▸ Print History lists what's been sent to a printer from the badge, who was in it, and which side when it was only one. Choose people to print again, or mark a card that jammed as not printed. It's kept in the badge, and Undo doesn't change it.

[PRINTERS.md](PRINTERS.md) says what DogTags knows about each maker's printers, how it knows, and how to add one.

### Updates

- **Splash screen.** As it opens, DogTags shows its logo while it asks GitHub whether there's a new version. If GitHub hasn't answered within 5 seconds, DogTags opens without waiting for it.
- **Check for Updates.** DogTags ▸ Check for Updates…, under About DogTags, asks GitHub at once (a copy from the App Store asks the App Store). A new version shows in the banner and DogTags asks whether to install it; otherwise it says DogTags is up to date, or that the check went unanswered.
- **Automatic Updates.** DogTags ▸ Settings… (⌘,), on unless you turn it off. When DogTags opens and there's a new version, the splash screen says "DogTags is Updating" with a bar showing the download as it arrives, then an "Updating…" bar showing macOS's installer putting it in place, and the new version opens, with any badges that were waiting to open. macOS asks for an administrator's password to install it, as DogTags is installed for everyone on the Mac. Cancelling the download or the password dialog opens DogTags as it is, and that version isn't installed by itself again; the banner offers it instead.
- **Update banner.** With Automatic Updates off, a banner under the toolbar of each badge's window says when a new version is available. **Click Here** downloads and installs it the same way, then closes the open badges (saving them) and opens them again in the new version. **Dismiss** hides the banner until DogTags next opens.
- **Checked before it's installed.** An update is installed only if it's the file the release describes (its size and SHA-256), signed by the same developer as the copy that's running, and notarized by Apple.
- **App Store.** A copy from the App Store is kept up to date by the App Store. When the App Store has a new version, the banner says so, and Click Here opens DogTags' page there.

DogTags never opens by itself when you log in. If macOS reopens it after a restart, because it was open before, it opens as it does any other time.

Help ▸ Keyboard Shortcuts (⌘/) lists every keyboard shortcut, the ones on the card included.

## Privacy

Your badges, the people in them and their photos stay on your Mac, in the files you save. DogTags has no account, no analytics and no tracking.

The keys you sign codes with are kept in your login Keychain, and are never put in a badge. A key's backup is a file you make yourself, locked with a password of yours.

A .dogtags file holds the records and photos of everyone in it, and what goes on their magnetic stripes, and isn't encrypted: keep it, and the files you export, as carefully as the list they came from. DogTags takes the place a picture was taken out of it as it's added. Faces and backgrounds are found by macOS on your Mac. The camera is on only while Take Photo is open, or Verify Badge is in front, and macOS asks you before DogTags first uses it. Nothing Verify Badge sees is kept. Choosing from the Photos library uses macOS's own picker, which gives DogTags only the pictures you choose. A linked spreadsheet or database is read when you ask, and never changed.

The keys to sectors and files of smart cards are kept in your login Keychain too, by name, and are never put in a badge. DogTags doesn't back them up, and a lost key can't be recovered, so keep them written down somewhere safe. Set up new DESFire cards somewhere private: their first keys can be overheard by radio as they're written. With "Give each card keys of its own", that only gives away one card.

A badge linked to a database holds only what it reads and the database's name, such as "staff in hr", its kind and which column goes in which field. The address, the user name and what's read are kept in this Mac's preferences, and the password in your login Keychain, if you leave "Remember in the Keychain" on. On another Mac, Refresh Records asks for them. DogTags connects to a database only when you link a badge to it, or choose Refresh Records, and unless you choose otherwise the connection is encrypted and the server has to prove who it is. Many servers use a certificate they made themselves, which your Mac doesn't trust. "Encrypted, whichever server answers" takes those too, but then somebody in between could answer instead, and get the password and everybody's records. Without encryption, anybody on the way may read them. Give DogTags a user name of its own that may only read, so that nobody can change anything with it. A SQLite file is only read, and nothing is written beside it.

A Wallet pass holds what you put on it: names, a photo, a code. Its file isn't encrypted, so send each one only to the person it's for. Signing passes happens on your Mac, with the certificate's key in your Keychain, and nothing is sent to Apple.

The only connections DogTags makes to the internet itself are the update check, and to a database you link a badge to, if it isn't on your own network. As it opens, and when you choose Check for Updates…, it reads a small file from GitHub that describes the newest release; if you install that version, the installer comes from GitHub too. The check sends nothing about you or your badges. A copy from the App Store asks the App Store instead. Printing goes through macOS to the printer you choose. Print Directly sends badges straight to the printer you choose, over USB or your own network, and, like most card printers' own drivers, it doesn't encrypt what it sends over the network. DogTags looks for printers on your network only while Print Directly is open and you've turned that on, and macOS asks you first. To say what a printer can do and what it needs, DogTags reads the printers macOS has set up, their drivers and what's plugged in, and sends none of it anywhere.

## Requirements

- A Mac with Apple silicon
- macOS 14 Sonoma or later
- Xcode 26 or later, to build it (developed with Xcode 27.2, Swift 6)

## Building and running

Open `DogTags.xcodeproj` in Xcode and run the **DogTags** scheme. Or, from the command line:

```sh
xcodebuild -project DogTags.xcodeproj -scheme DogTags -configuration Debug \
  -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/DogTags.app
```

The app is sandboxed. The update installer inside it (`UpdateInstaller.xpc`, built by the UpdateInstaller target) isn't, since it installs updates in /Applications, which the sandbox can't change. Debug builds are signed to run on the Mac that built them, unless `Config/Signing.xcconfig` (which Git ignores) names a team, as `Config/Debug.xcconfig` describes; that signs the update installer (`Config/UpdateInstaller.xcconfig`) and the two Finder extensions (`Config/Finder.xcconfig`) too. Releases are signed by `Tools/make-installer.sh`. Debug builds don't update themselves.

The app icon is drawn by `Tools/make-icons.swift`:

```sh
swift Tools/make-icons.swift DogTags/Resources/Assets.xcassets/AppIcon.appiconset
```

### Installer

```sh
Tools/make-installer.sh
```

This builds `build/DogTags.pkg`, which installs DogTags.app in /Applications for all users (macOS asks for an administrator's password). The app runs on Macs with Apple silicon and macOS 14 or later, and Installer won't put it on an Intel Mac.

A local build is ad-hoc signed and the installer is unsigned. That's fine on the Mac that built it, but a copy that arrives by download, email or AirDrop is blocked the first time: the user has to click **Open Anyway** in System Settings ▸ Privacy & Security. To sign with a Developer ID and have Apple notarize the installer, set the variables described at the top of `Tools/make-installer.sh` before running it. Releases built on GitHub are signed and notarized this way when the repository has the Developer ID secrets (see below).

### Releasing a new version

Versions are MAJOR.MINOR.FIX. To release the next one, run this on `main`, up to date with GitHub and with everything committed:

```sh
Tools/release.sh            # a fix:          1.2.3 → 1.2.4
Tools/release.sh minor      # a minor update: 1.2.3 → 1.3.0
Tools/release.sh major      # a major update: 1.2.3 → 2.0.0
```

The script raises the version and the build number in the Xcode project, commits "Release version 1.2.4", tags it `v1.2.4` and pushes both. The tag starts the Release workflow on GitHub, which builds the installer with `Tools/make-installer.sh` and publishes it as a GitHub release. The installer keeps the same name in every release, so https://github.com/StaticPrime/DogTags/releases/latest/download/DogTags.pkg always downloads the newest one. `Tools/release.sh --dry-run` shows the next version without changing anything. The workflow doesn't run the tests, so run them (Tests, below) before releasing.

Each release also gets `update.json`, which describes the installer (its version, build, minimum macOS, address, size and SHA-256). DogTags reads https://github.com/StaticPrime/DogTags/releases/latest/download/update.json as it opens, to find new versions. Only a signed and notarized release can update copies already installed: the update installer turns down anything else.

To sign and notarize releases, add these secrets under the repository's Settings ▸ Secrets and variables ▸ Actions. Without them, releases are published unsigned, with a warning on the run.

| Secret | What it holds |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | A .p12 file with the "Developer ID Application" and "Developer ID Installer" certificates and their private keys, base64-encoded (`base64 -i DeveloperID.p12 \| pbcopy`) |
| `DEVELOPER_ID_P12_PASSWORD` | The .p12 file's password |
| `NOTARY_API_KEY` | The text of an App Store Connect API key file (`AuthKey_….p8`), used to notarize |
| `NOTARY_KEY_ID` | That key's ID |
| `NOTARY_ISSUER_ID` | The issuer ID shown above the keys in App Store Connect |

## Tests

DogTagsKit, the package with the badge model, the .dogtags format and the renderer, has its own unit tests (Swift Testing): arranging, aligning, flipping, turning and grouping layers; the model, and the numbers a damaged file can hold; reading and writing .dogtags files, damaged, cut-short and re-zipped ones among them; ZIP reading and writing, with zip bombs turned down; drawing (opacity, blend modes, gradients, shadows, shapes, pictures, text and its fitting, and PDF and PNG output); every template; where zones go on a card; fields, formats, computed values, rules and what would print wrong; reading and writing CSV, TSV, .xlsx and .ods files, and importing, updating and refreshing from them; matching photos to people; every kind of barcode, read back with macOS's own barcode reader where it can read the kind; photos, faces' frames and signatures; the places on every sheet, with corrections; reading printers' drivers, damaged ones among them, and every file in the catalog of printers; which dots of a card go to which panel of a ribbon; what's wrong with a printer; magnetic stripes, bit by bit; security patterns, microtext, hologram fills and the card under other light; signed codes, with ones changed in every way a forger might try; what a query may do, and each kind of database server, played by scripts that answer slowly, wrongly and with nonsense; DESFire cards, with the ones pulled away halfway, against commands another program made; and Wallet passes, whose files and signatures are read back. Tests that time something count the work done, so a busy Mac doesn't fail them. The update check lives there too, as PuggleUpdate, with tests of its own: versions, `update.json`, the App Store's answer, when to install, the installer's progress and who signed a package, among them the command that installs updates, run without an administrator, which must turn down an unsigned package.

```sh
swift test --package-path Packages/DogTagsKit
```

Tests against real database servers are skipped unless an environment variable says where one is. Use servers made for this and nothing else, since the tests make tables and databases in them:

- `DOGTAGS_TEST_POSTGRES`, such as `postgres://postgres:password@127.0.0.1:55411/postgres`, and `DOGTAGS_TEST_POSTGRES_AUTHORITY`, the file with the certificate that signed the server's, to try encryption too
- `DOGTAGS_TEST_MYSQL` and `DOGTAGS_TEST_MARIADB`, such as `mysql://root:password@127.0.0.1:55420`
- `DOGTAGS_TEST_SQLSERVER`, such as `127.0.0.1:55430:password` for the user `sa`, and `DOGTAGS_TEST_SQLSERVER_CERTIFICATE`, the server's certificate, if it was given one

Debug builds also include an end-to-end self-test that drives a real badge window with real key and mouse events, as a person would, and prints a `SELFTEST PASS` or `SELFTEST FAIL` line for each check. It covers File ▸ New; Insert ▸ Text and typing on the card, with its undo and redo; a rectangle moved with a ⌘-drag, resized by a corner handle and turned in 15° steps with Shift; the marquee, Group and Ungroup, clicks, Shift-clicks and Escape; nudges, quick ones making one undo step; guides dragged out of the top ruler, moved, dragged back onto it, undone and redone; Add Back Side, ⌘1 and ⌘2; card size and orientation and their undo; pictures dropped on the card, sized by their pixels and stored once; saving, closing, opening again and Revert; a file that isn't a badge; a badge with a missing picture, and its sheet; PDF and PNG exports; printing to a PDF file; New from Template; showing people on the card one after another, editing with one shown, a person's photo, and saving and opening a badge with its records and print history; importing a file, adding someone by hand with Tab between fields, and undoing it; printing everyone on cards and on sheets, to PDF files, with the prints in the history; and a pattern, microtext, a hologram's look and a signed code from the Insert menu, with the signed badge, exported as a picture, found genuine by Verify Badge and a changed one not. Build the Debug app (Building and running, above), then:

```sh
build/DerivedData/Build/Products/Debug/DogTags.app/Contents/MacOS/DogTags -DTSelfTest YES -ApplePersistenceIgnoreState YES
```

It ends with `SELFTEST DONE n passed, m failed` and quits with 0 when every check passes, and 1 otherwise; if something hangs, it stops by itself after two minutes. Like a person using it, it needs DogTags to be the active app, so leave the Mac alone while it runs: if another app keeps the keyboard for 10 seconds, the test stops with a failure. Its files go in a folder of their own in the app's temporary folder and are deleted at the end, and it prints only to PDF files, never to a printer.

Other debug launch arguments:

- **To start from.** `-DTSample YES` fills new badges with a sample design, front and back, and `-DTSampleRecords 120` with the same design made for people, and 120 invented ones (`-DTSidebarTab records` shows their list, and `-DTShowRecord 3` the third on the card). `-DTOpenFile name.dogtags` opens a file from the app's temporary folder. `-DTTemplateSamples YES` adds the sample badge to New from Template, under two categories.
- **Pictures of the window.** `-DTSnapshot name.png` saves a picture of the badge's window (or of the About window) to the app's temporary folder and quits; `-DTSnapshotPrint YES` prints it too, in base64, for when that folder can't be read from outside. Combine it with `-DTWindowWidth 1200`, `-DTWindowHeight 800`, `-DTZoom 4` (400%), `-DTSide back`, `-DTSelect 2` (the second layer from the back), `-DTAppearance dark` (or `light`), `-DTHideSidebar YES`, `-DTHideInspector YES` and `-DTShowAbout YES`, which opens the About window. `-DTBehind colors` (or `dark`) puts a window of colors under the pictured one, to show the glass, and `-DTFrostedGlass YES` shows the glass as macOS 14 and 15 do.
- **The canvas.** `-DTOverlays all` (or `none`) turns every overlay on (or off), and `-DTUnits inches` shows inches, both for that run only. `-DTEditText 4` starts typing into the fourth layer from the back, and `-DTDropHighlight YES` lights the card up as if pictures were dragged over it. With `-DTSample YES`, `-DTCanvasPose several` shows several layers selected, one of them locked, and a hover outline; `drag` a move snapped to the guide; and `inside` a layer selected inside a group. `-DTCanvasPerf YES` times dragging a layer over 150 others, then quits. `-DTPreview badger` shows Preview as Printed for an invented printer (`several` for more than one, `turns` for one that may turn cards over), with `-DTPreviewPanel resinBlack` for one panel and `-DTPreviewDetails YES` for what will print differently.
- **The panels.** `-DTInspectorImage YES` adds a cropped, masked picture and selects it, `-DTInspectorSelect 4,5` selects several layers, counted as `-DTSelect` counts, `-DTInspectorScroll 400` scrolls the inspector down 400 points, and `-DTInspectorShowPanes YES` opens the sidebar and the inspector if an earlier run left them closed. With `-DTSample YES`, `-DTPanelsDemo groups` groups two layers, hides one and locks another; `rename` starts renaming the top layer; `card` makes a custom-size card with a signature panel and a hologram patch; `many` adds 150 shapes and a picture, and times changes to the bottom layer; and `selftest` checks the layers list (restacking, renaming, Return, Escape, Delete, clicks and the right-click menu) and the card inspector's rules, printing `SidebarDemo:` lines, then quits, with 1 if anything was wrong. `-DTInspectorCheck YES` runs the inspector's edits on the badge shown and undoes them, printing `InspectorCheck:` lines, then quits, with 1 if anything was wrong (with `-DTSnapshot` too, the snapshot quits instead).
- **Other windows.** `-DTOutputOptions name.png` pictures the PDF and PNG export options and the print panel's section, and `-DTExportPNGSheet YES` (with `-DTSnapshot`) opens Export as PNG's sheet. `-DTTemplateChooser name.png` pictures New from Template, with `-DTTemplateKeys right,down,return` pressing keys there first and `-DTTemplateChoose 3` opening its third choice, and `-DTShortcuts name.png` pictures Keyboard Shortcuts. These save to the app's temporary folder and quit; `-DTSnapshotPrint YES` prints the picture in base64 too.
- **Checks.** These print a line for each thing they check and quit, with 1 if anything was wrong. Use them one at a time.
  - `-DTCanvasCheck YES` (with `-DTSample YES`) drives the canvas with made-up clicks, drags and keys, as designed and as printed, and undoes what it did.
  - `-DTLightCheck YES` (with `-DTSample YES`) runs only the canvas check's steps for the black light and tilting, and checks that neither changes what's printed, exported or copied.
  - `-DTCommandsCheck YES` (with `-DTSample YES`) runs the Edit, Insert, Arrange and Card commands and the toolbar, checking what each does, its undo name and its menu item; it pastes only on a private pasteboard.
  - `-DTMenuCheck YES` (with `-DTSample YES`) checks the menu bar: no two items with the same shortcut, every shortcut typed on a US keyboard choosing its own item, the standard menus and items there, something to carry out every command, and titles in Title Case.
  - `-DTDocumentCheck YES` checks untitled names, saving and reading back, Revert, damaged files, the missing-picture sheet and saving a large badge in the background through AppKit's document code (add `-ShowsSplash NO` to start sooner).
  - `-DTPrintToFile name.pdf` prints the badge through the real print operation to a PDF in the app's temporary folder, never to a printer, and checks the paper it chose and the pages (one a side, each the card's size), and how paper is matched on made-up paper lists. `-DTPrintSides front|back|both` and `-DTPrintBleed YES` choose what prints, `-DTPrintStock badge4x3` with `-DTPrintOrientation portrait` prints a blank card of that kind instead, and `-DTSnapshotPrint YES` prints the PDF in base64 too.
  - `-DTExportCheck YES` makes the PDF exports, with and without the bleed, and each side's PNGs at 300 and 600 dpi, and checks their sizes, resolutions and transparent corners.
  - `-DTRecordsCheck YES` works the records list and inspector, importing, exporting, linking and refreshing, and matching photos, on files of its own. `-DTRecordsCheckOnly "link"` runs one section, and `-DTRecordsSheet import` (or `update`, `link`, `match` and others) opens a sheet on made-up files, for a snapshot.
  - `-DTFieldsCheck YES` works Edit Fields, Insert Field and the inspector's Barcode, Placeholder and Show When sections, and `-DTFieldsSnapshots YES` pictures them.
  - `-DTPhotosCheck YES` checks every way a picture gets into a record, with a drawing in place of the camera: it never turns a camera on or opens the Photos library. `-DTPhotosSnapshots YES` pictures the sheets.
  - `-DTPrintCheck YES` prints badges and sheets to PDF files through the app's own commands, with no panels, and reads them back: who's on each page, where, the backs, the alignment and the history, and prints to invented card printers. `-DTPrintCheckOnly sheets,history,cards,signed` runs some sections, and `-DTPrintSnapshots YES` pictures the screens.
  - `-DTStripeCheck YES` works the Magnetic Stripe sheet and the inspector's Print section, and `-DTStripeSnapshots YES` pictures them.
  - `-DTKeysCheck YES` works Signing Keys, Insert ▸ Signed Code…, the inspector's Signature section and what printing and exporting ask, and `-DTVerifyCheck YES` works Verify Badge, with drawn badges held up to a stand-in for the camera. Launched with any `-DT…` flag, DogTags keeps keys in memory and never touches the Keychain. `-DTKeysOnly store,files` and `-DTVerifyOnly camera` run some sections, and `-DTKeysSnapshots all` and `-DTVerifySnapshots all` picture them.
  - `-DTDoctorCheck YES` shows Printer Doctor every problem it knows, on invented printers and on each in the catalog, and `-DTDoctorDemo all` pictures the window.
  - `-DTDirectCheck YES` works Print Directly with invented printers: whole batches, printers that run out, jam and hang up, and what the history says after. `Tools/check-direct.sh <DogTags.app>` runs it with the ports it needs to send whole batches to virtual printers, in about 45 minutes. `-DTChipsCheck YES` works Smart Card and Encode Smart Cards on simulated cards, DESFire ones too. `-DTDevicesCheck YES` checks finding and reaching printers; `Tools/check-devices.sh <DogTags.app>` runs it with the virtual printers it needs. Launched with any `-DT…` flag, DogTags finds no real printer or card reader and reaches only this Mac's own ports.
  - `-DTDatabaseCheck YES` works Link to Database and Refresh Records with a stand-in for each kind of server and SQLite files of its own, and `-DTDatabaseSnapshots all` pictures the sheets. `Tools/database-files.swift` makes the files for `-DTDatabaseOnly outside`, which checks what the sandbox lets DogTags read. `-DTDatabaseOnly servers` works the sheets against real servers, with nothing in them but invented people: `Tools/database-servers.swift` starts them on this Mac, with PostgreSQL 18 from Homebrew and the others in Docker, and stops them after.
  - `-DTPassCheck YES` works Wallet Pass and Export Wallet Passes with certificates made up on the spot, and `-DTPassSnapshots all` pictures the sheets.
  - `Tools/check-finder.sh <DogTags.app>` checks the two Finder extensions without the Finder: good badges at every size, damaged ones, and ones made to take long or a lot of memory. With badges of your own after the app, it makes pictures of those, and `PICTURES=<folder>` keeps them.
  - `Tools/check-card-pages.sh <DogTags.app> <printer.ppd>` puts the pages for a card printer through macOS's own print filters, and compares every dot a driver would be given to the ones the app made. It only writes files.

To try Print Directly without a printer, `swift run --package-path Packages/DogTagsKit virtual-card-printer --language evolis --folder ~/Desktop/cards` stands in for one at 127.0.0.1: add it in Print Directly by that address, and each side it's sent becomes a picture in the folder. `--language magicard` makes it a Magicard, and `--help` lists what else it can play, such as running out of cards.

For updates: `-UpdateDemo splash|downloading|waiting|installing|restarting|banner|appstore` shows that part of updating with made-up values and no network (combine `banner` with `-DTSnapshot`), and `-UpdateDemo relaunch` opens a new copy of the app and quits, as the end of an update does. `-UpdateFeedURL <address of an update.json>` makes a debug build check there (a server on this Mac can serve one over plain HTTP); with `-UpdateDryRun YES` too, the update installer only checks the downloaded package, as it does before asking for a password, then the installation is acted out without the password dialog (nothing is installed) and the app opens a new copy of itself, as it does after a real update. `-UpdateAppStoreBundleID <bundle identifier>` asks the App Store about that app instead, as a copy from the App Store would. `-ShowsSplash NO` opens without the splash screen, as the self-test and snapshots do.

## Project layout

```
DogTags/                  the app
  App/                    main.swift, the app delegate, the debug launch options, the sample design and the
                          end-to-end self-test
  Document/               the badge document and the document controller, printing a badge, and the document check
  Editor/                 DesignController (every change, and undo), EditorState (what the panels watch), the
                          clipboard, and bringing pictures in
  Records/                the records list and inspector, importing, exporting, linked files and matching photos
  Databases/              Link to Database, the connections that are remembered, and refreshing from one
  Fields/                 Edit Fields, Insert Field, and what the rules say
  Photos/                 the camera, choosing and cropping pictures, faces and backgrounds, and signatures
  Canvas/                 the card canvas: drawing, the handles, the mouse and keyboard, typing on the card,
                          snapping, guides, the rulers, the zoom control, overlays, drops, VoiceOver, and the
                          canvas check
  Preview/                the card as it will be printed, in a black light and tilted, and the controls and details
                          that go with it
  Sidebar/                the layers list
  Inspector/              the inspector: the card, and the Arrange, Layer, Text, Shape, Image, Look, Pattern,
                          Microtext, Barcode, Placeholder, Print and Show When sections
  Stripe/                 the Magnetic Stripe sheet
  Chips/                  smart cards: card readers, the Smart Card sheet and Encode Smart Cards
  Security/               signing keys and the keys to cards, where they're kept, their window and sheets, and Verify Badge
  Wallet/                 Wallet Pass, Export Wallet Passes, and the certificates they're signed with
  Printing/               printing on the card's own paper and on sheets, card printers and their settings, looking at
                          the printers there are, aligning one, what would print wrong, the print history, the
                          PDF and PNG exports, and the output checks
  Direct/                 Print Directly: its sheet, and cards sent one after another
  Devices/                finding card printers, and reaching them over USB, the network or a macOS queue
  Doctor/                 Printer Doctor
  UI/                     the window, its toolbar and commands, the menu bar and its check, the template chooser,
                          the custom size sheet, the shortcuts panel, glass, About, Acceptable Use and Settings
  Updates/                the update check, the splash screen and the update banner
  Resources/              the asset catalog (the app icon, and the logo the About window and the splash screen show)
Packages/DogTagsKit/      the badge model, the .dogtags format and the renderer, and PuggleUpdate (no UI)
  Sources/DogTagsKit/
    Model/                the design, its sides and layers, fills, colors, card stocks and units, and reading
                          them from a file
    Data/                 fields, records, formats, computed values, rules, importing, searching, matching
                          photos by name, and what would print wrong
    Tables/               reading and writing CSV, TSV, .xlsx and .ods
    Databases/            reading PostgreSQL, MySQL, MariaDB, SQL Server and SQLite, and what a query may do
    Wallet/               Apple Wallet passes: what's on them, their files and their signature
    Barcodes/             making every kind of barcode, and how fine its bars are
    Security/             signing a code, checking one, and the files a key is passed on in
    Encoding/             what a magnetic stripe's tracks and a smart card's chip can hold, how they're written, and a
                          simulated card
    Drivers/              DogTags' own printer drivers, what reads their jobs back, and how to talk to a printer
    Printers/             reading a printer's driver, the catalog of card printers, what a driver is sent, what
                          will print differently, what's wrong with a printer, and the test card
    Photos/               a photo's frame around a face, preparing pictures, and signatures' ink
    Sheets/               sheets of badges and labels, where each place is, and correcting a printer
    Output/               exported files' names, and PDF pages
    Editing/              arranging, aligning, flipping, turning and grouping layers, and where new patterns, microtext,
                          ghost images and holograms go
    Library/              DogTags' templates, where zones go on a card, and a badge file's picture for the Finder
    Render/               the renderer: layers, text, shapes, pictures, paint, patterns, microtext, holograms and
                          the light on a card, and a card printer's pages, panel by panel
    Format/               the .dogtags file
    Zip/                  ZIP reading and writing, with limits against zip bombs
    Fonts/                asking the system for fonts, one request at a time
    Resources/Printers/   the catalog: a file for each maker of card printers, explained in PRINTERS.md
    Resources/Wallet/     Apple's own certificates, one of which goes with each pass
  Sources/virtual-card-printer/  stands in for a card printer, and saves what it's sent as pictures
  Sources/PuggleUpdate/   updates: versions, update.json, the App Store's answer, the command that installs updates
  Tests/                  the unit tests of both
Finder/                   the two extensions for the Finder: badge files' icons, and what the space bar shows
UpdateInstaller/          the XPC service that installs updates
Config/                   signing for debug builds
Tools/                    make-icons.swift, make-installer.sh, release.sh, database-files.swift, database-servers.swift,
                          check-card-pages.sh, check-devices.sh, check-direct.sh and check-finder.sh
.github/workflows/        release.yml (builds and publishes releases) and cla.yml (asks contributors to sign the CLA)
```

## How it works

- **The model** measures in millimeters from the card's top-left corner, with y running down; type sizes and line widths are in points. A design holds the card's size and orientation, its safe area and bleed, its guides, the front and, if it has one, the back; each side holds its background, its layers from back to front, and its zones. A layer has its name and content (text, a picture, a shape, a barcode, a place for a picture, a pattern, microtext or a group), its place (frame, rotation and flips), opacity, blend mode, shadow, and whether it's locked or hidden.
- **Drawing** is one renderer for the canvas, the thumbnails, copying, export and printing, so what's on screen is what prints. It draws into any Core Graphics context set up in millimeters: the window, a picture at 300 or 600 dpi, a PDF page or a printer's page.
- **Everyone's badge** comes from one design. For a record, the design's fields are filled in, its photos put in their places and its rules worked out, which gives an ordinary design with nobody's fields left in it, and the same renderer draws that. The card, the thumbnails, exports, cards and sheets all go through it, a person at a time as their page is drawn, so 5,000 people are ready to print at once.
- **Values** are kept as text, as they were typed or imported, with dates as 2026-12-24 and numbers as 1250.5 whatever the Mac's language, and shown the Mac's own way. Zeros in front are left alone. A value that isn't the number or date its field asks for is kept and marked, never changed or dropped.
- **Card printers.** A maker's macOS driver takes one picture of each side and decides by itself which of its dots go to the resin black panel: with some, every dot that's dark enough. So for a driver whose rule is known, DogTags draws the page at the printer's own dots, prints resin black layers in pure black with hard edges, and lightens everything else that's too dark, by no more than it takes, so the shadows in a photo stay off that panel. The same page, taken apart by the same rule, is the preview. A driver whose rule isn't known gets text and shapes as vectors, as any printer does. What a driver offers is read from its own description, and the catalog says what its settings mean.
- **Patterns and microtext** are worked out from a few settings and a number to start from, always in millimeters, so a pattern is the same at any size, in any order and on every Mac, and a badge printed next year matches this year's. On screen they're painted through a mask of how much of each pixel they cover. On the way to a printer or a PDF they're lines, letters and dots, landing on the printer's own dots when those are known.
- **DogTags' own drivers** take the same drawing apart into what each ribbon panel prints (yellow, magenta, cyan, resin black and the clear coat) and write it in the printer's own language, with the stripe's data. Separate code reads those jobs back into pictures: the tests compare them with what was drawn, dot by dot, and `virtual-card-printer` uses it to stand in for a printer.
- **Smart cards** are written with the commands that ordinary USB card readers share. Everything that can be wrong, such as a message that's too long or a key that doesn't fit, is found before the first write. How much room a blank chip has is set on it once, for good, so DogTags measures it, and leaves alone a chip it can't measure. The length of a message goes on last, so a card taken away early never holds part of one.
- **Holograms and light.** A hologram fill's colors and texture are placed in millimeters too, and depend on how the card is tilted. Tilting and the black light are only ever given to the canvas. Output always gets a card lying still in ordinary light.
- **Signed codes.** A signed barcode holds its value, a last day if it has one, the key's number and an Ed25519 signature over all of it, written in the characters a QR code packs tightest. The badge names the key and never holds it. The code is signed as each badge is drawn, and one that can't be signed is left out and reported.
- **Databases.** DogTags speaks each server's own protocol over macOS's Network framework, and reads SQLite files with the copy of SQLite that comes with macOS. A query is taken apart before it's sent, and anything but one SELECT that only reads is turned down. What passes runs in a read-only transaction that's undone at the end, or, on SQL Server, first has to be prepared as a single SELECT. What a server says is never trusted: sizes are capped, and nothing is waited for forever.
- **DESFire cards** are spoken to the way EV1 cards take it, with AES keys. The card's own key and settings are never changed, nothing is ever locked or formatted, and a file is only made again when it's DogTags' own. A card that's taken away at any moment can be finished later.
- **Wallet passes** are ZIP files with the pass as JSON, its pictures, a list of their hashes and a signature over that list. The signature is made with the certificate's key by macOS, so the key never leaves the Keychain.
- **The Finder.** Two small extensions draw a badge's icon and what the space bar shows. They run by themselves when a folder is opened, on files that may come from anybody, so they read no records, have no network, and give up on a file that takes too long or too much memory.
- **Linked files.** The badge keeps the file's name, its table and which column goes in which field. The permission to read the file is this Mac's own, so it stays in the app's preferences and never goes in the badge: opened on another Mac, the badge asks where the file is.
- **Typing on the card** is a text view laid over the layer, in its font at the size the card draws it and turned with it. Its lines sit where the renderer puts them, so the text doesn't move as typing starts and ends, and the renderer leaves the layer out while the text view shows it. The text view keeps its own undo while you type; when typing ends, the text goes into the badge as one undo step, and the document has typing finish before it saves, closes, duplicates or prints.
- **Edits** go through one controller that records the design, the side shown and the selection before and after, so undo and redo restore exactly what was there. Dragging updates live and records one step when the mouse comes up. Controls that change a value many times in a row record their first change as a step and move that step on, so one Undo takes it all back: a dragged slider, dial or gradient stop until it's let go, and color wells, held steppers and the arrow keys until they stop for a moment. Anything else, such as choosing another layer, ends the step. Reverting the badge drops what was typed into a field or a layer's name and not yet entered, rather than putting it into what was read back.
- **DogTags files** are ZIP archives holding the design with its fields and records as JSON, the print history, the pictures it uses, each kept once under the SHA-256 of its bytes, and a small picture of the front. Reading is careful with damaged files: a value that can't be read takes its default, a layer that can't be read is left out, numbers are kept to ranges far past anything a badge needs, an archive cut short is read from its local headers, and limits on sizes and compression keep zip bombs out. A file from a newer version opens as a new badge with what this one knows, and the file itself is left alone; a formula or a rule this version doesn't know is kept, shows nothing in the meantime, and is reported before printing. A badge is written in the background from a copy taken as the save begins, so hundreds of photos don't hold up the window, and what's changed meanwhile still counts as unsaved.
- **Updates.** The splash screen holds back what opening would do (an untitled badge, or badges opened from the Finder) until the update check is done. The check reads the newest release's `update.json`, with a 5-second limit and nothing cached. A newer version's installer is downloaded into the app's own container and checked against the size and SHA-256 in `update.json`. The sandboxed app can't change /Applications, so it hands the file to the update installer, an XPC service inside the app that runs outside the sandbox and takes connections only from the app it's inside. The service checks that the package is signed with a Developer ID Installer certificate of the same team as itself and that Gatekeeper accepts it (it's notarized), then runs AppleScript's `do shell script … with administrator privileges`, which is where macOS asks for the password. That command, as root, copies the package into a new folder only root can change, checks it again there, and runs macOS's `installer`, whose progress the service passes to the "Updating…" bar. Afterwards the service makes sure /Applications holds the new version, and DogTags opens it in place of itself.

## Known limits

- **DogTags' own drivers haven't been tried on a real printer.** They follow the printers' own languages, as Magicard's open source driver and Evolis's programming guide describe them, and have only printed to a stand-in for a printer. Print one card first, on stock you can spare, and look at its colors, its edges and which way round its back is. Tell us how it went, and [PRINTERS.md](PRINTERS.md) will say so.
- **Smart cards have only been tried on simulated cards and a simulated reader.** Start with one card, and read it on your own doors or phones before you do the rest. The same goes for chips written in the printer.
- **Files on MIFARE DESFire cards have never been written to a real card.** What DogTags says to a card is the same, byte for byte, as what another program says. Begin with a card you can spare, and try it on your doors. DogTags leaves the card's own key as it came, so on most new cards anybody with a card writer can erase the card, but not read or change what your keys protect.
- **Nobody has opened one of DogTags' Wallet passes on an iPhone yet.** Try one on your own before you give any out. For names with letters outside the Western European ones, choose a QR code: scanners may misread the other kinds.
- **Databases** were tried with PostgreSQL 18, MySQL 8.4, MariaDB 11.8 and SQL Server 2022. Older ones, Azure, Windows accounts and named instances have only been tried with a stand-in. A SQLite file that was copied without the file its latest changes are in looks complete, and DogTags can't tell that it's out of date.
- Colors from DogTags' own drivers aren't corrected for each printer, so they can differ from what the maker's driver prints.
- Not every printer can say how it is. Magicard's 100, 300, 360 and 600 families aren't asked, and a printer reached through a macOS queue can't answer, so look at the printer itself while it prints. A macOS queue is given two cards at a time, so up to two can still print after you cancel.
- DogTags remembers which stripe tracks it sent to a printer and whether a card may still be inside, but it can't know what another program left there. If you've printed with one, turn the printer off and on before you print directly.
- Makers' Mac drivers don't let DogTags reach the clear coat, UV or metallic panels by layer, and no driver of DogTags' own prints UV. The card then prints as the layer's own setting says it should without them.

## Contributing

Bug reports, ideas and pull requests are welcome. Before your first pull request is merged, you sign the [PuggleSoft Contributor License Agreement](CLA.md) by posting one comment, and a bot walks you through it. See [CONTRIBUTING.md](CONTRIBUTING.md). [LICENSING.md](LICENSING.md) lists where DogTags' code comes from.

## Acceptable use

DogTags is for making your own badges. Help ▸ Acceptable Use says the same as this.

- Make badges you have the right to make: for your own workplace, school, club or event, or for one that asked you to.
- Don't make government IDs, or anything that could pass for one: passports, driver's licenses, national identity cards, or police and military identification. Making or having false identification is a crime in most places. DogTags has no templates, seals or emblems for it, and won't.
- Don't use the name, logo or badge of an organization that hasn't agreed to it.
- Look after people's details. A badge file holds the names, photos and numbers of real people: keep only what the badge needs, and be careful where you send the file.

Security patterns, microtext and signed codes make your own badges harder to copy. They don't make a badge official.

This is what we ask of the people who use DogTags. It adds nothing to the license.

## License

Copyright © 2026 PuggleSoft.

DogTags is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License, version 3, as published by the Free Software Foundation. It is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See [LICENSE](LICENSE) for the full terms.

The names of printer makers and their printers, and of kinds of smart cards, are trademarks of their owners, used here only to say what DogTags works with.

Parts of the Magicard driver are ported from other free software: see [LICENSING.md](LICENSING.md).
