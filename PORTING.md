# Mineradio macOS Port

This source tree is a macOS-compatible port of Mineradio v1.1.1.

- Original project and visual design: Copyright (C) 2026 XxHuberrr.
- macOS port changes: 2026-06-28.
- License: GNU GPL v3, matching the upstream project.

The port keeps the original renderer and music experience intact while adding
macOS GPU settings, application menus, data paths, keyboard conventions,
platform-aware updates, icons, and DMG/ZIP packaging.

It also adds an Apple Music source backed by the signed-in system Music app.
Apple's public catalog search supplies track metadata, while a small universal
macOS accessibility bridge selects the requested catalog track in Music.app.
Playback, pause, volume, and progress remain controlled from the Mineradio
interface. Users grant the bridge one-time Accessibility permission; they do not
log in again or provide Apple ID credentials to Mineradio.

The macOS port reads the user's visible Music.app playlists through the local
Music scripting interface. Playlist tracks remain in Apple's system library and
are played by persistent library identity. Mineradio uses those playlists plus
its own local listening history to populate the home recommendations, continue
listening, listening profile, playlist panel, and 3D shelf. It does not claim to
expose Apple's private personalized recommendation service.

Each installation uses the Apple ID currently signed into Music.app on that
Mac. The package contains no developer Apple ID, account token, cookie, or
reusable Apple Music login state.

The port does not extract DRM media URLs or redistribute Apple Music content.
Protected audio is decoded and output only by Apple's Music.app. Raw spectrum
analysis remains unavailable for this external playback path.

The experimental Windows WorkerW wallpaper integration remains unavailable on
macOS. It is already marked as unavailable in the upstream user interface.
