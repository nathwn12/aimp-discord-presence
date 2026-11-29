# Changelog

## [2.2.1] - 2026-11-17

The published AIMP x64 plugin: the artist, track, playback state and matched
artwork on a Discord profile, configured through AIMP's ini file. The version
identity is 2.2.1, stamped from src/product.version (the sole source) and
marked by the v2.2.1 Git tag. The downloadable release is the existing GitHub
Release published under the legacy tag aimp-discord-presence, which resolves
to the same commit; published tags and release assets are immutable and are
not renamed or republished.

### Changed

- A newly selected track waits for its artwork or a short deadline before its
  card is published, so an empty placeholder never reaches Discord.
- Cover lookup learns how long a match takes in that session, caps repeated
  skips and releases a miss early instead of holding a stale card.
- Presence updates budget their ticks against whether a card was actually
  applied, so a ready-but-unapplied update is no longer counted as delivered.

### Licence

- This is a fork of Exle/aimp-discord-presence. Its MIT notice is in LICENSE.
