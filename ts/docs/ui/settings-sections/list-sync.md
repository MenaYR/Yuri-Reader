# List sync

**Status: adapted**

Where the app keeps it: MAL-Sync settings > List sync, and a List sync row in
the app's own tracking settings (More > Settings > Tracking).

## What MAL-Sync's page does

One narrow column: a switch to keep syncing in the background while the browser
is open, a card linking to the page's documentation, then one card holding the
Anime/Manga switch and a tile per service. A tile carries the service's name,
its own sentence about the account, and how many entries its list holds, or `??`
when it cannot say. Above the tile, the service the lists are read from wears a
red `Main`; every other signed-in service wears a `Mirror` with a red `X` that
signs it out. Below that card, the number of items to sync and a Sync button,
then an `Updates` list: one card per title whose copies differ, the main
service's entry in one block and each mirror's entry beside it, with the values
a sync would write marked.

A sync copies in one direction. The service set as the main list is the master
and every other signed-in service is made to match it, entries that were added
long before included. Anime and manga are separate sets of accounts and
separate runs.

## What the app's screen does

The same page, in the same order. A top bar with the bookmark, a search field,
the gear and a close cross; a back arrow with the title `List Sync`; the
`Sync daily in the background` row, its switch off and disabled; a grey
`More Info` card that opens MAL-Sync's List Sync page; one grey card holding the
Anime/Manga switch and the service tiles; `Items to sync:` with its number and
the `Sync` button; then the `Updates` cards, one per title, each service's copy
of the entry in a block beside the others and the values a run would write
marked.

The tiles are MAL, ANILIST, KITSU, MANGABAKA, SIMKL, SHIKI and ANIMEOSHI, in
that order, whether or not this app has a sign-in for them. Each shows the state
line the tracker program reports for that service, word for word, and the size
of the service's list, or `??` when there is no answer to show. The service the
lists are read from wears the red `Main`. Every other signed-in service wears
`Mirror`, and a signed-in service among the four tiles the app offers a sign-in
on also carries the red `X`.

When a tile's state line carries `Here`, that word is a link on four tiles:
MAL, ANILIST, KITSU and SIMKL. AniList and MyAnimeList can finish a sign-in.
AniList's link opens AniList's own page in the browser, the page comes back on
a port the program named, and the program trades the code it carries for the
token. MyAnimeList's link opens in an in-app sign-in page, the app catches the
return to malsync's address before that page loads, and the program trades the
code and its own one-time verifier for the token. In both cases the tile says
`Signing in…` until the page reads the services again. Kitsu and Simkl answer
with the program's one-line refusal, which replaces that tile's state line
until the next read. Shikimori, MangaBaka and AnimeOshi have no link at all: the
word there is plain text and the tile only reports what the program says.

The `X` forgets that one service: it asks first, then drops the program's login
for it, and the tile redraws as the service now answers. The gear, the close
cross and the back arrow all leave the page; the bookmark goes to the tracked
titles.

Switching to Manga asks for that half's accounts and lists, and clears the Anime
answer while it waits, because the two halves are not the same accounts. `Sync`
sends back exactly the answer already on screen: the program writes those
changes, accepts that answer only once, and the page then reads the services
again. While a run goes, the count reads `Syncing please wait:` and shows how
many entries are written out of how many the run set out to do, and the button
is dimmed.

The search field takes typing and filters nothing: the tiles and the updates are
the program's answer, shown whole.

## What still differs

The background switch has nothing behind it in the app: there is no scheduled
sync, so the row is drawn with a switch that cannot be turned on, and the words
`Not in this app yet` under it.

MAL-Sync's list sync is a whole-list operation: one service is the master and
the others are brought in line with it. The app's page has no master-versus-copy
mode to choose. The master is the service the tracking settings name, and
signing in to AniList or MyAnimeList names it there. `Sync` writes the entries
that differ, with the value the page marks as the one it would leave; it never
rewrites an entry that already agrees and never replaces a list with another
copy of itself.

AniList and MyAnimeList have sign-ins that finish in the app. Kitsu and Simkl
offer a `Here` that answers with the program's refusal, and Shikimori,
MangaBaka and AnimeOshi have no link at all. A login any of them already holds
is only reported, and the `X` can drop it on the four tiles that offer one.

MAL-Sync's page also has a section listing the titles a service is missing. This
page draws no such section, so the number of items to sync can count an entry
that has no card under `Updates`.

Trakt has no tile and no sign-in anywhere in the app.
