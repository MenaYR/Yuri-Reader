# In-page pieces

MAL-Sync mostly draws inside the page you are already on: a button that floats
over it, a panel beside the site's list, bars that slide in after a sync. None
of those are screens you navigate to. This folder covers them, one page a piece,
with what the app does instead.

| Piece | In MAL-Sync | In the app | Status |
|---|---|---|---|
| [The floating button](floating-button.md) | a round button fixed on every page, opens the panel | no page to float over; the mark becomes the Tracking button on a title's page | skipped |
| [The panel](panel.md) | chapter, volume, status and score controls injected beside the site's list | the card on the title's own page | adapted |
| [The bar after a sync](sync-bar.md) | a bottom bar with Undo and Wrong? | a bottom bar with Undo and Wrong? | adapted |
| [The chapter list marks and the next-chapter link](list-marks.md) | the site's own rows marked; a next-chapter link flashed | the app's own list and reader navigation | adapted, the link skipped |
| [The add and score widgets](site-widgets.md) | Add and the score beside the site's list, or on AniList's own page | Add and Your Score in the panel | adapted |
| [The correction search](correction-sheet.md) | a search drawn over the page for a wrong match | the correction sheet | adapted |
| [Sync notifications](notifications.md) | bars on the page, one inside the site's fullscreen player | the app's own bars | adapted |
| [Filling the site's own list](site-list-fill.md) | entry values written into the site's own list | the app's own list and panel | skipped |

The three words are the same as in the rest of `ui/`: reused, adapted, skipped.
Nothing here is reused, for the same reason nothing in [`../screens/`](../screens/README.md)
is: these are pieces MAL-Sync draws on someone else's web page, and the app
draws its own over its own reader.
