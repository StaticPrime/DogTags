# Licensing

DogTags is free software, released under the GNU General Public License version 3 ([LICENSE](LICENSE)).

## Other people's work

These parts of DogTags were written by others, or are ported from what they wrote. PuggleSoft doesn't own them. Anything that
comes in from outside PuggleSoft is listed here, with where it lives and its license, before it's used.

| What | Where | License |
|---|---|---|
| The language of Magicard's Enduro and Rio Pro printers: a job's words and their order, where dots go in a row, the color left out under black, and how the printer's answer is laid out. Ported to Swift from two programs, below | `MagicardTextJob.swift` and `MagicardAnswer.swift` in `Packages/DogTagsKit/Sources/DogTagsKit/Drivers/Magicard/` | GNU General Public License, version 2 or any later version ([LICENSES/GPL-2.0.txt](LICENSES/GPL-2.0.txt)). DogTags uses it under version 3 ([LICENSE](LICENSE)) |

The two programs are:

- `rastertoultra`, from version 1.4.0 of Magicard's own printer driver for CUPS. Copyright (C) 2019 Magicard Ltd.
- `backend_magicard`, from the selphy_print collection of CUPS backends (<https://git.shaftnet.org/gitea/slp/selphy_print.git>).
  Copyright (C) 2017-2025 Solomon Peachy.

Neither comes with any warranty. Both were changed for DogTags in 2026: they were written in C, and only the parts named above were
ported. The names of printers and their makers belong to their owners, who have nothing to do with DogTags.

The other files in that folder are PuggleSoft's own. Magicard's driver also has files that say nothing about their license. The
format of the jobs for its newer printers was learned from them, and nothing in them was copied: no code, and none of the tables
its colors are worked out with.

## PuggleSoft's own

These parts come from DogTags' sibling apps. PuggleSoft wrote them, and they're released under the same license as the
rest of DogTags.

| What | Where | License |
|---|---|---|
| The update check, and the service that installs updates (PuggleUpdate), shared with the other PuggleSoft apps | `Packages/DogTagsKit/Sources/PuggleUpdate/`, `UpdateInstaller/`, `DogTags/Updates/` | GNU General Public License, version 3 ([LICENSE](LICENSE)) |
| ZIP reading and writing, for `.dogtags` files, from PuggleSheets | `Packages/DogTagsKit/Sources/DogTagsKit/Zip/` | GNU General Public License, version 3 ([LICENSE](LICENSE)) |
