
## Install

1. Download **Leftover-*.zip** below and double-click it to unzip.
2. Move **Leftover** to your Applications folder.
3. Open it. The first time, macOS says it can't verify the developer, because this build isn't notarized by Apple.
   Click **Done**, then go to **System Settings › Privacy & Security**, scroll down, and click **Open Anyway** next to Leftover.

Requires macOS 26 or later. Runs on Apple silicon and Intel Macs.

The command-line tool is in **leftover-cli-*.zip**. Unzip it and run `./leftover --help`. Keep `Leftover_LeftoverCore.bundle` next to it.

If macOS blocks the command-line tool, click **Done**, go to **System Settings › Privacy & Security**, click
**Open Anyway** next to `leftover`, and run it again.

To check a download, put `SHA256SUMS.txt` in the same folder and run `shasum -a 256 -c --ignore-missing SHA256SUMS.txt`.
The checksum shows that the download is intact. It does not show who built it.
