# Third-party notices

These notices apply to the bundled library files under `Libs/`. Each library retains its upstream terms and source headers. Provenance and release-review details are maintained in the OUS repository's dependency record.

OUS-owned code is covered by the [MIT License](LICENSE). Blizzard artwork rendered through the client, external assets, and other third-party works are outside that grant.

## LibStub

The embedded code declares minor 2 and source ID 76. Its header dedicates the code to the public domain and credits Kaelten, Cladhaire, ckknight, Mikk, Ammo, Nevcairiel, and joshborke. The dedication and contributor credits remain in `Libs/LibStub/LibStub.lua`. No additional distribution conditions were found in the upstream project notice. [LibStub upstream](https://www.wowace.com/projects/libstub)

## CallbackHandler-1.0

The embedded Lua declares minor 8 and source revision 26. The upstream 1.0.9 release is dated December 12, 2022, the same date as the embedded revision header. Its Lua matches the Ace3 r1403 reference except for the source ID line, and the XML loader matches. The standalone project lists BSD, while the matching Ace3 distribution carries the 2007 Ace3 Development Team copyright, conditions, and disclaimer. The full Ace3 text is retained in [Ace3-Style-BSD.txt](Licenses/Ace3-Style-BSD.txt). [CallbackHandler 1.0.9](https://www.wowace.com/projects/callbackhandler/files/4167614) · [Standalone license metadata](https://www.curseforge.com/wow/addons/callbackhandler/license) · [Ace3 license](https://github.com/WoWUIDev/Ace3/blob/master/LICENSE.txt)

## LibDBIcon-1.0

The embedded Lua declares minor 56. The upstream project credits Funkeh, and its published Ace3 Style BSD terms carry the 2007 Ace3 Development Team copyright, conditions, and disclaimer. That full text is retained in [Ace3-Style-BSD.txt](Licenses/Ace3-Style-BSD.txt). The exact revision-specific license provenance of the embedded minor-56 copy remains unverified. [LibDBIcon upstream](https://www.wowace.com/projects/libdbicon-1-0/) · [Published project license](https://www.curseforge.com/wow/addons/libdbicon-1-0/license)

## LibDataBroker-1.1

The embedded Lua declares minor 4. The upstream project credits tekkub as owner and Elkano as a former author. The published project metadata says All Rights Reserved. Its API and packaging documentation tell addon authors to include the Lua in their addons, and the project published a v1.1.4 archive in July 2009. The source and its original repository contain no separate license grant. The original author's directions for embedding in distributed addon packages support a reasonable interpretation of narrow permission to distribute the unchanged copy as part of OUS. The precise permission scope remains unconfirmed. [Upstream source and README](https://github.com/tekkub/libdatabroker-1-1) · [API](https://github.com/tekkub/libdatabroker-1-1/wiki/api) · [WowAce project](https://www.wowace.com/projects/libdatabroker-1-1) · [Archived release listing](https://www.wowace.com/projects/libdatabroker-1-1/files/370771)

## LibSharedMedia-3.0

The embedded 3.0-184 Lua declares revision 184 and internal minor 12000005. It credits Elkano as author, credits Haste/Otravi's SurfaceLib as inspiration, and specifies LGPL v2.1. No explicit later-version option was found for this copy. The project page's All Rights Reserved label is qualified by its exception for explicit statements. The revision-specific source header supplies that explicit license declaration. See [the full LGPL 2.1 text](Licenses/LGPL-2.1.txt). [Upstream r184 release listing](https://www.wowace.com/projects/libsharedmedia-3-0/files/9277902) · [Project license metadata](https://www.curseforge.com/wow/addons/libsharedmedia-3-0/license)

The package supplies the complete editable Lua source with the original header and full LGPL text. OUS permits users to modify the combined addon for their own use and reverse engineer it to debug those changes. The library retains its LGPL terms. [LGPL 2.1, sections 1, 5 and 6](https://spdx.org/licenses/LGPL-2.1-only.html)

To use a compatible modified copy, exit WoW and back up `Libs/LibSharedMedia-3.0/LibSharedMedia-3.0.lua` in the installed OUS folder. Replace that file at the same path, retaining the `LibSharedMedia-3.0` library name and compatible API, then start WoW. LibStub uses the highest registered minor version, so disable other providers of a competing copy when testing your changes. Restore the backup to revert.
