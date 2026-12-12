# Screens

The screens MAL-Sync's own UI has, and where each one lives in the app.

| Screen | In MAL-Sync | In the app | Status |
|---|---|---|---|
| [The tracked list](list.md) | every title you track, one state at a time | MAL-Sync tab in the navigation bar | adapted |
| [A tracked title's page](entry-page.md) | cover, title data, the update controls, and where to watch | opened from any cover in the list | adapted |
| [Search](search.md) | the header's search box, over the whole service | no screen; only inside the correction sheet | skipped |
| [Settings](settings.md) | account block then one row per section | gear in the list header | adapted |
| [First-run setup](setup-wizard.md) | a wizard for installing the extension | none | skipped |
| [The frame and header](window-frame.md) | the popup/sidebar window and its header | the app's own window and navigation | skipped |

MAL-Sync also carries pages that are not features: a live-check page, a
component gallery, and a not-found page. They are development aids, have no
app counterpart, and are not covered here.

Settings is a screen with a page per section; those pages have their own
folder, [`../settings-sections/`](../settings-sections/README.md).
