# MAL-Sync screens and what the app does with them

The app carries MAL-Sync's tracking service whole, and draws its own screens
over it. These pages record, screen by screen, which of MAL-Sync's screens you
will find in the app, and where the rest went.

## The three words used on every page

- **Reused** - the screen is MAL-Sync's own, shown as it is.
- **Adapted** - the app has the same screen, redrawn for an app.
- **Skipped** - the app has nothing for it; the reason is on the page.

Nothing is reused today. MAL-Sync's screens are web pages for a browser
extension, and the app renders none of them: the list, a title's page, the
search and the settings are all the app's own screens over the same data.

## Where the pages are

- [`ui/screens/`](ui/screens/README.md) - the list, a tracked title's page, the
  app's own title page, search, settings, the first-run wizard, and the frame
  the screens sit in.
- [`ui/settings-sections/`](ui/settings-sections/README.md) - one page per
  section of MAL-Sync's settings, in the order its settings page shows them.

A separate sibling folder under `ui/` covers the pieces that are not screens:
the bar that appears after a sync, the panel beside a chapter list, the
correction sheet, the float button. They are only named from here.

## Reading a page

Each page answers four things: what MAL-Sync shows, what the app shows, where
in the app you find it, and why the two differ. A page that names a setting
names it as you would see it on screen, not as it is stored.

## In-page pieces

- [The pieces MAL-Sync draws over a page](ui/in-page/README.md)
