<p align="center"><img src="docs/media/orbit.png" width="96" alt=""></p>
<h1 align="center">Orbit</h1>
<p align="center">See what’s filling your Mac and what grew since your last scan.</p>
<p align="center"><a href="#install-from-source">Build on macOS 26+ (source only)</a> · <a href="docs/guide.md">User guide</a> · <a href="docs/guide.md#privacy-and-development">Privacy</a> · <a href="LICENSE">MIT license</a></p>

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/map-still.webp">
  <img src="docs/media/map.webp" alt="Orbit’s disk map opens the Studio folder. Changes shows it grew by 11.31 GB, mostly in Library.">
</picture>

Each ring takes you one folder deeper. Click a slice to open it, or switch to **AI &amp; dev** to spot model downloads, agent folders and build caches.

Orbit saves drive scans automatically on your Mac. From anywhere in a drive’s map, click **Rescan**, then **Changes** to see what grew. Orbit never deletes your files.

The sample map shows **1 skipped**. Protected files and excluded cloud folders can leave gaps. [Check scan coverage and permissions](docs/guide.md#scan-coverage).

## Install from source

On macOS 26 or later, install Xcode or Command Line Tools with Swift 6.2 or later. Clone this repository and run these commands in the project folder.

```sh
tools/package.sh
tools/install.sh
```

The installer puts `Orbit.app` in `~/Applications`. Open **Orbit** in Spotlight and select a drive to see its map. To scan the current folder, run `~/.local/bin/orbit .` in Terminal.

## Inside OrbStack

With OrbStack mounted, select **OrbStack** in the sidebar, then **Explore** next to a Docker volume. In this example, one file takes up 16 GB of the 18 GB volume.

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/orbstack-still.webp">
  <img src="docs/media/orbstack.webp" alt="Exploring the studio_data volume reveals 2 GB of logs and a 16 GB records.bin file in Database.">
</picture>
