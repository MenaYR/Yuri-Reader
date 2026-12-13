# A tracked title's page

**Status: adapted**

Where the app keeps it: open any cover in the MAL-Sync list.

## What MAL-Sync's page shows

- the cover, a state dot beside the title, the other names a title goes by in
  a dialog, and a way out to the title's page on the service;
- a row of statistics (score, popularity, rank), then the description in the
  site's own formatting;
- the update block: status, episode or chapter count with a step mark and a
  slider, volume for manga, and the score; then Add, Synchronize, Remove;
- a Streaming section: every site the title can be watched on, with markers
  for the episode you stopped at and the next one;
- Related titles, Characters, Reviews, Recommended titles, and an Information
  list with release dates and links.

## What the app does

The same page in two columns once the window is wide enough, stacked on a
narrow one. It shows the cover, the state dot, the title, the other names, the
way out to the service, the statistics row, the description, then Characters,
Related, Reviews and the update controls, with Synchronize / Remove (or Add
when the title is not on the list yet) after them. The Information list sits
under the cover.

- The description is drawn as text: its line breaks are kept, its markup and
  links are not.
- The count is written back when you submit it, not on every keystroke.
- The state dot and the way out to the service are always visible. MAL-Sync
  swaps one for the other on hover; a touch screen has no hover.
- Correcting a wrong match is not on this page. On
  [a title's page in the library](title-page.md) the Tracking button opens
  MAL-Sync's correction sheet, and Wrong? on the bar after a sync opens the
  same sheet.

## Why it differs

There is no Streaming section because there is nowhere for it to lead: the app
does not open streaming sites at all, it opens titles from its own extensions,
so a list of sites to watch on would take the reader out of the app for no
reason.

Recommended titles are simply not carried yet; nothing takes their place.

The description is flattened because the app draws text, not a web page: HTML
from a service cannot be laid out as a page inside the app, and a link inside
it has nowhere to go that the app can control.
