# Licensing

DogTags is free software, released under the GNU General Public License version 3 ([LICENSE](LICENSE)).

## Other people's work

These parts of DogTags were written by others, or are ported from what they wrote. PuggleSoft doesn't own them. Anything that
comes in from outside PuggleSoft is listed here, with where it lives and its license, before it's used.

| What | Where | License |
|---|---|---|
| The language of Magicard's Enduro and Rio Pro printers: a job's words and their order, where dots go in a row, the color left out under black, and how the printer's answer is laid out. Ported to Swift from two programs, below | `MagicardTextJob.swift` and `MagicardAnswer.swift` in `Packages/DogTagsKit/Sources/DogTagsKit/Drivers/Magicard/` | GNU General Public License, version 2 or any later version ([LICENSES/GPL-2.0.txt](LICENSES/GPL-2.0.txt)). DogTags uses it under version 3 ([LICENSE](LICENSE)) |
| The arithmetic of Ed25519 signatures, for one of the ways of signing in to MariaDB. Its steps follow TweetNaCl's, below, written in Swift | `MySQLEd25519.swift` in `Packages/DogTagsKit/Sources/DogTagsKit/Databases/MySQL/` | Public domain. What was written for DogTags is under the GNU General Public License, version 3 ([LICENSE](LICENSE)) |
| Three of Apple's public certificates (Worldwide Developer Relations G3, G4 and G6), one of which goes into every Wallet pass. Unchanged from <https://www.apple.com/certificateauthority/> | `Packages/DogTagsKit/Sources/DogTagsKit/Resources/Wallet/` | Apple's own. They aren't under DogTags' license |

The two programs Magicard's language comes from are:

- `rastertoultra`, from version 1.4.0 of Magicard's own printer driver for CUPS. Copyright (C) 2019 Magicard Ltd.
- `backend_magicard`, from the selphy_print collection of CUPS backends (<https://git.shaftnet.org/gitea/slp/selphy_print.git>).
  Copyright (C) 2017-2025 Solomon Peachy.

Neither comes with any warranty. Both were changed for DogTags in 2026: they were written in C, and only the parts named above were
ported. The names of printers and their makers belong to their owners, who have nothing to do with DogTags.

The other files in that folder are PuggleSoft's own. Magicard's driver also has files that say nothing about their license. The
format of the jobs for its newer printers was learned from them, and nothing in them was copied: no code, and none of the tables
its colors are worked out with.

TweetNaCl (<https://tweetnacl.cr.yp.to/>) is by Daniel J. Bernstein, Bernard van Gastel, Wesley Janssen, Tanja Lange, Peter Schwabe
and Sjaak Smetsers, who put it in the public domain.

SQLite files are read with the copy of SQLite that comes with macOS. DogTags doesn't include it.

How MIFARE DESFire cards are spoken to was learned from libfreefare and the Proxmark3 client, and nothing in them was copied. One test
compares what DogTags says to a card with commands that libfreefare made.

## PuggleSoft's own

These parts come from DogTags' sibling apps. PuggleSoft wrote them, and they're released under the same license as the
rest of DogTags.

| What | Where | License |
|---|---|---|
| The update check, and the service that installs updates (PuggleUpdate), shared with the other PuggleSoft apps | `Packages/DogTagsKit/Sources/PuggleUpdate/`, `UpdateInstaller/`, `DogTags/Updates/` | GNU General Public License, version 3 ([LICENSE](LICENSE)) |
| ZIP reading and writing, for `.dogtags` files, from PuggleSheets | `Packages/DogTagsKit/Sources/DogTagsKit/Zip/` | GNU General Public License, version 3 ([LICENSE](LICENSE)) |
| The clients that read PostgreSQL, MySQL, MariaDB and SQL Server databases, from PuggleDB, cut down to what reading people's records needs | `Packages/DogTagsKit/Sources/DogTagsKit/Databases/` | GNU General Public License, version 3 ([LICENSE](LICENSE)) |
