# jinsb

iOS 15.0 - 27.2.1 on supported devices and builds:

| iOS version | kernel read/write backend |
|---|---|
| 15.0 - 26.0.1 | ClearSword (A18 unsupported; writes are 32-byte read/modify/write operations) |
| 26.1 - 26.x | unsupported |
| 27.0 - 27.2.1 | Terminus |
| other versions | unsupported |

<img src="docs/duo_home.jpg" width="320" alt="iPhone Duo home screen with Atria, NetHUD and 2nd">

![status cluster on the iPhone Duo](docs/duo_cluster.png)

![MilkyWay on the iPad](docs/milkyway_ipad.jpg)

![NetHUD on the iPad](docs/nethud_ipad_zoom.png)

## Tweaks included

| tweak | what it does |
|---|---|
| NetHUD | upload and download speed in the status bar |
| 2nd | date under the status bar clock |
| MilkyWay | apps in floating windows, opened by a long press in the app switcher |
| Atria | home screen layout; off by default |
| Dock5 | five icons in the dock; iPhone Duo only |
| DuoMirror | for the left hand: dock on the left edge, and Reachability; iPhone Duo only |
| Cylinder | page effects on the home screen |

## Tweaks in the built-in source

| tweak | what it does |
|---|---|
| ClearDock | removes the glass behind the floating dock (iPhone Duo, iPad) |
| LabelFade | fades or hides the names under the icons |
| NoPageDots | hides the page dots |

A source of your own: `source_template/`.

The kernel backend is selected automatically from the running iOS version.
ClearSword sources are in [`jinsb/terminus/clearsword`](jinsb/terminus/clearsword/)
and are based on [TheRealClarity/ClearSword at commit
`a50244a`](https://github.com/TheRealClarity/ClearSword/commit/a50244a5a7f61fcec91340442e19f057e0ecd138).

## Build

    TEAM=<team id> BID=<bundle id> ./build.sh
    tools/make_fat.sh build/Build/Products/Debug-iphoneos/jinsb.app out     # one app for every device

## Licence

terminus is GPL-3.0. Its third-party parts and the tweak sources keep their own licences. `jinsb/Cylinder` is from [ios-cylinder](https://github.com/vishalvinjapuri/ios-cylinder) (AGPL-3.0), with Lua (MIT) and the effect scripts of Cylinder and Cylinder Reborn (MIT); the licence texts are in that folder.
