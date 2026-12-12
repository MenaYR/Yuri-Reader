# Video player

**Status: skipped**

## What the section does

It configures the player MAL-Sync puts over a streaming site's video:
fullscreen as soon as it starts, resume where you stopped, jump to the next
episode when one ends, the key for the next episode, the keys to skip forward
and back over an intro, and how many seconds that intro lasts.

## What the app has

None of it. Anime plays in the app's own player, which has its own settings
under More > Settings > Player, and the app does not read these switches.

## Why it differs

Everything here is a toggle for a player drawn over a site's video element.
The app is the player: it owns the video surface, so fullscreen, resume and
the next episode are its own settings rather than a second set that would
override them.
