# The tracked list

**Status: adapted**

Where the app keeps it: the **MAL-Sync** tab in the navigation bar, between
Browse and More. It opens from the MAL-Sync row in More > Settings > Tracking
as well.

## What MAL-Sync's list page shows

- the anime/manga switch, a state picker, a refresh button, and on Plan to
  Watch and On Hold a shuffle button that opens a random title from that
  state;
- a sort menu built from the sorting the current service offers, with an
  arrow to flip the order; the choice is remembered per type and state;
- a layout switch with four formats: Cards, Full Cards, List and Tiles; the
  choice is remembered per type;
- covers that carry their progress, and for a title that is still airing, the
  episode it is on and a link to where it can be watched;
- endless scroll: the next page loads as you near the bottom, and while it
  does the old list stays on screen, dimmed.

## What the app does

The app's list has the same header and control row: a search box and the
settings gear in the header, then the anime/manga switch, refresh, sort and
layout. Below that, one chip per state instead of a picker: All, Watching (or
Reading), Completed, On Hold, Dropped, Plan to Watch (or Plan to Read).

- Search narrows what is already loaded; it does not ask the service again.
- Sort offers Default (the service's own order), Alphabetic and Score; the
  second two order the page that was returned.
- Layout offers two of the four formats, Cards and List.
- Tapping a cover opens that title's page; the list is read again when you
  come back. While it does, the old covers stay on screen, dimmed.
- The whole state arrives at once, so there is no load-as-you-scroll.
- A title with no list and no login says so, with a way into the tracking
  settings.

## Why it differs

The controls that survive are the ones a tap can do on a phone: chips are one
tap where a dropdown is two. The page no longer needs to load in slices
because the app asks for the whole state in one call.

Two things are missing rather than different. The random pick has no
replacement in the app. So does the link to where a title can be watched,
because the app has no streaming sources: a title is opened in the app's own
reader or player, so a streaming link would lead out of the app for no reason.
