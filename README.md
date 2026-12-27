<h1 align="center">Talon</h1>
<h3 align="center"><em>Write Raylib programs in Wren</em></h3>
<p align="center"></p>

## Talon

**Talon** is a (wannabe) 2D Game framwork that uses [Raylib](https://www.raylib.com/) as its rendering engine and [Wren](https://wren.io) as its scripting language. I recently started playing with Raylib to build a couple of toy games and I was really impressed with it. Wren is also one of my favorite lightweight languages. This project is a love letter to both of these projects.

## Status

The goal of this project is to eventually become stable enough to satisfy my needs in creating any 2D games. The inspiration for this was [love2d](love2d) and my plan is to make Talon a good alternative to love2d. At this time, it only implements basic Raylib functionalities, but in the future We will add Audio, Physics, Full Math, ... supports.

### Features

- [Raylib Functions](#raylib-functions)
- [Hot Reload on File Change](#hot-reload-on-file-change)
- [Build your game for Linux/Windows/macOS and the web](#build-your-game)
- [Use dynamic libraries (.so, .dll) to add functionalities](#use-dynamic-libraries-sodll-to-to-add-functionalities)
- [Playground](#playground)
- ... and many others

## Demo

Wren is a very simple language. You can master it in less than 30 mins by just skimming the documentation on its [official website](wren.io).

Here is how you create a very basic window using Talon.

```wren
import "raylib" for Color, Raylib, Rectangle, Vector2, Camera2D, KeyCode, Texture2D

var width = 800
var height = 450
var title = "Sample"

Raylib.initWindow(width, height, title)
Raylib.setTargetFPS(60)

var camera = Camera2D.new(
   Vector2.new(2.0, 0.0),
   Vector2.new(0.0, 0.0),
   0.0,
   1.0
)

var target = Raylib.loadRenderTexture(width, height)

while (!Raylib.windowShouldClose()) {
  Raylib.beginDrawing()

  Raylib.clearBackground(Color.Red)

  Raylib.drawText("Congrats! You created your first window!", 190, 200, 20, Color.Green)

  Raylib.getScreenWidth()
  Raylib.getScreenHeight()

  if (Raylib.isKeyDown(KeyCode.KEY_SPACE)) {
      System.print("Space is Pressed")
  }

  Raylib.drawTexturePro(target.texture,
    Rectangle.new(0.0, 0.0, target.texture.width, target.texture.height),
    Rectangle.new(0.0, 0.0, target.texture.width, target.texture.height),
    Vector2.new(0.0, 0.0),
    0.0,
    Color.new(255, 255, 255, 255 )
  )

  Raylib.endDrawing()
}

Raylib.clearBackground(Color.Gray)
Raylib.unloadRenderTexture(target)
Raylib.closeWindow()
```

## Getting Started

We provide releases for linux/windows (other platforms coming soon). You can download from releases and try it out. You can save the above demo program in index.wren file and you can use

```sh
$ talon index.wren
```

to run it. You should see a simple window at this point.

## Features

#### Raylib Functions

Almost all Raylib functions are exposed to users of talon. We change each function of to be exposed from the Raylib class and uses Snake Case for Talon instead. For example for the raylib function 'InitWindow' it would be 'Raylib.initWindow' in Talon.

Raylib structs like Camera2D, Vector2 and ... are exposed as class in Talon with the same name. You can checkout the examples to see how to utilize them.

#### Hot Reload on File Change

running talon with --hot option runs it in full file watcher mode and reloads when there is any change in ur wren files.

```sh
talon --hot index.wren

```

TODO: At its current status we are rerunning the whole program but it will need some work so we can reload the parts that get changed.

#### Build your game

Talon can turn your game into a standalone executable or a web page. All you need is [Zig](https://ziglang.org/download/) 0.17. Emscripten is downloaded by Zig for web builds; there is nothing else to install.

In your game's folder:

```sh
$ talon init main.wren
$ zig fetch --save=talon git+https://github.com/jossephus/talon
```

`talon init` writes a `build.zig` and a `build.zig.zon`. Every `.wren` file in the folder is compiled into the game. Then:

```sh
$ zig build run                                     # build and run it
$ zig build -Dtarget=x86_64-windows                 # zig-out/bin/<name>.exe
$ zig build -Dtarget=wasm32-emscripten              # web page in zig-out/www
$ zig build run -Dtarget=wasm32-emscripten          # web page, served locally
```

If your game loads files (textures, sounds...), list their folders in `build.zig` so web builds package them:

```zig
talon.addGame(b, .{
    .name = "breakout",
    .main = "main.wren",
    .target = b.standardTargetOptions(.{}),
    .optimize = b.standardOptimizeOption(.{}),
    .assets = &.{"res"},
});
```

See [examples/breakout](examples/breakout) for a complete project.

#### Use dynamic libraries (.so, .dll) to to add functionalities

Check examples/extend to see how this works. TODO:// add details

#### Playground

Checkout [Playground](jossephus.github.io/talon/)

Games can be shared with a link that opens straight into the game, without the
editor. Use **Share** in the playground, or link a sample directly:

- `https://jossephus.github.io/talon/?play=avenue_rush`: play a sample
  (`avenue_rush`, `basic`, `breakout`, `neon_dodger`, `asteroid`, `camera`)
- `https://jossephus.github.io/talon/?sample=breakout`: open a sample in the editor
- Edited code is carried in the link itself (`?play#code=...` or `#code=...`),
  compressed, so it works without any server.
