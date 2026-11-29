# Mastodon Native

A **native** Mastodon client for Ubuntu Touch, built with Python + QML (Lomiri) and packaged with Clickable.

Unlike WebView-based clients, this app talks directly to the **Mastodon REST API** and renders everything with native Lomiri components, so it does not depend on Mastodon's web frontend (which stopped working in Ubuntu Touch's embedded browser).

## Features

- OAuth login
- Home timeline with infinite scroll and pull-to-refresh
- Posting toots and replies
- Favourites and boosts
- Search for people, hashtags and toots
- View profiles and hashtag timelines
- Images with a full-screen viewer (zoom)
- Video and GIF playback
- Notifications (favourites, boosts, mentions, followers)
- Clickable links, hashtags and mentions
- Session persists across restarts
- Multiple accounts on the same or different servers

## Technology

- **Python 3** (standard library only: `urllib`, `json`, `ssl` — no external dependencies)
- **PyOtherSide** as the Python ↔ QML bridge
- **QML / Lomiri** for the user interface
- **Clickable** for building and packaging

## Building

Requires [Clickable](https://clickable-ut.dev/).

```bash
# Test on the desktop
clickable desktop

# Deploy to a device (connected via ADB)
clickable

# View logs
clickable logs

# Build the .click package
clickable build
```

## Credits

Based on the original [ubtouch-mastodon](https://github.com/bendingthemrules/ubtouch-mastodon) project by bendingthemrules, completely rewritten natively with Python and PyOtherSide.

## License

GNU GPL v3
