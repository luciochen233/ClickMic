# Copyright

ClickMic is a modified version of SayAll by HD838A.

Copyright (C) 2026 SayAll contributors
Copyright (C) 2026 ClickMic contributors

This program is free software: you can redistribute it and/or modify it under the terms of version 3 of the GNU General Public License as published by the Free Software Foundation (`GPL-3.0-only`).

This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See [LICENSE.md](LICENSE.md) for the full license and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the other projects this one builds on.

ClickMic's source code: <https://github.com/luciochen233/ClickMic>

## Changes from SayAll

SayAll's code has been modified for ClickMic since 2026-12-20. This version is based on:

- SayAll's public source code at commit `78c0e6dedf493c1930e2ec772e1a2731abe20106`;
- a contribution that GitHub user Jgao1024 offered to SayAll as pull request 1450. It lets the app move its background work into a separate core process.

The people who wrote SayAll's code are named in its own history.

The main changes are:

- a new name, app ID and icons, and none of SayAll's pictures of remotes;
- voice typing of its own, which turns speech into text on the Mac and downloads the languages a person adds;
- backup microphone modes;
- removal of everything that depended on closed-source components, accounts, payments or online services, including the updater and the upload of logs;
- removal of support for the Siri Remote and for phones as a remote, and of experiments and code that were not in use;
- settings files in a new `.clickmic` format, and plain-text logs that stay on the Mac;
- a virtual microphone driver with its own name, icon, maker name and ID;
- shorter build scripts and documentation.

## 3D remotes

The downloads show the remotes and keyboards in 3D. These 3D models, called 3D remotes below, are a separate work and not part of this source code. The GNU General Public License does not apply to them, nor to the way they look in `docs/screenshots`.

Copyright (C) 2026 Guoliang Chen. All rights reserved.

You may use them by running a ClickMic download that comes with them. You may not take them out of the app, copy them, change them, use them in anything else, or pass them on. They are in the folder `ClickMic.app/Contents/Resources/Remotes`, together with their license. ClickMic works without this folder. Remove it before you pass on ClickMic or a version of your own.

## Artwork

The app icons are new and are drawn by [`scripts/generate-artwork.swift`](scripts/generate-artwork.swift). The menu bar icons come from SayAll's source code. All of them are covered by the same license. SayAll's logo has its own terms and is not included.

The setup pictures in `Resources/Onboarding` come from SayAll's source code and show other companies' software. The GPL gives you no rights in the interfaces, names or logos they show. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md#product-names-and-setup-pictures).
