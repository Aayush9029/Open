<p align="center">
  <img src=".github/icon.png" width="112" alt="Open app icon">
</p>

<h1 align="center">Open</h1>

<p align="center">Raycast, but only the parts I use, and fast.</p>

<p align="center">
  <img src=".github/hero.png" width="760" alt="The Open panel with search results for capture">
</p>

> [!WARNING]
> There is no DMG, on purpose. Clone it, fork it, make it yours. I built this for me, so please don't wait on me for support.

I make Raycast extensions with **143,000+ installs**. But I got super frustrated with how slow and bloated Raycast had become. So I looked at the commands I use most, rebuilt them as one native app, and kept hill climbing until it felt instant. Now I control all of it.

<p align="center">
  <img src=".github/numbers.svg" alt="Open and Raycast compared: finding results 0.009 ms and 9 ms, memory 51 MB and 271 MB, app size 13 MB and 282 MB. Also a chart of the Raycast commands I ran most.">
</p>

<p align="center">
  <img src=".github/features.jpg" alt="Emoji grid, clipboard history, image conversion and system commands in Open">
</p>

## Make it yours

```sh
git clone https://github.com/Aayush9029/Open && cd Open
brew install tuist
tuist install && tuist generate
```

Press Run in Xcode. Needs macOS 26 or later.

Want a new command? Add a case to [`Command.swift`](OpenKit/Sources/Models/Command.swift). Don't like one? Delete it. All the source is here, and you can do whatever you want with it. [`AGENTS.md`](AGENTS.md) tells your coding agent the rest.

[MIT](LICENSE)
