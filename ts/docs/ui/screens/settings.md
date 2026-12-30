# Settings

**Status: adapted**

Where the app keeps it: the gear in the header of the MAL-Sync list.

## What MAL-Sync's settings page shows

One narrow column. At the top the account block, then a row per section; a
section opens its own page, and its back arrow returns to this list:

- Profile, Tracking, Theming, Onsite, Streaming sites, Video player, Popup and
  window, Progress, Notifications, Permissions, Custom domains, List sync,
  Discord Rich Presence, Miscellaneous;
- then Support, Join Discord and Donate, which are links out.

The app's screen is described below; each section has its own page under
[`../settings-sections/`](../settings-sections/README.md).

## What the app does

The account block at the top, then three sections, then two rows that open
something else:

- **Tracking**, **Progress**, **Titles and tags**, each opening a page of
  switches, choices and numbers;
- **List sync**, which shows each service's list, signs in all seven services
  inside the app's web view, and writes the entries that differ between them;
- **Appearance**, which opens the app's own appearance screen rather than a
  page inside the MAL-Sync screens.

When the selected sync mode's service has no login, the account block shows
`Please authenticate Here`, and `Here` opens that service's sign-in in the
app's web view, as MAL-Sync's own prompt does.

A row that cannot be saved puts itself back and says so.

## Why it differs

Only the sections that belong on these screens are listed. The sections that
tune a web page (what MAL-Sync adds to someone else's page, quick links, its
video overlay, the popup's size, browser permissions, custom domains) are left
out instead of being shown as switches that would do nothing.
Discord Rich Presence is left out too, but it is not gone: the app's own
presence switches are under More > Settings > General, because the presence
belongs to the app rather than to these screens.

The rows of MAL-Sync's Tracking section are regrouped by what they change:
tracking itself stays in Tracking, the reader and auto-tracking rows move to
Progress, and the title and tag rows to Titles and tags. Each section page
says which rows it holds; the shortcut rows and the switches for a site's own
page are not carried, and
[`../settings-sections/tracking.md`](../settings-sections/tracking.md) says
why.

Theming is the app's own appearance screen because the app has one theme for
all its screens, and a second theme switch inside the MAL-Sync screens would
fight the one the app already has.
